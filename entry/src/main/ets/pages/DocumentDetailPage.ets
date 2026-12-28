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
import { KnockSharePayload, KnockShareService } from '../service/KnockShareService';
import { StorageService } from '../service/StorageService';
import { KnockShareCard } from '../components/KnockShareCard';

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
  @State showShareSheet: boolean = false;
  /** 分享格式：true = 整份 PDF，false = 当前页图片；碰一碰与“分享到其他应用”共用。 */
  @State shareAsPdf: boolean = true;
  @State pdfPreparing: boolean = false;
  @State knockSupported: boolean = false;
  private swiperController: SwiperController = new SwiperController();
  private knockOwnerId: string = '';
  private pdfTask: Promise<string> | null = null;

  aboutToAppear(): void {
    this.reloadDoc();
    this.knockOwnerId = `detail_${this.routeParam.docId}`;
    this.knockSupported = KnockShareService.isSupported();
  }

  aboutToDisappear(): void {
    this.unregisterKnock();
  }

  private reloadDoc(): void {
    const found: ScanDocument | null = DocumentRepository.getInstance().getDocumentById(this.routeParam.docId);
    this.doc = found;
    if (found !== null && this.currentPageIndex >= found.pages.length) {
      this.currentPageIndex = Math.max(0, found.pages.length - 1);
    }
  }

  // ---------------- 碰一碰分享 ----------------

  /** 页面可见时注册；隐藏 / 销毁时解除（Share Kit 要求仅在可分享界面监听）。 */
  private registerKnock(): void {
    if (!this.knockSupported) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    KnockShareService.getInstance().register(context, this.knockOwnerId, this.provideKnockPayload, this.onKnockResult);
  }

  private unregisterKnock(): void {
    KnockShareService.getInstance().unregister(this.knockOwnerId);
  }

  /** 碰一碰触发时按当前所选格式准备文件；PDF 优先复用缓存，没有则在 TaskPool 中生成。 */
  private provideKnockPayload = async (): Promise<KnockSharePayload | null> => {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return null;
    }
    if (!this.shareAsPdf) {
      const imagePath: string = this.getPagePath(page);
      return { filePath: imagePath, isPdf: false, thumbnailPath: imagePath };
    }
    const pdfPath: string = await this.ensurePdf();
    return { filePath: pdfPath, isPdf: true, thumbnailPath: this.getFirstPagePath() };
  };

  private onKnockResult = (success: boolean): void => {
    promptAction.showToast({
      message: success ? $r('app.string.knock_sent_toast') : $r('app.string.knock_failed_toast')
    });
  };

  private getPagePath(page: ScanPage): string {
    return page.processedPath.length > 0 ? page.processedPath : page.originalPath;
  }

  private getFirstPagePath(): string {
    if (this.doc === null || this.doc.pages.length === 0) {
      return '';
    }
    return this.getPagePath(this.doc.pages[0]);
  }

  /**
   * 返回可分享的 PDF 路径：文档未修改且缓存文件存在时直接复用（编辑页面会清空 pdfPath），
   * 否则生成新 PDF 并写回仓库；并发调用共享同一个生成任务。
   */
  private async ensurePdf(): Promise<string> {
    if (this.doc === null || this.doc.pages.length === 0) {
      throw new Error('no pages');
    }
    if (KnockShareService.fileExists(this.doc.pdfPath)) {
      return this.doc.pdfPath;
    }
    if (this.pdfTask !== null) {
      return this.pdfTask;
    }
    this.pdfPreparing = true;
    const task: Promise<string> = this.generateAndCachePdf(this.doc.id);
    this.pdfTask = task;
    try {
      return await task;
    } finally {
      this.pdfTask = null;
      this.pdfPreparing = false;
    }
  }

  private async generateAndCachePdf(docId: string): Promise<string> {
    const repo: DocumentRepository = DocumentRepository.getInstance();
    const latest: ScanDocument | null = repo.getDocumentById(docId);
    if (latest === null) {
      throw new Error('document not found');
    }
    const result: GeneratedPdfResult = await ExportShareService.generateDocumentPdf(latest, repo.getSettings());
    await repo.setDocumentPdfPath(docId, result.pdfPath);
    return result.pdfPath;
  }

  private openShareSheet(): void {
    if (this.doc === null || this.doc.pages.length === 0) {
      return;
    }
    this.showShareSheet = true;
    this.prewarmPdf();
  }

  /** 打开分享面板时预先生成 PDF，碰一碰时可立即发送，避免对端等待。 */
  private prewarmPdf(): void {
    if (!this.shareAsPdf) {
      return;
    }
    this.ensurePdf().catch((err: Error) => {
      Logger.warn('DocumentDetailPage', `prewarm pdf failed: ${JSON.stringify(err)}`);
    });
  }

  /** 系统分享面板：可发给微信 / 邮件 / WPS 等其他应用，也包含“华为分享”附近设备。 */
  private async shareToApps(): Promise<void> {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    try {
      if (this.shareAsPdf) {
        const pdfPath: string = await this.ensurePdf();
        await ExportShareService.shareSandboxFile(context, pdfPath, `${this.doc.title}.pdf`, true,
          this.getFirstPagePath());
      } else {
        await ExportShareService.shareSandboxFile(context, this.getPagePath(page),
          `${this.doc.title}_P${this.currentPageIndex + 1}.jpg`, false);
      }
    } catch (err) {
      Logger.warn('DocumentDetailPage', `share failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: $r('app.string.share_panel_failed') });
    }
  }

  private async saveToFiles(): Promise<void> {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const safeTitle: string = this.doc.title.replace(/[\\/:*?"<>|]/g, '_');
    try {
      let ok: boolean = false;
      let savedName: string = '';
      if (this.shareAsPdf) {
        const pdfPath: string = await this.ensurePdf();
        savedName = `${safeTitle}.pdf`;
        ok = await ExportShareService.saveFileToUserDirectory(context, pdfPath, savedName, ['PDF文档(.pdf)|.pdf']);
      } else {
        savedName = `${safeTitle}_P${this.currentPageIndex + 1}.jpg`;
        ok = await ExportShareService.saveFileToUserDirectory(context, this.getPagePath(page), savedName,
          ['JPEG图片(.jpg)|.jpg']);
      }
      if (ok) {
        promptAction.showToast({ message: `已保存 ${savedName}` });
      }
    } catch (err) {
      Logger.warn('DocumentDetailPage', `save failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: '保存失败，请重试' });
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
      const docId: string = this.doc.id;
      const title: string = this.doc.title;
      const pageCount: number = this.doc.pages.length;
      const pdfPath: string = await this.ensurePdf();
      const param: PdfPreviewRouteParam = {
        docId: docId,
        pdfPath: pdfPath,
        title: title,
        pageCount: pageCount,
        fileSizeBytes: StorageService.getFileSize(pdfPath)
      };
      this.pageStack.pushPathByName(RouteName.PDF_PREVIEW, param);
    } catch (err) {
      Logger.error('DocumentDetailPage', `exportPdf failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: 'PDF 生成失败，请检查页面图片' });
    } finally {
      this.isExporting = false;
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

  @Builder
  private shareSheetBuilder() {
    Column({ space: 14 }) {
      Text($r('app.string.share_sheet_title'))
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')

      // 分享格式：碰一碰与系统分享共用
      Row({ space: 10 }) {
        this.formatChip($r('app.string.share_format_pdf'), true)
        this.formatChip($r('app.string.share_format_image'), false)
      }
      .width('100%')

      KnockShareCard({
        supported: this.knockSupported,
        preparing: this.shareAsPdf && this.pdfPreparing
      })

      Row({ space: 12 }) {
        Button($r('app.string.save_to_files'))
          .layoutWeight(1)
          .height(48)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_primary'))
          .backgroundColor($r('app.color.surface_card'))
          .border({ width: 0.8, color: $r('app.color.border_subtle') })
          .borderRadius(24)
          .enabled(!(this.shareAsPdf && this.pdfPreparing))
          .onClick(() => {
            this.saveToFiles();
          })

        Button($r('app.string.share_to_apps'))
          .layoutWeight(1)
          .height(48)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(24)
          .enabled(!(this.shareAsPdf && this.pdfPreparing))
          .onClick(() => {
            this.shareToApps();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
  }

  @Builder
  private formatChip(label: Resource, pdf: boolean) {
    Text(label)
      .fontSize(14)
      .fontWeight(this.shareAsPdf === pdf ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.shareAsPdf === pdf ? $r('app.color.brand_primary') : $r('app.color.ink_secondary'))
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .constraintSize({ minHeight: 44 })
      .borderRadius(22)
      .backgroundColor(this.shareAsPdf === pdf ? $r('app.color.brand_primary_soft') : $r('app.color.surface_card'))
      .border({
        width: this.shareAsPdf === pdf ? 1.2 : 0.6,
        color: this.shareAsPdf === pdf ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
      })
      .onClick(() => {
        this.shareAsPdf = pdf;
        this.prewarmPdf();
      })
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
        .bindSheet($$this.showRenameSheet, this.renameSheetBuilder(), {
          detents: [SheetSize.FIT_CONTENT],
          dragBar: true,
          backgroundColor: $r('app.color.surface_page')
        })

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

          // 碰一碰引导提示（点击打开分享面板）
          if (this.knockSupported) {
            Row() {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.phone'))
                  .fontSize(14)
                  .fontColor([$r('app.color.brand_primary')])
                Text($r('app.string.knock_hint_chip'))
                  .fontSize(12)
                  .fontColor($r('app.color.brand_primary'))
              }
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .constraintSize({ minHeight: 32 })
              .borderRadius(16)
              .backgroundColor($r('app.color.brand_primary_soft'))
              .accessibilityGroup(true)
              .onClick(() => {
                this.openShareSheet();
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ bottom: 8 })
            .backgroundColor($r('app.color.surface_page'))
          }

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
          this.barBtn('↗', '分享', () => {
            this.openShareSheet();
          })
          this.barBtn('🗑️', '删页', () => {
            this.deleteCurrentPage();
          })
        }
        .width('100%')
        .padding({ top: 8, bottom: Math.max(10, this.bottomInsetVp + 6) })
        .backgroundColor($r('app.color.surface_elevated'))
        .border({ width: { top: 0.5 }, color: $r('app.color.border_subtle') })
        .bindSheet($$this.showShareSheet, this.shareSheetBuilder(), {
          detents: [SheetSize.FIT_CONTENT],
          dragBar: true,
          backgroundColor: $r('app.color.surface_page')
        })
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.showAddPageSheet, this.addPageSheetBuilder(), {
        detents: [SheetSize.FIT_CONTENT],
        dragBar: true,
        backgroundColor: $r('app.color.surface_page')
      })
    }
    .hideTitleBar(true)
    .onShown(() => {
      this.registerKnock();
    })
    .onHidden(() => {
      this.unregisterKnock();
    })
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
