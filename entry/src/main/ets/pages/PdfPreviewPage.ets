import { common } from '@kit.AbilityKit';
import { StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import {
  PdfCompressionLevel,
  PdfPreviewRouteParam,
  ScanDocument,
  ScanPage,
  formatFileSize,
  getCompressionLabel
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ExportShareService, GeneratedPdfResult } from '../service/ExportShareService';
import { KnockSharePayload, KnockShareService } from '../service/KnockShareService';
import { KnockShareCard } from '../components/KnockShareCard';

interface PdfPreviewPageItem {
  id: string;
  index: number;
  uri: string;
}

class PdfPreviewPageDataSource implements IDataSource {
  private items: PdfPreviewPageItem[] = [];
  private listeners: DataChangeListener[] = [];

  public totalCount(): number {
    return this.items.length;
  }

  public getData(index: number): PdfPreviewPageItem {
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

  public setItems(next: PdfPreviewPageItem[]): void {
    this.items = next;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }
}

/**
 * Generated PDF summary, 3-tier size compression (高清 / 标准 / 小体积),
 * on-demand LazyForEach page preview, knock-to-share, save-to-public-folder, and Share Kit panel.
 */
@Component
export struct PdfPreviewPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;
  @StorageProp(StorageKey.WINDOW_HEIGHT_VP) windowHeightVp: number = 844;
  @Prop routeParam: PdfPreviewRouteParam = {
    docId: '',
    pdfPath: '',
    title: '',
    pageCount: 0,
    fileSizeBytes: 0
  };
  @State doc: ScanDocument | null = null;
  @State pagePreviewCount: number = 0;
  @State pageSizeText: string = 'A4';
  @State knockSupported: boolean = false;
  @State pageVisible: boolean = true;
  @State activePdfPath: string = '';
  @State activeFileSizeBytes: number = 0;
  @State compression: PdfCompressionLevel = PdfCompressionLevel.HIGH;
  @State isRebuilding: boolean = false;
  private pageDataSource: PdfPreviewPageDataSource = new PdfPreviewPageDataSource();
  private knockOwnerId: string = '';
  private cachedPaths: Map<PdfCompressionLevel, string> = new Map<PdfCompressionLevel, string>();
  private cachedSizes: Map<PdfCompressionLevel, number> = new Map<PdfCompressionLevel, number>();
  private disposed: boolean = false;

  aboutToAppear(): void {
    this.disposed = false;
    const repo: DocumentRepository = DocumentRepository.getInstance();
    this.doc = repo.getDocumentById(this.routeParam.docId);
    this.pageSizeText = repo.getSettings().pageSize;
    this.activePdfPath = this.routeParam.pdfPath;
    this.activeFileSizeBytes = this.routeParam.fileSizeBytes;
    this.cachedPaths.set(PdfCompressionLevel.HIGH, this.routeParam.pdfPath);
    this.cachedSizes.set(PdfCompressionLevel.HIGH, this.routeParam.fileSizeBytes);
    this.knockSupported = KnockShareService.isSupported();
    this.knockOwnerId = `pdf_${this.routeParam.docId}_${this.routeParam.pdfPath}`;
    this.rebuildPreviewItems();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.pageVisible = false;
    KnockShareService.getInstance().unregister(this.knockOwnerId);
  }

  private rebuildPreviewItems(): void {
    const items: PdfPreviewPageItem[] = [];
    if (this.doc !== null) {
      for (let i = 0; i < this.doc.pages.length; i++) {
        const page: ScanPage = this.doc.pages[i];
        const raw: string = page.processedPath.length > 0 ? page.processedPath : page.originalPath;
        items.push({
          id: `${page.id}_${i}`,
          index: i,
          uri: UiFeedback.toSafeFileUri(raw)
        });
      }
    }
    this.pageDataSource.setItems(items);
    this.pagePreviewCount = items.length;
  }

  /** 页面可见时注册碰一碰：直接发送当前清晰度对应的 PDF。 */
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

  private provideKnockPayload = async (): Promise<KnockSharePayload | null> => {
    if (!KnockShareService.fileExists(this.activePdfPath)) {
      return null;
    }
    return { filePath: this.activePdfPath, isPdf: true, thumbnailPath: this.getFirstPagePath() };
  };

  private onKnockResult = (success: boolean): void => {
    UiFeedback.showToast(
      this.getUIContext(),
      success ? $r('app.string.knock_sent_toast') : $r('app.string.knock_failed_toast')
    );
  };

  private getFirstPagePath(): string {
    if (this.doc === null || this.doc.pages.length === 0) {
      return '';
    }
    const first: ScanPage = this.doc.pages[0];
    return first.processedPath.length > 0 ? first.processedPath : first.originalPath;
  }

  private async switchCompression(level: PdfCompressionLevel): Promise<void> {
    if (this.compression === level || this.isRebuilding || this.doc === null) {
      return;
    }
    this.compression = level;
    const cachedPath: string | undefined = this.cachedPaths.get(level);
    const cachedSize: number | undefined = this.cachedSizes.get(level);
    if (cachedPath !== undefined && cachedSize !== undefined && KnockShareService.fileExists(cachedPath)) {
      this.activePdfPath = cachedPath;
      this.activeFileSizeBytes = cachedSize;
      return;
    }
    this.isRebuilding = true;
    try {
      const repo: DocumentRepository = DocumentRepository.getInstance();
      const result: GeneratedPdfResult = await ExportShareService.generateDocumentPdf(this.doc, repo.getSettings(), level);
      if (this.disposed) {
        return;
      }
      this.cachedPaths.set(level, result.pdfPath);
      this.cachedSizes.set(level, result.fileSizeBytes);
      if (this.compression === level) {
        this.activePdfPath = result.pdfPath;
        this.activeFileSizeBytes = result.fileSizeBytes;
      }
      UiFeedback.showToast(
        this.getUIContext(),
        `已切换为${getCompressionLabel(level)}（${formatFileSize(result.fileSizeBytes)}）`
      );
    } catch (err) {
      Logger.error('PdfPreviewPage', `recompress failed: ${JSON.stringify(err)}`);
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '压缩生成失败，请重试');
      }
    } finally {
      if (!this.disposed) {
        this.isRebuilding = false;
      }
    }
  }

  private async savePdf(): Promise<void> {
    if (this.isRebuilding || this.activePdfPath.length === 0) {
      return;
    }
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      UiFeedback.showToast(this.getUIContext(), '无法获取页面上下文');
      return;
    }
    const safeName: string = `${this.routeParam.title.replace(/[\\/:*?"<>|]/g, '_')}.pdf`;
    try {
      const ok: boolean = await ExportShareService.saveFileToUserDirectory(
        context,
        this.activePdfPath,
        safeName,
        ['PDF文档(.pdf)|.pdf']
      );
      if (ok) {
        UiFeedback.showToast(this.getUIContext(), `已保存 ${safeName}`);
      }
    } catch (err) {
      Logger.warn('PdfPreviewPage', `savePdf failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '保存 PDF 失败');
    }
  }

  private async sharePdf(): Promise<void> {
    if (this.isRebuilding || this.activePdfPath.length === 0) {
      return;
    }
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      UiFeedback.showToast(this.getUIContext(), '无法获取页面上下文');
      return;
    }
    try {
      await ExportShareService.shareSandboxFile(
        context,
        this.activePdfPath,
        `${this.routeParam.title}.pdf`,
        true,
        this.getFirstPagePath()
      );
    } catch (err) {
      Logger.warn('PdfPreviewPage', `sharePdf failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), $r('app.string.share_panel_failed'));
    }
  }

  @Builder
  private compressionChip(label: Resource, level: PdfCompressionLevel) {
    Text(label)
      .fontSize(13)
      .fontWeight(this.compression === level ? FontWeight.Bold : FontWeight.Regular)
      .fontColor(this.compression === level ? $r('app.color.brand_primary') : $r('app.color.ink_secondary'))
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: 6, right: 6 })
      .layoutWeight(1)
      .constraintSize({ minHeight: 40 })
      .borderRadius(20)
      .backgroundColor(this.compression === level ? $r('app.color.brand_primary_soft') : $r('app.color.surface_input'))
      .border({
        width: this.compression === level ? 1.2 : 0.5,
        color: this.compression === level ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
      })
      .animation({ duration: 160, curve: Curve.EaseOut })
      .clickEffect(AppMotion.CLICK_CHIP)
      .onClick(() => {
        this.switchCompression(level);
      })
  }

  build() {
    NavDestination() {
      Column() {
        Row({ space: 8 }) {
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

          Text('PDF 导出预览')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .padding({
          left: Math.max(8, this.leftInsetVp + 8),
          right: Math.max(14, this.rightInsetVp + 14),
          top: Math.max(10, this.topInsetVp + 6),
          bottom: 10
        })
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.border_subtle') })

        // 统一 List + LazyForEach + cachedCount(2) 按需加载多页预览图，平板居中限幅 840vp
        List({ space: 14 }) {
          ListItem() {
            // PDF Summary Card
            Column({ space: 12 }) {
              Row({ space: 14 }) {
                Column() {
                  Text('PDF')
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color.White)
                }
                .width(54)
                .height(66)
                .borderRadius(10)
                .justifyContent(FlexAlign.Center)
                .backgroundColor($r('app.color.badge_pdf'))

                Column({ space: 5 }) {
                  Text(`${this.routeParam.title}.pdf`)
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.ink_primary'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(
                    this.isRebuilding
                      ? '正在按所选清晰度重新生成 PDF…'
                      : `共 ${this.routeParam.pageCount} 页 · ${formatFileSize(this.activeFileSizeBytes)} · ${getCompressionLabel(this.compression)}`
                  )
                    .fontSize(13)
                    .fontColor(this.isRebuilding ? $r('app.color.warning') : $r('app.color.ink_secondary'))
                  Text(`纸张：${this.pageSizeText} · 标准 PDF 1.4`)
                    .fontSize(12)
                    .fontColor($r('app.color.brand_primary'))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')

              // 3 档体积压缩控制（解决邮件/微信上传大小限制）
              Row({ space: 8 }) {
                this.compressionChip($r('app.string.share_compress_high'), PdfCompressionLevel.HIGH)
                this.compressionChip($r('app.string.share_compress_standard'), PdfCompressionLevel.STANDARD)
                this.compressionChip($r('app.string.share_compress_compact'), PdfCompressionLevel.COMPACT)
              }
              .width('100%')
            }
            .width('100%')
            .padding(16)
            .borderRadius(16)
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.6, color: $r('app.color.border_subtle') })
          }

          // 碰一碰分享引导：本页可见期间与对方手机顶部轻碰即可发送该 PDF
          if (this.knockSupported) {
            ListItem() {
              KnockShareCard({
                supported: true,
                preparing: this.isRebuilding,
                active: this.pageVisible
              })
            }
          }

          if (this.pagePreviewCount > 0) {
            ListItem() {
              Text('页面预览')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.ink_primary'))
                .width('100%')
            }

            LazyForEach(this.pageDataSource, (item: PdfPreviewPageItem) => {
              ListItem() {
                Column({ space: 6 }) {
                  Image(item.uri)
                    .width('100%')
                    .constraintSize({
                      maxHeight: Math.max(220, Math.min(560, Math.round(this.windowHeightVp * 0.54)))
                    })
                    .objectFit(ImageFit.Contain)
                    .sourceSize({ width: 720, height: 1000 })
                    .interpolation(ImageInterpolation.Medium)
                    .draggable(false)
                    .backgroundColor(Color.White)
                    .borderRadius(8)
                  Text(`第 ${item.index + 1} / ${this.routeParam.pageCount} 页`)
                    .fontSize(12)
                    .fontColor($r('app.color.ink_tertiary'))
                }
                .width('100%')
                .padding(12)
                .borderRadius(14)
                .backgroundColor($r('app.color.surface_card'))
                .border({ width: 0.6, color: $r('app.color.border_subtle') })
              }
            }, (item: PdfPreviewPageItem) => item.id)
          }
        }
        .cachedCount(2)
        .layoutWeight(1)
        .width('100%')
        .constraintSize({ maxWidth: 840 })
        .padding({
          left: Math.max(16, this.leftInsetVp + 16),
          right: Math.max(16, this.rightInsetVp + 16),
          top: 16,
          bottom: 16
        })
        .scrollBar(BarState.Off)

        Row() {
          Row({ space: 12 }) {
            Button($r('app.string.save_to_files'))
              .layoutWeight(1)
              .height(48)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink_primary'))
              .backgroundColor($r('app.color.surface_card'))
              .borderRadius(24)
              .border({ width: 0.8, color: $r('app.color.border_subtle') })
              .enabled(!this.isRebuilding)
              .clickEffect(AppMotion.CLICK_BTN)
              .onClick(() => {
                this.savePdf();
              })

            Button($r('app.string.share_to_apps'))
              .layoutWeight(1)
              .height(48)
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
              .backgroundColor($r('app.color.brand_primary'))
              .borderRadius(24)
              .enabled(!this.isRebuilding)
              .clickEffect(AppMotion.CLICK_BTN)
              .onClick(() => {
                this.sharePdf();
              })
          }
          .width('100%')
          .constraintSize({ maxWidth: 840 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({
          left: Math.max(16, this.leftInsetVp + 16),
          right: Math.max(16, this.rightInsetVp + 16),
          top: 10,
          bottom: Math.max(14, this.bottomInsetVp + 8)
        })
        .backgroundColor($r('app.color.surface_elevated'))
        .border({ width: { top: 0.5 }, color: $r('app.color.border_subtle') })
      }
      .width('100%')
      .height('100%')
      .alignItems(HorizontalAlign.Center)
      .backgroundColor($r('app.color.surface_page'))
    }
    .hideTitleBar(true)
    .onBackPressed(() => this.isRebuilding)
    .onShown(() => {
      this.pageVisible = true;
      this.registerKnock();
    })
    .onHidden(() => {
      this.pageVisible = false;
      KnockShareService.getInstance().unregister(this.knockOwnerId);
    })
  }
}
