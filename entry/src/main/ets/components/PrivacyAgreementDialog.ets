import { AppConstants, StorageKey } from '../common/Constants';
import { AppMotion } from '../common/Motion';
import { PrivacyPolicyContent } from './PrivacyPolicyContent';

/**
 * 首次启动隐私政策弹窗。
 *
 * 依据《华为应用市场审核指南》第 7 章与《应用隐私合规 Checklist》：
 * - 首次启动以弹窗显著方式提示用户阅读隐私政策，并对敏感个人信息采用加粗/高亮提示；
 * - "同意"必须由用户主动点击，不得默认勾选；同意前不进行任何个人信息处理；
 * - 提供明确"不同意"选项，不同意时给出说明并允许用户主动退出，不强制退出、不反复弹窗。
 */
@CustomDialog
export struct PrivacyAgreementDialog {
  controller?: CustomDialogController;
  @StorageProp(StorageKey.WINDOW_HEIGHT_VP) windowHeightVp: number = 844;
  onAgree: () => void = () => {};
  onDisagree: () => void = () => {};
  @State showFullText: boolean = false;

  build() {
    Column({ space: this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 10 : 14 }) {
      Text($r('app.string.privacy_dialog_title'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))

      Scroll() {
        Column({ space: 10 }) {
          Text() {
            Span('在使用前，请您仔细阅读《隐私政策》。我们承诺：')
            Span('所有扫描图片、识别文字与导出文件仅在本机端侧处理和保存，零敏感权限、零第三方 SDK、绝不联网上传。')
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink_primary'))
            Span('仅当您主动使用「证件 1:1 合成」或「手写签名」时，会在本机处理')
            Span('身份证件照片、手写签名笔画等敏感个人信息')
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.brand_primary'))
            Span('，您可随时在设置中一键彻底删除或撤回同意。点击“同意”即表示您已阅读并同意《隐私政策》。')
          }
          .fontSize(14)
          .lineHeight(22)
          .fontColor($r('app.color.ink_secondary'))
          .width('100%')

          if (this.showFullText) {
            Divider().color($r('app.color.border_subtle'))
            PrivacyPolicyContent({ compact: true })
              .transition(AppMotion.panelTransition())
          } else {
            Text($r('app.string.privacy_view_full'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
              .constraintSize({ minHeight: 40 })
              .padding({ top: 8, bottom: 8 })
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
      .constraintSize({ maxHeight: Math.max(120, Math.min(380, Math.round(this.windowHeightVp * 0.45))) })
      .scrollBar(BarState.Auto)
      .width('100%')

      Row({ space: 12 }) {
        Button($r('app.string.privacy_disagree'))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .padding({ top: 8, bottom: 8 })
          .fontColor($r('app.color.ink_primary'))
          .backgroundColor($r('app.color.surface_input'))
          .clickEffect(AppMotion.CLICK_BTN)
          .onClick(() => {
            this.controller?.close();
            this.onDisagree();
          })
        Button($r('app.string.privacy_agree'))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .padding({ top: 8, bottom: 8 })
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
    .width('90%')
    .constraintSize({ maxWidth: 440, maxHeight: '90%' })
    .padding(this.windowHeightVp < AppConstants.COMPACT_HEIGHT_VP ? 16 : 24)
    .backgroundColor($r('app.color.surface_page'))
    .borderRadius(24)
  }
}
