import { AppConstants, FolderId, RouteName, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import {
  DocumentDetailRouteParam,
  ScanFilterType,
  ScanPage,
  createDefaultCorners,
  createDefaultTune,
  defaultScanTitle,
  generateId
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ExportShareService } from '../service/ExportShareService';
import { ImageIOService } from '../service/ImageIOService';

/**
 * Composes front and back ID card photos onto a 1:1 physical-scale A4 sheet
 * (85.6mm x 54mm on 210mm x 297mm) with optional diagonal anti-misuse watermark hatching.
 */
@Component
export struct IdCardScanPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;
  @StorageProp(StorageKey.WINDOW_WIDTH_VP) windowWidthVp: number = 390;

  @State frontPath: string = '';
  @State backPath: string = '';
  @State selectedFilter: ScanFilterType = ScanFilterType.ENHANCED;
  @State addWatermarkLines: boolean = true;
  @State isGenerating: boolean = false;
  private isPicking: boolean = false;
  private disposed: boolean = false;

  aboutToDisappear(): void {
    this.disposed = true;
  }

  private async pickSide(isFront: boolean): Promise<void> {
    if (this.isPicking || this.disposed) {
      return;
    }
    this.isPicking = true;
    try {
      const paths: string[] = await ExportShareService.pickImagesFromGallery(1);
      if (this.disposed || paths.length === 0) {
        return;
      }
      if (isFront) {
        this.frontPath = paths[0];
      } else {
        this.backPath = paths[0];
      }
    } catch (err) {
      Logger.warn('IdCardScanPage', `operation cancelled/failed: ${JSON.stringify(err)}`);
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '未选择图片');
      }
    } finally {
      this.isPicking = false;
    }
  }

  private toDisplayUri(path: string): string {
    return UiFeedback.toSafeFileUri(path);
  }

  private async composeAndSave(): Promise<void> {
    if (this.frontPath.length === 0 && this.backPath.length === 0) {
      UiFeedback.showToast(this.getUIContext(), '请至少导入证件正面或反面照片');
      return;
    }
    if (this.isGenerating || this.disposed) {
      return;
    }
    this.isGenerating = true;
    try {
      const out = await ImageIOService.composeIdCardSheet(
        this.frontPath,
        this.backPath,
        this.addWatermarkLines,
        this.selectedFilter
      );
      if (this.disposed) {
        return;
      }
      const page: ScanPage = {
        id: generateId('pg'),
        originalPath: out.processedPath,
        processedPath: out.processedPath,
        width: out.width,
        height: out.height,
        rotation: 0,
        filter: this.selectedFilter,
        corners: createDefaultCorners(),
        ocrText: '',
        createdAt: Date.now(),
        tune: createDefaultTune()
      };
      const created = await DocumentRepository.getInstance().createDocument(
        defaultScanTitle('证件复印件'),
        [page],
        FolderId.ID_CARDS
      );
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), 'A4 证件复印件已生成');
        const param: DocumentDetailRouteParam = { docId: created.id };
        this.pageStack.replacePathByName(RouteName.DOCUMENT_DETAIL, param);
      }
    } catch (err) {
      Logger.error('IdCardScanPage', `composeAndSave failed: ${JSON.stringify(err)}`);
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '合成失败，请重试');
      }
    } finally {
      this.isGenerating = false;
    }
  }

  @Builder
  private cardSlot(title: string, hint: string, path: string, onTap: () => void) {
    Column({ space: 8 }) {
      Row() {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
        Blank()
        Text(path.length > 0 ? '点击更换' : '相册导入')
          .fontSize(12)
          .fontColor($r('app.color.brand_primary'))
      }
      .width('100%')

      Stack({ alignContent: Alignment.Center }) {
        if (path.length > 0) {
          Image(this.toDisplayUri(path))
            .width('100%')
            .height('100%')
            .borderRadius(12)
            .objectFit(ImageFit.Cover)
            .sourceSize({ width: 800, height: 520 })
            .interpolation(ImageInterpolation.Medium)
            .draggable(false)
        } else {
          Column({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
              .fontSize(34)
              .fontColor([$r('app.color.ink_tertiary')])
            Text(hint)
              .fontSize(13)
              .fontColor($r('app.color.ink_secondary'))
          }
        }
      }
      .width('100%')
      .aspectRatio(1.585) // Authentic ISO/IEC 7810 ID-1 card ratio (85.6 / 54)
      .borderRadius(12)
      .backgroundColor($r('app.color.surface_input'))
      .border({
        width: 1.2,
        style: path.length > 0 ? BorderStyle.Solid : BorderStyle.Dashed,
        color: path.length > 0 ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
      })
      .clickEffect(AppMotion.CLICK_CARD)
      .onClick(() => {
        onTap();
      })
    }
    .width('100%')
    .padding(14)
    .borderRadius(16)
    .backgroundColor($r('app.color.surface_card'))
    .border({ width: 0.6, color: $r('app.color.border_subtle') })
  }

  @Builder
  private filterChip(filter: ScanFilterType, label: string) {
    Text(label)
      .fontSize(13)
      .fontWeight(this.selectedFilter === filter ? FontWeight.Bold : FontWeight.Regular)
      .fontColor(this.selectedFilter === filter ? Color.White : $r('app.color.ink_secondary'))
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .constraintSize({ minHeight: 40 })
      .textAlign(TextAlign.Center)
      .borderRadius(20)
      .backgroundColor(
        this.selectedFilter === filter
          ? $r('app.color.brand_primary')
          : $r('app.color.surface_input')
      )
      .animation({ duration: 160, curve: Curve.EaseOut })
      .clickEffect(AppMotion.CLICK_CHIP)
      .onClick(() => {
        this.selectedFilter = filter;
      })
  }

  private handleBack(): boolean {
    if (this.isGenerating) {
      return true;
    }
    if (this.frontPath.length === 0 && this.backPath.length === 0) {
      this.pageStack.pop();
      return true;
    }
    UiFeedback.showConfirmDialog(
      this.getUIContext(),
      '放弃证件合成？',
      '已导入的证件照片尚未合成保存，返回后将清空。',
      '继续编辑',
      '放弃',
      true,
      () => {
        this.pageStack.pop();
      }
    );
    return true;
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
            this.handleBack();
          })

          Text('证件正反面合成')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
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

        Scroll() {
          Column({ space: 14 }) {
            Text('将自动按身份证 1:1 真实物理尺寸（85.6 × 54 mm）排版至 A4 白纸，可直接打印或导出 PDF。')
              .fontSize(12)
              .fontColor($r('app.color.ink_secondary'))
              .lineHeight(18)
              .width('100%')

            if (this.windowWidthVp >= AppConstants.WIDE_BREAKPOINT_VP) {
              Row({ space: 14 }) {
                Column() {
                  this.cardSlot('正面（人像面）', '点击选择证件正面照片', this.frontPath, () => {
                    this.pickSide(true);
                  })
                }
                .layoutWeight(1)

                Column() {
                  this.cardSlot('反面（国徽面）', '点击选择证件反面照片', this.backPath, () => {
                    this.pickSide(false);
                  })
                }
                .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
            } else {
              this.cardSlot('正面（人像面）', '点击选择证件正面照片', this.frontPath, () => {
                this.pickSide(true);
              })

              this.cardSlot('反面（国徽面）', '点击选择证件反面照片', this.backPath, () => {
                this.pickSide(false);
              })
            }

            // Filter & security hatch controls
            Column({ space: 12 }) {
              Text('复印效果')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.ink_primary'))
                .width('100%')

              Scroll() {
                Row({ space: 8 }) {
                  this.filterChip(ScanFilterType.ORIGINAL, '原图')
                  this.filterChip(ScanFilterType.ENHANCED, '增强')
                  this.filterChip(ScanFilterType.BLACK_WHITE, '黑白')
                  this.filterChip(ScanFilterType.GRAYSCALE, '灰度')
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')

              Divider().color($r('app.color.border_subtle'))

              Row() {
                Column({ space: 2 }) {
                  Text('防盗用斜纹保护')
                    .fontSize(14)
                    .fontColor($r('app.color.ink_primary'))
                  Text('在证件区域叠加浅色防伪斜线，降低被冒用风险')
                    .fontSize(12)
                    .fontColor($r('app.color.ink_tertiary'))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Toggle({ type: ToggleType.Switch, isOn: this.addWatermarkLines })
                  .selectedColor($r('app.color.brand_primary'))
                  .onChange((isOn: boolean) => {
                    this.addWatermarkLines = isOn;
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor($r('app.color.surface_card'))
            .border({ width: 0.6, color: $r('app.color.border_subtle') })
          }
          .width('100%')
          .constraintSize({ maxWidth: 840 })
          .padding({
            left: Math.max(16, this.leftInsetVp + 16),
            right: Math.max(16, this.rightInsetVp + 16),
            top: 16,
            bottom: 16
          })
        }
        .align(Alignment.Top)
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)

        Row() {
          Button(this.isGenerating ? '正在合成 A4 复印件...' : '合成 A4 复印件并保存')
            .width('100%')
            .constraintSize({ maxWidth: 840 })
            .height(48)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.brand_primary'))
            .borderRadius(24)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.composeAndSave();
            })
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
      .backgroundColor($r('app.color.surface_page'))
    }
    .hideTitleBar(true)
    .onBackPressed(() => this.handleBack())
  }
}
