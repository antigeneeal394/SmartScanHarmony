import { common } from '@kit.AbilityKit';
import { AppConstants, RouteName, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import {
  BookSplitRouteParam,
  CropEnhanceRouteParam,
  DocumentDetailRouteParam,
  OcrResultRouteParam,
  PageAnnotateRouteParam,
  PdfCompressionLevel,
  PdfPreviewRouteParam,
  ScanDocument,
  ScanLaunchMode,
  ScanPage,
  SmartScanRouteParam,
  formatFileSize,
  getFilterLabel
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import {
  ExportShareService,
  GeneratedLongImageResult,
  GeneratedPdfResult
} from '../service/ExportShareService';
import { KnockSharePayload, KnockShareService } from '../service/KnockShareService';
import { StorageService } from '../service/StorageService';
import { KnockShareCard } from '../components/KnockShareCard';

/** 分享面板的导出格式：0 = PDF，1 = 当前页图片，2 = 多页拼接长图。 */
const SHARE_FMT_PDF: number = 0;
const SHARE_FMT_IMAGE: number = 1;
const SHARE_FMT_LONG: number = 2;

interface DetailSwiperItem {
  key: string;
  uri: string;
}

class DetailSwiperDataSource implements IDataSource {
  private items: DetailSwiperItem[] = [];
  private listeners: DataChangeListener[] = [];

  public totalCount(): number {
    return this.items.length;
  }

  public getData(index: number): DetailSwiperItem {
    return this.items[index];
  }

  public registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  public unregisterDataChangeListener(listener: DataChangeListener): void {
    const idx: number = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  public setItems(next: DetailSwiperItem[]): void {
    this.items = next;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }
}

/**
 * Multi-page document viewer with LazyForEach Swiper, reorder, add page, re-crop/filter,
 * annotate (sign/erase/mosaic), OCR, PDF export (with compression), long-image stitch export,
 * and knock/system share.
 */
@Component
export struct DocumentDetailPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;
  @StorageProp(StorageKey.WINDOW_HEIGHT_VP) windowHeightVp: number = 844;
  @StorageProp(StorageKey.DOCS_VERSION) @Watch('reloadDoc') docsVersion: number = 0;

  @Prop routeParam: DocumentDetailRouteParam = { docId: '' };
  @State doc: ScanDocument | null = null;
  @State currentPageIndex: number = 0;
  @State isExporting: boolean = false;
  @State showRenameSheet: boolean = false;
  @State renameInput: string = '';
  @State suggestedRenameTitle: string = '';
  @State showAddPageSheet: boolean = false;
  @State showShareSheet: boolean = false;
  @State shareFormat: number = SHARE_FMT_PDF;
  @State pdfCompression: PdfCompressionLevel = PdfCompressionLevel.HIGH;
  @State exportPreparing: boolean = false;
  @State activeExportSizeBytes: number = 0;
  @State knockSupported: boolean = false;
  @State pageVisible: boolean = true;

  private swiperDataSource: DetailSwiperDataSource = new DetailSwiperDataSource();
  private swiperController: SwiperController = new SwiperController();
  private knockOwnerId: string = '';
  private pdfTasks: Map<PdfCompressionLevel, Promise<string>> = new Map<PdfCompressionLevel, Promise<string>>();
  private pdfPathsByTier: Map<PdfCompressionLevel, string> = new Map<PdfCompressionLevel, string>();
  private longImagePath: string = '';
  private longImageTask: Promise<string> | null = null;
  private isPicking: boolean = false;
  private disposed: boolean = false;

  aboutToAppear(): void {
    this.disposed = false;
    this.reloadDoc();
    this.knockOwnerId = `detail_${this.routeParam.docId}`;
    this.knockSupported = KnockShareService.isSupported();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.pageVisible = false;
    this.unregisterKnock();
  }

  private reloadDoc(): void {
    const found: ScanDocument | null = DocumentRepository.getInstance().getDocumentById(this.routeParam.docId);
    this.doc = found;
    // 文档变更后清理非高清压缩缓存与长图缓存，确保分享始终是最新内容
    this.pdfPathsByTier.clear();
    this.longImagePath = '';
    const swiperItems: DetailSwiperItem[] = [];
    if (found !== null) {
      for (let i = 0; i < found.pages.length; i++) {
        const pg: ScanPage = found.pages[i];
        swiperItems.push({
          key: `${pg.id}_${pg.processedPath}`,
          uri: this.getImageUri(pg)
        });
      }
      if (found.pdfPath.length > 0 && KnockShareService.fileExists(found.pdfPath)) {
        this.pdfPathsByTier.set(PdfCompressionLevel.HIGH, found.pdfPath);
      }
      if (this.currentPageIndex >= found.pages.length) {
        this.currentPageIndex = Math.max(0, found.pages.length - 1);
      }
      if (found.pages.length < 2 && this.shareFormat === SHARE_FMT_LONG) {
        this.shareFormat = SHARE_FMT_PDF;
      }
    }
    this.swiperDataSource.setItems(swiperItems);
  }

  // ---------------- 碰一碰与统一分享 ----------------

  /** 页面可见时注册；隐藏 / 销毁时解除（Share Kit 要求仅在可分享界面监听）。 */
  private registerKnock(): void {
    if (!this.knockSupported) {
      return;
    }
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      return;
    }
    KnockShareService.getInstance().register(context, this.knockOwnerId, this.provideKnockPayload, this.onKnockResult);
  }

  private unregisterKnock(): void {
    KnockShareService.getInstance().unregister(this.knockOwnerId);
  }

  private provideKnockPayload = async (): Promise<KnockSharePayload | null> => {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return null;
    }
    if (this.shareFormat === SHARE_FMT_IMAGE) {
      const imagePath: string = this.getPagePath(page);
      return { filePath: imagePath, isPdf: false, thumbnailPath: imagePath };
    }
    if (this.shareFormat === SHARE_FMT_LONG && this.doc.pages.length >= 2) {
      const longPath: string = await this.ensureLongImage();
      return { filePath: longPath, isPdf: false, thumbnailPath: this.getFirstPagePath() };
    }
    const pdfPath: string = await this.ensurePdf(this.pdfCompression);
    return { filePath: pdfPath, isPdf: true, thumbnailPath: this.getFirstPagePath() };
  };

  private onKnockResult = (success: boolean): void => {
    UiFeedback.showToast(
      this.getUIContext(),
      success ? $r('app.string.knock_sent_toast') : $r('app.string.knock_failed_toast')
    );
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

  private async ensurePdf(level: PdfCompressionLevel): Promise<string> {
    if (this.doc === null || this.doc.pages.length === 0) {
      throw new Error('no pages');
    }
    const cached: string | undefined = this.pdfPathsByTier.get(level);
    if (cached !== undefined && KnockShareService.fileExists(cached)) {
      if (this.shareFormat === SHARE_FMT_PDF && this.pdfCompression === level) {
        this.activeExportSizeBytes = StorageService.getFileSize(cached);
      }
      return cached;
    }
    const existingTask: Promise<string> | undefined = this.pdfTasks.get(level);
    if (existingTask !== undefined) {
      return existingTask;
    }
    this.exportPreparing = true;
    const task: Promise<string> = this.generateAndCachePdf(this.doc.id, level);
    this.pdfTasks.set(level, task);
    try {
      const outPath: string = await task;
      this.pdfPathsByTier.set(level, outPath);
      if (this.shareFormat === SHARE_FMT_PDF && this.pdfCompression === level) {
        this.activeExportSizeBytes = StorageService.getFileSize(outPath);
      }
      return outPath;
    } finally {
      this.pdfTasks.delete(level);
      this.exportPreparing = this.pdfTasks.size > 0 || this.longImageTask !== null;
    }
  }

  private async generateAndCachePdf(docId: string, level: PdfCompressionLevel): Promise<string> {
    const repo: DocumentRepository = DocumentRepository.getInstance();
    const latest: ScanDocument | null = repo.getDocumentById(docId);
    if (latest === null) {
      throw new Error('document not found');
    }
    const result: GeneratedPdfResult = await ExportShareService.generateDocumentPdf(latest, repo.getSettings(), level);
    if (level === PdfCompressionLevel.HIGH) {
      await repo.setDocumentPdfPath(docId, result.pdfPath);
    }
    return result.pdfPath;
  }

  private async ensureLongImage(): Promise<string> {
    if (this.doc === null || this.doc.pages.length === 0) {
      throw new Error('no pages');
    }
    if (this.longImagePath.length > 0 && KnockShareService.fileExists(this.longImagePath)) {
      if (this.shareFormat === SHARE_FMT_LONG) {
        this.activeExportSizeBytes = StorageService.getFileSize(this.longImagePath);
      }
      return this.longImagePath;
    }
    if (this.longImageTask !== null) {
      return this.longImageTask;
    }
    this.exportPreparing = true;
    const docSnap: ScanDocument = this.doc;
    const quality: number = DocumentRepository.getInstance().getSettings().jpegQuality;
    const task: Promise<string> = ExportShareService.generateLongImage(docSnap, quality)
      .then((res: GeneratedLongImageResult) => res.imagePath);
    this.longImageTask = task;
    try {
      const outPath: string = await task;
      this.longImagePath = outPath;
      if (this.shareFormat === SHARE_FMT_LONG) {
        this.activeExportSizeBytes = StorageService.getFileSize(outPath);
      }
      return outPath;
    } finally {
      this.longImageTask = null;
      this.exportPreparing = this.pdfTasks.size > 0;
    }
  }

  private openShareSheet(): void {
    if (this.doc === null || this.doc.pages.length === 0) {
      return;
    }
    this.showShareSheet = true;
    this.prewarmActiveExport();
  }

  /** 打开分享面板或切换格式/压缩档位时预生成，碰一碰可即时发送。 */
  private prewarmActiveExport(): void {
    if (this.shareFormat === SHARE_FMT_PDF) {
      this.activeExportSizeBytes = 0;
      this.ensurePdf(this.pdfCompression).catch((err: Error) => {
        Logger.warn('DocumentDetailPage', `prewarm pdf failed: ${JSON.stringify(err)}`);
      });
    } else if (this.shareFormat === SHARE_FMT_LONG && this.doc !== null && this.doc.pages.length >= 2) {
      this.activeExportSizeBytes = 0;
      this.ensureLongImage().catch((err: Error) => {
        Logger.warn('DocumentDetailPage', `prewarm long image failed: ${JSON.stringify(err)}`);
      });
    } else {
      const page: ScanPage | null = this.getCurrentPage();
      this.activeExportSizeBytes = page !== null ? StorageService.getFileSize(this.getPagePath(page)) : 0;
    }
  }

  private async shareToApps(): Promise<void> {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      UiFeedback.showToast(this.getUIContext(), '无法获取页面上下文');
      return;
    }
    try {
      if (this.shareFormat === SHARE_FMT_PDF) {
        const pdfPath: string = await this.ensurePdf(this.pdfCompression);
        await ExportShareService.shareSandboxFile(context, pdfPath, `${this.doc.title}.pdf`, true,
          this.getFirstPagePath());
      } else if (this.shareFormat === SHARE_FMT_LONG && this.doc.pages.length >= 2) {
        const longPath: string = await this.ensureLongImage();
        await ExportShareService.shareSandboxFile(context, longPath, `${this.doc.title}_长图.jpg`, false,
          this.getFirstPagePath());
      } else {
        await ExportShareService.shareSandboxFile(context, this.getPagePath(page),
          `${this.doc.title}_P${this.currentPageIndex + 1}.jpg`, false);
      }
    } catch (err) {
      Logger.warn('DocumentDetailPage', `share failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), $r('app.string.share_panel_failed'));
    }
  }

  private async saveToFiles(): Promise<void> {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      UiFeedback.showToast(this.getUIContext(), '无法获取页面上下文');
      return;
    }
    const safeTitle: string = this.doc.title.replace(/[\\/:*?"<>|]/g, '_');
    try {
      let ok: boolean = false;
      let savedName: string = '';
      if (this.shareFormat === SHARE_FMT_PDF) {
        const pdfPath: string = await this.ensurePdf(this.pdfCompression);
        savedName = `${safeTitle}.pdf`;
        ok = await ExportShareService.saveFileToUserDirectory(context, pdfPath, savedName, ['PDF文档(.pdf)|.pdf']);
      } else if (this.shareFormat === SHARE_FMT_LONG && this.doc.pages.length >= 2) {
        const longPath: string = await this.ensureLongImage();
        savedName = `${safeTitle}_长图.jpg`;
        ok = await ExportShareService.saveFileToUserDirectory(context, longPath, savedName, ['JPEG图片(.jpg)|.jpg']);
      } else {
        savedName = `${safeTitle}_P${this.currentPageIndex + 1}.jpg`;
        ok = await ExportShareService.saveFileToUserDirectory(context, this.getPagePath(page), savedName,
          ['JPEG图片(.jpg)|.jpg']);
      }
      if (ok) {
        UiFeedback.showToast(this.getUIContext(), `已保存 ${savedName}`);
      }
    } catch (err) {
      Logger.warn('DocumentDetailPage', `save failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '保存失败，请重试');
    }
  }

  // ---------------- 页面操作 ----------------

  private getImageUri(page: ScanPage): string {
    return UiFeedback.toSafeFileUri(this.getPagePath(page));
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

  private openAnnotate(): void {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const param: PageAnnotateRouteParam = {
      docId: this.doc.id,
      pageId: page.id,
      imagePath: this.getPagePath(page)
    };
    this.pageStack.pushPathByName(RouteName.PAGE_ANNOTATE, param);
  }

  private openOcr(): void {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const param: OcrResultRouteParam = {
      docId: this.doc.id,
      pageId: page.id,
      imagePath: this.getPagePath(page)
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
      const pdfPath: string = await this.ensurePdf(PdfCompressionLevel.HIGH);
      if (this.disposed) {
        return;
      }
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
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), 'PDF 生成失败，请检查页面图片');
      }
    } finally {
      if (!this.disposed) {
        this.isExporting = false;
      }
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
    UiFeedback.showToast(this.getUIContext(), `已移动至第 ${target + 1} 页`);
  }

  /** 破坏性操作二次确认（HarmonyOS 设计规范：删除确认防误触）。 */
  private confirmDeleteCurrentPage(): void {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const isLastPage: boolean = this.doc.pages.length <= 1;
    UiFeedback.showConfirmDialog(
      this.getUIContext(),
      isLastPage ? '删除最后一页？' : '删除当前页面？',
      isLastPage
        ? '删除最后一页后，整份文档也将被一并移除，无法撤销。'
        : `将永久删除第 ${this.currentPageIndex + 1} 页，无法撤销。`,
      '取消',
      '删除',
      true,
      () => {
        this.deleteCurrentPage();
      }
    );
  }

  private async deleteCurrentPage(): Promise<void> {
    const page: ScanPage | null = this.getCurrentPage();
    if (this.doc === null || page === null) {
      return;
    }
    const docId: string = this.doc.id;
    await DocumentRepository.getInstance().deletePage(docId, page.id);
    UiFeedback.showToast(this.getUIContext(), '已删除该页');
    const latest: ScanDocument | null = DocumentRepository.getInstance().getDocumentById(docId);
    if (latest !== null && latest.pages.length === 0) {
      await DocumentRepository.getInstance().deleteDocument(docId);
      this.pageStack.pop();
    }
  }

  private async addFromGallery(): Promise<void> {
    this.showAddPageSheet = false;
    if (this.doc === null || this.isPicking) {
      return;
    }
    this.isPicking = true;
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
      Logger.warn('DocumentDetailPage', `addFromGallery cancelled/failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '未选择图片');
    } finally {
      this.isPicking = false;
    }
  }

  private async addFromBookSplit(): Promise<void> {
    this.showAddPageSheet = false;
    if (this.doc === null || this.isPicking) {
      return;
    }
    this.isPicking = true;
    try {
      const paths: string[] = await ExportShareService.pickImagesFromGallery();
      if (paths.length === 0) {
        return;
      }
      const param: BookSplitRouteParam = {
        imagePaths: paths,
        targetDocId: this.doc.id
      };
      this.pageStack.pushPathByName(RouteName.BOOK_SPLIT, param);
    } catch (err) {
      Logger.warn('DocumentDetailPage', `addFromBookSplit cancelled/failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '未选择图片');
    } finally {
      this.isPicking = false;
    }
  }

  // ---------------- 半模态面板 Builders ----------------

  @Builder
  private addPageSheetBuilder() {
    Scroll() {
      Column({ space: 10 }) {
        Text('添加新页面')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')

        this.addOptionRow($r('sys.symbol.camera'), 'AI 拍照连拍添加', Color.White, $r('app.color.brand_primary'), () => {
          this.showAddPageSheet = false;
          if (this.doc !== null) {
            const param: SmartScanRouteParam = {
              mode: ScanLaunchMode.DOCUMENT,
              targetDocId: this.doc.id
            };
            this.pageStack.pushPathByName(RouteName.SMART_SCAN, param);
          }
        })

        this.addOptionRow($r('sys.symbol.picture'), '从相册导入并裁剪', $r('app.color.ink_primary'), $r('app.color.surface_card'), () => {
          this.addFromGallery();
        })

        this.addOptionRow($r('sys.symbol.rectangle_split_2x1'), '书页对开拆分添加', $r('app.color.ink_primary'), $r('app.color.surface_card'), () => {
          this.addFromBookSplit();
        })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
    }
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  private addOptionRow(icon: Resource, label: string, fg: ResourceColor, bg: ResourceColor, onTap: () => void) {
    Row({ space: 10 }) {
      SymbolGlyph(icon)
        .fontSize(18)
        .fontColor([fg])
      Text(label)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(fg)
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(14)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(bg)
    .clickEffect(AppMotion.CLICK_CARD)
    .accessibilityText(label)
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  private renameSheetBuilder() {
    Scroll() {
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

        // 智能标题推荐（当文档已有 OCR 识别结果时展示）
        if (this.suggestedRenameTitle.length > 0 && this.suggestedRenameTitle !== this.renameInput.trim()) {
          Row({ space: 8 }) {
            Text('推荐：')
              .fontSize(12)
              .fontColor($r('app.color.ink_tertiary'))
            Text(this.suggestedRenameTitle)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .constraintSize({ minHeight: 40 })
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(10)
          .backgroundColor($r('app.color.brand_primary_soft'))
          .clickEffect(AppMotion.CLICK_CHIP)
          .onClick(() => {
            this.renameInput = this.suggestedRenameTitle;
          })
        }

        Button('确认保存')
          .width('100%')
          .constraintSize({ minHeight: 44 })
          .padding({ top: 8, bottom: 8 })
          .fontColor(Color.White)
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(22)
          .clickEffect(AppMotion.CLICK_BTN)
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
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  private shareSheetBuilder() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Text($r('app.string.share_sheet_title'))
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
          Blank()
          if (this.exportPreparing) {
            Text(this.shareFormat === SHARE_FMT_LONG ? $r('app.string.share_preparing_long') : $r('app.string.knock_status_preparing'))
              .fontSize(12)
              .fontColor($r('app.color.warning'))
          } else if (this.activeExportSizeBytes > 0) {
            Text(formatFileSize(this.activeExportSizeBytes))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
          }
        }
        .width('100%')

        // 导出格式：PDF / 当前页 / 多页拼长图（≥2 页时出现，单页无冗余项）
        Row({ space: 8 }) {
          this.formatChip($r('app.string.share_format_pdf'), SHARE_FMT_PDF)
          this.formatChip($r('app.string.share_format_image'), SHARE_FMT_IMAGE)
          if (this.doc !== null && this.doc.pages.length >= 2) {
            this.formatChip($r('app.string.share_format_long_image'), SHARE_FMT_LONG)
          }
        }
        .width('100%')

        // PDF 体积压缩 3 档选择（高清 / 标准 / 小体积）
        if (this.shareFormat === SHARE_FMT_PDF) {
          Row({ space: 8 }) {
            Text($r('app.string.share_compress_label'))
              .fontSize(12)
              .fontColor($r('app.color.ink_tertiary'))
              .maxLines(1)
              .flexShrink(0)
            this.compressChip($r('app.string.share_compress_high'), PdfCompressionLevel.HIGH)
            this.compressChip($r('app.string.share_compress_standard'), PdfCompressionLevel.STANDARD)
            this.compressChip($r('app.string.share_compress_compact'), PdfCompressionLevel.COMPACT)
          }
          .width('100%')
          .transition(AppMotion.panelTransition())
        }

        KnockShareCard({
          supported: this.knockSupported,
          preparing: this.exportPreparing,
          active: this.showShareSheet && this.pageVisible
        })

        Row({ space: 12 }) {
          Button($r('app.string.save_to_files'))
            .layoutWeight(1)
            .constraintSize({ minHeight: 48 })
            .padding({ top: 8, bottom: 8 })
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink_primary'))
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.8, color: $r('app.color.border_subtle') })
            .borderRadius(24)
            .enabled(!this.exportPreparing)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.saveToFiles();
            })

          Button($r('app.string.share_to_apps'))
            .layoutWeight(1)
            .constraintSize({ minHeight: 48 })
            .padding({ top: 8, bottom: 8 })
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.brand_primary'))
            .borderRadius(24)
            .enabled(!this.exportPreparing)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.shareToApps();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
    }
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  private formatChip(label: Resource, fmt: number) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.shareFormat === fmt ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.shareFormat === fmt ? $r('app.color.brand_primary') : $r('app.color.ink_secondary'))
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: 6, right: 6 })
      .layoutWeight(1)
      .constraintSize({ minHeight: 40 })
      .borderRadius(20)
      .backgroundColor(this.shareFormat === fmt ? $r('app.color.brand_primary_soft') : $r('app.color.surface_card'))
      .border({
        width: this.shareFormat === fmt ? 1.2 : 0.6,
        color: this.shareFormat === fmt ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
      })
      .animation({ duration: 160, curve: Curve.EaseOut })
      .clickEffect(AppMotion.CLICK_CHIP)
      .onClick(() => {
        if (this.shareFormat !== fmt) {
          this.getUIContext().animateTo({ curve: AppMotion.snappySpring() }, () => {
            this.shareFormat = fmt;
          });
          this.prewarmActiveExport();
        }
      })
  }

  @Builder
  private compressChip(label: Resource, level: PdfCompressionLevel) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.pdfCompression === level ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.pdfCompression === level ? $r('app.color.brand_primary') : $r('app.color.ink_secondary'))
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: 6, right: 6 })
      .layoutWeight(1)
      .constraintSize({ minHeight: 40 })
      .borderRadius(20)
      .backgroundColor(this.pdfCompression === level ? $r('app.color.brand_primary_soft') : $r('app.color.surface_input'))
      .animation({ duration: 160, curve: Curve.EaseOut })
      .clickEffect(AppMotion.CLICK_CHIP)
      .onClick(() => {
        if (this.pdfCompression !== level) {
          this.pdfCompression = level;
          this.prewarmActiveExport();
        }
      })
  }

  build() {
    NavDestination() {
      Column() {
        // Header（绑定重命名面板）
        Row({ space: 6 }) {
          Row() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(22)
              .fontColor([$r('app.color.ink_primary')])
          }
          .width(40)
          .height(40)
          .borderRadius(20)
          .justifyContent(FlexAlign.Center)
          .clickEffect(AppMotion.CLICK_BTN)
          .accessibilityText('返回')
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
            if (this.doc !== null && this.getCurrentPage() !== null) {
              Text(`第 ${this.currentPageIndex + 1} / ${this.doc.pages.length} 页 · ${this.getCurrentFilterLabel()}`)
                .fontSize(11)
                .fontColor($r('app.color.ink_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Start)
          .clickEffect(AppMotion.CLICK_CHIP)
          .accessibilityText('点击重命名文档')
          .onClick(() => {
            if (this.doc !== null) {
              this.renameInput = this.doc.title;
              this.suggestedRenameTitle = DocumentRepository.getInstance().getSuggestedTitleForDocument(this.doc.id);
              this.showRenameSheet = true;
            }
          })

          Button(this.isExporting ? '生成中...' : '导出PDF')
            .height(40)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.badge_pdf'))
            .borderRadius(20)
            .flexShrink(0)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.exportPdf();
            })
        }
        .width('100%')
        .padding({
          left: Math.max(6, this.leftInsetVp + 6),
          right: Math.max(14, this.rightInsetVp + 14),
          top: Math.max(10, this.topInsetVp + 6),
          bottom: 10
        })
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.border_subtle') })
        .bindSheet($$this.showRenameSheet, this.renameSheetBuilder(), {
          detents: [SheetSize.FIT_CONTENT],
          dragBar: true,
          backgroundColor: $r('app.color.surface_page')
        })

        // Main page viewer（LazyForEach + cachedCount + 物理弹簧翻页曲线 + sourceSize 限幅解码，滑动零掉帧）
        if (this.doc !== null && this.doc.pages.length > 0) {
          Swiper(this.swiperController) {
            LazyForEach(this.swiperDataSource, (item: DetailSwiperItem) => {
              Stack() {
                Image(item.uri)
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
                  .sourceSize({ width: 1200, height: 1600 })
                  .interpolation(ImageInterpolation.Medium)
                  .draggable(false)
                  .padding(this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 6 : 14)
              }
              .width('100%')
              .height('100%')
            }, (item: DetailSwiperItem) => item.key)
          }
          .index(this.currentPageIndex)
          .cachedCount(2)
          .curve(AppMotion.pageSpring())
          .indicator(false)
          .loop(false)
          .onChange((idx: number) => {
            this.currentPageIndex = idx;
          })
          .layoutWeight(1)
          .width('100%')
          .padding({ left: this.leftInsetVp, right: this.rightInsetVp })
          .backgroundColor($r('app.color.surface_page'))

          // 碰一碰引导提示（矮横屏隐藏引导条以保留文档预览空间，碰一碰仍保持监听并可在分享面板查看）
          if (this.knockSupported && this.windowHeightVp >= AppConstants.COMPACT_HEIGHT_VP) {
            Row() {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.phone'))
                  .fontSize(14)
                  .fontColor([$r('app.color.brand_primary')])
                Text($r('app.string.knock_hint_chip'))
                  .fontSize(12)
                  .fontColor($r('app.color.brand_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .constraintSize({ minHeight: 40 })
              .borderRadius(20)
              .backgroundColor($r('app.color.brand_primary_soft'))
              .clickEffect(AppMotion.CLICK_CHIP)
              .accessibilityGroup(true)
              .onClick(() => {
                this.openShareSheet();
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ left: Math.max(12, this.leftInsetVp + 12), right: Math.max(12, this.rightInsetVp + 12), bottom: 8 })
            .backgroundColor($r('app.color.surface_page'))
          }

          // Thumbnail strip + page reorder + add page ("+")
          Row({ space: 10 }) {
            Scroll() {
              Row({ space: 8 }) {
                ForEach(this.doc.pages, (page: ScanPage, idx: number) => {
                  Stack({ alignContent: Alignment.BottomEnd }) {
                    Image(this.getImageUri(page))
                      .width(this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 36 : 46)
                      .height(this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 46 : 60)
                      .borderRadius(6)
                      .objectFit(ImageFit.Cover)
                      .sourceSize({ width: 92, height: 120 })
                      .interpolation(ImageInterpolation.Medium)
                      .draggable(false)
                    Text(`${idx + 1}`)
                      .fontSize(10)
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
                  .animation({ duration: 150, curve: Curve.EaseOut })
                  .clickEffect(AppMotion.CLICK_CARD)
                  .onClick(() => {
                    this.currentPageIndex = idx;
                    this.swiperController.changeIndex(idx, true);
                  })
                }, (page: ScanPage, idx: number) => `${page.id}_${idx}_${page.processedPath}`)

                // 唯一加页入口，避免与底部工具栏重复
                Column() {
                  SymbolGlyph($r('sys.symbol.plus'))
                    .fontSize(20)
                    .fontColor([$r('app.color.brand_primary')])
                }
                .width(this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 36 : 46)
                .height(this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 46 : 60)
                .borderRadius(7)
                .justifyContent(FlexAlign.Center)
                .backgroundColor($r('app.color.brand_primary_soft'))
                .clickEffect(AppMotion.CLICK_BTN)
                .accessibilityText('添加新页面')
                .onClick(() => {
                  this.showAddPageSheet = true;
                })
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .layoutWeight(1)

            if (this.doc.pages.length > 1) {
              Column({ space: this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 2 : 6 }) {
                Row() {
                  SymbolGlyph($r('sys.symbol.chevron_left'))
                    .fontSize(14)
                    .fontColor([this.currentPageIndex > 0 ? $r('app.color.ink_primary') : $r('app.color.ink_tertiary')])
                }
                .width(36)
                .height(this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 24 : 36)
                .justifyContent(FlexAlign.Center)
                .responseRegion({ x: -2, y: -4, width: 40, height: 40 })
                .clickEffect(AppMotion.CLICK_BTN)
                .accessibilityText('前移一页')
                .onClick(() => {
                  this.moveCurrentPage(-1);
                })

                Row() {
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(14)
                    .fontColor([this.currentPageIndex < this.doc.pages.length - 1 ? $r('app.color.ink_primary') : $r('app.color.ink_tertiary')])
                }
                .width(36)
                .height(this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 24 : 36)
                .justifyContent(FlexAlign.Center)
                .responseRegion({ x: -2, y: -4, width: 40, height: 40 })
                .clickEffect(AppMotion.CLICK_BTN)
                .accessibilityText('后移一页')
                .onClick(() => {
                  this.moveCurrentPage(1);
                })
              }
            }
          }
          .width('100%')
          .padding({
            left: Math.max(14, this.leftInsetVp + 14),
            right: Math.max(12, this.rightInsetVp + 12),
            top: this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 4 : 8,
            bottom: this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 4 : 8
          })
          .backgroundColor($r('app.color.surface_card'))
          .border({ width: { top: 0.5 }, color: $r('app.color.border_subtle') })
        }

        // Bottom action toolbar：5 个零冗余核心操作（平板居中限幅，绑定分享面板）
        Row() {
          Row() {
            this.barBtn($r('sys.symbol.ai_edit'), $r('app.string.action_crop_filter'), $r('app.color.ink_primary'), () => {
              this.openRecrop();
            })
            this.barBtn($r('sys.symbol.square_and_pencil'), $r('app.string.action_annotate'), $r('app.color.ink_primary'), () => {
              this.openAnnotate();
            })
            this.barBtn($r('sys.symbol.doc_plaintext'), $r('app.string.action_ocr'), $r('app.color.ink_primary'), () => {
              this.openOcr();
            })
            this.barBtn($r('sys.symbol.share'), $r('app.string.share_action'), $r('app.color.brand_primary'), () => {
              this.openShareSheet();
            })
            this.barBtn($r('sys.symbol.trash'), $r('app.string.action_delete_page'), $r('app.color.danger'), () => {
              this.confirmDeleteCurrentPage();
            })
          }
          .width('100%')
          .constraintSize({ maxWidth: 680 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({
          left: this.leftInsetVp,
          right: this.rightInsetVp,
          top: 6,
          bottom: Math.max(10, this.bottomInsetVp + 6)
        })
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
    .onBackPressed(() => this.isExporting)
    .onShown(() => {
      this.pageVisible = true;
      this.registerKnock();
    })
    .onHidden(() => {
      this.pageVisible = false;
      this.unregisterKnock();
    })
  }

  @Builder
  private barBtn(icon: Resource, label: Resource, tint: ResourceColor, onTap: () => void) {
    Column({ space: 3 }) {
      SymbolGlyph(icon)
        .fontSize(20)
        .fontColor([tint])
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.ink_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .constraintSize({ minHeight: 48 })
    .justifyContent(FlexAlign.Center)
    .padding({ left: 2, right: 2, top: 4, bottom: 4 })
    .clickEffect(AppMotion.CLICK_BTN)
    .accessibilityText(label)
    .onClick(() => {
      onTap();
    })
  }
}
