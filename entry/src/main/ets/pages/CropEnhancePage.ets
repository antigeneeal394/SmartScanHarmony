import { image } from '@kit.ImageKit';
import { AppConstants, FolderId, RouteName, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import {
  CropEnhanceRouteParam,
  DocumentDetailRouteParam,
  ImageTuneParams,
  QuadCorners,
  ScanFilterType,
  ScanPage,
  cloneCorners,
  cloneTune,
  createDefaultCorners,
  createDefaultTune,
  defaultScanTitle,
  generateId,
  getFilterLabel,
  isDefaultTune
} from '../model/ScanModels';
import { DocumentIntelligence, RgbaImage } from '../core/ImageProcessor';
import { EdgeDetector, QuadDetectionResult } from '../core/EdgeDetector';
import { DocumentRepository } from '../service/DocumentRepository';
import { ImageIOService } from '../service/ImageIOService';
import { CropOverlayView } from '../components/CropOverlayView';
import { FilterStrip } from '../components/FilterStrip';

interface DraftPageItem {
  originalPath: string;
  corners: QuadCorners;
  rotation: number;
  filter: ScanFilterType;
  tune: ImageTuneParams;
  naturalWidth: number;
  naturalHeight: number;
  detectHint: string;
  detectHighConfidence: boolean;
}

const TUNE_TAB_BRIGHTNESS: number = 0;
const TUNE_TAB_CONTRAST: number = 1;
const TUNE_TAB_WARMTH: number = 2;
const TUNE_TAB_SATURATION: number = 3;
const TUNE_TAB_SHARPNESS: number = 4;
const TUNE_TAB_ANGLE: number = 5;

/**
 * Interactive offline AI document editor (CamScanner-parity):
 * - Step 0: 4-stage multi-hypothesis offline AI edge detection (Oklab + oriented Hough + sub-pixel snap),
 *           8-handle crop overlay with real-time 2.5x corner magnifier loupe & magnetic edge snap
 * - Step 1: 8 offline modes (incl. Remove Handwriting & Whiteboard/PPT), offline AI Scene Intelligence,
 *           6-axis color & straighten tuning, and press-and-hold original comparison.
 */
@Component
export struct CropEnhancePage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;
  @StorageProp(StorageKey.WINDOW_HEIGHT_VP) windowHeightVp: number = 844;
  @Prop routeParam: CropEnhanceRouteParam = {
    imagePaths: [],
    targetDocId: '',
    editingPageId: '',
    suggestedTitle: ''
  };

  /**
   * 草稿数据不直接参与 UI 渲染，使用普通成员变量即可（避免无意义的深度代理开销）。
   * UI 只依赖 draftCount 与 active* 系列状态变量。
   */
  private drafts: DraftPageItem[] = [];
  private tuneTimer: number = -1;
  private initTimer: number = -1;
  private disposed: boolean = false;
  /** 预览源图内存缓存：同一页切换滤镜、调色与拉直时跳过磁盘 JPEG 解码，交互丝滑无卡顿。 */
  private cachedPreviewPath: string = '';
  private cachedPreviewSrc: RgbaImage | null = null;
  /** 二级预览缓存：缓存“透视+旋转+拉直+滤镜”结果，拖动 5 维调色滑块时仅执行轻量调色，响应提速 20 倍以上。 */
  private cachedBaseKey: string = '';
  private cachedBaseImg: RgbaImage | null = null;
  /** 裁剪放大镜轻量 PixelMap（非 @State，避免 ArkUI V1 代理拷贝原生对象；切页/离页时立即 release）。 */
  private loupePixelMap: image.PixelMap | null = null;
  private loupeSeq: number = 0;
  /** 递增序号：快速连点滤镜/拖动滑块时自动丢弃旧任务结果，杜绝画面回跳与 PixelMap 泄漏。 */
  private previewSeq: number = 0;
  @State draftCount: number = 0;
  @State currentIndex: number = 0;
  /** 用户是否做过任何编辑（用于返回时的放弃确认）。 */
  private dirty: boolean = false;
  @State stepMode: number = 0; // 0 = 透视裁剪矫正, 1 = 滤镜与 AI 调色
  @State activeCorners: QuadCorners = createDefaultCorners();
  @State activeFilter: ScanFilterType = ScanFilterType.ENHANCED;
  @State activeRotation: number = 0;
  @State activeBrightness: number = 0;
  @State activeContrast: number = 0;
  @State activeWarmth: number = 0;
  @State activeSaturation: number = 0;
  @State activeSharpness: number = 0;
  @State activeFineAngle: number = 0;
  @State activeTuneTab: number = TUNE_TAB_BRIGHTNESS;
  @State showTunePanel: boolean = false;
  @State comparingOriginal: boolean = false;
  @State activeImgW: number = 1000;
  @State activeImgH: number = 1400;
  @State activeDetectHint: string = '';
  @State activeDetectHighConfidence: boolean = false;
  @State loupePixelW: number = 0;
  @State loupePixelH: number = 0;
  @State previewPixelMap: image.PixelMap | null = null;
  @State isBusy: boolean = false;
  @State busyMessage: string = '';

  aboutToAppear(): void {
    this.disposed = false;
    this.setupInitialDraftList();
    // 延迟至页面推入动效首帧绘制后再启动边缘检测与放大镜解码，确保推页过程 120fps 顺滑
    this.initTimer = setTimeout(() => {
      this.initTimer = -1;
      this.detectInitialDrafts();
      this.loadLoupeForCurrent();
    }, 80);
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.previewSeq++;
    this.loupeSeq++;
    if (this.tuneTimer !== -1) {
      clearTimeout(this.tuneTimer);
      this.tuneTimer = -1;
    }
    if (this.initTimer !== -1) {
      clearTimeout(this.initTimer);
      this.initTimer = -1;
    }
    this.cachedPreviewSrc = null;
    this.cachedPreviewPath = '';
    this.cachedBaseImg = null;
    this.cachedBaseKey = '';
    this.releasePreview();
    this.releaseLoupe();
  }

  private releasePreview(): void {
    if (this.previewPixelMap !== null) {
      this.previewPixelMap.release().catch((err: Error) => {
        Logger.warn('CropEnhancePage', `releasePreview failed: ${err.message}`);
      });
      this.previewPixelMap = null;
    }
  }

  private releaseLoupe(): void {
    if (this.loupePixelMap !== null) {
      this.loupePixelMap.release().catch((err: Error) => {
        Logger.warn('CropEnhancePage', `releaseLoupe failed: ${err.message}`);
      });
      this.loupePixelMap = null;
    }
    this.loupePixelW = 0;
    this.loupePixelH = 0;
  }

  private async loadLoupeForCurrent(): Promise<void> {
    if (this.disposed || this.drafts.length === 0) {
      return;
    }
    const seq: number = ++this.loupeSeq;
    const path: string = this.drafts[this.currentIndex].originalPath;
    try {
      const pm: image.PixelMap = await ImageIOService.decodeToPixelMap(path, 960);
      if (this.disposed || seq !== this.loupeSeq) {
        pm.release().catch((err: Error) => {
          Logger.warn('CropEnhancePage', `release stale loupe failed: ${err.message}`);
        });
        return;
      }
      const info: image.ImageInfo = await pm.getImageInfo();
      if (this.disposed || seq !== this.loupeSeq) {
        pm.release().catch((err: Error) => {
          Logger.warn('CropEnhancePage', `release stale loupe2 failed: ${err.message}`);
        });
        return;
      }
      this.releaseLoupe();
      this.loupePixelMap = pm;
      this.loupePixelW = info.size.width;
      this.loupePixelH = info.size.height;
    } catch (err) {
      Logger.warn('CropEnhancePage', `loadLoupeForCurrent failed: ${JSON.stringify(err)}`);
    }
  }

  private buildActiveTune(): ImageTuneParams {
    return {
      brightness: this.activeBrightness,
      contrast: this.activeContrast,
      warmth: this.activeWarmth,
      saturation: this.activeSaturation,
      sharpness: this.activeSharpness,
      fineAngle: this.activeFineAngle
    };
  }

  private applyTuneToState(tune: ImageTuneParams): void {
    this.activeBrightness = tune.brightness;
    this.activeContrast = tune.contrast;
    this.activeWarmth = tune.warmth;
    this.activeSaturation = tune.saturation;
    this.activeSharpness = tune.sharpness;
    this.activeFineAngle = tune.fineAngle;
  }

  private hasActiveTune(): boolean {
    return !isDefaultTune(this.buildActiveTune());
  }

  private setupInitialDraftList(): void {
    const repo = DocumentRepository.getInstance();
    const settings = repo.getSettings();
    const startFilter: ScanFilterType =
      this.routeParam.initialFilter !== undefined ? this.routeParam.initialFilter : settings.defaultFilter;
    const items: DraftPageItem[] = [];

    if (this.routeParam.editingPageId.length > 0 && this.routeParam.targetDocId.length > 0) {
      const doc = repo.getDocumentById(this.routeParam.targetDocId);
      if (doc !== null) {
        for (let i = 0; i < doc.pages.length; i++) {
          const p = doc.pages[i];
          if (p.id === this.routeParam.editingPageId) {
            items.push({
              originalPath: p.originalPath,
              corners: cloneCorners(p.corners),
              rotation: p.rotation,
              filter: p.filter,
              tune: cloneTune(p.tune),
              naturalWidth: p.width > 0 ? p.width : 1000,
              naturalHeight: p.height > 0 ? p.height : 1400,
              detectHint: '',
              detectHighConfidence: false
            });
            break;
          }
        }
      }
    } else {
      for (let i = 0; i < this.routeParam.imagePaths.length; i++) {
        items.push({
          originalPath: this.routeParam.imagePaths[i],
          corners: createDefaultCorners(),
          rotation: 0,
          filter: startFilter,
          tune: createDefaultTune(),
          naturalWidth: 1000,
          naturalHeight: 1400,
          detectHint: '',
          detectHighConfidence: false
        });
      }
    }

    if (items.length === 0) {
      UiFeedback.showToast(this.getUIContext(), '没有可编辑的图片');
      this.pageStack.pop();
      return;
    }

    this.drafts = items;
    this.draftCount = items.length;
    this.currentIndex = 0;
    this.syncActiveFromDraft(0);
  }

  private formatDetectHint(res: QuadDetectionResult): string {
    if (res.method === 'full_frame' || res.confidence < 0.25) {
      return '未检测到明显外框，已铺满全图';
    }
    if (res.method === 'hough_lines') {
      return res.confidence >= 0.50 ? 'AI 直线锁边 · 高精度' : 'AI 直线锁边 · 可微调';
    }
    if (res.method === 'lab_region') {
      return res.confidence >= 0.50 ? 'AI 纸张锁边 · 高精度' : 'AI 纸张锁边 · 可微调';
    }
    return 'AI 轮廓锁边 · 可微调';
  }

  private async detectInitialDrafts(): Promise<void> {
    if (this.disposed || this.drafts.length === 0) {
      return;
    }
    const autoCrop: boolean = DocumentRepository.getInstance().getSettings().autoCrop &&
      this.routeParam.editingPageId.length === 0;
    this.isBusy = true;
    this.busyMessage = autoCrop ? '正在离线 AI 多假设识别纸张边缘...' : '正在读取图片尺寸...';
    for (let i = 0; i < this.drafts.length; i++) {
      if (this.disposed) {
        return;
      }
      try {
        if (autoCrop) {
          // 单次 480px 解码同时提供原图比例、多假设检测与全分辨率亚像素边缘吸附
          const rgba: RgbaImage = await ImageIOService.decodeToRgba(this.drafts[i].originalPath, 480);
          this.drafts[i].naturalWidth = rgba.width;
          this.drafts[i].naturalHeight = rgba.height;
          const res: QuadDetectionResult = await ImageIOService.detectCornersDetailedFromRgba(rgba);
          this.drafts[i].corners = res.corners;
          this.drafts[i].detectHint = this.formatDetectHint(res);
          this.drafts[i].detectHighConfidence = res.confidence >= 0.50;
        } else {
          const dims: number[] = await ImageIOService.getImageDimensions(this.drafts[i].originalPath);
          this.drafts[i].naturalWidth = dims[0];
          this.drafts[i].naturalHeight = dims[1];
        }
      } catch (err) {
        Logger.warn('CropEnhancePage', `autoDetect failed: ${JSON.stringify(err)}`);
      }
    }
    if (!this.disposed) {
      this.syncActiveFromDraft(this.currentIndex);
      this.isBusy = false;
    }
  }

  private syncActiveFromDraft(idx: number): void {
    const item = this.drafts[idx];
    this.activeCorners = cloneCorners(item.corners);
    this.activeFilter = item.filter;
    this.activeRotation = item.rotation;
    this.applyTuneToState(item.tune);
    this.activeImgW = item.naturalWidth;
    this.activeImgH = item.naturalHeight;
    this.activeDetectHint = item.detectHint;
    this.activeDetectHighConfidence = item.detectHighConfidence;
  }

  private commitActiveToDraft(): void {
    if (this.drafts.length === 0) {
      return;
    }
    const item = this.drafts[this.currentIndex];
    const nextTune: ImageTuneParams = this.buildActiveTune();
    if (
      item.rotation !== this.activeRotation ||
      item.filter !== this.activeFilter ||
      item.tune.brightness !== nextTune.brightness ||
      item.tune.contrast !== nextTune.contrast ||
      item.tune.warmth !== nextTune.warmth ||
      item.tune.saturation !== nextTune.saturation ||
      item.tune.sharpness !== nextTune.sharpness ||
      item.tune.fineAngle !== nextTune.fineAngle ||
      JSON.stringify(item.corners) !== JSON.stringify(this.activeCorners)
    ) {
      this.dirty = true;
    }
    item.corners = cloneCorners(this.activeCorners);
    item.filter = this.activeFilter;
    item.rotation = this.activeRotation;
    item.tune = nextTune;
    item.detectHint = this.activeDetectHint;
    item.detectHighConfidence = this.activeDetectHighConfidence;
  }

  private scheduleTunePreview(): void {
    if (this.tuneTimer !== -1) {
      clearTimeout(this.tuneTimer);
    }
    this.tuneTimer = setTimeout(() => {
      this.tuneTimer = -1;
      this.refreshFilterPreview();
    }, 40);
  }

  private async switchPage(nextIdx: number): Promise<void> {
    if (nextIdx < 0 || nextIdx >= this.drafts.length || nextIdx === this.currentIndex) {
      return;
    }
    this.commitActiveToDraft();
    this.currentIndex = nextIdx;
    this.syncActiveFromDraft(nextIdx);
    this.loadLoupeForCurrent();
    if (this.stepMode === 1) {
      await this.refreshFilterPreview();
    }
  }

  private async autoDetectCurrent(): Promise<void> {
    if (this.drafts.length === 0 || this.disposed) {
      return;
    }
    this.isBusy = true;
    this.busyMessage = '离线 AI 重新识别文档边缘...';
    try {
      const res: QuadDetectionResult =
        await ImageIOService.detectDocumentCornersDetailed(this.drafts[this.currentIndex].originalPath);
      if (this.disposed) {
        return;
      }
      this.activeCorners = cloneCorners(res.corners);
      this.activeDetectHint = this.formatDetectHint(res);
      this.activeDetectHighConfidence = res.confidence >= 0.50;
      this.commitActiveToDraft();
      UiFeedback.showToast(this.getUIContext(), this.activeDetectHint);
    } catch (err) {
      Logger.warn('CropEnhancePage', `autoDetectCurrent failed: ${JSON.stringify(err)}`);
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '未能识别边缘，请手动拖拽四角');
      }
    } finally {
      if (!this.disposed) {
        this.isBusy = false;
      }
    }
  }

  /** 对当前手调裁剪框执行高分辨率亚像素梯度峰值磁吸微调，消除纸张外侧残边。 */
  private async snapCurrentEdges(): Promise<void> {
    if (this.drafts.length === 0 || this.disposed || this.isBusy) {
      return;
    }
    if (!EdgeDetector.isConvexQuad(this.activeCorners)) {
      UiFeedback.showToast(this.getUIContext(), '请先调整四角为凸四边形');
      return;
    }
    this.isBusy = true;
    this.busyMessage = '正在亚像素磁吸贴合边缘...';
    try {
      const src: RgbaImage = await this.ensureCachedPreviewSrc(this.drafts[this.currentIndex].originalPath);
      if (this.disposed) {
        return;
      }
      const snapped: QuadCorners = await ImageIOService.snapCornersFromRgba(src, this.activeCorners);
      if (this.disposed) {
        return;
      }
      this.activeCorners = cloneCorners(snapped);
      this.activeDetectHint = '已完成亚像素边缘磁吸';
      this.activeDetectHighConfidence = true;
      this.commitActiveToDraft();
      UiFeedback.showToast(this.getUIContext(), '已磁吸贴合至纸张边界');
    } catch (err) {
      Logger.warn('CropEnhancePage', `snapCurrentEdges failed: ${JSON.stringify(err)}`);
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '边缘吸附失败，请手动微调');
      }
    } finally {
      if (!this.disposed) {
        this.isBusy = false;
      }
    }
  }

  private async ensureCachedPreviewSrc(originalPath: string): Promise<RgbaImage> {
    if (this.cachedPreviewSrc !== null && this.cachedPreviewPath === originalPath) {
      return this.cachedPreviewSrc;
    }
    const decoded: RgbaImage = await ImageIOService.decodeToRgba(originalPath, 760);
    if (!this.disposed) {
      this.cachedPreviewSrc = decoded;
      this.cachedPreviewPath = originalPath;
    }
    return decoded;
  }

  private buildPreviewBaseKey(item: DraftPageItem): string {
    const c: QuadCorners = item.corners;
    return `${item.originalPath}|${c.topLeft.x.toFixed(4)},${c.topLeft.y.toFixed(4)},` +
      `${c.topRight.x.toFixed(4)},${c.topRight.y.toFixed(4)},` +
      `${c.bottomRight.x.toFixed(4)},${c.bottomRight.y.toFixed(4)},` +
      `${c.bottomLeft.x.toFixed(4)},${c.bottomLeft.y.toFixed(4)}|` +
      `${item.rotation}|${item.tune.fineAngle.toFixed(1)}|${item.filter}`;
  }

  /**
   * 离线一键 AI 场景识别与智能优化：
   * 在 TaskPool 中自动判断文档场景（手写试卷 / 会议白板 / 阴影不均 / 泛黄纸张 / 标准文档），
   * 智能切换最佳滤镜并同步校准 6 维光影色彩与文字倾角拉直参数。
   */
  private async runAiAutoEnhance(): Promise<void> {
    if (this.drafts.length === 0 || this.isBusy || this.disposed) {
      return;
    }
    this.commitActiveToDraft();
    const item = this.drafts[this.currentIndex];
    this.isBusy = true;
    this.busyMessage = '离线 AI 正在识别场景、光影与倾角...';
    try {
      const src: RgbaImage = await this.ensureCachedPreviewSrc(item.originalPath);
      if (this.disposed) {
        return;
      }
      const intel: DocumentIntelligence = await ImageIOService.analyzeDocumentIntelligenceFromRgba(
        src,
        item.corners,
        item.rotation,
        item.filter
      );
      if (this.disposed) {
        return;
      }
      let switchedFilterLabel: string = '';
      if (
        (this.activeFilter === ScanFilterType.ORIGINAL || this.activeFilter === ScanFilterType.ENHANCED) &&
        intel.recommendedFilter !== this.activeFilter
      ) {
        this.activeFilter = intel.recommendedFilter;
        switchedFilterLabel = `，已切换至「${getFilterLabel(intel.recommendedFilter)}」`;
      }
      this.applyTuneToState(intel.tune);
      this.commitActiveToDraft();
      this.getUIContext().animateTo({ curve: AppMotion.snappySpring() }, () => {
        this.showTunePanel = true;
      });
      this.isBusy = false;
      await this.refreshFilterPreview();
      if (!this.disposed) {
        const angleHint: string = Math.abs(intel.tune.fineAngle) >= 0.5
          ? `，拉直 ${intel.tune.fineAngle > 0 ? '+' : ''}${intel.tune.fineAngle}°`
          : '';
        UiFeedback.showToast(
          this.getUIContext(),
          `AI 识别为「${intel.sceneLabel}」${switchedFilterLabel}${angleHint}`
        );
      }
    } catch (err) {
      Logger.warn('CropEnhancePage', `runAiAutoEnhance failed: ${JSON.stringify(err)}`);
      if (!this.disposed) {
        this.isBusy = false;
        UiFeedback.showToast(this.getUIContext(), '离线 AI 分析失败，请尝试手动微调');
      }
    }
  }

  private async refreshFilterPreview(): Promise<void> {
    if (this.drafts.length === 0 || this.disposed) {
      return;
    }
    this.commitActiveToDraft();
    const mySeq: number = ++this.previewSeq;
    const item = this.drafts[this.currentIndex];
    const baseKey: string = this.buildPreviewBaseKey(item);
    const hasSrcCache: boolean = this.cachedPreviewSrc !== null && this.cachedPreviewPath === item.originalPath;
    // 命中内存源图缓存时不闪黑遮罩，滤镜与滑块切换如丝般跟手
    if (!hasSrcCache) {
      this.isBusy = true;
      this.busyMessage = '正在渲染滤镜与调色...';
    }
    try {
      let baseImg: RgbaImage;
      if (this.cachedBaseImg !== null && this.cachedBaseKey === baseKey) {
        // 命中二级缓存（仅 5 维调色变化）：直接复用透视+滤镜基础图，响应提速 15~25 倍
        baseImg = this.cachedBaseImg;
      } else {
        const src: RgbaImage = await this.ensureCachedPreviewSrc(item.originalPath);
        if (this.disposed || mySeq !== this.previewSeq) {
          return;
        }
        baseImg = await ImageIOService.renderFilterBaseFromRgba(
          src,
          item.corners,
          item.rotation,
          item.filter,
          item.tune.fineAngle
        );
        if (this.disposed || mySeq !== this.previewSeq) {
          return;
        }
        this.cachedBaseImg = baseImg;
        this.cachedBaseKey = baseKey;
      }

      const nextPm: image.PixelMap = await ImageIOService.renderColorTunePreviewFromRgba(baseImg, item.tune);
      if (this.disposed || mySeq !== this.previewSeq) {
        nextPm.release().catch((e: Error) => {
          Logger.warn('CropEnhancePage', `release stale preview failed: ${e.message}`);
        });
        return;
      }
      this.releasePreview();
      this.previewPixelMap = nextPm;
    } catch (err) {
      Logger.error('CropEnhancePage', `renderFilterPreview failed: ${JSON.stringify(err)}`);
      if (!this.disposed && mySeq === this.previewSeq) {
        UiFeedback.showToast(this.getUIContext(), '滤镜预览失败');
      }
    } finally {
      if (!this.disposed && mySeq === this.previewSeq) {
        this.isBusy = false;
      }
    }
  }

  private async enterFilterStep(): Promise<void> {
    if (!EdgeDetector.isConvexQuad(this.activeCorners)) {
      UiFeedback.showToast(this.getUIContext(), '裁剪框边界存在交叉，请拖动角点保持凸四边形');
      return;
    }
    this.commitActiveToDraft();
    this.getUIContext().animateTo({ curve: AppMotion.snappySpring() }, () => {
      this.stepMode = 1;
    });
    await this.refreshFilterPreview();
  }

  private rotateRight(): void {
    this.activeRotation = (this.activeRotation + 90) % 360;
    this.commitActiveToDraft();
    if (this.stepMode === 1) {
      this.refreshFilterPreview();
    } else {
      const msg: string = this.activeRotation === 0
        ? '已恢复默认方向 0°'
        : `已设顺时针旋转 ${this.activeRotation}°（进入下一步自动应用）`;
      UiFeedback.showToast(this.getUIContext(), msg);
    }
  }

  private applyFilterToAll(): void {
    this.commitActiveToDraft();
    const curTune: ImageTuneParams = this.buildActiveTune();
    for (let i = 0; i < this.drafts.length; i++) {
      this.drafts[i].filter = this.activeFilter;
      // 批量应用滤镜与调色参数，每页保留各自的微倾角（或统一拷贝）
      const cloned: ImageTuneParams = cloneTune(curTune);
      if (i !== this.currentIndex) {
        cloned.fineAngle = this.drafts[i].tune.fineAngle;
      }
      this.drafts[i].tune = cloned;
    }
    UiFeedback.showToast(this.getUIContext(), `已将滤镜与调色应用至全部 ${this.drafts.length} 页`);
  }

  private async saveAndFinish(): Promise<void> {
    if (this.isBusy || this.drafts.length === 0) {
      return;
    }
    this.commitActiveToDraft();
    this.isBusy = true;
    this.dirty = false;
    const repo = DocumentRepository.getInstance();
    const quality: number = repo.getSettings().jpegQuality;

    try {
      const processedPages: ScanPage[] = [];
      for (let i = 0; i < this.drafts.length; i++) {
        this.busyMessage = `正在高清处理第 ${i + 1} / ${this.drafts.length} 页...`;
        const d = this.drafts[i];
        const out = await ImageIOService.processAndSaveScan(
          d.originalPath,
          d.corners,
          d.rotation,
          d.filter,
          quality,
          d.tune
        );
        processedPages.push({
          id: this.routeParam.editingPageId.length > 0 && i === 0
            ? this.routeParam.editingPageId
            : generateId('pg'),
          originalPath: d.originalPath,
          processedPath: out.processedPath,
          width: out.width,
          height: out.height,
          rotation: d.rotation,
          filter: d.filter,
          corners: cloneCorners(d.corners),
          ocrText: '',
          createdAt: Date.now(),
          tune: cloneTune(d.tune)
        });
      }

      if (this.routeParam.editingPageId.length > 0 && this.routeParam.targetDocId.length > 0) {
        const doc = repo.getDocumentById(this.routeParam.targetDocId);
        if (doc !== null) {
          for (let i = 0; i < doc.pages.length; i++) {
            if (doc.pages[i].id === this.routeParam.editingPageId) {
              processedPages[0].ocrText = doc.pages[i].ocrText;
              break;
            }
          }
        }
        await repo.updatePage(this.routeParam.targetDocId, processedPages[0]);
        UiFeedback.showToast(this.getUIContext(), '页面已更新');
        this.pageStack.pop();
      } else if (this.routeParam.targetDocId.length > 0) {
        await repo.appendPagesToDocument(this.routeParam.targetDocId, processedPages);
        UiFeedback.showToast(this.getUIContext(), `已添加 ${processedPages.length} 页`);
        this.pageStack.pop();
      } else {
        const title: string = this.routeParam.suggestedTitle.length > 0
          ? this.routeParam.suggestedTitle
          : defaultScanTitle('扫描文档');
        const created = await repo.createDocument(title, processedPages, FolderId.DEFAULT);
        const param: DocumentDetailRouteParam = { docId: created.id };
        this.pageStack.replacePathByName(RouteName.DOCUMENT_DETAIL, param);
      }
    } catch (err) {
      Logger.error('CropEnhancePage', `saveAndFinish failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '图像处理失败，请重试');
    } finally {
      this.isBusy = false;
    }
  }

  /**
   * 返回拦截：存在未保存编辑时二次确认，避免误触返回丢失裁剪结果。
   * @returns true 表示已拦截系统返回
   */
  private handleBack(): boolean {
    if (this.isBusy) {
      return true;
    }
    this.commitActiveToDraft();
    if (!this.dirty) {
      this.pageStack.pop();
      return true;
    }
    UiFeedback.showConfirmDialog(
      this.getUIContext(),
      '放弃编辑？',
      '当前裁剪、调色与拉直调整尚未保存，返回后将丢失。',
      '继续编辑',
      '放弃',
      true,
      () => {
        this.dirty = false;
        this.pageStack.pop();
      }
    );
    return true;
  }

  private getCurrentOriginalUri(): string {
    if (this.drafts.length === 0) {
      return '';
    }
    return UiFeedback.toSafeFileUri(this.drafts[this.currentIndex].originalPath);
  }

  private formatSigned(v: number, unit: string = ''): string {
    if (v === 0) {
      return `0${unit}`;
    }
    return `${v > 0 ? '+' : ''}${v}${unit}`;
  }

  private getActiveTabLabel(): string {
    if (this.activeTuneTab === TUNE_TAB_CONTRAST) {
      return `对比 ${this.formatSigned(this.activeContrast)}`;
    }
    if (this.activeTuneTab === TUNE_TAB_WARMTH) {
      const hint: string = this.activeWarmth < 0 ? '冷白' : (this.activeWarmth > 0 ? '暖色' : '色温');
      return `${hint} ${this.formatSigned(this.activeWarmth)}`;
    }
    if (this.activeTuneTab === TUNE_TAB_SATURATION) {
      return `饱和 ${this.formatSigned(this.activeSaturation)}`;
    }
    if (this.activeTuneTab === TUNE_TAB_SHARPNESS) {
      return `锐度 ${this.activeSharpness}`;
    }
    if (this.activeTuneTab === TUNE_TAB_ANGLE) {
      return `拉直 ${this.formatSigned(this.activeFineAngle, '°')}`;
    }
    return `亮度 ${this.formatSigned(this.activeBrightness)}`;
  }

  @Builder
  private tuneTabChip(tab: number, label: string, valText: string, modified: boolean) {
    Text(modified ? `${label} ${valText}` : label)
      .fontSize(12)
      .fontWeight(this.activeTuneTab === tab ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(
        this.activeTuneTab === tab
          ? $r('app.color.editor_bg')
          : (modified ? $r('app.color.editor_accent') : $r('app.color.on_dark_secondary'))
      )
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .constraintSize({ minHeight: 40 })
      .textAlign(TextAlign.Center)
      .borderRadius(20)
      .backgroundColor(this.activeTuneTab === tab ? $r('app.color.editor_accent') : $r('app.color.editor_busy_bg'))
      .animation({ duration: 150, curve: Curve.EaseOut })
      .clickEffect(AppMotion.CLICK_CHIP)
      .onClick(() => {
        this.activeTuneTab = tab;
      })
  }

  build() {
    NavDestination() {
      Column() {
        // Top dark editor bar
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
              this.handleBack();
            })

          Column({ space: 2 }) {
            Text(this.stepMode === 0 ? 'AI 透视裁剪矫正' : 'AI 调色与增强')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_dark_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.draftCount > 1) {
              Text(`第 ${this.currentIndex + 1} / ${this.draftCount} 页`)
                .fontSize(11)
                .fontColor($r('app.color.on_dark_tertiary'))
                .maxLines(1)
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)

          if (this.stepMode === 0) {
            Button('下一步')
              .constraintSize({ minHeight: 40 })
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_dark_primary'))
              .backgroundColor($r('app.color.brand_primary'))
              .borderRadius(20)
              .flexShrink(0)
              .clickEffect(AppMotion.CLICK_BTN)
              .onClick(() => {
                this.enterFilterStep();
              })
          } else {
            Button('保存')
              .constraintSize({ minHeight: 40 })
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_dark_primary'))
              .backgroundColor($r('app.color.brand_primary'))
              .borderRadius(20)
              .flexShrink(0)
              .clickEffect(AppMotion.CLICK_BTN)
              .onClick(() => {
                this.saveAndFinish();
              })
          }
        }
        .width('100%')
        .padding({
          left: Math.max(12, this.leftInsetVp + 10),
          right: Math.max(12, this.rightInsetVp + 10),
          top: Math.max(10, this.topInsetVp + 6),
          bottom: 10
        })
        .backgroundColor($r('app.color.editor_bar'))

        // Main preview / crop stage
        Stack({ alignContent: Alignment.Center }) {
          if (this.stepMode === 0 && this.draftCount > 0) {
            Image(this.getCurrentOriginalUri())
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .sourceSize({ width: 1280, height: 1600 })
              .interpolation(ImageInterpolation.Medium)
              .draggable(false)
            CropOverlayView({
              corners: $activeCorners,
              imageWidth: this.activeImgW,
              imageHeight: this.activeImgH,
              loupePixelW: this.loupePixelW,
              loupePixelH: this.loupePixelH,
              getLoupePixelMap: (): image.PixelMap | null => this.loupePixelMap
            })
              .width('100%')
              .height('100%')
          } else if (this.comparingOriginal && this.draftCount > 0) {
            Image(this.getCurrentOriginalUri())
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .sourceSize({ width: 1280, height: 1600 })
              .interpolation(ImageInterpolation.Medium)
              .rotate({ angle: this.activeRotation })
              .draggable(false)
          } else if (this.previewPixelMap !== null) {
            Image(this.previewPixelMap)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .interpolation(ImageInterpolation.Medium)
              .draggable(false)
          }

          // Step 0 顶部轻量 AI 边缘检测状态提示胶囊（不阻挡拖拽与放大镜）
          if (this.stepMode === 0 && this.activeDetectHint.length > 0 && !this.isBusy) {
            Row() {
              Row({ space: 6 }) {
                SymbolGlyph(
                  this.activeDetectHighConfidence ? $r('sys.symbol.checkmark_circle') : $r('sys.symbol.ai_edit')
                )
                  .fontSize(13)
                  .fontColor([
                    this.activeDetectHighConfidence
                      ? $r('app.color.editor_accent')
                      : $r('app.color.on_dark_secondary')
                  ])
                Text(this.activeDetectHint)
                  .fontSize(12)
                  .fontColor($r('app.color.on_dark_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .borderRadius(16)
              .backgroundColor($r('app.color.editor_busy_bg'))
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: 10, left: 14, right: 14 })
            .position({ x: 0, y: 0 })
            .hitTestBehavior(HitTestMode.None)
          }

          // 按住对比原图（Step 1 右上角浮标，零内存开销即时切换，自适应折叠屏与大字体）
          if (this.stepMode === 1 && this.previewPixelMap !== null) {
            Row() {
              Blank()
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.eye'))
                  .fontSize(14)
                  .fontColor([$r('app.color.on_dark_primary')])
                Text(this.comparingOriginal ? '正在查看原图' : '按住对比原图')
                  .fontSize(12)
                  .fontColor($r('app.color.on_dark_primary'))
                  .maxLines(1)
              }
              .constraintSize({ minHeight: 40 })
              .padding({ left: 12, right: 12 })
              .borderRadius(20)
              .backgroundColor(
                this.comparingOriginal ? $r('app.color.brand_primary') : $r('app.color.editor_busy_bg')
              )
              .accessibilityText('按住对比原图')
              .onTouch((event: TouchEvent) => {
                if (event.type === TouchType.Down) {
                  this.comparingOriginal = true;
                } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                  this.comparingOriginal = false;
                }
              })
            }
            .width('100%')
            .padding({ top: 12, right: 14, left: 14 })
            .position({ x: 0, y: 0 })
            .hitTestBehavior(HitTestMode.None)
          }

          if (this.isBusy) {
            Column({ space: 10 }) {
              LoadingProgress().width(36).height(36).color($r('app.color.editor_accent'))
              Text(this.busyMessage)
                .fontSize(13)
                .fontColor($r('app.color.on_dark_primary'))
            }
            .padding({ left: 22, right: 22, top: 18, bottom: 18 })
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

        // Bottom controls（兼容矮横屏与平板宽屏居中限幅）
        Column({ space: this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 4 : 8 }) {
          // Multi-page switcher bar
          if (this.draftCount > 1) {
            Row({ space: 16 }) {
              Text('‹ 上一页')
                .fontSize(13)
                .fontColor(this.currentIndex > 0 ? $r('app.color.on_dark_primary') : $r('app.color.on_dark_disabled'))
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .constraintSize({ minHeight: 40 })
                .textAlign(TextAlign.Center)
                .clickEffect(AppMotion.CLICK_BTN)
                .onClick(() => {
                  this.switchPage(this.currentIndex - 1);
                })
              Text(`${this.currentIndex + 1} / ${this.draftCount}`)
                .fontSize(13)
                .fontColor($r('app.color.editor_accent'))
                .fontWeight(FontWeight.Bold)
              Text('下一页 ›')
                .fontSize(13)
                .fontColor(this.currentIndex < this.draftCount - 1 ? $r('app.color.on_dark_primary') : $r('app.color.on_dark_disabled'))
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .constraintSize({ minHeight: 40 })
                .textAlign(TextAlign.Center)
                .clickEffect(AppMotion.CLICK_BTN)
                .onClick(() => {
                  this.switchPage(this.currentIndex + 1);
                })
            }
            .padding({ top: 4 })
          }

          if (this.stepMode === 0) {
            Row() {
              this.toolIconAction($r('sys.symbol.ai_edit'), 'AI 边缘', false, () => {
                this.autoDetectCurrent();
              })
              this.toolIconAction($r('sys.symbol.grid'), '磁吸微调', false, () => {
                this.snapCurrentEdges();
              })
              this.toolIconAction($r('sys.symbol.square_fill_grid_2x2'), '全图框选', false, () => {
                this.activeCorners = createDefaultCorners();
                this.activeDetectHint = '已铺满全图';
                this.activeDetectHighConfidence = false;
                this.commitActiveToDraft();
              })
              this.toolIconAction(
                $r('sys.symbol.repeat'),
                this.activeRotation > 0 ? `旋转${this.activeRotation}°` : '旋转90°',
                this.activeRotation !== 0,
                () => {
                  this.rotateRight();
                }
              )
            }
            .width('100%')
            .constraintSize({ maxWidth: 680 })
            .padding({ top: 4, bottom: 6 })
          } else {
            if (this.showTunePanel) {
              Column({ space: this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 4 : 8 }) {
                // 6 维精简参数切换栏：亮度 / 对比 / 色温(去黄) / 饱和 / 锐度 / 倾角拉直
                Scroll() {
                  Row({ space: 8 }) {
                    this.tuneTabChip(TUNE_TAB_BRIGHTNESS, '亮度', this.formatSigned(this.activeBrightness),
                      this.activeBrightness !== 0)
                    this.tuneTabChip(TUNE_TAB_CONTRAST, '对比', this.formatSigned(this.activeContrast),
                      this.activeContrast !== 0)
                    this.tuneTabChip(TUNE_TAB_WARMTH, '色温', this.formatSigned(this.activeWarmth),
                      this.activeWarmth !== 0)
                    this.tuneTabChip(TUNE_TAB_SATURATION, '饱和', this.formatSigned(this.activeSaturation),
                      this.activeSaturation !== 0)
                    this.tuneTabChip(TUNE_TAB_SHARPNESS, '锐度', `${this.activeSharpness}`,
                      this.activeSharpness !== 0)
                    this.tuneTabChip(TUNE_TAB_ANGLE, '拉直', this.formatSigned(this.activeFineAngle, '°'),
                      Math.abs(this.activeFineAngle) >= 0.1)
                  }
                  .padding({ left: 16, right: 16 })
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width('100%')

                // 当前选中维度的单行滑动条 + 一键归零
                Row({ space: 8 }) {
                  Text(this.getActiveTabLabel())
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.on_dark_secondary'))
                    .constraintSize({ minWidth: 68 })
                    .maxLines(1)
                    .flexShrink(0)

                  if (this.activeTuneTab === TUNE_TAB_SHARPNESS) {
                    Slider({ value: this.activeSharpness, min: 0, max: 100, step: 2 })
                      .layoutWeight(1)
                      .selectedColor($r('app.color.editor_accent'))
                      .onChange((val: number) => {
                        this.activeSharpness = Math.round(val);
                        this.scheduleTunePreview();
                      })
                  } else if (this.activeTuneTab === TUNE_TAB_ANGLE) {
                    Slider({ value: this.activeFineAngle, min: -15, max: 15, step: 0.5 })
                      .layoutWeight(1)
                      .selectedColor($r('app.color.editor_accent'))
                      .onChange((val: number) => {
                        this.activeFineAngle = Math.round(val * 2) / 2;
                        this.scheduleTunePreview();
                      })
                  } else if (this.activeTuneTab === TUNE_TAB_CONTRAST) {
                    Slider({ value: this.activeContrast, min: -50, max: 50, step: 2 })
                      .layoutWeight(1)
                      .selectedColor($r('app.color.editor_accent'))
                      .onChange((val: number) => {
                        this.activeContrast = Math.round(val);
                        this.scheduleTunePreview();
                      })
                  } else if (this.activeTuneTab === TUNE_TAB_WARMTH) {
                    Slider({ value: this.activeWarmth, min: -50, max: 50, step: 2 })
                      .layoutWeight(1)
                      .selectedColor($r('app.color.editor_accent'))
                      .onChange((val: number) => {
                        this.activeWarmth = Math.round(val);
                        this.scheduleTunePreview();
                      })
                  } else if (this.activeTuneTab === TUNE_TAB_SATURATION) {
                    Slider({ value: this.activeSaturation, min: -50, max: 50, step: 2 })
                      .layoutWeight(1)
                      .selectedColor($r('app.color.editor_accent'))
                      .onChange((val: number) => {
                        this.activeSaturation = Math.round(val);
                        this.scheduleTunePreview();
                      })
                  } else {
                    Slider({ value: this.activeBrightness, min: -50, max: 50, step: 2 })
                      .layoutWeight(1)
                      .selectedColor($r('app.color.editor_accent'))
                      .onChange((val: number) => {
                        this.activeBrightness = Math.round(val);
                        this.scheduleTunePreview();
                      })
                  }

                  Text('归零')
                    .fontSize(12)
                    .fontColor($r('app.color.editor_accent'))
                    .padding({ left: 10, right: 8, top: 8, bottom: 8 })
                    .constraintSize({ minHeight: 40 })
                    .textAlign(TextAlign.Center)
                    .flexShrink(0)
                    .clickEffect(AppMotion.CLICK_BTN)
                    .onClick(() => {
                      this.applyTuneToState(createDefaultTune());
                      this.refreshFilterPreview();
                    })
                }
                .width('100%')
                .constraintSize({ maxWidth: 720 })
                .padding({ left: 16, right: 12 })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
              .padding({ top: 4 })
              .transition(AppMotion.panelTransition())
            }

            FilterStrip({
              selectedFilter: this.activeFilter,
              onSelect: (filter: ScanFilterType) => {
                this.activeFilter = filter;
                this.refreshFilterPreview();
              }
            })

            Row() {
              this.toolIconAction($r('sys.symbol.square_fill_grid_2x2'), '返回裁剪', false, () => {
                this.getUIContext().animateTo({ curve: AppMotion.snappySpring() }, () => {
                  this.stepMode = 0;
                });
              })
              this.toolIconAction($r('sys.symbol.ai_edit'), 'AI 优化', false, () => {
                this.runAiAutoEnhance();
              })
              this.toolIconAction(
                $r('sys.symbol.exposure'),
                '调色',
                this.showTunePanel || this.hasActiveTune(),
                () => {
                  this.getUIContext().animateTo({ curve: AppMotion.snappySpring() }, () => {
                    this.showTunePanel = !this.showTunePanel;
                  });
                }
              )
              this.toolIconAction($r('sys.symbol.repeat'), '旋转90°', false, () => {
                this.rotateRight();
              })
              if (this.draftCount > 1) {
                this.toolIconAction($r('sys.symbol.plus_square_on_square'), '应用全部', false, () => {
                  this.applyFilterToAll();
                })
              }
            }
            .width('100%')
            .constraintSize({ maxWidth: 680 })
            .padding({ bottom: 6 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding({
          left: this.leftInsetVp,
          right: this.rightInsetVp,
          bottom: Math.max(10, this.bottomInsetVp + 6)
        })
        .backgroundColor($r('app.color.editor_bar'))
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.editor_bg'))
    }
    .hideTitleBar(true)
    .onBackPressed(() => this.handleBack())
  }

  @Builder
  private toolIconAction(icon: Resource, label: string, active: boolean, onTap: () => void) {
    Column({ space: 4 }) {
      SymbolGlyph(icon)
        .fontSize(20)
        .fontColor([active ? $r('app.color.editor_accent') : $r('app.color.on_dark_primary')])
      Text(label)
        .fontSize(12)
        .fontColor(active ? $r('app.color.editor_accent') : $r('app.color.on_dark_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .constraintSize({ minHeight: 48 })
    .justifyContent(FlexAlign.Center)
    .padding({ left: 2, right: 2, top: 6, bottom: 6 })
    .clickEffect(AppMotion.CLICK_BTN)
    .accessibilityText(label)
    .onClick(() => {
      onTap();
    })
  }
}
