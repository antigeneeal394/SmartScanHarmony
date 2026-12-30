import { common } from '@kit.AbilityKit';
import { StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import { OcrResultRouteParam, defaultScanTitle } from '../model/ScanModels';
import { ExtractedEntities, OcrFormatter, OcrStats } from '../core/OcrFormatter';
import { OcrService } from '../service/OcrService';
import { ExportShareService } from '../service/ExportShareService';
import { DocumentRepository } from '../service/DocumentRepository';
import { StorageService } from '../service/StorageService';

/**
 * On-device offline OCR extraction & editing page backed by @kit.CoreVisionKit.
 */
@Component
export struct OcrResultPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;
  @Prop routeParam: OcrResultRouteParam = { docId: '', pageId: '', imagePath: '' };

  @State recognizedText: string = '';
  @State isRecognizing: boolean = false;
  @State errorMessage: string = '';
  @State stats: OcrStats = { charCount: 0, lineCount: 0, nonSpaceCharCount: 0, cjkCount: 0 };
  @State entities: ExtractedEntities = { phones: [], emails: [], urls: [], dates: [], amounts: [] };
  @State suggestedTitle: string = '';
  private initTimer: number = -1;
  private disposed: boolean = false;
  private savedText: string = '';

  aboutToAppear(): void {
    // 若已有缓存 OCR 文本直接立即可见；需首次推理时让出首帧确保推页转场满帧不掉帧
    if (this.tryLoadCachedOcr()) {
      return;
    }
    this.isRecognizing = true;
    this.initTimer = setTimeout(() => {
      this.initTimer = -1;
      if (!this.disposed) {
        this.runOcr(true);
      }
    }, 80);
  }

  aboutToDisappear(): void {
    this.disposed = true;
    if (this.initTimer !== -1) {
      clearTimeout(this.initTimer);
      this.initTimer = -1;
    }
    OcrService.releaseEngine();
  }

  private tryLoadCachedOcr(): boolean {
    if (this.routeParam.docId.length > 0 && this.routeParam.pageId.length > 0) {
      const doc = DocumentRepository.getInstance().getDocumentById(this.routeParam.docId);
      if (doc !== null) {
        for (let i = 0; i < doc.pages.length; i++) {
          if (doc.pages[i].id === this.routeParam.pageId && doc.pages[i].ocrText.trim().length > 0) {
            this.savedText = doc.pages[i].ocrText;
            this.applyText(doc.pages[i].ocrText);
            return true;
          }
        }
      }
    }
    return false;
  }

  private applyText(text: string): void {
    this.recognizedText = text;
    this.stats = OcrFormatter.computeStats(text);
    this.entities = OcrFormatter.extractEntities(text);
    this.suggestedTitle = OcrFormatter.suggestTitle(text);
  }

  private async applySuggestedTitle(): Promise<void> {
    if (this.routeParam.docId.length === 0 || this.suggestedTitle.length === 0) {
      return;
    }
    await DocumentRepository.getInstance().renameDocument(this.routeParam.docId, this.suggestedTitle);
    UiFeedback.showToast(this.getUIContext(), `文档已命名为「${this.suggestedTitle}」`);
  }

  private async runOcr(fromInit: boolean = false): Promise<void> {
    if (this.routeParam.imagePath.length === 0) {
      this.isRecognizing = false;
      return;
    }
    if (this.isRecognizing && !fromInit) {
      return;
    }
    this.isRecognizing = true;
    this.errorMessage = '';
    const output = await OcrService.recognizeImageFile(this.routeParam.imagePath);
    if (this.disposed) {
      return;
    }
    this.isRecognizing = false;

    if (!output.success) {
      this.errorMessage = output.errorMessage;
      return;
    }

    const finalText: string = output.formattedText.length > 0 ? output.formattedText : output.rawText;
    this.applyText(finalText);
    if (finalText.length === 0) {
      UiFeedback.showToast(this.getUIContext(), '未在图片中检测到文字');
    } else if (this.routeParam.docId.length > 0 && this.routeParam.pageId.length > 0) {
      await DocumentRepository.getInstance().updatePageOcr(
        this.routeParam.docId,
        this.routeParam.pageId,
        finalText
      );
      this.savedText = finalText;
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '识别完成并已自动关联到文档');
      }
    } else {
      this.savedText = finalText;
    }
  }

  private async copyText(text: string, hint: string): Promise<void> {
    if (text.trim().length === 0) {
      return;
    }
    try {
      await ExportShareService.copyTextToClipboard(text);
      UiFeedback.showToast(this.getUIContext(), hint);
    } catch (err) {
      Logger.warn('OcrResultPage', `copy failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '复制失败');
    }
  }

  private async saveToDoc(): Promise<void> {
    if (this.routeParam.docId.length > 0 && this.routeParam.pageId.length > 0) {
      await DocumentRepository.getInstance().updatePageOcr(
        this.routeParam.docId,
        this.routeParam.pageId,
        this.recognizedText
      );
      this.savedText = this.recognizedText;
      UiFeedback.showToast(this.getUIContext(), '已保存修改，首页可直接搜索此文本');
    } else {
      UiFeedback.showToast(this.getUIContext(), '当前为独立识别模式，可点击下方导出 TXT');
    }
  }

  private handleBack(): boolean {
    const hasUnsavedDocEdit: boolean =
      this.routeParam.docId.length > 0 &&
      this.routeParam.pageId.length > 0 &&
      this.recognizedText !== this.savedText;
    if (!hasUnsavedDocEdit) {
      this.pageStack.pop();
      return true;
    }
    UiFeedback.showConfirmDialog(
      this.getUIContext(),
      '保存校对内容？',
      '您修改了 OCR 识别文本尚未保存，是否保存后再返回？',
      '不保存',
      '保存并返回',
      false,
      async () => {
        await this.saveToDoc();
        if (!this.disposed) {
          this.pageStack.pop();
        }
      },
      () => {
        this.savedText = this.recognizedText;
        this.pageStack.pop();
      }
    );
    return true;
  }

  private async exportTxtFile(): Promise<void> {
    if (this.recognizedText.trim().length === 0) {
      UiFeedback.showToast(this.getUIContext(), '没有可导出的文本');
      return;
    }
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      UiFeedback.showToast(this.getUIContext(), '无法获取页面上下文');
      return;
    }
    const name: string = `${defaultScanTitle('OCR文本')}.txt`;
    const tempPath: string = StorageService.buildExportFilePath(name);
    try {
      await StorageService.writeTextAsync(tempPath, this.recognizedText);
      const saved: boolean = await ExportShareService.saveFileToUserDirectory(
        context,
        tempPath,
        name,
        ['文本文件(.txt)|.txt']
      );
      if (saved) {
        UiFeedback.showToast(this.getUIContext(), 'TXT 文件已保存');
      }
    } catch (err) {
      Logger.warn('OcrResultPage', `exportTxt failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '导出失败');
    }
  }

  private async shareText(): Promise<void> {
    if (this.recognizedText.trim().length === 0) {
      return;
    }
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      UiFeedback.showToast(this.getUIContext(), '无法获取页面上下文');
      return;
    }
    try {
      await ExportShareService.sharePlainText(context, 'OCR 识别结果', this.recognizedText);
    } catch (err) {
      Logger.warn('OcrResultPage', `operation cancelled/failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '调起系统分享失败');
    }
  }

  @Builder
  private entityRow(label: string, items: string[]) {
    if (items.length > 0) {
      Row({ space: 8 }) {
        Text(label)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_tertiary'))
          .flexShrink(0)
        Scroll() {
          Row({ space: 6 }) {
            ForEach(items, (val: string) => {
              Text(val)
                .fontSize(12)
                .fontColor($r('app.color.brand_accent'))
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .constraintSize({ minHeight: 40 })
                .textAlign(TextAlign.Center)
                .borderRadius(12)
                .backgroundColor($r('app.color.brand_accent_soft'))
                .clickEffect(AppMotion.CLICK_CHIP)
                .onClick(() => {
                  this.copyText(val, `已复制：${val}`);
                })
            }, (val: string) => val)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
      }
      .width('100%')
    }
  }

  build() {
    NavDestination() {
      Column() {
        // Header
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
            this.handleBack();
          })

          Text('OCR 文字提取')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          Button('重新识别')
            .height(40)
            .fontSize(12)
            .fontColor($r('app.color.brand_primary'))
            .backgroundColor($r('app.color.brand_primary_soft'))
            .borderRadius(20)
            .flexShrink(0)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.runOcr();
            })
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

        if (this.isRecognizing) {
          Column({ space: 12 }) {
            LoadingProgress().width(40).height(40).color($r('app.color.brand_primary'))
            Text('正在调用端侧离线 OCR 识别...')
              .fontSize(14)
              .fontColor($r('app.color.ink_secondary'))
            Text('支持简体中文、繁体中文、英文、日文、韩文')
              .fontSize(12)
              .fontColor($r('app.color.ink_tertiary'))
          }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
        } else {
          Column({ space: 12 }) {
            if (this.errorMessage.length > 0) {
              Text(this.errorMessage)
                .fontSize(13)
                .fontColor($r('app.color.danger'))
                .padding(12)
                .width('100%')
                .borderRadius(12)
                .backgroundColor($r('app.color.danger_soft'))
            }

            // 智能命名推荐（一键将首行标题设为文档名）
            if (this.routeParam.docId.length > 0 && this.suggestedTitle.length > 0) {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text('智能标题推荐')
                    .fontSize(11)
                    .fontColor($r('app.color.ink_tertiary'))
                  Text(this.suggestedTitle)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.ink_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Button('设为文档名')
                  .height(40)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .backgroundColor($r('app.color.brand_primary'))
                  .borderRadius(20)
                  .flexShrink(0)
                  .clickEffect(AppMotion.CLICK_BTN)
                  .onClick(() => {
                    this.applySuggestedTitle();
                  })
              }
              .width('100%')
              .padding({ left: 12, right: 10, top: 8, bottom: 8 })
              .borderRadius(12)
              .backgroundColor($r('app.color.brand_primary_soft'))
            }

            // Stats bar
            Row({ space: 10 }) {
              Text(`字符 ${this.stats.nonSpaceCharCount}`)
                .fontSize(12)
                .fontColor($r('app.color.ink_secondary'))
                .maxLines(1)
              Text(`段落 ${this.stats.lineCount}`)
                .fontSize(12)
                .fontColor($r('app.color.ink_secondary'))
                .maxLines(1)
              Text(`汉字 ${this.stats.cjkCount}`)
                .fontSize(12)
                .fontColor($r('app.color.ink_secondary'))
                .maxLines(1)
              Blank()
              Text('智能排版')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_primary'))
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .constraintSize({ minHeight: 40 })
                .textAlign(TextAlign.Center)
                .borderRadius(12)
                .flexShrink(0)
                .clickEffect(AppMotion.CLICK_CHIP)
                .onClick(() => {
                  this.applyText(OcrFormatter.cleanAndFormat(this.recognizedText));
                  UiFeedback.showToast(this.getUIContext(), '已重新整理段落');
                })
            }
            .width('100%')
            .padding({ left: 4, right: 4 })

            // Editable OCR text area
            TextArea({ text: this.recognizedText, placeholder: '识别出的文字会显示在这里，也可直接手动编辑校对...' })
              .layoutWeight(1)
              .width('100%')
              .fontSize(15)
              .lineHeight(24)
              .borderRadius(14)
              .padding(14)
              .backgroundColor($r('app.color.surface_card'))
              .border({ width: 0.6, color: $r('app.color.border_subtle') })
              .onChange((val: string) => {
                this.applyText(val);
              })

            // Smart extracted chips
            this.entityRow('金额', this.entities.amounts)
            this.entityRow('电话', this.entities.phones)
            this.entityRow('邮箱', this.entities.emails)
            this.entityRow('日期', this.entities.dates)
            this.entityRow('网址', this.entities.urls)
          }
          .layoutWeight(1)
          .width('100%')
          .constraintSize({ maxWidth: 840 })
          .padding({
            left: Math.max(16, this.leftInsetVp + 16),
            right: Math.max(16, this.rightInsetVp + 16),
            top: 14,
            bottom: 14
          })
        }

        // Bottom actions（按权重等比分配，兼容 320vp 窄屏、大字号与平板宽屏）
        Row() {
          Row({ space: 8 }) {
            Button('复制全文')
              .layoutWeight(14)
              .constraintSize({ minHeight: 44 })
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .backgroundColor($r('app.color.brand_primary'))
              .borderRadius(22)
              .padding({ left: 8, right: 8, top: 8, bottom: 8 })
              .clickEffect(AppMotion.CLICK_BTN)
              .onClick(() => {
                this.copyText(this.recognizedText, '已复制全部文字');
              })

            if (this.routeParam.docId.length > 0 && this.routeParam.pageId.length > 0) {
              Button('保存')
                .layoutWeight(9)
                .constraintSize({ minHeight: 44 })
                .fontSize(13)
                .fontColor($r('app.color.ink_primary'))
                .backgroundColor($r('app.color.surface_card'))
                .borderRadius(22)
                .padding({ left: 8, right: 8, top: 8, bottom: 8 })
                .border({ width: 0.6, color: $r('app.color.border_subtle') })
                .accessibilityText('保存文本到文档')
                .clickEffect(AppMotion.CLICK_BTN)
                .onClick(() => {
                  this.saveToDoc();
                })
            }

            Button('TXT')
              .layoutWeight(8)
              .constraintSize({ minHeight: 44 })
              .fontSize(13)
              .fontColor($r('app.color.ink_primary'))
              .backgroundColor($r('app.color.surface_card'))
              .borderRadius(22)
              .padding({ left: 6, right: 6, top: 8, bottom: 8 })
              .border({ width: 0.6, color: $r('app.color.border_subtle') })
              .accessibilityText('导出TXT文件')
              .clickEffect(AppMotion.CLICK_BTN)
              .onClick(() => {
                this.exportTxtFile();
              })

            Button('分享')
              .layoutWeight(9)
              .constraintSize({ minHeight: 44 })
              .fontSize(13)
              .fontColor($r('app.color.brand_accent'))
              .backgroundColor($r('app.color.brand_accent_soft'))
              .borderRadius(22)
              .padding({ left: 8, right: 8, top: 8, bottom: 8 })
              .clickEffect(AppMotion.CLICK_BTN)
              .onClick(() => {
                this.shareText();
              })
          }
          .width('100%')
          .constraintSize({ maxWidth: 840 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({
          left: Math.max(14, this.leftInsetVp + 14),
          right: Math.max(14, this.rightInsetVp + 14),
          top: 10,
          bottom: Math.max(12, this.bottomInsetVp + 8)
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
    .onBackPressed(() => this.handleBack())
  }
}
