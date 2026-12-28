import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import { RouteName, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import {
  CropEnhanceRouteParam,
  DocumentDetailRouteParam,
  OcrResultRouteParam,
  PdfPreviewRouteParam,
  ScanDocument,
  ScanLaunchMode,
  ScanPage,
  SmartScanRouteParam,
  getFilterLabel
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ExportShareService, GeneratedPdfResult } from '../service/ExportShareService';

/**
 * Multi-page document viewer with reorder, add page, re-crop/filter, OCR, PDF export, and share.
 */
@Component
export struct DocumentDetailPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.DOCS_VERSION) @Watch('reloadDoc') docsVersion: number = 0;

  @Prop routeParam: DocumentDetailRouteParam = { docId: '' };
  @State doc: ScanDocument | null = null;
  @State currentPageIndex: number = 0;
  @State isExporting: boolean = false;
  @State showRenameSheet: boolean = false;
  @State renameInput: string = '';
  @State showAddPageSheet: boolean = false;
  private swiperController: SwiperController = new SwiperController();

  aboutToAppear(): void {
    this.reloadDoc();
  }

  private reloadDoc(): void {
    const found: ScanDocument | null = DocumentRepository.getInstance().getDocumentById(this.routeParam.docId);
    this.doc = found;
    if (found !== null && this.currentPageIndex >= found.pages.length) {
      this.currentPageIndex = Math.max(0, found.pages.length - 1);
    }
  }

  private getImageUri(page: ScanPage): string {
    const target: string = page.processedPath.length > 0 ? page.processedPath : page.originalPath;
    if (target.length === 0) {
      return '';
    }
    return target.startsWith('file://') ? target : fileUri.getUriFromPath(target);
  }

  private getCurrentPage(): ScanPage | null {
    if (this.doc === null || this.doc.pages.length === 0) {
      return null;
    }
    const idx: number = Math.max(0, Math.min(this.doc.pages.length - 1, this.currentPageIndex));
    return this.doc.pages[idx];
  }

  private getCurrentFilterLabel(): string {
    const page: ScanPage | null = this.getCurrentPage();
    return page !== null ? getFilterLabel(page.filter) : '';
  }

  private openRecrop(): void {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const param: CropEnhanceRouteParam = {
      imagePaths: [page.originalPath],
      targetDocId: this.doc.id,
      editingPageId: page.id,
      suggestedTitle: this.doc.title
    };
    this.pageStack.pushPathByName(RouteName.CROP_ENHANCE, param);
  }

  private openOcr(): void {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const targetPath: string = page.processedPath.length > 0 ? page.processedPath : page.originalPath;
    const param: OcrResultRouteParam = {
      docId: this.doc.id,
      pageId: page.id,
      imagePath: targetPath
    };
    this.pageStack.pushPathByName(RouteName.OCR_RESULT, param);
  }

  private async exportPdf(): Promise<void> {
    if (this.doc === null || this.doc.pages.length === 0 || this.isExporting) {
      return;
    }
    this.isExporting = true;
    try {
      const repo = DocumentRepository.getInstance();
      const result: GeneratedPdfResult = await ExportShareService.generateDocumentPdf(this.doc, repo.getSettings());
      await repo.setDocumentPdfPath(this.doc.id, result.pdfPath);
      const param: PdfPreviewRouteParam = {
        docId: this.doc.id,
        pdfPath: result.pdfPath,
        title: this.doc.title,
        pageCount: result.pageCount,
        fileSizeBytes: result.fileSizeBytes
      };
      this.pageStack.pushPathByName(RouteName.PDF_PREVIEW, param);
    } catch (err) {
      Logger.error('DocumentDetailPage', `exportPdf failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: 'PDF 生成失败，请检查页面图片' });
    } finally {
      this.isExporting = false;
    }
  }

  private async shareCurrentPageImage(): Promise<void> {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const targetPath: string = page.processedPath.length > 0 ? page.processedPath : page.originalPath;
    try {
      await ExportShareService.shareSandboxFile(
        context,
        targetPath,
        `${this.doc.title}_P${this.currentPageIndex + 1}.jpg`,
        false
      );
    } catch (err) {
      Logger.warn('DocumentDetailPage', `share failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: '无法调起系统分享面板' });
    }
  }

  private async moveCurrentPage(delta: number): Promise<void> {
    if (this.doc === null) {
      return;
    }
    const target: number = this.currentPageIndex + delta;
    if (target < 0 || target >= this.doc.pages.length) {
      return;
    }
    await DocumentRepository.getInstance().movePage(this.doc.id, this.currentPageIndex, target);
    this.currentPageIndex = target;
    this.swiperController.changeIndex(target, true);
    promptAction.showToast({ message: `已移动至第 ${target + 1} 页` });
  }

  private async deleteCurrentPage(): Promise<void> {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    await DocumentRepository.getInstance().deletePage(this.doc.id, page.id);
    promptAction.showToast({ message: '已删除该页' });
    if (this.doc !== null && this.doc.pages.length === 0) {
      await DocumentRepository.getInstance().deleteDocument(this.doc.id);
      this.pageStack.pop();
    }
  }

  private async addFromGallery(): Promise<void> {
    this.showAddPageSheet = false;
    if (this.doc === null) {
      return;
    }
    try {
      const paths: string[] = await ExportShareService.pickImagesFromGallery();
      if (paths.length === 0) {
        return;
      }
      const param: CropEnhanceRouteParam = {
        imagePaths: paths,
        targetDocId: this.doc.id,
        editingPageId: '',
        suggestedTitle: this.doc.title
      };
      this.pageStack.pushPathByName(RouteName.CROP_ENHANCE, param);
    } catch (err) {
      Logger.warn('DocumentDetailPage', `operation cancelled/failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: '未选择图片' });
    }
  }

  @Builder
  private addPageSheetBuilder() {
    Column({ space: 10 }) {
      Text('添加新页面')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')

      Button('📷  使用 AI 拍照连拍添加')
        .width('100%')
        .height(48)
        .fontSize(15)
        .fontColor(Color.White)
        .backgroundColor($r('app.color.brand_primary'))
        .borderRadius(14)
        .onClick(() => {
          this.showAddPageSheet = false;
          if (this.doc !== null) {
            const param: SmartScanRouteParam = {
              mode: ScanLaunchMode.DOCUMENT,
              targetDocId: this.doc.id
            };
            this.pageStack.pushPathByName(RouteName.SMART_SCAN, param);
          }
        })

      Button('🖼️  从相册导入并裁剪')
        .width('100%')
        .height(48)
        .fontSize(15)
        .fontColor($r('app.color.ink_primary'))
        .backgroundColor($r('app.color.surface_card'))
        .borderRadius(14)
        .onClick(() => {
          this.addFromGallery();
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
  }

  @Builder
  private renameSheetBuilder() {
    Column({ space: 14 }) {
      Text('重命名文档')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')

      TextInput({ text: this.renameInput, placeholder: '输入文档标题' })
        .height(46)
        .borderRadius(12)
        .backgroundColor($r('app.color.surface_input'))
        .onChange((val: string) => {
          this.renameInput = val;
        })

      Button('确认保存')
        .width('100%')
        .height(44)
        .fontColor(Color.White)
        .backgroundColor($r('app.color.brand_primary'))
        .borderRadius(22)
        .onClick(async () => {
          if (this.doc !== null && this.renameInput.trim().length > 0) {
            await DocumentRepository.getInstance().renameDocument(this.doc.id, this.renameInput);
          }
          this.showRenameSheet = false;
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
  }

  build() {
    NavDestination() {
      Column() {
        // Header
        Row({ space: 8 }) {
          Text('‹')
            .fontSize(28)
            .fontColor($r('app.color.ink_primary'))
            .width(36)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.pageStack.pop();
            })

          Column({ space: 1 }) {
            Text(this.doc ? this.doc.title : '文档详情')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .onClick(() => {
                if (this.doc !== null) {
                  this.renameInput = this.doc.title;
                  this.showRenameSheet = true;
                }
              })
            if (this.doc !== null && this.getCurrentPage() !== null) {
              Text(`第 ${this.currentPageIndex + 1} / ${this.doc.pages.length} 页 · ${this.getCurrentFilterLabel()}`)
                .fontSize(11)
                .fontColor($r('app.color.ink_tertiary'))
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Button(this.isExporting ? '生成中...' : '导出PDF')
            .height(34)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.badge_pdf'))
            .borderRadius(17)
            .onClick(() => {
              this.exportPdf();
            })
        }
        .width('100%')
        .padding({ left: 8, right: 14, top: Math.max(10, this.topInsetVp + 6), bottom: 10 })
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.border_subtle') })

        // Main page viewer
        if (this.doc !== null && this.doc.pages.length > 0) {
          Swiper(this.swiperController) {
            ForEach(this.doc.pages, (page: ScanPage) => {
              Stack() {
                Image(this.getImageUri(page))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
                  .padding(14)
              }
              .width('100%')
              .height('100%')
            }, (page: ScanPage) => `${page.id}_${page.processedPath}`)
          }
          .index(this.currentPageIndex)
          .indicator(false)
          .loop(false)
          .onChange((idx: number) => {
            this.currentPageIndex = idx;
          })
          .layoutWeight(1)
          .width('100%')
          .backgroundColor($r('app.color.surface_page'))

          // Thumbnail strip + page reorder controls
          Row({ space: 10 }) {
            Scroll() {
              Row({ space: 8 }) {
                ForEach(this.doc.pages, (page: ScanPage, idx: number) => {
                  Stack({ alignContent: Alignment.BottomEnd }) {
                    Image(this.getImageUri(page))
                      .width(46)
                      .height(60)
                      .borderRadius(6)
                      .objectFit(ImageFit.Cover)
                      .sourceSize({ width: 92, height: 120 })
                    Text(`${idx + 1}`)
                      .fontSize(9)
                      .fontColor(Color.White)
                      .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                      .backgroundColor($r('app.color.scrim_badge'))
                      .borderRadius(3)
                  }
                  .border({
                    width: this.currentPageIndex === idx ? 2 : 0.6,
                    color: this.currentPageIndex === idx
                      ? $r('app.color.brand_primary')
                      : $r('app.color.border_subtle')
                  })
                  .borderRadius(7)
                  .onClick(() => {
                    this.currentPageIndex = idx;
                    this.swiperController.changeIndex(idx, true);
                  })
                }, (page: ScanPage, idx: number) => `${page.id}_${idx}_${page.processedPath}`)

                Column() {
                  Text('+').fontSize(22).fontColor($r('app.color.brand_primary'))
                }
                .width(46)
                .height(60)
                .borderRadius(7)
                .justifyContent(FlexAlign.Center)
                .backgroundColor($r('app.color.brand_primary_soft'))
                .onClick(() => {
                  this.showAddPageSheet = true;
                })
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .layoutWeight(1)

            if (this.doc.pages.length > 1) {
              Column({ space: 4 }) {
                Text('◀')
                  .fontSize(12)
                  .fontColor(this.currentPageIndex > 0 ? $r('app.color.ink_primary') : $r('app.color.ink_tertiary'))
                  .padding(4)
                  .onClick(() => {
                    this.moveCurrentPage(-1);
                  })
                Text('▶')
                  .fontSize(12)
                  .fontColor(this.currentPageIndex < this.doc.pages.length - 1 ? $r('app.color.ink_primary') : $r('app.color.ink_tertiary'))
                  .padding(4)
                  .onClick(() => {
                    this.moveCurrentPage(1);
                  })
              }
            }
          }
          .width('100%')
          .padding({ left: 14, right: 12, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.surface_card'))
          .border({ width: { top: 0.5 }, color: $r('app.color.border_subtle') })
        }

        // Bottom action toolbar
        Row() {
          this.barBtn('➕', '加页', () => {
            this.showAddPageSheet = true;
          })
          this.barBtn('✂️', '裁剪滤镜', () => {
            this.openRecrop();
          })
          this.barBtn('🔤', '识别文字', () => {
            this.openOcr();
          })
          this.barBtn('↗', '分享图片', () => {
            this.shareCurrentPageImage();
          })
          this.barBtn('🗑️', '删页', () => {
            this.deleteCurrentPage();
          })
        }
        .width('100%')
        .padding({ top: 8, bottom: Math.max(10, this.bottomInsetVp + 6) })
        .backgroundColor($r('app.color.surface_elevated'))
        .border({ width: { top: 0.5 }, color: $r('app.color.border_subtle') })
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.showAddPageSheet, this.addPageSheetBuilder(), {
        detents: [SheetSize.FIT_CONTENT],
        dragBar: true,
        backgroundColor: $r('app.color.surface_page')
      })
      .bindSheet($$this.showRenameSheet, this.renameSheetBuilder(), {
        detents: [SheetSize.FIT_CONTENT],
        dragBar: true,
        backgroundColor: $r('app.color.surface_page')
      })
    }
    .hideTitleBar(true)
  }

  @Builder
  private barBtn(icon: string, label: string, onTap: () => void) {
    Column({ space: 3 }) {
      Text(icon).fontSize(18)
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.ink_secondary'))
    }
    .layoutWeight(1)
    .padding({ top: 4, bottom: 4 })
    .onClick(() => {
      onTap();
    })
  }
}
