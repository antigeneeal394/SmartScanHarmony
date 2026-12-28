import { promptAction } from '@kit.ArkUI';
import { RouteName, StorageKey } from '../common/Constants';
import {
  CropEnhanceRouteParam,
  DocumentDetailRouteParam,
  OcrResultRouteParam,
  ScanDocument,
  ScanLaunchMode,
  SmartScanRouteParam,
  defaultScanTitle
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ExportShareService } from '../service/ExportShareService';
import { Logger } from '../common/Logger';

@Component
export struct ToolboxPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @State showMergeSheet: boolean = false;
  @State allDocs: ScanDocument[] = [];
  @State selectedMergeIds: string[] = [];

  private openAiScan(mode: ScanLaunchMode): void {
    const param: SmartScanRouteParam = { mode: mode, targetDocId: '' };
    this.pageStack.pushPathByName(RouteName.SMART_SCAN, param);
  }

  private async importAndCrop(): Promise<void> {
    try {
      const paths: string[] = await ExportShareService.pickImagesFromGallery();
      if (paths.length === 0) {
        return;
      }
      const param: CropEnhanceRouteParam = {
        imagePaths: paths,
        targetDocId: '',
        editingPageId: '',
        suggestedTitle: defaultScanTitle('图片扫描')
      };
      this.pageStack.pushPathByName(RouteName.CROP_ENHANCE, param);
    } catch (err) {
      Logger.warn('ToolboxPage', `operation cancelled/failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: '未选择图片' });
    }
  }

  private async importForOcr(): Promise<void> {
    try {
      const paths: string[] = await ExportShareService.pickImagesFromGallery(1);
      if (paths.length === 0) {
        return;
      }
      const param: OcrResultRouteParam = {
        docId: '',
        pageId: '',
        imagePath: paths[0]
      };
      this.pageStack.pushPathByName(RouteName.OCR_RESULT, param);
    } catch (err) {
      Logger.warn('ToolboxPage', `operation cancelled/failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: '未选择图片' });
    }
  }

  private openMergePicker(): void {
    this.allDocs = DocumentRepository.getInstance().getAllDocuments();
    if (this.allDocs.length < 2) {
      promptAction.showToast({ message: '至少需要 2 份文档才能合并 PDF' });
      return;
    }
    this.selectedMergeIds = [];
    this.showMergeSheet = true;
  }

  private toggleMergeId(docId: string): void {
    const idx: number = this.selectedMergeIds.indexOf(docId);
    if (idx >= 0) {
      this.selectedMergeIds.splice(idx, 1);
    } else {
      this.selectedMergeIds.push(docId);
    }
    this.selectedMergeIds = this.selectedMergeIds.slice();
  }

  private async executeMerge(): Promise<void> {
    if (this.selectedMergeIds.length < 2) {
      promptAction.showToast({ message: '请至少勾选 2 份文档' });
      return;
    }
    const merged = await DocumentRepository.getInstance().mergeDocuments(
      this.selectedMergeIds,
      defaultScanTitle('合并文档')
    );
    this.showMergeSheet = false;
    if (merged !== null) {
      promptAction.showToast({ message: `已合并 ${merged.pages.length} 页` });
      const param: DocumentDetailRouteParam = { docId: merged.id };
      this.pageStack.pushPathByName(RouteName.DOCUMENT_DETAIL, param);
    }
  }

  @Builder
  private toolCard(
    icon: string,
    title: string,
    subtitle: string,
    badgeBg: ResourceColor,
    badgeText: string,
    onTap: () => void
  ) {
    Column({ space: 10 }) {
      Row() {
        Column() {
          Text(icon).fontSize(24)
        }
        .width(46)
        .height(46)
        .borderRadius(12)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(badgeBg)

        Blank()

        if (badgeText.length > 0) {
          Text(badgeText)
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor($r('app.color.brand_primary_soft'))
        }
      }
      .width('100%')

      Column({ space: 3 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
        Text(subtitle)
          .fontSize(12)
          .fontColor($r('app.color.ink_secondary'))
          .lineHeight(17)
          .maxLines(2)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(14)
    .borderRadius(16)
    .backgroundColor($r('app.color.surface_card'))
    .border({ width: 0.6, color: $r('app.color.border_subtle') })
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  private mergeSheetBuilder() {
    Column({ space: 12 }) {
      Text('选择要合并的文档（按勾选顺序）')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')

      List({ space: 8 }) {
        ForEach(this.allDocs, (doc: ScanDocument) => {
          ListItem() {
            Row({ space: 12 }) {
              Text(this.selectedMergeIds.indexOf(doc.id) >= 0 ? '☑' : '☐')
                .fontSize(20)
                .fontColor(
                  this.selectedMergeIds.indexOf(doc.id) >= 0
                    ? $r('app.color.brand_primary')
                    : $r('app.color.ink_tertiary')
                )
              Column({ space: 2 }) {
                Text(doc.title)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(`${doc.pages.length} 页`)
                  .fontSize(12)
                  .fontColor($r('app.color.ink_tertiary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor($r('app.color.surface_card'))
            .onClick(() => {
              this.toggleMergeId(doc.id);
            })
          }
        }, (doc: ScanDocument) => `${doc.id}_${this.selectedMergeIds.indexOf(doc.id)}`)
      }
      .height(260)
      .width('100%')

      Button(`合并生成新文档（已选 ${this.selectedMergeIds.length} 份）`)
        .width('100%')
        .height(46)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .backgroundColor(
          this.selectedMergeIds.length >= 2
            ? $r('app.color.brand_primary')
            : $r('app.color.ink_tertiary')
        )
        .borderRadius(23)
        .onClick(() => {
          this.executeMerge();
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: 28 })
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        Column({ space: 4 }) {
          Text('效率工具箱')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
          Text('基于 HarmonyOS 5.0 Vision Kit、Core Vision Kit 与本地引擎')
            .fontSize(12)
            .fontColor($r('app.color.ink_tertiary'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ top: Math.max(12, this.topInsetVp + 8) })

        // Hero banner
        Row({ space: 14 }) {
          Column({ space: 6 }) {
            Text('AI 智能文档扫描')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
            Text('自动识别纸张边缘、畸变矫正、消除阴影与多页连拍')
              .fontSize(12)
              .fontColor($r('app.color.on_dark_secondary'))
              .lineHeight(18)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button('立即拍摄')
            .height(36)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand_primary'))
            .backgroundColor(Color.White)
            .borderRadius(18)
            .onClick(() => {
              this.openAiScan(ScanLaunchMode.DOCUMENT);
            })
        }
        .width('100%')
        .padding(18)
        .borderRadius(18)
        .linearGradient({
          direction: GradientDirection.RightBottom,
          colors: [['#0A9E7D', 0.0], ['#0F766E', 0.6], ['#1D4ED8', 1.0]]
        })

        // Core tools grid
        Text('扫描与识别')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')

        Grid() {
          GridItem() {
            this.toolCard('🖼️', '图片转扫描件', '相册批量导入、手动四点透视矫正与 6 种滤镜', $r('app.color.tint_blue'), '离线', () => {
              this.importAndCrop();
            })
          }
          GridItem() {
            this.toolCard('🔤', 'OCR 文字提取', '端侧离线识别中英日韩文字，一键复制导出', $r('app.color.tint_green'), '端侧AI', () => {
              this.importForOcr();
            })
          }
          GridItem() {
            this.toolCard('🪪', '证件正反合成', '身份证 1:1 比例拼排 A4，支持防盗水印保护', $r('app.color.tint_purple'), '常用', () => {
              this.pageStack.pushPathByName(RouteName.ID_CARD_SCAN, null);
            })
          }
          GridItem() {
            this.toolCard('📊', '拍表格转 Excel', '使用 Vision Kit 智能还原表格行列结构', $r('app.color.tint_orange'), '系统Kit', () => {
              this.openAiScan(ScanLaunchMode.SHEET);
            })
          }
        }
        .columnsTemplate('1fr 1fr')
        .columnsGap(12)
        .rowsGap(12)
        .height(292)

        Text('PDF 与文档处理')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')

        Grid() {
          GridItem() {
            this.toolCard('📑', '多文档合并', '将多份已扫描文档按顺序拼接为一个 PDF', $r('app.color.tint_red'), 'PDF', () => {
              this.openMergePicker();
            })
          }
          GridItem() {
            this.toolCard('⚡', '极速连续扫描', '系统文档扫描控件，支持自动抓拍连拍', $r('app.color.tint_green'), '连拍', () => {
              this.openAiScan(ScanLaunchMode.DOCUMENT);
            })
          }
        }
        .columnsTemplate('1fr 1fr')
        .columnsGap(12)
        .rowsGap(12)
        .height(140)
      }
      .padding({ left: 16, right: 16, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor($r('app.color.surface_page'))
    .bindSheet($$this.showMergeSheet, this.mergeSheetBuilder(), {
      detents: [SheetSize.MEDIUM],
      dragBar: true,
      backgroundColor: $r('app.color.surface_page')
    })
  }
}
