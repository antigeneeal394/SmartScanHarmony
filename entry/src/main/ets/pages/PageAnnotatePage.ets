import { StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import {
  PageAnnotateRouteParam,
  Point2D,
  SavedSignature,
  SignatureStroke,
  generateId
} from '../model/ScanModels';
import { BrushStrokeOp, BrushToolType, PageAnnotator, SignaturePlacement } from '../core/PageAnnotator';
import { DocumentRepository } from '../service/DocumentRepository';
import { ImageIOService, ProcessedScanOutput } from '../service/ImageIOService';

interface HistoryEntry {
  /** 0 = 画笔涂抹, 1 = 签名落章 */
  kind: number;
}

interface InkPreset {
  hex: string;
  label: string;
}

const INK_PRESETS: InkPreset[] = [
  { hex: '#111827', label: '墨黑' },
  { hex: '#1D4ED8', label: '签字蓝' },
  { hex: '#DC2626', label: '印章红' }
];

const BRUSH_RATIOS: number[] = [0.018, 0.032, 0.055];
const BRUSH_LABELS: string[] = ['细', '中', '粗'];

/**
 * 扫描页统一二次编辑页：手写电子签名 + 涂白擦除（污渍/手写）+ 隐私马赛克打码。
 *
 * 设计要点：
 * - 三种高频页面编辑共用同一底图、撤销栈与 TaskPool 合成管线，简洁无冗余入口；
 * - 签名以矢量笔画存储在本地 Preferences（最多 5 组），画一次可反复使用；
 * - 保存时在 TaskPool 子线程光栅化输出新 processedPath，保留 originalPath 供随时重裁剪。
 */
@Component
export struct PageAnnotatePage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;
  @StorageProp(StorageKey.WINDOW_HEIGHT_VP) windowHeightVp: number = 844;
  @Prop routeParam: PageAnnotateRouteParam = {
    docId: '',
    pageId: '',
    imagePath: ''
  };

  /** 当前模式：0 = 手写签名, 1 = 涂白擦除, 2 = 隐私马赛克 */
  @State activeMode: number = 0;
  @State brushSizeIdx: number = 1;
  @State savedSignatures: SavedSignature[] = [];
  @State selectedSigIdx: number = -1;
  @State activeSigScalePct: number = 32;
  @State historyCount: number = 0;
  @State isSaving: boolean = false;
  @State showSignPad: boolean = false;
  @State padInkHex: string = '#111827';
  @State padHasStrokes: boolean = false;

  private imageUri: string = '';
  private imgW: number = 1000;
  private imgH: number = 1400;

  // 主画面叠层 Canvas
  private overlaySettings: RenderingContextSettings = new RenderingContextSettings(true);
  private overlayCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.overlaySettings);
  private overlayW: number = 0;
  private overlayH: number = 0;

  // 签名手写板 Canvas
  private padSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private padCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.padSettings);
  private padW: number = 300;
  private padH: number = 150;
  private padStrokes: SignatureStroke[] = [];
  private currentPadStroke: Point2D[] | null = null;

  // 编辑操作数据（不放入 @State，避免高频笔触引发 ArkUI 深度代理开销）
  private brushOps: BrushStrokeOp[] = [];
  private activeBrushPoints: Point2D[] | null = null;
  private placedSignatures: SignaturePlacement[] = [];
  private history: HistoryEntry[] = [];
  private draggingSig: boolean = false;
  private dragOffsetX: number = 0;
  private dragOffsetY: number = 0;

  aboutToAppear(): void {
    this.imageUri = UiFeedback.toSafeFileUri(this.routeParam.imagePath);
    this.savedSignatures = DocumentRepository.getInstance().getSignatures();
    this.loadDimensions();
  }

  private async loadDimensions(): Promise<void> {
    if (this.routeParam.imagePath.length === 0) {
      return;
    }
    const dims: number[] = await ImageIOService.getImageDimensions(this.routeParam.imagePath);
    this.imgW = dims[0];
    this.imgH = dims[1];
    this.redrawOverlay();
  }

  private getImageBox(): number[] {
    if (this.overlayW <= 0 || this.overlayH <= 0 || this.imgW <= 0 || this.imgH <= 0) {
      return [0, 0, this.overlayW, this.overlayH];
    }
    const ratio: number = Math.min(this.overlayW / this.imgW, this.overlayH / this.imgH);
    const drawW: number = this.imgW * ratio;
    const drawH: number = this.imgH * ratio;
    const ox: number = (this.overlayW - drawW) * 0.5;
    const oy: number = (this.overlayH - drawH) * 0.5;
    return [ox, oy, drawW, drawH];
  }

  private toNormalizedImagePoint(localX: number, localY: number): Point2D | null {
    const box: number[] = this.getImageBox();
    if (box[2] <= 1 || box[3] <= 1) {
      return null;
    }
    const nx: number = (localX - box[0]) / box[2];
    const ny: number = (localY - box[1]) / box[3];
    if (nx < -0.02 || nx > 1.02 || ny < -0.02 || ny > 1.02) {
      return null;
    }
    return {
      x: Math.max(0, Math.min(1, nx)),
      y: Math.max(0, Math.min(1, ny))
    };
  }

  private findSignatureAt(nx: number, ny: number): number {
    for (let i = this.placedSignatures.length - 1; i >= 0; i--) {
      const s: SignaturePlacement = this.placedSignatures[i];
      const halfW: number = s.widthRatio * 0.5 + 0.04;
      const boxHNorm: number = (s.widthRatio * this.imgW) / (s.aspectRatio * Math.max(1, this.imgH));
      const halfH: number = boxHNorm * 0.5 + 0.04;
      if (Math.abs(nx - s.centerX) <= halfW && Math.abs(ny - s.centerY) <= halfH) {
        return i;
      }
    }
    return -1;
  }

  private handleStageTouch(event: TouchEvent): void {
    if (event.touches.length === 0 || this.isSaving) {
      return;
    }
    const t: TouchObject = event.touches[0];
    const pt: Point2D | null = this.toNormalizedImagePoint(t.x, t.y);

    if (this.activeMode === 0) {
      // 签名模式：命中签名框后拖拽调整位置
      if (event.type === TouchType.Down) {
        if (pt === null) {
          return;
        }
        const hit: number = this.findSignatureAt(pt.x, pt.y);
        if (hit >= 0) {
          this.selectedSigIdx = hit;
          const sig: SignaturePlacement = this.placedSignatures[hit];
          this.activeSigScalePct = Math.round(sig.widthRatio * 100);
          this.dragOffsetX = pt.x - sig.centerX;
          this.dragOffsetY = pt.y - sig.centerY;
          this.draggingSig = true;
          this.redrawOverlay();
        }
      } else if (event.type === TouchType.Move && this.draggingSig && this.selectedSigIdx >= 0 && pt !== null) {
        const sig: SignaturePlacement = this.placedSignatures[this.selectedSigIdx];
        sig.centerX = Math.max(0.06, Math.min(0.94, pt.x - this.dragOffsetX));
        sig.centerY = Math.max(0.06, Math.min(0.94, pt.y - this.dragOffsetY));
        this.redrawOverlay();
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.draggingSig = false;
      }
      return;
    }

    // 涂白擦除 / 马赛克画笔模式
    const tool: BrushToolType = this.activeMode === 1 ? BrushToolType.ERASE_CLEANUP : BrushToolType.MOSAIC;
    if (event.type === TouchType.Down) {
      if (pt === null) {
        return;
      }
      this.activeBrushPoints = [pt];
      this.redrawOverlay();
    } else if (event.type === TouchType.Move && this.activeBrushPoints !== null && pt !== null) {
      const prev: Point2D = this.activeBrushPoints[this.activeBrushPoints.length - 1];
      if (Math.hypot(pt.x - prev.x, pt.y - prev.y) >= 0.004) {
        this.activeBrushPoints.push(pt);
        this.redrawOverlay();
      }
    } else if ((event.type === TouchType.Up || event.type === TouchType.Cancel) && this.activeBrushPoints !== null) {
      if (this.activeBrushPoints.length > 0) {
        this.brushOps.push({
          tool: tool,
          points: this.activeBrushPoints,
          radiusRatio: BRUSH_RATIOS[this.brushSizeIdx]
        });
        this.history.push({ kind: 0 });
        this.historyCount = this.history.length;
      }
      this.activeBrushPoints = null;
      this.redrawOverlay();
    }
  }

  private placeSavedSignature(sig: SavedSignature): void {
    const rgb: number[] = PageAnnotator.parseHexColor(sig.inkHex);
    const offsetStep: number = (this.placedSignatures.length % 3) * 0.04;
    const placement: SignaturePlacement = {
      strokes: sig.strokes,
      centerX: 0.68 - offsetStep,
      centerY: 0.78 - offsetStep,
      widthRatio: 0.32,
      aspectRatio: sig.aspectRatio > 0.2 ? sig.aspectRatio : 2.2,
      r: rgb[0],
      g: rgb[1],
      b: rgb[2],
      strokeWidthRatio: 0.048
    };
    this.placedSignatures.push(placement);
    this.selectedSigIdx = this.placedSignatures.length - 1;
    this.activeSigScalePct = 32;
    this.history.push({ kind: 1 });
    this.historyCount = this.history.length;
    this.redrawOverlay();
  }

  private removeSelectedSignature(): void {
    if (this.selectedSigIdx < 0 || this.selectedSigIdx >= this.placedSignatures.length) {
      return;
    }
    this.placedSignatures.splice(this.selectedSigIdx, 1);
    this.selectedSigIdx = this.placedSignatures.length - 1;
    if (this.selectedSigIdx >= 0) {
      this.activeSigScalePct = Math.round(this.placedSignatures[this.selectedSigIdx].widthRatio * 100);
    }
    // 同步移除最后一条签名历史记录
    for (let i = this.history.length - 1; i >= 0; i--) {
      if (this.history[i].kind === 1) {
        this.history.splice(i, 1);
        break;
      }
    }
    this.historyCount = this.history.length;
    this.redrawOverlay();
  }

  private undoLast(): void {
    if (this.history.length === 0) {
      return;
    }
    const last: HistoryEntry = this.history.pop() as HistoryEntry;
    if (last.kind === 0 && this.brushOps.length > 0) {
      this.brushOps.pop();
    } else if (last.kind === 1 && this.placedSignatures.length > 0) {
      this.placedSignatures.pop();
      this.selectedSigIdx = this.placedSignatures.length - 1;
      if (this.selectedSigIdx >= 0) {
        this.activeSigScalePct = Math.round(this.placedSignatures[this.selectedSigIdx].widthRatio * 100);
      }
    }
    this.historyCount = this.history.length;
    this.redrawOverlay();
  }

  private resetAll(): void {
    this.brushOps = [];
    this.placedSignatures = [];
    this.history = [];
    this.selectedSigIdx = -1;
    this.historyCount = 0;
    this.redrawOverlay();
  }

  private redrawOverlay(): void {
    if (this.overlayW <= 0 || this.overlayH <= 0) {
      return;
    }
    const c: CanvasRenderingContext2D = this.overlayCtx;
    c.clearRect(0, 0, this.overlayW, this.overlayH);
    const box: number[] = this.getImageBox();
    const ox: number = box[0];
    const oy: number = box[1];
    const dw: number = box[2];
    const dh: number = box[3];
    const minSide: number = Math.min(dw, dh);

    // 1. 已完成的画笔涂抹
    for (let i = 0; i < this.brushOps.length; i++) {
      const op: BrushStrokeOp = this.brushOps[i];
      this.drawPreviewBrush(c, op.points, op.tool, Math.max(8, op.radiusRatio * minSide * 2), ox, oy, dw, dh);
    }
    // 2. 正在绘制的画笔
    if (this.activeBrushPoints !== null && this.activeBrushPoints.length > 0) {
      const liveTool: BrushToolType = this.activeMode === 1 ? BrushToolType.ERASE_CLEANUP : BrushToolType.MOSAIC;
      this.drawPreviewBrush(c, this.activeBrushPoints, liveTool,
        Math.max(8, BRUSH_RATIOS[this.brushSizeIdx] * minSide * 2), ox, oy, dw, dh);
    }

    // 3. 已放置的手写签名
    for (let i = 0; i < this.placedSignatures.length; i++) {
      this.drawPreviewSignature(c, this.placedSignatures[i], i === this.selectedSigIdx, ox, oy, dw, dh);
    }
  }

  private drawPreviewBrush(
    c: CanvasRenderingContext2D,
    points: Point2D[],
    tool: BrushToolType,
    lineWidth: number,
    ox: number,
    oy: number,
    dw: number,
    dh: number
  ): void {
    if (points.length === 0) {
      return;
    }
    c.save();
    c.lineCap = 'round';
    c.lineJoin = 'round';
    c.lineWidth = lineWidth;
    if (tool === BrushToolType.ERASE_CLEANUP) {
      c.strokeStyle = 'rgba(255, 255, 255, 0.88)';
    } else {
      c.strokeStyle = 'rgba(30, 41, 59, 0.45)';
    }
    c.beginPath();
    const x0: number = ox + points[0].x * dw;
    const y0: number = oy + points[0].y * dh;
    c.moveTo(x0, y0);
    if (points.length === 1) {
      c.lineTo(x0 + 0.5, y0 + 0.5);
    } else {
      for (let i = 1; i < points.length; i++) {
        c.lineTo(ox + points[i].x * dw, oy + points[i].y * dh);
      }
    }
    c.stroke();

    // 马赛克模式在笔迹上叠加浅虚线提示，直观区分“涂白”与“打码”
    if (tool === BrushToolType.MOSAIC) {
      c.setLineDash([5, 5]);
      c.lineWidth = Math.max(4, lineWidth * 0.45);
      c.strokeStyle = 'rgba(255, 255, 255, 0.65)';
      c.stroke();
    }
    c.restore();
  }

  private drawPreviewSignature(
    c: CanvasRenderingContext2D,
    sig: SignaturePlacement,
    isSelected: boolean,
    ox: number,
    oy: number,
    dw: number,
    dh: number
  ): void {
    const boxW: number = dw * sig.widthRatio;
    const boxH: number = boxW / (sig.aspectRatio > 0.2 ? sig.aspectRatio : 2.2);
    const left: number = ox + sig.centerX * dw - boxW * 0.5;
    const top: number = oy + sig.centerY * dh - boxH * 0.5;

    c.save();
    if (isSelected && this.activeMode === 0) {
      c.strokeStyle = '#00D4A6';
      c.lineWidth = 1.5;
      c.setLineDash([5, 4]);
      c.strokeRect(left - 4, top - 4, boxW + 8, boxH + 8);
      c.setLineDash([]);
    }
    c.strokeStyle = `rgb(${sig.r}, ${sig.g}, ${sig.b})`;
    c.lineWidth = Math.max(1.8, boxH * sig.strokeWidthRatio);
    c.lineCap = 'round';
    c.lineJoin = 'round';
    for (let s = 0; s < sig.strokes.length; s++) {
      const pts: Point2D[] = sig.strokes[s].points;
      if (pts.length === 0) {
        continue;
      }
      c.beginPath();
      c.moveTo(left + pts[0].x * boxW, top + pts[0].y * boxH);
      if (pts.length === 1) {
        c.lineTo(left + pts[0].x * boxW + 0.5, top + pts[0].y * boxH + 0.5);
      } else {
        for (let i = 1; i < pts.length; i++) {
          c.lineTo(left + pts[i].x * boxW, top + pts[i].y * boxH);
        }
      }
      c.stroke();
    }
    c.restore();
  }

  // ---------------- 签名手写板 ----------------

  private openSignPad(): void {
    this.padStrokes = [];
    this.currentPadStroke = null;
    this.padHasStrokes = false;
    this.showSignPad = true;
  }

  private clearSignPad(): void {
    this.padStrokes = [];
    this.currentPadStroke = null;
    this.padHasStrokes = false;
    this.redrawPad();
  }

  private handlePadTouch(event: TouchEvent): void {
    if (event.touches.length === 0 || this.padW <= 1 || this.padH <= 1) {
      return;
    }
    const t: TouchObject = event.touches[0];
    const pt: Point2D = {
      x: Math.max(0, Math.min(1, t.x / this.padW)),
      y: Math.max(0, Math.min(1, t.y / this.padH))
    };
    if (event.type === TouchType.Down) {
      this.currentPadStroke = [pt];
      this.padHasStrokes = true;
      this.redrawPad();
    } else if (event.type === TouchType.Move && this.currentPadStroke !== null) {
      const prev: Point2D = this.currentPadStroke[this.currentPadStroke.length - 1];
      if (Math.hypot(pt.x - prev.x, pt.y - prev.y) >= 0.006) {
        this.currentPadStroke.push(pt);
        this.redrawPad();
      }
    } else if ((event.type === TouchType.Up || event.type === TouchType.Cancel) && this.currentPadStroke !== null) {
      if (this.currentPadStroke.length > 0) {
        this.padStrokes.push({ points: this.currentPadStroke });
      }
      this.currentPadStroke = null;
      this.redrawPad();
    }
  }

  private redrawPad(): void {
    const c: CanvasRenderingContext2D = this.padCtx;
    c.clearRect(0, 0, this.padW, this.padH);
    // 引导基线
    c.save();
    c.strokeStyle = 'rgba(148, 163, 184, 0.4)';
    c.lineWidth = 1;
    c.setLineDash([4, 4]);
    c.beginPath();
    c.moveTo(16, this.padH * 0.78);
    c.lineTo(this.padW - 16, this.padH * 0.78);
    c.stroke();
    c.restore();

    c.save();
    c.strokeStyle = this.padInkHex;
    c.lineWidth = 3.2;
    c.lineCap = 'round';
    c.lineJoin = 'round';
    for (let s = 0; s < this.padStrokes.length; s++) {
      this.drawPadStroke(c, this.padStrokes[s].points);
    }
    if (this.currentPadStroke !== null) {
      this.drawPadStroke(c, this.currentPadStroke);
    }
    c.restore();
  }

  private drawPadStroke(c: CanvasRenderingContext2D, pts: Point2D[]): void {
    if (pts.length === 0) {
      return;
    }
    c.beginPath();
    c.moveTo(pts[0].x * this.padW, pts[0].y * this.padH);
    if (pts.length === 1) {
      c.lineTo(pts[0].x * this.padW + 0.5, pts[0].y * this.padH + 0.5);
    } else {
      for (let i = 1; i < pts.length; i++) {
        c.lineTo(pts[i].x * this.padW, pts[i].y * this.padH);
      }
    }
    c.stroke();
  }

  private async confirmNewSignature(): Promise<void> {
    if (this.padStrokes.length === 0) {
      UiFeedback.showToast(this.getUIContext(), '请先手写签名');
      return;
    }
    // 将笔画裁剪并归一化到紧致包围盒，放置到页面上比例更精准
    let minX: number = 1;
    let minY: number = 1;
    let maxX: number = 0;
    let maxY: number = 0;
    for (let s = 0; s < this.padStrokes.length; s++) {
      const pts: Point2D[] = this.padStrokes[s].points;
      for (let i = 0; i < pts.length; i++) {
        if (pts[i].x < minX) {
          minX = pts[i].x;
        }
        if (pts[i].y < minY) {
          minY = pts[i].y;
        }
        if (pts[i].x > maxX) {
          maxX = pts[i].x;
        }
        if (pts[i].y > maxY) {
          maxY = pts[i].y;
        }
      }
    }
    const spanX: number = Math.max(0.08, maxX - minX);
    const spanY: number = Math.max(0.08, maxY - minY);
    const tightStrokes: SignatureStroke[] = [];
    for (let s = 0; s < this.padStrokes.length; s++) {
      const pts: Point2D[] = this.padStrokes[s].points;
      const mapped: Point2D[] = [];
      for (let i = 0; i < pts.length; i++) {
        mapped.push({
          x: (pts[i].x - minX) / spanX,
          y: (pts[i].y - minY) / spanY
        });
      }
      tightStrokes.push({ points: mapped });
    }
    const rawAspect: number = (spanX * this.padW) / Math.max(1, spanY * this.padH);
    const clampedAspect: number = Math.max(0.8, Math.min(4.0, rawAspect));

    const newSig: SavedSignature = {
      id: generateId('sig'),
      name: `签名 ${this.savedSignatures.length + 1}`,
      inkHex: this.padInkHex,
      aspectRatio: clampedAspect,
      strokes: tightStrokes,
      createdAt: Date.now()
    };
    await DocumentRepository.getInstance().addSignature(newSig);
    this.savedSignatures = DocumentRepository.getInstance().getSignatures();
    this.showSignPad = false;
    this.placeSavedSignature(newSig);
  }

  private async deleteSavedSig(sigId: string): Promise<void> {
    await DocumentRepository.getInstance().deleteSignature(sigId);
    this.savedSignatures = DocumentRepository.getInstance().getSignatures();
  }

  // ---------------- 保存与返回 ----------------

  private disposed: boolean = false;

  aboutToDisappear(): void {
    this.disposed = true;
  }

  private async saveAnnotations(): Promise<void> {
    if (this.isSaving || this.disposed) {
      return;
    }
    if (this.brushOps.length === 0 && this.placedSignatures.length === 0) {
      this.pageStack.pop();
      return;
    }
    this.isSaving = true;
    try {
      const repo: DocumentRepository = DocumentRepository.getInstance();
      const out: ProcessedScanOutput = await ImageIOService.applyAnnotationsAndSave(
        this.routeParam.imagePath,
        this.brushOps,
        this.placedSignatures,
        repo.getSettings().jpegQuality
      );
      if (this.disposed) {
        return;
      }
      await repo.updatePageProcessedImage(
        this.routeParam.docId,
        this.routeParam.pageId,
        out.processedPath,
        out.width,
        out.height
      );
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '已保存修改');
        this.pageStack.pop();
      }
    } catch (err) {
      Logger.error('PageAnnotatePage', `saveAnnotations failed: ${JSON.stringify(err)}`);
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '保存失败，请重试');
      }
    } finally {
      this.isSaving = false;
    }
  }

  private handleBack(): boolean {
    if (this.isSaving) {
      return true;
    }
    if (this.historyCount === 0) {
      this.pageStack.pop();
      return true;
    }
    UiFeedback.showConfirmDialog(
      this.getUIContext(),
      '放弃修改？',
      '当前的签字或涂抹尚未保存，返回后将丢失。',
      '继续编辑',
      '放弃',
      true,
      () => {
        this.historyCount = 0;
        this.pageStack.pop();
      }
    );
    return true;
  }

  @Builder
  private signPadSheetBuilder() {
    Column({ space: 14 }) {
      Row() {
        Text('手写签名')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
        Blank()
        Row({ space: 8 }) {
          ForEach(INK_PRESETS, (ink: InkPreset) => {
            Row() {
              Column()
                .width(22)
                .height(22)
                .borderRadius(11)
                .backgroundColor(ink.hex)
            }
            .width(40)
            .height(40)
            .borderRadius(20)
            .justifyContent(FlexAlign.Center)
            .border({
              width: this.padInkHex === ink.hex ? 2 : 0.6,
              color: this.padInkHex === ink.hex ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
            })
            .animation({ duration: 150, curve: Curve.EaseOut })
            .clickEffect(AppMotion.CLICK_CHIP)
            .accessibilityText(`选择${ink.label}墨水`)
            .onClick(() => {
              this.padInkHex = ink.hex;
              this.redrawPad();
            })
          }, (ink: InkPreset) => ink.hex)
        }
      }
      .width('100%')

      Stack({ alignContent: Alignment.Center }) {
        if (!this.padHasStrokes) {
          Text('在此处用手指书写签名')
            .fontSize(14)
            .fontColor($r('app.color.ink_tertiary'))
        }
        Canvas(this.padCtx)
          .width('100%')
          .height('100%')
          .onReady(() => {
            this.padW = this.padCtx.width;
            this.padH = this.padCtx.height;
            this.redrawPad();
          })
          .onAreaChange((_oldVal: Area, newVal: Area) => {
            this.padW = Number(newVal.width);
            this.padH = Number(newVal.height);
            this.redrawPad();
          })
          .onTouch((event: TouchEvent) => {
            this.handlePadTouch(event);
          })
      }
      .width('100%')
      .height(Math.max(120, Math.min(200, Math.round(this.windowHeightVp * 0.24))))
      .borderRadius(14)
      .backgroundColor(Color.White)
      .border({ width: 1, color: $r('app.color.border_subtle') })

      Row({ space: 12 }) {
        Button('重写')
          .layoutWeight(1)
          .height(44)
          .fontSize(15)
          .fontColor($r('app.color.ink_primary'))
          .backgroundColor($r('app.color.surface_card'))
          .border({ width: 0.8, color: $r('app.color.border_subtle') })
          .borderRadius(22)
          .clickEffect(AppMotion.CLICK_BTN)
          .onClick(() => {
            this.clearSignPad();
          })

        Button('保存并放入页面')
          .layoutWeight(2)
          .height(44)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(22)
          .clickEffect(AppMotion.CLICK_BTN)
          .onClick(() => {
            this.confirmNewSignature();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
  }

  @Builder
  private modeTab(mode: number, icon: Resource, label: string) {
    Column({ space: 3 }) {
      SymbolGlyph(icon)
        .fontSize(20)
        .fontColor([this.activeMode === mode ? $r('app.color.editor_accent') : $r('app.color.on_dark_secondary')])
      Text(label)
        .fontSize(12)
        .fontWeight(this.activeMode === mode ? FontWeight.Bold : FontWeight.Regular)
        .fontColor(this.activeMode === mode ? $r('app.color.editor_accent') : $r('app.color.on_dark_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .constraintSize({ minHeight: 48 })
    .justifyContent(FlexAlign.Center)
    .padding({ left: 2, right: 2 })
    .clickEffect(AppMotion.CLICK_BTN)
    .accessibilityText(label)
    .onClick(() => {
      if (this.activeMode !== mode) {
        this.getUIContext().animateTo({ curve: AppMotion.snappySpring() }, () => {
          this.activeMode = mode;
        });
        this.redrawOverlay();
      }
    })
  }

  build() {
    NavDestination() {
      Column() {
        // 顶部暗色编辑栏
        Row({ space: 8 }) {
          Text('取消')
            .fontSize(15)
            .fontColor($r('app.color.on_dark_primary'))
            .constraintSize({ minHeight: 40 })
            .padding({ left: 6, right: 8, top: 8, bottom: 8 })
            .textAlign(TextAlign.Center)
            .flexShrink(0)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.handleBack();
            })

          Text('签字与涂抹')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.on_dark_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
            .textAlign(TextAlign.Center)

          Text('撤销')
            .fontSize(14)
            .fontColor(this.historyCount > 0 ? $r('app.color.on_dark_primary') : $r('app.color.on_dark_disabled'))
            .constraintSize({ minHeight: 40 })
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
            .textAlign(TextAlign.Center)
            .flexShrink(0)
            .enabled(this.historyCount > 0 && !this.isSaving)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.undoLast();
            })

          Button(this.isSaving ? '保存中...' : '保存')
            .constraintSize({ minHeight: 40 })
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.on_dark_primary'))
            .backgroundColor($r('app.color.brand_primary'))
            .borderRadius(20)
            .flexShrink(0)
            .enabled(!this.isSaving)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.saveAnnotations();
            })
        }
        .width('100%')
        .padding({
          left: Math.max(10, this.leftInsetVp + 10),
          right: Math.max(12, this.rightInsetVp + 12),
          top: Math.max(10, this.topInsetVp + 6),
          bottom: 10
        })
        .backgroundColor($r('app.color.editor_bar'))

        // 主编辑画布
        Stack({ alignContent: Alignment.Center }) {
          if (this.imageUri.length > 0) {
            Image(this.imageUri)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .sourceSize({ width: 1200, height: 1600 })
              .interpolation(ImageInterpolation.Medium)
              .draggable(false)
          }

          Canvas(this.overlayCtx)
            .width('100%')
            .height('100%')
            .onReady(() => {
              this.overlayW = this.overlayCtx.width;
              this.overlayH = this.overlayCtx.height;
              this.redrawOverlay();
            })
            .onAreaChange((_oldVal: Area, newVal: Area) => {
              this.overlayW = Number(newVal.width);
              this.overlayH = Number(newVal.height);
              this.redrawOverlay();
            })
            .onTouch((event: TouchEvent) => {
              this.handleStageTouch(event);
            })

          if (this.isSaving) {
            Column({ space: 10 }) {
              LoadingProgress()
                .width(34)
                .height(34)
                .color($r('app.color.editor_accent'))
              Text('正在高清合成到扫描页...')
                .fontSize(13)
                .fontColor($r('app.color.on_dark_primary'))
            }
            .padding(20)
            .borderRadius(14)
            .backgroundColor($r('app.color.editor_busy_bg'))
            .transition(AppMotion.panelTransition())
          }
        }
        .layoutWeight(1)
        .constraintSize({ minHeight: 140 })
        .width('100%')
        .padding({ left: this.leftInsetVp, right: this.rightInsetVp })
        .backgroundColor($r('app.color.editor_bg'))

        // 底部模式控制区
        Column({ space: 10 }) {
          if (this.activeMode === 0) {
            // 手写签名区：复用签名列表 + 大小调节
            Column({ space: 10 }) {
              Scroll() {
                Row({ space: 8 }) {
                  Row({ space: 4 }) {
                    SymbolGlyph($r('sys.symbol.plus'))
                      .fontSize(14)
                      .fontColor([$r('app.color.editor_accent')])
                    Text('手写新签名')
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.editor_accent'))
                  }
                  .height(40)
                  .padding({ left: 12, right: 12 })
                  .borderRadius(20)
                  .border({ width: 1, color: $r('app.color.editor_accent') })
                  .clickEffect(AppMotion.CLICK_CHIP)
                  .onClick(() => {
                    this.openSignPad();
                  })

                  ForEach(this.savedSignatures, (sig: SavedSignature) => {
                    Row() {
                      Row({ space: 6 }) {
                        Column()
                          .width(8)
                          .height(8)
                          .borderRadius(4)
                          .backgroundColor(sig.inkHex)
                        Text(sig.name)
                          .fontSize(13)
                          .fontColor($r('app.color.on_dark_primary'))
                      }
                      .height(40)
                      .padding({ left: 12, right: 6 })
                      .clickEffect(AppMotion.CLICK_CHIP)
                      .onClick(() => {
                        this.placeSavedSignature(sig);
                      })

                      Row() {
                        SymbolGlyph($r('sys.symbol.xmark'))
                          .fontSize(11)
                          .fontColor([$r('app.color.on_dark_tertiary')])
                      }
                      .width(32)
                      .height(40)
                      .justifyContent(FlexAlign.Center)
                      .responseRegion({ x: -4, y: 0, width: 40, height: 40 })
                      .clickEffect(AppMotion.CLICK_BTN)
                      .accessibilityText(`删除${sig.name}`)
                      .onClick(() => {
                        this.deleteSavedSig(sig.id);
                      })
                    }
                    .height(40)
                    .padding({ right: 4 })
                    .borderRadius(20)
                    .backgroundColor($r('app.color.editor_busy_bg'))
                  }, (sig: SavedSignature) => sig.id)
                }
                .padding({ left: 14, right: 14 })
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')

              if (this.selectedSigIdx >= 0) {
                Row({ space: 10 }) {
                  Text('大小')
                    .fontSize(12)
                    .fontColor($r('app.color.on_dark_secondary'))
                    .flexShrink(0)
                  Slider({ value: this.activeSigScalePct, min: 14, max: 65, step: 1 })
                    .layoutWeight(1)
                    .selectedColor($r('app.color.editor_accent'))
                    .onChange((val: number) => {
                      this.activeSigScalePct = Math.round(val);
                      if (this.selectedSigIdx >= 0 && this.selectedSigIdx < this.placedSignatures.length) {
                        this.placedSignatures[this.selectedSigIdx].widthRatio = this.activeSigScalePct / 100;
                        this.redrawOverlay();
                      }
                    })
                  Text('移除')
                    .fontSize(12)
                    .fontColor($r('app.color.danger'))
                    .padding({ left: 10, right: 8, top: 8, bottom: 8 })
                    .constraintSize({ minHeight: 40 })
                    .textAlign(TextAlign.Center)
                    .flexShrink(0)
                    .clickEffect(AppMotion.CLICK_BTN)
                    .onClick(() => {
                      this.removeSelectedSignature();
                    })
                }
                .width('100%')
                .constraintSize({ maxWidth: 680 })
                .padding({ left: 16, right: 16 })
              } else {
                Text('点击签名放入页面，拖动签名可自由调整位置')
                  .fontSize(12)
                  .fontColor($r('app.color.on_dark_tertiary'))
                  .padding({ left: 16, right: 16 })
                  .textAlign(TextAlign.Center)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .transition(AppMotion.panelTransition())
          } else {
            // 涂白擦除 / 马赛克：笔刷粗细横向可滚防溢出 + 一句话说明
            Column({ space: 8 }) {
              Scroll() {
                Row({ space: 8 }) {
                  Text('画笔')
                    .fontSize(12)
                    .fontColor($r('app.color.on_dark_secondary'))
                    .maxLines(1)
                  ForEach(BRUSH_LABELS, (label: string, idx: number) => {
                    Text(label)
                      .fontSize(13)
                      .fontWeight(this.brushSizeIdx === idx ? FontWeight.Bold : FontWeight.Regular)
                      .fontColor(this.brushSizeIdx === idx ? $r('app.color.editor_bg') : $r('app.color.on_dark_primary'))
                      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                      .constraintSize({ minHeight: 40 })
                      .textAlign(TextAlign.Center)
                      .borderRadius(20)
                      .backgroundColor(this.brushSizeIdx === idx ? $r('app.color.editor_accent') : $r('app.color.editor_busy_bg'))
                      .animation({ duration: 150, curve: Curve.EaseOut })
                      .clickEffect(AppMotion.CLICK_CHIP)
                      .onClick(() => {
                        this.brushSizeIdx = idx;
                      })
                  }, (label: string) => label)

                  Blank()

                  if (this.historyCount > 0) {
                    Text('清空')
                      .fontSize(12)
                      .fontColor($r('app.color.on_dark_tertiary'))
                      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                      .constraintSize({ minHeight: 40 })
                      .textAlign(TextAlign.Center)
                      .clickEffect(AppMotion.CLICK_BTN)
                      .onClick(() => {
                        this.resetAll();
                      })
                  }
                }
                .constraintSize({ minWidth: '100%' })
                .padding({ left: 16, right: 16 })
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
              .constraintSize({ maxWidth: 680 })

              Text(
                this.activeMode === 1
                  ? '在污渍、手指印或手写批注上涂抹，保存时自动取周边纸色自然覆盖'
                  : '涂抹手机号、身份证号或金额，导出 PDF 与图片后不可还原'
              )
                .fontSize(11)
                .fontColor($r('app.color.on_dark_tertiary'))
                .padding({ left: 16, right: 16 })
                .width('100%')
                .constraintSize({ maxWidth: 680 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .transition(AppMotion.panelTransition())
          }

          Row() {
            this.modeTab(0, $r('sys.symbol.square_and_pencil'), '手写签名')
            this.modeTab(1, $r('sys.symbol.circle_dashed'), '涂白擦除')
            this.modeTab(2, $r('sys.symbol.eye_slash'), '隐私马赛克')
          }
          .width('100%')
          .constraintSize({ maxWidth: 680 })
          .padding({ top: 4 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding({
          left: this.leftInsetVp,
          right: this.rightInsetVp,
          top: 10,
          bottom: Math.max(12, this.bottomInsetVp + 6)
        })
        .backgroundColor($r('app.color.editor_bar'))
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.editor_bg'))
      .bindSheet($$this.showSignPad, this.signPadSheetBuilder(), {
        detents: [SheetSize.FIT_CONTENT],
        dragBar: true,
        backgroundColor: $r('app.color.surface_page')
      })
    }
    .hideTitleBar(true)
    .onBackPressed(() => this.handleBack())
  }
}
