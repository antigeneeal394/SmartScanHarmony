import { FILTER_PRESETS, FilterPresetMeta, ScanFilterType } from '../model/ScanModels';
import { AppMotion } from '../common/Motion';

@Component
export struct FilterStrip {
  @Prop selectedFilter: ScanFilterType = ScanFilterType.ENHANCED;
  onSelect: (filter: ScanFilterType) => void = () => {};

  build() {
    Scroll() {
      Row({ space: 10 }) {
        ForEach(FILTER_PRESETS, (preset: FilterPresetMeta) => {
          this.buildChip(preset);
        }, (preset: FilterPresetMeta) => preset.id)
      }
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  private buildChip(preset: FilterPresetMeta) {
    Column({ space: 4 }) {
      Text(preset.label)
        .fontSize(13)
        .fontWeight(this.selectedFilter === preset.id ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(this.selectedFilter === preset.id ? Color.White : $r('app.color.ink_primary'))
      Text(preset.shortDesc)
        .fontSize(10)
        .fontColor(this.selectedFilter === preset.id ? $r('app.color.on_dark_secondary') : $r('app.color.ink_tertiary'))
        .maxLines(1)
    }
    .constraintSize({ minHeight: 40 })
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .borderRadius(12)
    .backgroundColor(
      this.selectedFilter === preset.id
        ? $r('app.color.brand_primary')
        : $r('app.color.surface_card')
    )
    .border({
      width: this.selectedFilter === preset.id ? 0 : 0.8,
      color: $r('app.color.border_subtle')
    })
    .animation({ duration: 160, curve: Curve.EaseOut })
    .clickEffect(AppMotion.CLICK_CHIP)
    .accessibilityText(`${preset.label}，${preset.shortDesc}`)
    .onClick(() => {
      this.onSelect(preset.id);
    })
  }
}
