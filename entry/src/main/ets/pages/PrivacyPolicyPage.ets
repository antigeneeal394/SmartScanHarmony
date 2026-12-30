import { StorageKey } from '../common/Constants';
import { AppMotion } from '../common/Motion';
import { PrivacyPolicyContent } from '../components/PrivacyPolicyContent';

/**
 * 隐私政策全文页：应用内任意时刻可从"设置 > 隐私政策"进入查看（上架审核要求）。
 * 与首次启动弹窗复用同一份富文本组件，保证两端正文与敏感信息加粗高亮 100% 一致。
 */
@Component
export struct PrivacyPolicyPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;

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

          Text($r('app.string.privacy_policy_title'))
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
          Column() {
            PrivacyPolicyContent({ compact: false })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .constraintSize({ maxWidth: 840 })
          .padding({
            left: Math.max(20, this.leftInsetVp + 16),
            right: Math.max(20, this.rightInsetVp + 16),
            top: 14,
            bottom: Math.max(28, this.bottomInsetVp + 18)
          })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Auto)
        .backgroundColor($r('app.color.surface_page'))
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.surface_page'))
    }
    .hideTitleBar(true)
    .onBackPressed(() => {
      this.pageStack.pop();
      return true;
    })
  }
}
