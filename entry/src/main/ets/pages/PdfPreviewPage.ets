import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import { StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { PdfPreviewRouteParam, ScanDocument, ScanPage, formatFileSize } from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ExportShareService } from '../service/ExportShareService';

/**
 * Generated PDF summary, page thumbnail preview, save-to-public-folder, and Share Kit panel.
 */
@Component
export struct PdfPreviewPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @Prop routeParam: PdfPreviewRouteParam = {
    docId: '',
    pdfPath: '',
    title: '',
    pageCount: 0,
    fileSizeBytes: 0
  };
  @State doc: ScanDocument | null = null;

  aboutToAppear(): void {
    this.doc = DocumentRepository.getInstance().getDocumentById(this.routeParam.docId);
  }

  private getImageUri(page: ScanPage): string {
    const p: string = page.processedPath.length > 0 ? page.processedPath : page.originalPath;
    return p.startsWith('file://') ? p : fileUri.getUriFromPath(p);
  }

  private async savePdf(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    const safeName: string = `${this.routeParam.title.replace(/[\\/:*?"<>|]/g, '_')}.pdf`;
    try {
      const ok: boolean = await ExportShareService.saveFileToUserDirectory(
        context,
        this.routeParam.pdfPath,
        safeName,
        ['PDF文档(.pdf)|.pdf']
      );
      if (ok) {
        promptAction.showToast({ message: `已保存 ${safeName}` });
      }
    } catch (err) {
      Logger.warn('PdfPreviewPage', `savePdf failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: '保存 PDF 失败' });
    }
  }

  private async sharePdf(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      await ExportShareService.shareSandboxFile(
        context,
        this.routeParam.pdfPath,
        `${this.routeParam.title}.pdf`,
        true
      );
    } catch (err) {
      Logger.warn('PdfPreviewPage', `sharePdf failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: '无法调起系统分享面板' });
    }
  }

  build() {
    NavDestination() {
      Column() {
        Row({ space: 8 }) {
          Text('‹')
            .fontSize(28)
            .fontColor($r('app.color.ink_primary'))
            .width(36)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.pageStack.pop();
            })

          Text('PDF 已生成')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 8, right: 14, top: Math.max(10, this.topInsetVp + 6), bottom: 10 })
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.border_subtle') })

        Scroll() {
          Column({ space: 16 }) {
            // PDF Summary Card
            Row({ space: 14 }) {
              Column() {
                Text('PDF')
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Color.White)
              }
              .width(56)
              .height(68)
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
                Text(`共 ${this.routeParam.pageCount} 页 · ${formatFileSize(this.routeParam.fileSizeBytes)}`)
                  .fontSize(13)
                  .fontColor($r('app.color.ink_secondary'))
                Text(`纸张：${DocumentRepository.getInstance().getSettings().pageSize} · 标准 PDF 1.4`)
                  .fontSize(12)
                  .fontColor($r('app.color.brand_primary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding(16)
            .borderRadius(16)
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.6, color: $r('app.color.border_subtle') })

            if (this.doc !== null && this.doc.pages.length > 0) {
              Text('页面预览')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.ink_primary'))
                .width('100%')

              ForEach(this.doc.pages, (page: ScanPage, idx: number) => {
                Column({ space: 6 }) {
                  Image(this.getImageUri(page))
                    .width('100%')
                    .constraintSize({ maxHeight: 420 })
                    .objectFit(ImageFit.Contain)
                    .sourceSize({ width: 720, height: 1000 })
                    .backgroundColor(Color.White)
                    .borderRadius(8)
                  Text(`第 ${idx + 1} / ${this.routeParam.pageCount} 页`)
                    .fontSize(12)
                    .fontColor($r('app.color.ink_tertiary'))
                }
                .width('100%')
                .padding(12)
                .borderRadius(14)
                .backgroundColor($r('app.color.surface_card'))
                .border({ width: 0.6, color: $r('app.color.border_subtle') })
              }, (page: ScanPage, idx: number) => `${page.id}_${idx}`)
            }
          }
          .padding(16)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)

        Row({ space: 12 }) {
          Button('保存到文件')
            .layoutWeight(1)
            .height(48)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink_primary'))
            .backgroundColor($r('app.color.surface_card'))
            .borderRadius(24)
            .border({ width: 0.8, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.savePdf();
            })

          Button('分享 / 打印')
            .layoutWeight(1)
            .height(48)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.brand_primary'))
            .borderRadius(24)
            .onClick(() => {
              this.sharePdf();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: Math.max(14, this.bottomInsetVp + 8) })
        .backgroundColor($r('app.color.surface_elevated'))
        .border({ width: { top: 0.5 }, color: $r('app.color.border_subtle') })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.surface_page'))
    }
    .hideTitleBar(true)
  }
}
