import { image } from '@kit.ImageKit';
import { FolderId, RouteName, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import {
  CropEnhanceRouteParam,
  DocumentDetailRouteParam,
  QuadCorners,
  ScanFilterType,
  ScanPage,
  cloneCorners,
  createDefaultCorners,
  defaultScanTitle,
  generateId
} from '../model/ScanModels';
import { RgbaImage } from '../core/ImageProcessor';
import { DocumentRepository } from '../service/DocumentRepository';
import { ImageIOService } from '../service/ImageIOService';
import { CropOverlayView } from '../components/CropOverlayView';
import { FilterStrip } from '../components/FilterStrip';

interface DraftPageItem {
  originalPath: string;
  corners: QuadCorners;
  rotation: number;
  filter: ScanFilterType;
  brightness: number;
  contrast: number;
  naturalWidth: number;
  naturalHeight: number;
}

/**
 * Interactive 4-point perspective crop, rotation, 6-mode filter enhancement,
 * and manual brightness/contrast fine-tuning editor.
 */
@Component
export struct CropEnhancePage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @Prop routeParam: CropEnhanceRouteParam = {
    imagePaths: [],
    targetDocId: '',
    editingPageId: '',
    suggestedTitle: ''
  };

  /**
   * 草稿数据不直接参与 UI 渲染，使用普通成员变量即可（状态管理最佳实践：
   * 非 UI 相关数据不要用 @State 装饰，避免无意义的代理开销；且 @State 数组元素属性的修改本就不会触发刷新）。
   * UI 只依赖 draftCount 与 active* 系列状态变量。
   */
  private drafts: DraftPageItem[] = [];
  private tuneTimer: number = -1;
  private initTimer: number = -1;
  private disposed: boolean = false;
  /** 预览源图内存缓存：同一页切换 6 种滤镜和滑动微调时跳过磁盘 JPEG 解码，切换丝滑无卡顿。 */
  private cachedPreviewPath: string = '';
  private cachedPreviewSrc: RgbaImage | null = null;
  /** 递增序号：快速连点滤镜时自动丢弃旧任务结果，杜绝画面回跳与 PixelMap 泄漏。 */
  private previewSeq: number = 0;
  @State draftCount: number = 0;
  @State currentIndex: number = 0;
  /** 用户是否做过任何编辑（用于返回时的放弃确认）。 */
  private dirty: boolean = false;
  @State stepMode: number = 0; // 0 = 裁剪矫正, 1 = 滤镜增强
  @State activeCorners: QuadCorners = createDefaultCorners();
  @State activeFilter: ScanFilterType = ScanFilterType.ENHANCED;
  @State activeRotation: number = 0;
  @State activeBrightness: number = 0;
  @State activeContrast: number = 0;
  @State showTunePanel: boolean = false;
  @State activeImgW: number = 1000;
  @State activeImgH: number = 1400;
  @State previewPixelMap: image.PixelMap | null = null;
  @State isBusy: boolean = false;
  @State busyMessage: string = '';

  aboutToAppear(): void {
    this.disposed = false;
    this.setupInitialDraftList();
    // 延迟至页面推入动效首帧绘制后再启动边缘检测，确保推页过程 120fps 顺滑
    this.initTimer = setTimeout(() => {
      this.initTimer = -1;
      this.detectInitialDrafts();
    }, 80);
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.previewSeq++;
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
    this.releasePreview();
  }

  private releasePreview(): void {
    if (this.previewPixelMap !== null) {
      this.previewPixelMap.release().catch((err: Error) => {
        Logger.warn('CropEnhancePage', `releasePreview failed: ${err.message}`);
      });
      this.previewPixelMap = null;
    }
  }

  private setupInitialDraftList(): void {
    const repo = DocumentRepository.getInstance();
    const settings = repo.getSettings();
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
              brightness: 0,
              contrast: 0,
              naturalWidth: p.width > 0 ? p.width : 1000,
              naturalHeight: p.height > 0 ? p.height : 1400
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
          filter: settings.defaultFilter,
          brightness: 0,
          contrast: 0,
          naturalWidth: 1000,
          naturalHeight: 1400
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

  private async detectInitialDrafts(): Promise<void> {
    if (this.disposed || this.drafts.length === 0) {
      return;
    }
    const autoCrop: boolean = DocumentRepository.getInstance().getSettings().autoCrop &&
      this.routeParam.editingPageId.length === 0;
    this.isBusy = true;
    this.busyMessage = autoCrop ? '正在智能检测文档边缘...' : '正在读取图片尺寸...';
    for (let i = 0; i < this.drafts.length; i++) {
      if (this.disposed) {
        return;
      }
      try {
        if (autoCrop) {
          // 仅解码一次缩略 RGBA，同时拿到尺寸并执行边缘检测，耗时减半
          const rgba: RgbaImage = await ImageIOService.decodeToRgba(this.drafts[i].originalPath, 420);
          this.drafts[i].naturalWidth = rgba.width;
          this.drafts[i].naturalHeight = rgba.height;
          this.drafts[i].corners = await ImageIOService.detectCornersFromRgba(rgba);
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
    this.activeBrightness = item.brightness;
    this.activeContrast = item.contrast;
    this.activeImgW = item.naturalWidth;
    this.activeImgH = item.naturalHeight;
  }

  private commitActiveToDraft(): void {
    if (this.drafts.length === 0) {
      return;
    }
    const item = this.drafts[this.currentIndex];
    if (
      item.rotation !== this.activeRotation ||
      item.filter !== this.activeFilter ||
      item.brightness !== this.activeBrightness ||
      item.contrast !== this.activeContrast ||
      JSON.stringify(item.corners) !== JSON.stringify(this.activeCorners)
    ) {
      this.dirty = true;
    }
    item.corners = cloneCorners(this.activeCorners);
    item.filter = this.activeFilter;
    item.rotation = this.activeRotation;
    item.brightness = this.activeBrightness;
    item.contrast = this.activeContrast;
  }

  private scheduleTunePreview(): void {
    if (this.tuneTimer !== -1) {
      clearTimeout(this.tuneTimer);
    }
    this.tuneTimer = setTimeout(() => {
      this.tuneTimer = -1;
      this.refreshFilterPreview();
    }, 120);
  }

  private async switchPage(nextIdx: number): Promise<void> {
    if (nextIdx < 0 || nextIdx >= this.drafts.length || nextIdx === this.currentIndex) {
      return;
    }
    this.commitActiveToDraft();
    this.currentIndex = nextIdx;
    this.syncActiveFromDraft(nextIdx);
    if (this.stepMode === 1) {
      await this.refreshFilterPreview();
    }
  }

  private async autoDetectCurrent(): Promise<void> {
    if (this.drafts.length === 0) {
      return;
    }
    this.isBusy = true;
    this.busyMessage = '重新检测边界...';
    try {
      const detected = await ImageIOService.detectDocumentCorners(this.drafts[this.currentIndex].originalPath);
      this.activeCorners = cloneCorners(detected);
      this.commitActiveToDraft();
      UiFeedback.showToast(this.getUIContext(), '已自动吸附文档边缘');
    } catch (err) {
      Logger.warn('CropEnhancePage', `autoDetectCurrent failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '未能识别边缘，请手动拖拽四角');
    } finally {
      this.isBusy = false;
    }
  }

  private async refreshFilterPreview(): Promise<void> {
    if (this.drafts.length === 0 || this.disposed) {
      return;
    }
    this.commitActiveToDraft();
    const mySeq: number = ++this.previewSeq;
    const item = this.drafts[this.currentIndex];
    const hasCache: boolean = this.cachedPreviewSrc !== null && this.cachedPreviewPath === item.originalPath;
    // 命中内存源图缓存时不闪黑遮罩，滤镜与滑块切换如丝般跟手
    if (!hasCache) {
      this.isBusy = true;
      this.busyMessage = '正在渲染滤镜效果...';
    }
    try {
      let src: RgbaImage | null = this.cachedPreviewSrc;
      if (src === null || this.cachedPreviewPath !== item.originalPath) {
        src = await ImageIOService.decodeToRgba(item.originalPath, 760);
        if (this.disposed || mySeq !== this.previewSeq) {
          return;
        }
        this.cachedPreviewSrc = src;
        this.cachedPreviewPath = item.originalPath;
      }
      const nextPm: image.PixelMap = await ImageIOService.renderFilterPreviewFromRgba(
        src,
        item.corners,
        item.rotation,
        item.filter,
        item.brightness,
        item.contrast
      );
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
    }
  }

  private applyFilterToAll(): void {
    this.commitActiveToDraft();
    for (let i = 0; i < this.drafts.length; i++) {
      this.drafts[i].filter = this.activeFilter;
      this.drafts[i].brightness = this.activeBrightness;
      this.drafts[i].contrast = this.activeContrast;
    }
    UiFeedback.showToast(this.getUIContext(), `已将滤镜与微调应用至全部 ${this.drafts.length} 页`);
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
        this.busyMessage = `正在处理第 ${i + 1} / ${this.drafts.length} 页...`;
        const d = this.drafts[i];
        const out = await ImageIOService.processAndSaveScan(
          d.originalPath,
          d.corners,
          d.rotation,
          d.filter,
          quality,
          d.brightness,
          d.contrast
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
          createdAt: Date.now()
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
      '当前裁剪与滤镜调整尚未保存，返回后将丢失。',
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

  build() {
    NavDestination() {
      Column() {
        // Top dark editor bar
        Row() {
          Text('取消')
            .fontSize(15)
            .fontColor($r('app.color.on_dark_primary'))
            .height(40)
            .padding({ left: 6, right: 10 })
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.handleBack();
            })

          Blank()

          Column({ space: 2 }) {
            Text(this.stepMode === 0 ? '透视裁剪矫正' : '图像滤镜增强')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_dark_primary'))
            if (this.draftCount > 1) {
              Text(`第 ${this.currentIndex + 1} / ${this.draftCount} 页`)
                .fontSize(11)
                .fontColor($r('app.color.on_dark_tertiary'))
            }
          }

          Blank()

          if (this.stepMode === 0) {
            Button('下一步')
              .height(40)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_dark_primary'))
              .backgroundColor($r('app.color.brand_primary'))
              .borderRadius(20)
              .clickEffect(AppMotion.CLICK_BTN)
              .onClick(() => {
                this.enterFilterStep();
              })
          } else {
            Button('保存')
              .height(40)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_dark_primary'))
              .backgroundColor($r('app.color.brand_primary'))
              .borderRadius(20)
              .clickEffect(AppMotion.CLICK_BTN)
              .onClick(() => {
                this.saveAndFinish();
              })
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: Math.max(10, this.topInsetVp + 6), bottom: 10 })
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
              imageHeight: this.activeImgH
            })
              .width('100%')
              .height('100%')
          } else if (this.previewPixelMap !== null) {
            Image(this.previewPixelMap)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .interpolation(ImageInterpolation.Medium)
              .draggable(false)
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
        .width('100%')
        .backgroundColor($r('app.color.editor_bg'))

        // Bottom controls
        Column({ space: 8 }) {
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
              this.toolIconAction($r('sys.symbol.ai_edit'), '自动边缘', false, () => {
                this.autoDetectCurrent();
              })
              this.toolIconAction($r('sys.symbol.square_fill_grid_2x2'), '全图框选', false, () => {
                this.activeCorners = createDefaultCorners();
                this.commitActiveToDraft();
              })
              this.toolIconAction($r('sys.symbol.repeat'), '旋转90°', false, () => {
                this.rotateRight();
              })
            }
            .width('100%')
            .padding({ top: 6, bottom: 8 })
          } else {
            if (this.showTunePanel) {
              Column({ space: 6 }) {
                Row({ space: 10 }) {
                  Text(`亮度 ${this.activeBrightness > 0 ? '+' : ''}${this.activeBrightness}`)
                    .fontSize(12)
                    .fontColor($r('app.color.on_dark_secondary'))
                    .width(64)
                  Slider({ value: this.activeBrightness, min: -50, max: 50, step: 5 })
                    .layoutWeight(1)
                    .selectedColor($r('app.color.editor_accent'))
                    .onChange((val: number) => {
                      this.activeBrightness = Math.round(val);
                      this.scheduleTunePreview();
                    })
                }
                .width('100%')

                Row({ space: 10 }) {
                  Text(`对比 ${this.activeContrast > 0 ? '+' : ''}${this.activeContrast}`)
                    .fontSize(12)
                    .fontColor($r('app.color.on_dark_secondary'))
                    .width(64)
                  Slider({ value: this.activeContrast, min: -50, max: 50, step: 5 })
                    .layoutWeight(1)
                    .selectedColor($r('app.color.editor_accent'))
                    .onChange((val: number) => {
                      this.activeContrast = Math.round(val);
                      this.scheduleTunePreview();
                    })
                  Text('归零')
                    .fontSize(12)
                    .fontColor($r('app.color.editor_accent'))
                    .padding({ left: 10, right: 8, top: 8, bottom: 8 })
                    .constraintSize({ minHeight: 40 })
                    .textAlign(TextAlign.Center)
                    .clickEffect(AppMotion.CLICK_BTN)
                    .onClick(() => {
                      this.activeBrightness = 0;
                      this.activeContrast = 0;
                      this.refreshFilterPreview();
                    })
                }
                .width('100%')
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 4 })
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
              this.toolIconAction($r('sys.symbol.ai_edit'), '返回裁剪', false, () => {
                this.getUIContext().animateTo({ curve: AppMotion.snappySpring() }, () => {
                  this.stepMode = 0;
                });
              })
              this.toolIconAction(
                $r('sys.symbol.exposure'),
                '微调',
                this.showTunePanel || this.activeBrightness !== 0 || this.activeContrast !== 0,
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
            .padding({ bottom: 8 })
          }
        }
        .width('100%')
        .padding({ bottom: Math.max(12, this.bottomInsetVp + 6) })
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
    }
    .layoutWeight(1)
    .constraintSize({ minHeight: 48 })
    .justifyContent(FlexAlign.Center)
    .padding({ top: 6, bottom: 6 })
    .clickEffect(AppMotion.CLICK_BTN)
    .accessibilityText(label)
    .onClick(() => {
      onTap();
    })
  }
}
