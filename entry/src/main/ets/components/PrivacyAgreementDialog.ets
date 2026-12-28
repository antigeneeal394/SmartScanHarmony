import { AppMotion } from '../common/Motion';

/**
 * 首次启动隐私政策弹窗。
 *
 * 依据《应用审核指南》《应用隐私合规 Checklist》：
 * - 首次启动以弹窗等显著方式提示用户阅读隐私政策；
 * - "同意"必须由用户主动点击，不得默认勾选；同意前不进行任何个人信息处理；
 * - 提供"不同意"选项，不同意时给出说明并允许用户主动退出，而不是强制退出或反复骚扰弹窗。
 */
@CustomDialog
export struct PrivacyAgreementDialog {
  controller?: CustomDialogController;
  onAgree: () => void = () => {};
  onDisagree: () => void = () => {};
  @State showFullText: boolean = false;

  build() {
    Column({ space: 14 }) {
      Text($r('app.string.privacy_dialog_title'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))

      Scroll() {
        Column({ space: 10 }) {
          Text($r('app.string.privacy_dialog_summary'))
            .fontSize(14)
            .lineHeight(22)
            .fontColor($r('app.color.ink_secondary'))

          if (this.showFullText) {
            Text($r('app.string.privacy_policy_full'))
              .fontSize(13)
              .lineHeight(21)
              .fontColor($r('app.color.ink_secondary'))
              .transition(AppMotion.panelTransition())
          } else {
            Text($r('app.string.privacy_view_full'))
              .fontSize(14)
              .fontColor($r('app.color.brand_primary'))
              .height(40)
              .clickEffect(AppMotion.CLICK_CHIP)
              .accessibilityText('查看完整隐私政策')
              .onClick(() => {
                this.getUIContext().animateTo({ curve: AppMotion.snappySpring() }, () => {
                  this.showFullText = true;
                });
              })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
      .constraintSize({ maxHeight: 360 })
      .scrollBar(BarState.Auto)
      .width('100%')

      Row({ space: 12 }) {
        Button($r('app.string.privacy_disagree'))
          .layoutWeight(1)
          .height(40)
          .fontColor($r('app.color.ink_primary'))
          .backgroundColor($r('app.color.surface_input'))
          .clickEffect(AppMotion.CLICK_BTN)
          .onClick(() => {
            this.controller?.close();
            this.onDisagree();
          })
        Button($r('app.string.privacy_agree'))
          .layoutWeight(1)
          .height(40)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.brand_primary'))
          .clickEffect(AppMotion.CLICK_BTN)
          .onClick(() => {
            this.controller?.close();
            this.onAgree();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(24)
    .backgroundColor($r('app.color.surface_page'))
    .borderRadius(24)
  }
}
