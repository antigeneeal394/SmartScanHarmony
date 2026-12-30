import { DocumentCardItem, ViewLayoutMode, formatDateTime } from '../model/ScanModels';
import { AppMotion } from '../common/Motion';

/**
 * 文档卡片（网格/列表两种形态）。
 *
 * 性能规范（《长列表加载性能优化》《组件复用》）：
 * - @Reusable 组件复用，配合父组件 LazyForEach + cachedCount 使用；
 * - 使用 @State 配合 aboutToReuse 刷新数据（替代 @Prop，避免复用同步拷贝开销并满足 DevEco Code Linter 规范）；
 * - 回调只携带 docId，不捕获具体对象，保证复用后回调依旧指向正确的数据；
 * - 封面图使用 sourceSize 按显示尺寸解码，避免原图全尺寸解码占用内存。
 */
@Reusable
@Component
export struct DocumentCard {
  @State docId: string = '';
  @State title: string = '';
  @State coverUri: string = '';
  @State pageCount: number = 0;
  @State hasOcr: boolean = false;
  @State isStarred: boolean = false;
  @State updatedAt: number = 0;
  @State folderName: string = '';
  @State layoutMode: ViewLayoutMode = ViewLayoutMode.GRID;
  onOpen: (docId: string) => void = () => {};
  onToggleStar: (docId: string) => void = () => {};
  onMore: (docId: string) => void = () => {};

  aboutToReuse(params: Record<string, Object | undefined | null>): void {
    const docId: Object | undefined | null = params['docId'];
    if (docId !== undefined && docId !== null) {
      this.docId = docId as string;
    }
    const title: Object | undefined | null = params['title'];
    if (title !== undefined && title !== null) {
      this.title = title as string;
    }
    const coverUri: Object | undefined | null = params['coverUri'];
    if (coverUri !== undefined && coverUri !== null) {
      this.coverUri = coverUri as string;
    }
    const pageCount: Object | undefined | null = params['pageCount'];
    if (pageCount !== undefined && pageCount !== null) {
      this.pageCount = pageCount as number;
    }
    const hasOcr: Object | undefined | null = params['hasOcr'];
    if (hasOcr !== undefined && hasOcr !== null) {
      this.hasOcr = hasOcr as boolean;
    }
    const isStarred: Object | undefined | null = params['isStarred'];
    if (isStarred !== undefined && isStarred !== null) {
      this.isStarred = isStarred as boolean;
    }
    const updatedAt: Object | undefined | null = params['updatedAt'];
    if (updatedAt !== undefined && updatedAt !== null) {
      this.updatedAt = updatedAt as number;
    }
    const folderName: Object | undefined | null = params['folderName'];
    if (folderName !== undefined && folderName !== null) {
      this.folderName = folderName as string;
    }
    const layoutMode: Object | undefined | null = params['layoutMode'];
    if (layoutMode !== undefined && layoutMode !== null) {
      this.layoutMode = layoutMode as ViewLayoutMode;
    }
  }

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
              .fontSize(10)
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

        Row({ space: 6 }) {
          Text(this.folderName)
            .fontSize(11)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .borderRadius(4)
            .backgroundColor($r('app.color.brand_primary_soft'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '64%' })

          Blank()

          Text(formatDateTime(this.updatedAt).slice(5, 10))
            .fontSize(11)
            .fontColor($r('app.color.ink_tertiary'))
            .maxLines(1)
            .flexShrink(0)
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
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '58%' })

          if (this.hasOcr) {
            Text($r('app.string.doc_ocr_done'))
              .fontSize(11)
              .fontColor($r('app.color.badge_ocr'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(4)
              .backgroundColor($r('app.color.brand_accent_soft'))
              .maxLines(1)
              .flexShrink(0)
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
