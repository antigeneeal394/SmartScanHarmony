import { FolderId, RouteName, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import {
  BookSplitRouteParam,
  DocumentDetailRouteParam,
  ScanFilterType,
  ScanPage,
  createDefaultCorners,
  createDefaultTune,
  defaultScanTitle,
  generateId
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ImageIOService, ProcessedScanOutput } from '../service/ImageIOService';
import { FilterStrip } from '../components/FilterStrip';

interface SpreadDraft {
  sourcePath: string;
  splitRatio: number;
  imgW: number;
  imgH: number;
}

/**
 * 书页对开拆分页面（对标 vFlat / 布丁扫描 / 扫描全能王书籍模式）。
 *
 * - 支持单张或批量导入摊开书页照片；
 * - 自动检测书脊中缝，支持左右拖动竖线微调（activeSplitRatio 仅驱动 Canvas 绘制，不触发 ArkUI build 重绘）；
 * - 可选开启“去书脊阴影”与 6 种扫描滤镜，一键拆成连续左右单页并归档。
 */
@Component
export struct BookSplitPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;
  @Prop routeParam: BookSplitRouteParam = {
    imagePaths: [],
    targetDocId: ''
  };

  private spreads: SpreadDraft[] = [];
  /** 非 @State：拖动中缝时仅重绘 Canvas，避免高频手势触发无意义的 ArkUI 视图 diff。 */
  private activeSplitRatio: number = 0.5;
  private initTimer: number = -1;
  private disposed: boolean = false;
  @State spreadCount: number = 0;
  @State currentIdx: number = 0;
  @State selectedFilter: ScanFilterType = ScanFilterType.DE_SHADOW;
  @State brightenSpine: boolean = true;
  @State isBusy: boolean = false;
  @State busyText: string = '';

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasW: number = 0;
  private canvasH: number = 0;
  private dragStartRatio: number = 0.5;

  aboutToAppear(): void {
    this.disposed = false;
    if (this.routeParam.imagePaths.length === 0) {
      this.pageStack.pop();
      return;
    }
    const list: SpreadDraft[] = [];
    for (let i = 0; i < this.routeParam.imagePaths.length; i++) {
      list.push({ sourcePath: this.routeParam.imagePaths[i], splitRatio: 0.5, imgW: 1400, imgH: 1000 });
    }
    this.spreads = list;
    this.spreadCount = list.length;
    this.currentIdx = 0;
    this.activeSplitRatio = 0.5;
    // 待推页动效完成后再检测书脊中缝，保证切页无卡顿
    this.initTimer = setTimeout(() => {
      this.initTimer = -1;
      this.initSpreads();
    }, 80);
  }

  aboutToDisappear(): void {
    this.disposed = true;
    if (this.initTimer !== -1) {
      clearTimeout(this.initTimer);
      this.initTimer = -1;
    }
  }

  private async initSpreads(): Promise<void> {
    if (this.disposed || this.spreads.length === 0) {
      return;
    }
    this.isBusy = true;
    this.busyText = '正在自动识别书脊中缝...';
    for (let i = 0; i < this.spreads.length; i++) {
      if (this.disposed) {
        return;
      }
      const path: string = this.spreads[i].sourcePath;
      try {
        const dims: number[] = await ImageIOService.getImageDimensions(path);
        const ratio: number = await ImageIOService.detectBookGutter(path);
        this.spreads[i].imgW = dims[0];
        this.spreads[i].imgH = dims[1];
        this.spreads[i].splitRatio = ratio;
      } catch (err) {
        Logger.warn('BookSplitPage', `detect gutter failed: ${JSON.stringify(err)}`);
      }
    }
    if (!this.disposed) {
      this.activeSplitRatio = this.spreads[this.currentIdx].splitRatio;
      this.isBusy = false;
      this.redrawSplitGuide();
    }
  }

  private getCurrentUri(): string {
    if (this.spreads.length === 0) {
      return '';
    }
    return UiFeedback.toSafeFileUri(this.spreads[this.currentIdx].sourcePath);
  }

  private getImageBox(): number[] {
    if (this.canvasW <= 0 || this.canvasH <= 0 || this.spreads.length === 0) {
      return [0, 0, this.canvasW, this.canvasH];
    }
    const cur: SpreadDraft = this.spreads[this.currentIdx];
    const ratio: number = Math.min(this.canvasW / Math.max(1, cur.imgW), this.canvasH / Math.max(1, cur.imgH));
    const drawW: number = cur.imgW * ratio;
    const drawH: number = cur.imgH * ratio;
    return [(this.canvasW - drawW) * 0.5, (this.canvasH - drawH) * 0.5, drawW, drawH];
  }

  private switchSpread(nextIdx: number): void {
    if (nextIdx < 0 || nextIdx >= this.spreads.length) {
      return;
    }
    this.spreads[this.currentIdx].splitRatio = this.activeSplitRatio;
    this.currentIdx = nextIdx;
    this.activeSplitRatio = this.spreads[nextIdx].splitRatio;
    this.redrawSplitGuide();
  }

  private async redetectCurrent(): Promise<void> {
    if (this.isBusy || this.disposed || this.spreads.length === 0) {
      return;
    }
    this.isBusy = true;
    this.busyText = '正在重新检测中缝...';
    try {
      const ratio: number = await ImageIOService.detectBookGutter(this.spreads[this.currentIdx].sourcePath);
      if (this.disposed) {
        return;
      }
      this.activeSplitRatio = ratio;
      this.spreads[this.currentIdx].splitRatio = ratio;
      this.redrawSplitGuide();
    } catch (err) {
      Logger.warn('BookSplitPage', `redetect failed: ${JSON.stringify(err)}`);
    } finally {
      if (!this.disposed) {
        this.isBusy = false;
      }
    }
  }

  private redrawSplitGuide(): void {
    if (this.canvasW <= 0 || this.canvasH <= 0 || this.spreads.length === 0) {
      return;
    }
    const c: CanvasRenderingContext2D = this.ctx;
    c.clearRect(0, 0, this.canvasW, this.canvasH);
    const box: number[] = this.getImageBox();
    const ox: number = box[0];
    const oy: number = box[1];
    const dw: number = box[2];
    const dh: number = box[3];
    const splitX: number = ox + this.activeSplitRatio * dw;

    // 左 / 右页边界轻框
    c.save();
    c.strokeStyle = 'rgba(0, 212, 166, 0.55)';
    c.lineWidth = 1.5;
    c.strokeRect(ox, oy, dw, dh);

    // 竖直中缝虚线
    c.strokeStyle = '#00D4A6';
    c.lineWidth = 2.5;
    c.setLineDash([8, 6]);
    c.beginPath();
    c.moveTo(splitX, oy);
    c.lineTo(splitX, oy + dh);
    c.stroke();
    c.setLineDash([]);

    // 中部拖拽手柄胶囊
    const cy: number = oy + dh * 0.5;
    c.fillStyle = '#00D4A6';
    c.beginPath();
    c.arc(splitX, cy, 16, 0, Math.PI * 2);
    c.fill();
    c.fillStyle = '#0B1220';
    c.font = 'bold 13px sans-serif';
    c.textAlign = 'center';
    c.textBaseline = 'middle';
    c.fillText('⇄', splitX, cy);

    // 左页 / 右页页码标徽
    const leftNum: number = this.currentIdx * 2 + 1;
    const rightNum: number = leftNum + 1;
    this.drawPageBadge(c, ox + (splitX - ox) * 0.5, oy + 24, `第 ${leftNum} 页（左）`);
    this.drawPageBadge(c, splitX + (ox + dw - splitX) * 0.5, oy + 24, `第 ${rightNum} 页（右）`);
    c.restore();
  }

  private drawPageBadge(c: CanvasRenderingContext2D, cx: number, cy: number, label: string): void {
    const bw: number = 94;
    const bh: number = 24;
    c.fillStyle = 'rgba(15, 23, 42, 0.72)';
    c.fillRect(cx - bw * 0.5, cy - bh * 0.5, bw, bh);
    c.fillStyle = '#FFFFFF';
    c.font = '12px sans-serif';
    c.textAlign = 'center';
    c.textBaseline = 'middle';
    c.fillText(label, cx, cy);
  }

  private async saveSplitPages(): Promise<void> {
    if (this.isBusy || this.disposed || this.spreads.length === 0) {
      return;
    }
    this.spreads[this.currentIdx].splitRatio = this.activeSplitRatio;
    this.isBusy = true;
    const repo: DocumentRepository = DocumentRepository.getInstance();
    const quality: number = repo.getSettings().jpegQuality;

    try {
      const resultPages: ScanPage[] = [];
      for (let i = 0; i < this.spreads.length; i++) {
        if (this.disposed) {
          return;
        }
        this.busyText = `正在拆分第 ${i + 1} / ${this.spreads.length} 张书页...`;
        const item: SpreadDraft = this.spreads[i];
        const halves: ProcessedScanOutput[] = await ImageIOService.splitBookSpreadAndSave(
          item.sourcePath,
          item.splitRatio,
          this.selectedFilter,
          this.brightenSpine,
          quality
        );
        if (this.disposed) {
          return;
        }
        for (let h = 0; h < halves.length; h++) {
          resultPages.push({
            id: generateId('pg'),
            originalPath: halves[h].processedPath,
            processedPath: halves[h].processedPath,
            width: halves[h].width,
            height: halves[h].height,
            rotation: 0,
            filter: this.selectedFilter,
            corners: createDefaultCorners(),
            ocrText: '',
            createdAt: Date.now(),
            tune: createDefaultTune()
          });
        }
      }

      if (this.routeParam.targetDocId.length > 0) {
        await repo.appendPagesToDocument(this.routeParam.targetDocId, resultPages);
        if (!this.disposed) {
          UiFeedback.showToast(this.getUIContext(), `已拆分并添加 ${resultPages.length} 页`);
          this.pageStack.pop();
        }
      } else {
        const created = await repo.createDocument(defaultScanTitle('书籍扫描'), resultPages, FolderId.NOTES);
        if (!this.disposed) {
          UiFeedback.showToast(this.getUIContext(), `已拆分为 ${resultPages.length} 页`);
          const param: DocumentDetailRouteParam = { docId: created.id };
          this.pageStack.replacePathByName(RouteName.DOCUMENT_DETAIL, param);
        }
      }
    } catch (err) {
      Logger.error('BookSplitPage', `saveSplitPages failed: ${JSON.stringify(err)}`);
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '拆分失败，请重试');
      }
    } finally {
      if (!this.disposed) {
        this.isBusy = false;
      }
    }
  }

  build() {
    NavDestination() {
      Column() {
        // 顶部暗色栏
        Row({ space: 8 }) {
          Text('取消')
            .fontSize(15)
            .fontColor($r('app.color.on_dark_primary'))
            .constraintSize({ minHeight: 40 })
            .padding({ left: 6, right: 10, top: 8, bottom: 8 })
            .textAlign(TextAlign.Center)
            .flexShrink(0)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              if (!this.isBusy) {
                this.pageStack.pop();
              }
            })

          Column({ space: 2 }) {
            Text('书页对开拆分')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_dark_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.spreadCount > 1) {
              Text(`第 ${this.currentIdx + 1} / ${this.spreadCount} 张 · 共拆出 ${this.spreadCount * 2} 页`)
                .fontSize(11)
                .fontColor($r('app.color.on_dark_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            } else {
              Text('左右拖动中缝线微调拆分位置')
                .fontSize(11)
                .fontColor($r('app.color.on_dark_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)

          Button(this.isBusy ? '拆分中...' : '拆为两页')
            .constraintSize({ minHeight: 40 })
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.on_dark_primary'))
            .backgroundColor($r('app.color.brand_primary'))
            .borderRadius(20)
            .flexShrink(0)
            .enabled(!this.isBusy)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.saveSplitPages();
            })
        }
        .width('100%')
        .padding({
          left: Math.max(12, this.leftInsetVp + 10),
          right: Math.max(12, this.rightInsetVp + 10),
          top: Math.max(10, this.topInsetVp + 6),
          bottom: 10
        })
        .backgroundColor($r('app.color.editor_bar'))

        // 书页预览 + 可拖拽中缝线（Image 与 Canvas 共享完全一致的父 Stack 坐标系，消除中缝线偏移）
        Stack({ alignContent: Alignment.Center }) {
          if (this.spreadCount > 0) {
            Image(this.getCurrentUri())
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .sourceSize({ width: 1280, height: 1600 })
              .interpolation(ImageInterpolation.Medium)
              .draggable(false)
          }

          Canvas(this.ctx)
            .width('100%')
            .height('100%')
            .onReady(() => {
              this.canvasW = this.ctx.width;
              this.canvasH = this.ctx.height;
              this.redrawSplitGuide();
            })
            .onAreaChange((_oldVal: Area, newVal: Area) => {
              this.canvasW = Number(newVal.width);
              this.canvasH = Number(newVal.height);
              this.redrawSplitGuide();
            })
            .gesture(
              PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
                .onActionStart(() => {
                  this.dragStartRatio = this.activeSplitRatio;
                })
                .onActionUpdate((event: GestureEvent) => {
                  const box: number[] = this.getImageBox();
                  if (box[2] <= 1) {
                    return;
                  }
                  const next: number = Math.max(0.25, Math.min(0.75, this.dragStartRatio + event.offsetX / box[2]));
                  this.activeSplitRatio = Math.round(next * 1000) / 1000;
                  if (this.spreads.length > 0) {
                    this.spreads[this.currentIdx].splitRatio = this.activeSplitRatio;
                  }
                  this.redrawSplitGuide();
                })
            )

          if (this.isBusy) {
            Column({ space: 10 }) {
              LoadingProgress()
                .width(34)
                .height(34)
                .color($r('app.color.editor_accent'))
              Text(this.busyText)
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
        .padding({
          left: this.leftInsetVp + 8,
          right: this.rightInsetVp + 8,
          top: 8,
          bottom: 8
        })
        .backgroundColor($r('app.color.editor_bg'))

        // 底部控制区
        Column({ space: 10 }) {
          if (this.spreadCount > 1) {
            Row({ space: 16 }) {
              Text('‹ 上一张')
                .fontSize(13)
                .fontColor(this.currentIdx > 0 ? $r('app.color.on_dark_primary') : $r('app.color.on_dark_disabled'))
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .constraintSize({ minHeight: 40 })
                .textAlign(TextAlign.Center)
                .clickEffect(AppMotion.CLICK_BTN)
                .onClick(() => {
                  this.switchSpread(this.currentIdx - 1);
                })
              Text(`${this.currentIdx + 1} / ${this.spreadCount}`)
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.editor_accent'))
              Text('下一张 ›')
                .fontSize(13)
                .fontColor(this.currentIdx < this.spreadCount - 1 ? $r('app.color.on_dark_primary') : $r('app.color.on_dark_disabled'))
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .constraintSize({ minHeight: 40 })
                .textAlign(TextAlign.Center)
                .clickEffect(AppMotion.CLICK_BTN)
                .onClick(() => {
                  this.switchSpread(this.currentIdx + 1);
                })
            }
          }

          FilterStrip({
            selectedFilter: this.selectedFilter,
            onSelect: (filter: ScanFilterType) => {
              this.selectedFilter = filter;
            }
          })

          // 横向自适应滚动容器：常规/宽屏左右贴边分布，320vp 小屏或大字号下平滑滚动不截断
          Scroll() {
            Row({ space: 10 }) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.rectangle_split_2x1'))
                  .fontSize(15)
                  .fontColor([$r('app.color.on_dark_primary')])
                Text('自动找中缝')
                  .fontSize(12)
                  .fontColor($r('app.color.on_dark_primary'))
                  .maxLines(1)
              }
              .constraintSize({ minHeight: 40 })
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .borderRadius(20)
              .backgroundColor($r('app.color.editor_busy_bg'))
              .clickEffect(AppMotion.CLICK_CHIP)
              .onClick(() => {
                this.redetectCurrent();
              })

              Text('居中 50%')
                .fontSize(12)
                .fontColor($r('app.color.on_dark_primary'))
                .maxLines(1)
                .constraintSize({ minHeight: 40 })
                .textAlign(TextAlign.Center)
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .borderRadius(20)
                .backgroundColor($r('app.color.editor_busy_bg'))
                .clickEffect(AppMotion.CLICK_CHIP)
                .onClick(() => {
                  this.activeSplitRatio = 0.5;
                  if (this.spreads.length > 0) {
                    this.spreads[this.currentIdx].splitRatio = 0.5;
                  }
                  this.redrawSplitGuide();
                })

              Blank()

              Row({ space: 6 }) {
                Text('去中缝阴影')
                  .fontSize(12)
                  .fontColor($r('app.color.on_dark_secondary'))
                  .maxLines(1)
                Toggle({ type: ToggleType.Switch, isOn: this.brightenSpine })
                  .selectedColor($r('app.color.brand_primary'))
                  .onChange((isOn: boolean) => {
                    this.brightenSpine = isOn;
                  })
              }
            }
            .constraintSize({ minWidth: '100%' })
            .padding({ left: 14, right: 14 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
          .constraintSize({ maxWidth: 760 })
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
    }
    .hideTitleBar(true)
    .onBackPressed(() => this.isBusy)
  }
}
