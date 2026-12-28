import { DocumentCardItem, ViewLayoutMode, formatDateTime } from '../model/ScanModels';
import { AppMotion } from '../common/Motion';

/**
 * 文档卡片（网格/列表两种形态）。
 *
 * 性能规范（《长列表加载性能优化》《组件复用》）：
 * - @Reusable 组件复用，配合父组件 LazyForEach + cachedCount 使用；
 * - 只接收基础类型 @Prop（避免 @Prop 深拷贝复杂对象），复用时由框架自动同步，无需在 aboutToReuse 中重复赋值；
 * - 回调只携带 docId，不捕获具体对象，保证复用后回调依旧指向正确的数据；
 * - 封面图使用 sourceSize 按显示尺寸解码，避免原图全尺寸解码占用内存。
 */
@Reusable
@Component
export struct DocumentCard {
  @Prop docId: string = '';
  @Prop title: string = '';
  @Prop coverUri: string = '';
  @Prop pageCount: number = 0;
  @Prop hasOcr: boolean = false;
  @Prop isStarred: boolean = false;
  @Prop updatedAt: number = 0;
  @Prop folderName: string = '';
  @Prop layoutMode: ViewLayoutMode = ViewLayoutMode.GRID;
  onOpen: (docId: string) => void = () => {};
  onToggleStar: (docId: string) => void = () => {};
  onMore: (docId: string) => void = () => {};

  build() {
    if (this.layoutMode === ViewLayoutMode.LIST) {
      this.buildListCard();
    } else {
      this.buildGridCard();
    }
  }

