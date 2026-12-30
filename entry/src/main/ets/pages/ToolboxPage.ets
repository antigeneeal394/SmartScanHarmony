import { AppConstants, RouteName, StorageKey } from '../common/Constants';
import {
  BookSplitRouteParam,
  CropEnhanceRouteParam,
  DocumentDetailRouteParam,
  OcrResultRouteParam,
  ScanDocument,
  ScanFilterType,
  ScanLaunchMode,
  SmartScanRouteParam,
  defaultScanTitle
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ExportShareService } from '../service/ExportShareService';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';

/**
 * 效率工具箱（精简去重版）：
 * - 顶部主卡片：AI 智能文档扫描（移除底部重复的"极速连续扫描"入口）；
 * - 扫描与识别：相册导入矫正 / OCR 文字提取 / 证件 1:1 合成 / 拍表格转 Excel；
 * - 文档处理：试卷去手写 / 白板矫正 / 书页对开拆分 / 多文档合并；
 * - 全页图标统一为 HarmonyOS SymbolGlyph，采用 1/2/4 列自适应布局，兼容小屏、大字体、折叠屏与平板。
 */
@Component
export struct ToolboxPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.WINDOW_WIDTH_VP) windowWidthVp: number = 390;
  @StorageProp(StorageKey.WINDOW_HEIGHT_VP) windowHeightVp: number = 844;
  @State showMergeSheet: boolean = false;
  @State allDocs: ScanDocument[] = [];
  @State selectedMergeIds: string[] = [];
  private isPicking: boolean = false;

  private getEffectiveWidthVp(): number {
    return this.windowWidthVp >= AppConstants.LARGE_BREAKPOINT_VP
      ? this.windowWidthVp - 84
      : this.windowWidthVp;
  }

  private getToolCols(): number {
    const w: number = this.getEffectiveWidthVp();
    if (w >= 760) {
      return 4;
    }
    if (w < AppConstants.COMPACT_WIDTH_VP) {
      return 1;
    }
    return 2;
  }

  private openAiScan(mode: ScanLaunchMode): void {
    const param: SmartScanRouteParam = { mode: mode, targetDocId: '' };
    this.pageStack.pushPathByName(RouteName.SMART_SCAN, param);
  }

  private async importAndCrop(initialFilter?: ScanFilterType, titlePrefix: string = '图片扫描'): Promise<void> {
    if (this.isPicking) {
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
        targetDocId: '',
        editingPageId: '',
        suggestedTitle: defaultScanTitle(titlePrefix),
        initialFilter: initialFilter
      };
      this.pageStack.pushPathByName(RouteName.CROP_ENHANCE, param);
    } catch (err) {
      Logger.warn('ToolboxPage', `importAndCrop cancelled/failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '未选择图片');
    } finally {
      this.isPicking = false;
    }
  }

  private async importForOcr(): Promise<void> {
    if (this.isPicking) {
      return;
    }
    this.isPicking = true;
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
      Logger.warn('ToolboxPage', `importForOcr cancelled/failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '未选择图片');
    } finally {
      this.isPicking = false;
    }
  }

  private async importForBookSplit(): Promise<void> {
    if (this.isPicking) {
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
        targetDocId: ''
      };
      this.pageStack.pushPathByName(RouteName.BOOK_SPLIT, param);
    } catch (err) {
      Logger.warn('ToolboxPage', `importForBookSplit cancelled/failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '未选择图片');
    } finally {
      this.isPicking = false;
    }
  }

  private openMergePicker(): void {
    this.allDocs = DocumentRepository.getInstance().getAllDocuments();
    if (this.allDocs.length < 2) {
      UiFeedback.showToast(this.getUIContext(), '至少需要 2 份文档才能合并');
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
      UiFeedback.showToast(this.getUIContext(), '请至少勾选 2 份文档');
      return;
    }
    const merged = await DocumentRepository.getInstance().mergeDocuments(
      this.selectedMergeIds,
      defaultScanTitle('合并文档')
    );
    this.showMergeSheet = false;
    if (merged !== null) {
      UiFeedback.showToast(this.getUIContext(), `已合并 ${merged.pages.length} 页`);
      const param: DocumentDetailRouteParam = { docId: merged.id };
      this.pageStack.pushPathByName(RouteName.DOCUMENT_DETAIL, param);
    }
  }

  @Builder
  private toolCard(
    icon: Resource,
    iconColor: ResourceColor,
    title: string,
    subtitle: string,
    badgeBg: ResourceColor,
    badgeText: string,
    onTap: () => void
  ) {
    Column({ space: 10 }) {
      Row() {
        Column() {
          SymbolGlyph(icon)
            .fontSize(22)
            .fontColor([iconColor])
        }
        .width(44)
        .height(44)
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
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .layoutWeight(1)
    .constraintSize({ minHeight: 136 })
    .padding(14)
    .borderRadius(16)
    .backgroundColor($r('app.color.surface_card'))
    .border({ width: 0.6, color: $r('app.color.border_subtle') })
    .clickEffect(AppMotion.CLICK_CARD)
    .accessibilityText(`${title}，${subtitle}`)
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
              SymbolGlyph(
                this.selectedMergeIds.indexOf(doc.id) >= 0
                  ? $r('sys.symbol.checkmark_circle')
                  : $r('sys.symbol.circle_dashed')
              )
                .fontSize(20)
                .fontColor([
                  this.selectedMergeIds.indexOf(doc.id) >= 0
                    ? $r('app.color.brand_primary')
                    : $r('app.color.ink_tertiary')
                ])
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
            .constraintSize({ minHeight: 52 })
            .padding(12)
            .borderRadius(12)
            .backgroundColor($r('app.color.surface_card'))
            .clickEffect(AppMotion.CLICK_CARD)
            .onClick(() => {
              this.toggleMergeId(doc.id);
            })
          }
        }, (doc: ScanDocument) => doc.id)
      }
      .constraintSize({ maxHeight: Math.max(130, Math.min(300, Math.round(this.windowHeightVp * 0.35))) })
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
        .clickEffect(AppMotion.CLICK_BTN)
        .onClick(() => {
          this.executeMerge();
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
  }

  @Builder
  private scanSectionCards() {
    if (this.getToolCols() === 4) {
      Row({ space: 12 }) {
        this.toolCard($r('sys.symbol.picture'), $r('app.color.brand_accent'), '图片转扫描件',
          '相册批量导入，离线 AI 矫正、自动拉直与去黄调色', $r('app.color.tint_blue'), '离线', () => {
            this.importAndCrop();
          })
        this.toolCard($r('sys.symbol.doc_plaintext'), $r('app.color.brand_primary'), 'OCR 文字提取',
          '端侧离线识别中英日韩文字，自动提取电话与日期', $r('app.color.tint_green'), '端侧AI', () => {
            this.importForOcr();
          })
        this.toolCard($r('sys.symbol.person_crop_circle_fill'), $r('app.color.badge_id'), '证件 1:1 合成',
          '身份证正反面拼排 A4，支持防盗斜纹水印保护', $r('app.color.tint_purple'), '常用', () => {
            this.pageStack.pushPathByName(RouteName.ID_CARD_SCAN, null);
          })
        this.toolCard($r('sys.symbol.grid'), $r('app.color.badge_sheet'), '拍表格转 Excel',
          '识别纸质表格行列结构并直接导出表格文件', $r('app.color.tint_orange'), '系统Kit', () => {
            this.openAiScan(ScanLaunchMode.SHEET);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    } else if (this.getToolCols() === 1) {
      Column({ space: 10 }) {
        Row() {
          this.toolCard($r('sys.symbol.picture'), $r('app.color.brand_accent'), '图片转扫描件',
            '相册批量导入，离线 AI 矫正、自动拉直与去黄调色', $r('app.color.tint_blue'), '离线', () => {
              this.importAndCrop();
            })
        }.width('100%')
        Row() {
          this.toolCard($r('sys.symbol.doc_plaintext'), $r('app.color.brand_primary'), 'OCR 文字提取',
            '端侧离线识别中英日韩文字，自动提取电话与日期', $r('app.color.tint_green'), '端侧AI', () => {
              this.importForOcr();
            })
        }.width('100%')
        Row() {
          this.toolCard($r('sys.symbol.person_crop_circle_fill'), $r('app.color.badge_id'), '证件 1:1 合成',
            '身份证正反面拼排 A4，支持防盗斜纹水印保护', $r('app.color.tint_purple'), '常用', () => {
              this.pageStack.pushPathByName(RouteName.ID_CARD_SCAN, null);
            })
        }.width('100%')
        Row() {
          this.toolCard($r('sys.symbol.grid'), $r('app.color.badge_sheet'), '拍表格转 Excel',
            '识别纸质表格行列结构并直接导出表格文件', $r('app.color.tint_orange'), '系统Kit', () => {
              this.openAiScan(ScanLaunchMode.SHEET);
            })
        }.width('100%')
      }
      .width('100%')
    } else {
      Column({ space: 12 }) {
        Row({ space: 12 }) {
          this.toolCard($r('sys.symbol.picture'), $r('app.color.brand_accent'), '图片转扫描件',
            '相册批量导入，离线 AI 矫正、自动拉直与去黄调色', $r('app.color.tint_blue'), '离线', () => {
              this.importAndCrop();
            })
          this.toolCard($r('sys.symbol.doc_plaintext'), $r('app.color.brand_primary'), 'OCR 文字提取',
            '端侧离线识别中英日韩文字，自动提取电话与日期', $r('app.color.tint_green'), '端侧AI', () => {
              this.importForOcr();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        Row({ space: 12 }) {
          this.toolCard($r('sys.symbol.person_crop_circle_fill'), $r('app.color.badge_id'), '证件 1:1 合成',
            '身份证正反面拼排 A4，支持防盗斜纹水印保护', $r('app.color.tint_purple'), '常用', () => {
              this.pageStack.pushPathByName(RouteName.ID_CARD_SCAN, null);
            })
          this.toolCard($r('sys.symbol.grid'), $r('app.color.badge_sheet'), '拍表格转 Excel',
            '识别纸质表格行列结构并直接导出表格文件', $r('app.color.tint_orange'), '系统Kit', () => {
              this.openAiScan(ScanLaunchMode.SHEET);
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
    }
  }

  @Builder
  private processSectionCards() {
    if (this.getToolCols() === 4) {
      Row({ space: 12 }) {
        this.toolCard($r('sys.symbol.ai_edit'), $r('app.color.brand_accent'), '试卷去手写',
          '离线擦除蓝红手写与铅笔迹，一键还原干净试卷', $r('app.color.tint_blue'), '热门', () => {
            this.importAndCrop(ScanFilterType.REMOVE_HANDWRITING, '试卷去手写');
          })
        this.toolCard($r('sys.symbol.rectangle_split_3x1'), $r('app.color.badge_sheet'), '白板/PPT 矫正',
          '去除投影与白板反光，强化彩笔字迹与图表色彩', $r('app.color.tint_orange'), '离线', () => {
            this.importAndCrop(ScanFilterType.WHITEBOARD, '白板PPT');
          })
        this.toolCard($r('sys.symbol.rectangle_split_2x1'), $r('app.color.brand_primary'), '书页对开拆分',
          '拍摊开书页自动找中缝，柱面展平并去书脊阴影', $r('app.color.tint_green'), '书籍', () => {
            this.importForBookSplit();
          })
        this.toolCard($r('sys.symbol.plus_square_on_square'), $r('app.color.badge_pdf'), '多文档合并',
          '将多份已扫描文档按勾选顺序拼接为一份新文档', $r('app.color.tint_red'), '合并', () => {
            this.openMergePicker();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    } else if (this.getToolCols() === 1) {
      Column({ space: 10 }) {
        Row() {
          this.toolCard($r('sys.symbol.ai_edit'), $r('app.color.brand_accent'), '试卷去手写',
            '离线擦除蓝红手写与铅笔迹，一键还原干净试卷', $r('app.color.tint_blue'), '热门', () => {
              this.importAndCrop(ScanFilterType.REMOVE_HANDWRITING, '试卷去手写');
            })
        }.width('100%')
        Row() {
          this.toolCard($r('sys.symbol.rectangle_split_3x1'), $r('app.color.badge_sheet'), '白板/PPT 矫正',
            '去除投影与白板反光，强化彩笔字迹与图表色彩', $r('app.color.tint_orange'), '离线', () => {
              this.importAndCrop(ScanFilterType.WHITEBOARD, '白板PPT');
            })
        }.width('100%')
        Row() {
          this.toolCard($r('sys.symbol.rectangle_split_2x1'), $r('app.color.brand_primary'), '书页对开拆分',
            '拍摊开书页自动找中缝，柱面展平并去书脊阴影', $r('app.color.tint_green'), '书籍', () => {
              this.importForBookSplit();
            })
        }.width('100%')
        Row() {
          this.toolCard($r('sys.symbol.plus_square_on_square'), $r('app.color.badge_pdf'), '多文档合并',
            '将多份已扫描文档按勾选顺序拼接为一份新文档', $r('app.color.tint_red'), '合并', () => {
              this.openMergePicker();
            })
        }.width('100%')
      }
      .width('100%')
    } else {
      Column({ space: 12 }) {
        Row({ space: 12 }) {
          this.toolCard($r('sys.symbol.ai_edit'), $r('app.color.brand_accent'), '试卷去手写',
            '离线擦除蓝红手写与铅笔迹，一键还原干净试卷', $r('app.color.tint_blue'), '热门', () => {
              this.importAndCrop(ScanFilterType.REMOVE_HANDWRITING, '试卷去手写');
            })
          this.toolCard($r('sys.symbol.rectangle_split_3x1'), $r('app.color.badge_sheet'), '白板/PPT 矫正',
            '去除投影与白板反光，强化彩笔字迹与图表色彩', $r('app.color.tint_orange'), '离线', () => {
              this.importAndCrop(ScanFilterType.WHITEBOARD, '白板PPT');
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        Row({ space: 12 }) {
          this.toolCard($r('sys.symbol.rectangle_split_2x1'), $r('app.color.brand_primary'), '书页对开拆分',
            '拍摊开书页自动找中缝，柱面展平并去书脊阴影', $r('app.color.tint_green'), '书籍', () => {
              this.importForBookSplit();
            })
          this.toolCard($r('sys.symbol.plus_square_on_square'), $r('app.color.badge_pdf'), '多文档合并',
            '将多份已扫描文档按勾选顺序拼接为一份新文档', $r('app.color.tint_red'), '合并', () => {
              this.openMergePicker();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
    }
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        Column({ space: 4 }) {
          Text('效率工具箱')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
          Text('全端侧离线处理 · 无需服务器，无广告无水印')
            .fontSize(12)
            .fontColor($r('app.color.ink_tertiary'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ top: Math.max(12, this.topInsetVp + 8) })

        // 主扫描入口（单入口，不与下方工具重复）
        Row({ space: 14 }) {
          Column({ space: 6 }) {
            Text('AI 智能文档扫描')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
            Text('自动识别纸张边缘、去阴影畸变与 20 页高速连拍')
              .fontSize(12)
              .fontColor($r('app.color.on_dark_secondary'))
              .lineHeight(18)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button('立即拍摄')
            .height(40)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand_primary'))
            .backgroundColor(Color.White)
            .borderRadius(20)
            .flexShrink(0)
            .clickEffect(AppMotion.CLICK_BTN)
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

        // 扫描与识别（1/2/4 列自适应，兼顾小屏、大字体与平板宽屏）
        Text('扫描与识别')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')

        this.scanSectionCards()

        // 文档处理（1/2/4 列自适应）
        Text('文档处理')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')

        this.processSectionCards()
      }
      .width('100%')
      .constraintSize({ maxWidth: 960 })
      .padding({ left: 16, right: 16, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .backgroundColor($r('app.color.surface_page'))
    .bindSheet($$this.showMergeSheet, this.mergeSheetBuilder(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      dragBar: true,
      backgroundColor: $r('app.color.surface_page')
    })
  }
}
