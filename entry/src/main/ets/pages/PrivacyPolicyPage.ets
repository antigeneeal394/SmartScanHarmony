import { StorageKey } from '../common/Constants';
import { AppMotion } from '../common/Motion';

/**
 * 隐私政策全文页：应用内任意时刻可从"设置 > 隐私政策"进入查看（上架审核要求）。
 */
@Component
export struct PrivacyPolicyPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;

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

          Text('隐私政策')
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
          Column({ space: 12 }) {
            Text($r('app.string.privacy_dialog_summary'))
              .fontSize(14)
              .lineHeight(22)
              .fontColor($r('app.color.ink_primary'))
            Text($r('app.string.privacy_policy_full'))
              .fontSize(14)
              .lineHeight(22)
              .fontColor($r('app.color.ink_secondary'))
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .constraintSize({ maxWidth: 840 })
          .padding({ left: 20, right: 20, top: 14, bottom: Math.max(24, this.bottomInsetVp + 16) })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
        .backgroundColor($r('app.color.surface_page'))
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.surface_page'))
    }
    .hideTitleBar(true)
  }
}