  @Builder
  private coverPlaceholder(iconSize: number) {
    Column() {
      SymbolGlyph($r('sys.symbol.doc_plaintext'))
        .fontSize(iconSize)
        .fontColor([$r('app.color.ink_tertiary')])
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.surface_input'))
  }

  @Builder
  private buildGridCard() {
    Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        if (this.coverUri.length > 0) {
          Image(this.coverUri)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .sourceSize({ width: 360, height: 460 })
            .interpolation(ImageInterpolation.Medium)
            .backgroundColor($r('app.color.surface_input'))
            .draggable(false)
        } else {
          this.coverPlaceholder(32)
        }

        Row({ space: 4 }) {
          if (this.hasOcr) {
            Text('OCR')
              .fontSize(9)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
              .padding({ left: 5, right: 5, top: 2, bottom: 2 })
              .borderRadius(4)
              .backgroundColor($r('app.color.badge_ocr'))
          }
          Text($r('app.string.doc_page_count', this.pageCount))
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(4)
            .backgroundColor($r('app.color.scrim_badge'))
        }
        .margin({ top: 8, right: 8 })

        Row() {
          SymbolGlyph(this.isStarred ? $r('sys.symbol.star_fill') : $r('sys.symbol.star'))
            .fontSize(14)
            .fontColor([this.isStarred ? $r('app.color.star_active') : Color.White])
        }
        .width(28)
        .height(28)
        .borderRadius(14)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.scrim_soft'))
        .position({ x: 8, y: 8 })
        .responseRegion({ x: -8, y: -8, width: 44, height: 44 })
        .clickEffect(AppMotion.CLICK_BTN)
        .accessibilityText(this.isStarred ? '取消收藏' : '收藏')
        .onClick(() => {
          this.onToggleStar(this.docId);
        })
      }
      .width('100%')
      .aspectRatio(0.78)
      .clip(true)
      .borderRadius({ topLeft: 14, topRight: 14 })

      Column({ space: 4 }) {
        Row() {
          Text(this.title)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          Row() {
            SymbolGlyph($r('sys.symbol.more'))
              .fontSize(16)
              .fontColor([$r('app.color.ink_secondary')])
          }
          .width(32)
          .height(28)
          .justifyContent(FlexAlign.End)
          .responseRegion({ x: -8, y: -8, width: 48, height: 44 })
          .clickEffect(AppMotion.CLICK_BTN)
          .accessibilityText('更多操作')
          .onClick(() => {
            this.onMore(this.docId);
          })
        }
        .width('100%')

        Row() {
          Text(this.folderName)
            .fontSize(11)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .borderRadius(4)
            .backgroundColor($r('app.color.brand_primary_soft'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Blank()

          Text(formatDateTime(this.updatedAt).slice(5, 10))
            .fontSize(11)
            .fontColor($r('app.color.ink_tertiary'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 8, bottom: 10 })
    }
    .width('100%')
    .backgroundColor($r('app.color.surface_card'))
    .borderRadius(14)
    .border({ width: 0.5, color: $r('app.color.border_subtle') })
    .shadow({ radius: 8, color: $r('app.color.shadow_card'), offsetX: 0, offsetY: 2 })
    .clickEffect(AppMotion.CLICK_CARD)
    .accessibilityText(`${this.title}，${this.pageCount}页`)
    .onClick(() => {
      this.onOpen(this.docId);
    })
  }

  @Builder
  private buildListCard() {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        if (this.coverUri.length > 0) {
          Image(this.coverUri)
            .width(60)
            .height(76)
            .borderRadius(8)
            .objectFit(ImageFit.Cover)
            .sourceSize({ width: 120, height: 152 })
            .interpolation(ImageInterpolation.Medium)
            .backgroundColor($r('app.color.surface_input'))
            .draggable(false)
        } else {
          Column() {
            this.coverPlaceholder(24)
          }
          .width(60)
          .height(76)
          .borderRadius(8)
          .clip(true)
        }
        Text(`${this.pageCount}`)
          .fontSize(10)
          .fontColor(Color.White)
          .fontWeight(FontWeight.Medium)
          .padding({ left: 4, right: 4, top: 1, bottom: 1 })
          .borderRadius(4)
          .backgroundColor($r('app.color.scrim_badge'))
          .margin({ right: 3, bottom: 3 })
      }
      .width(60)
      .height(76)

      Column({ space: 6 }) {
        Text(this.title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 6 }) {
          Text(this.folderName)
            .fontSize(11)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(4)
            .backgroundColor($r('app.color.brand_primary_soft'))

          if (this.hasOcr) {
            Text($r('app.string.doc_ocr_done'))
              .fontSize(11)
              .fontColor($r('app.color.badge_ocr'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(4)
              .backgroundColor($r('app.color.brand_accent_soft'))
          }
        }
        .width('100%')

        Text(`${formatDateTime(this.updatedAt)} · ${this.pageCount} P`)
          .fontSize(12)
          .fontColor($r('app.color.ink_tertiary'))
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Row() {
        Row() {
          SymbolGlyph(this.isStarred ? $r('sys.symbol.star_fill') : $r('sys.symbol.star'))
            .fontSize(18)
            .fontColor([this.isStarred ? $r('app.color.star_active') : $r('app.color.ink_tertiary')])
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .clickEffect(AppMotion.CLICK_BTN)
        .accessibilityText(this.isStarred ? '取消收藏' : '收藏')
        .onClick(() => {
          this.onToggleStar(this.docId);
        })

        Row() {
          SymbolGlyph($r('sys.symbol.more'))
            .fontSize(20)
            .fontColor([$r('app.color.ink_secondary')])
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .clickEffect(AppMotion.CLICK_BTN)
        .accessibilityText('更多操作')
        .onClick(() => {
          this.onMore(this.docId);
        })
      }
    }
    .width('100%')
    .padding(10)
    .borderRadius(14)
    .backgroundColor($r('app.color.surface_card'))
    .border({ width: 0.5, color: $r('app.color.border_subtle') })
    .clickEffect(AppMotion.CLICK_CARD)
    .accessibilityText(`${this.title}，${this.pageCount}页`)
    .onClick(() => {
      this.onOpen(this.docId);
    })
  }
}

/**
 * LazyForEach 数据源：只在可视区域（+cachedCount）内创建卡片。
 */
export class DocumentCardDataSource implements IDataSource {
  private items: DocumentCardItem[] = [];
  private listeners: DataChangeListener[] = [];

  public totalCount(): number {
    return this.items.length;
  }

  public getData(index: number): DocumentCardItem {
    return this.items[index];
  }

  public registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  public unregisterDataChangeListener(listener: DataChangeListener): void {
    const idx: number = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  public setItems(items: DocumentCardItem[]): void {
    this.items = items;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }

  public findById(docId: string): DocumentCardItem | null {
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].id === docId) {
        return this.items[i];
      }
    }
    return null;
  }
}
