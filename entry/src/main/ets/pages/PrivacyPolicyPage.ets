import { StorageKey } from '../common/Constants';

/**
 * 隐私政策全文页：应用内任意时刻可从"设置 > 隐私政策"进入查看（上架审核要求）。
 */
@Component
export struct PrivacyPolicyPage {
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;

  build() {
    NavDestination() {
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
        .padding({ left: 20, right: 20, top: 12, bottom: Math.max(24, this.bottomInsetVp + 16) })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .backgroundColor($r('app.color.surface_page'))
    }
    .title('隐私政策')
    .backgroundColor($r('app.color.surface_page'))
  }
}
