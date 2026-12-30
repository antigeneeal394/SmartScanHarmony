/**
 * 碰一碰分享引导卡片（依据 Share Kit 指南“注册碰一碰事件”中的引导建议：
 * 进入可分享界面时给出“可碰一碰分享至 HarmonyOS 5 及以上版本手机”的文本 / 动效提示）。
 *
 * - 只接收基础类型 @Prop，便于在半模态 Sheet 与页面中复用；
 * - 两部手机顶部相对的循环动效，提示用户“顶部轻碰”；
 * - 不支持碰一碰的设备展示降级文案，引导使用系统分享面板。
 */
@Component
export struct KnockShareCard {
  @Prop @Watch('syncAnim') supported: boolean = false;
  @Prop preparing: boolean = false;
  @Prop @Watch('syncAnim') active: boolean = true;
  @State private nudged: boolean = false;
  private visible: boolean = false;

  aboutToDisappear(): void {
    this.visible = false;
    this.nudged = false;
  }

  private syncAnim(): void {
    this.nudged = this.supported && this.active && this.visible;
  }

  build() {
    Row({ space: 14 }) {
      Stack() {
        Row({ space: 2 }) {
          this.phoneShape(true)
          this.phoneShape(false)
        }
      }
      .width(76)
      .height(76)
      .borderRadius(18)
      .backgroundColor($r('app.color.brand_primary_soft'))
      .opacity(this.supported ? 1 : 0.5)
      .onAppear(() => {
        this.visible = true;
        this.syncAnim();
      })
      .onDisAppear(() => {
        this.visible = false;
        this.nudged = false;
      })

      Column({ space: 4 }) {
        Text($r('app.string.knock_title'))
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
        Text(this.supported ? $r('app.string.knock_guide') : $r('app.string.knock_status_unsupported'))
          .fontSize(13)
          .fontColor($r('app.color.ink_secondary'))
        if (this.supported) {
          Row({ space: 6 }) {
            Column()
              .width(8)
              .height(8)
              .borderRadius(4)
              .backgroundColor(this.preparing ? $r('app.color.warning') : $r('app.color.brand_primary'))
            Text(this.preparing ? $r('app.string.knock_status_preparing') : $r('app.string.knock_status_ready'))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.preparing ? $r('app.color.warning') : $r('app.color.brand_primary'))
          }
          Text($r('app.string.knock_requirement'))
            .fontSize(11)
            .fontColor($r('app.color.ink_tertiary'))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(14)
    .borderRadius(16)
    .backgroundColor($r('app.color.surface_card'))
    .border({ width: 0.6, color: $r('app.color.border_subtle') })
    .accessibilityGroup(true)
  }

  /** 简化的手机轮廓：左机顶部右倾、右机顶部左倾，仅在可见且激活时循环靠拢模拟“顶部轻碰”。 */
  @Builder
  private phoneShape(isLeft: boolean) {
    Column() {
      Column()
        .width(10)
        .height(2)
        .borderRadius(1)
        .backgroundColor($r('app.color.brand_primary'))
        .margin({ top: 4 })
    }
    .width(22)
    .height(38)
    .borderRadius(6)
    .border({ width: 2, color: $r('app.color.brand_primary') })
    .backgroundColor($r('app.color.surface_card'))
    .rotate({ angle: isLeft ? 14 : -14 })
    .translate({ x: this.nudged ? (isLeft ? 3 : -3) : (isLeft ? -2 : 2) })
    .animation(this.nudged ? {
      duration: 700,
      curve: Curve.EaseInOut,
      iterations: -1,
      playMode: PlayMode.Alternate
    } : {
      duration: 180,
      curve: Curve.EaseOut,
      iterations: 1
    })
  }
}
