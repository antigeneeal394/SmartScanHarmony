import { AppMotion } from '../common/Motion';

@Component
export struct EmptyStateView {
  @Prop iconSymbol: Resource = $r('sys.symbol.doc_plaintext');
  @Prop title: string = '暂无扫描文档';
  @Prop subtitle: string = '点击下方扫描按钮拍摄纸质文档，或从相册导入照片';
  @Prop actionLabel: string = '立即扫描';
  @Prop secondaryActionLabel: string = '';
  onAction: () => void = () => {};
  onSecondaryAction: () => void = () => {};

  build() {
    Column({ space: 12 }) {
      Column() {
        SymbolGlyph(this.iconSymbol)
          .fontSize(40)
          .fontColor([$r('app.color.brand_primary')])
      }
      .width(92)
      .height(92)
      .borderRadius(46)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.brand_primary_soft'))

      Text(this.title)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_primary'))

      Text(this.subtitle)
        .fontSize(13)
        .fontColor($r('app.color.ink_secondary'))
        .textAlign(TextAlign.Center)
        .lineHeight(20)
        .constraintSize({ maxWidth: 260 })

      if (this.actionLabel.length > 0) {
        Button(this.actionLabel)
          .height(42)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(21)
          .padding({ left: 26, right: 26 })
          .margin({ top: 6 })
          .clickEffect(AppMotion.CLICK_BTN)
          .onClick(() => {
            this.onAction();
          })
      }

      if (this.secondaryActionLabel.length > 0) {
        Button(this.secondaryActionLabel)
          .height(40)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_primary'))
          .backgroundColor($r('app.color.brand_primary_soft'))
          .borderRadius(20)
          .padding({ left: 22, right: 22 })
          .clickEffect(AppMotion.CLICK_BTN)
          .onClick(() => {
            this.onSecondaryAction();
          })
      }
    }
    .width('100%')
    .padding({ top: 56, bottom: 56, left: 24, right: 24 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }
}
