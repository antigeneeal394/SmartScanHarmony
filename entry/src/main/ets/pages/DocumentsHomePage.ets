import { AppConstants, FolderId, RouteName, StorageKey } from '../common/Constants';
import {
  CropEnhanceRouteParam,
  DocumentCardItem,
  DocumentDetailRouteParam,
  ScanDocument,
  ScanFolder,
  SortMode,
  ViewLayoutMode,
  defaultScanTitle
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ExportShareService } from '../service/ExportShareService';
import { DocumentCard, DocumentCardDataSource } from '../components/DocumentCard';
import { EmptyStateView } from '../components/EmptyStateView';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';

@Component
export struct DocumentsHomePage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.WINDOW_WIDTH_VP) windowWidthVp: number = 390;
  @StorageProp(StorageKey.DOCS_VERSION) @Watch('refreshList') docsVersion: number = 0;

  /** 仅用于空态与标题统计；列表数据走 LazyForEach 数据源，避免 @State 数组深度代理与 build 中查询仓库。 */
  @State docCount: number = 0;
  @State totalDocCount: number = 0;
  @State totalPageCount: number = 0;
  private dataSource: DocumentCardDataSource = new DocumentCardDataSource();
  private searchTimer: number = -1;
  private isPicking: boolean = false;
  @State folders: ScanFolder[] = [];
  @State selectedFolderId: string = FolderId.ALL;
  @State keyword: string = '';
  @State sortMode: SortMode = SortMode.UPDATED_DESC;
  @State layoutMode: ViewLayoutMode = ViewLayoutMode.GRID;

  @State showMoreSheet: boolean = false;
  @State activeDoc: ScanDocument | null = null;
  @State showRenameSheet: boolean = false;
  @State renameInput: string = '';
  @State suggestedRenameTitle: string = '';
  @State showNewFolderSheet: boolean = false;
  @State newFolderInput: string = '';

  onRequestScan: () => void = () => {};

  aboutToAppear(): void {
    this.layoutMode = DocumentRepository.getInstance().getSettings().viewMode;
    this.refreshList();
  }

  aboutToDisappear(): void {
    if (this.searchTimer !== -1) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  private refreshList(): void {
    const repo: DocumentRepository = DocumentRepository.getInstance();
    this.folders = repo.getFolders();
    this.totalDocCount = repo.getDocumentCount();
    this.totalPageCount = repo.getTotalPageCount();
    const docs: ScanDocument[] = repo.queryDocuments(this.selectedFolderId, this.keyword, this.sortMode);
    const items: DocumentCardItem[] = [];
    for (let i = 0; i < docs.length; i++) {
      items.push(this.toCardItem(docs[i], repo));
    }
    this.dataSource.setItems(items);
    this.docCount = items.length;
  }

  /** 预先计算卡片所需的全部字段，避免在复用组件入参中调用函数（@performance/hp-arkui-no-func-as-arg-for-reusable-component）。 */
  private toCardItem(doc: ScanDocument, repo: DocumentRepository): DocumentCardItem {
    let cover: string = '';
    let hasOcr: boolean = false;
    if (doc.pages.length > 0) {
      const p = doc.pages[0];
      const target: string = p.processedPath.length > 0 ? p.processedPath : p.originalPath;
      if (target.length > 0) {
        cover = UiFeedback.toSafeFileUri(target);
      }
    }
    for (let i = 0; i < doc.pages.length; i++) {
      if (doc.pages[i].ocrText.trim().length > 0) {
        hasOcr = true;
        break;
      }
    }
    return {
      id: doc.id,
      title: doc.title,
      coverUri: cover,
      pageCount: doc.pages.length,
      hasOcr: hasOcr,
      isStarred: doc.isStarred,
      updatedAt: doc.updatedAt,
      folderName: repo.getFolderName(doc.folderId)
    };
  }

  /** 搜索输入防抖，避免每次按键都触发全量查询与列表重载。 */
  private scheduleSearch(): void {
    if (this.searchTimer !== -1) {
      clearTimeout(this.searchTimer);
    }
    this.searchTimer = setTimeout(() => {
      this.searchTimer = -1;
      this.refreshList();
    }, 250);
  }

  // 回调以箭头函数字段定义：this 绑定稳定，且只携带 docId，适配组件复用
  private handleOpen = (docId: string): void => {
    const param: DocumentDetailRouteParam = { docId: docId };
    this.pageStack.pushPathByName(RouteName.DOCUMENT_DETAIL, param);
  }

  private handleToggleStar = (docId: string): void => {
    DocumentRepository.getInstance().toggleStar(docId);
  }

  private handleMore = (docId: string): void => {
    this.activeDoc = DocumentRepository.getInstance().getDocumentById(docId);
    if (this.activeDoc !== null) {
      this.showMoreSheet = true;
    }
  }

  private confirmDelete(doc: ScanDocument): void {
    UiFeedback.showConfirmDialog(
      this.getUIContext(),
      '删除文档',
      `确定删除「${doc.title}」吗？删除后将无法恢复。`,
      '取消',
      '删除',
      true,
      async () => {
        await DocumentRepository.getInstance().deleteDocument(doc.id);
        UiFeedback.showToast(this.getUIContext(), '文档已删除');
      }
    );
  }

  private getEffectiveWidthVp(): number {
    return this.windowWidthVp >= AppConstants.LARGE_BREAKPOINT_VP
      ? this.windowWidthVp - 84
      : this.windowWidthVp;
  }

  private getGridColumns(): string {
    const w: number = this.getEffectiveWidthVp();
    if (w >= 1000) {
      return '1fr 1fr 1fr 1fr 1fr';
    }
    if (w >= 740) {
      return '1fr 1fr 1fr 1fr';
    }
    if (w >= AppConstants.WIDE_BREAKPOINT_VP) {
      return '1fr 1fr 1fr';
    }
    if (w < 320) {
      return '1fr';
    }
    return '1fr 1fr';
  }

  private cycleSort(): void {
    if (this.sortMode === SortMode.UPDATED_DESC) {
      this.sortMode = SortMode.CREATED_DESC;
      UiFeedback.showToast(this.getUIContext(), '按创建时间排序');
    } else if (this.sortMode === SortMode.CREATED_DESC) {
      this.sortMode = SortMode.TITLE_ASC;
      UiFeedback.showToast(this.getUIContext(), '按名称排序');
    } else if (this.sortMode === SortMode.TITLE_ASC) {
      this.sortMode = SortMode.PAGE_COUNT_DESC;
      UiFeedback.showToast(this.getUIContext(), '按页数排序');
    } else {
      this.sortMode = SortMode.UPDATED_DESC;
      UiFeedback.showToast(this.getUIContext(), '按最近修改排序');
    }
    this.refreshList();
  }

  private async toggleLayout(): Promise<void> {
    const next: ViewLayoutMode =
      this.layoutMode === ViewLayoutMode.GRID ? ViewLayoutMode.LIST : ViewLayoutMode.GRID;
    this.getUIContext().animateTo({ curve: AppMotion.snappySpring() }, () => {
      this.layoutMode = next;
    });
    const repo: DocumentRepository = DocumentRepository.getInstance();
    const s = repo.getSettings();
    s.viewMode = next;
    await repo.updateSettings(s);
  }

  private async importQuick(): Promise<void> {
    if (this.isPicking) {
      return;
    }
    this.isPicking = true;
    try {
      const paths: string[] = await ExportShareService.pickImagesFromGallery();
      if (paths.length === 0) {
        return;
      }
      const param: CropEnhanceRouteParam = {
        imagePaths: paths,
        targetDocId: '',
        editingPageId: '',
        suggestedTitle: defaultScanTitle('扫描文档')
      };
      this.pageStack.pushPathByName(RouteName.CROP_ENHANCE, param);
    } catch (err) {
      Logger.warn('DocumentsHomePage', `importQuick cancelled/failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '未选择图片');
    } finally {
      this.isPicking = false;
    }
  }

  @Builder
  private folderChip(id: string, label: string) {
    Text(label)
      .fontSize(13)
      .fontWeight(this.selectedFolderId === id ? FontWeight.Bold : FontWeight.Regular)
      .fontColor(this.selectedFolderId === id ? Color.White : $r('app.color.ink_secondary'))
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .constraintSize({ minHeight: 40 })
      .textAlign(TextAlign.Center)
      .borderRadius(20)
      .backgroundColor(
        this.selectedFolderId === id
          ? $r('app.color.brand_primary')
          : $r('app.color.surface_card')
      )
      .border({
        width: this.selectedFolderId === id ? 0 : 0.6,
        color: $r('app.color.border_subtle')
      })
      .animation({ duration: 160, curve: Curve.EaseOut })
      .clickEffect(AppMotion.CLICK_CHIP)
      .onClick(() => {
        if (this.selectedFolderId !== id) {
          this.selectedFolderId = id;
          this.refreshList();
        }
      })
  }

  @Builder
  private docMoreSheet() {
    Scroll() {
      Column({ space: 10 }) {
        Text(this.activeDoc !== null ? this.activeDoc.title : '文档操作')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ bottom: 4 })

        this.sheetActionRow($r('sys.symbol.square_and_pencil'), '重命名文档', $r('app.color.ink_primary'), () => {
          this.showMoreSheet = false;
          if (this.activeDoc !== null) {
            this.renameInput = this.activeDoc.title;
            this.suggestedRenameTitle = DocumentRepository.getInstance().getSuggestedTitleForDocument(this.activeDoc.id);
            this.showRenameSheet = true;
          }
        })

        this.sheetActionRow(
          this.activeDoc !== null && this.activeDoc.isStarred ? $r('sys.symbol.star_fill') : $r('sys.symbol.star'),
          this.activeDoc !== null && this.activeDoc.isStarred ? '取消星标收藏' : '设为星标收藏',
          $r('app.color.ink_primary'),
          async () => {
            this.showMoreSheet = false;
            if (this.activeDoc !== null) {
              await DocumentRepository.getInstance().toggleStar(this.activeDoc.id);
            }
          }
        )

        Column({ space: 8 }) {
          Text('移动到文件夹')
            .fontSize(13)
            .fontColor($r('app.color.ink_tertiary'))
            .width('100%')
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.folders, (f: ScanFolder) => {
                Text(f.name)
                  .fontSize(13)
                  .fontColor(
                    this.activeDoc !== null && this.activeDoc.folderId === f.id
                      ? Color.White
                      : $r('app.color.ink_primary')
                  )
                  .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                  .constraintSize({ minHeight: 40 })
                  .textAlign(TextAlign.Center)
                  .borderRadius(20)
                  .backgroundColor(
                    this.activeDoc !== null && this.activeDoc.folderId === f.id
                      ? $r('app.color.brand_primary')
                      : $r('app.color.surface_input')
                  )
                  .clickEffect(AppMotion.CLICK_CHIP)
                  .onClick(async () => {
                    this.showMoreSheet = false;
                    if (this.activeDoc !== null) {
                      await DocumentRepository.getInstance().moveDocumentToFolder(this.activeDoc.id, f.id);
                      UiFeedback.showToast(this.getUIContext(), `已移动到「${f.name}」`);
                    }
                  })
              }, (f: ScanFolder) => f.id)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        .width('100%')
        .padding(12)
        .borderRadius(12)
        .backgroundColor($r('app.color.surface_card'))

        this.sheetActionRow($r('sys.symbol.trash'), '删除文档', $r('app.color.danger'), () => {
          this.showMoreSheet = false;
          if (this.activeDoc !== null) {
            // 破坏性操作需二次确认（HarmonyOS 设计规范：危险操作确认）
            this.confirmDelete(this.activeDoc);
          }
        })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
    }
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  private sheetActionRow(icon: Resource, label: string, color: ResourceColor, onTap: () => void) {
    Row({ space: 12 }) {
      SymbolGlyph(icon)
        .fontSize(18)
        .fontColor([color])
      Text(label)
        .fontSize(15)
        .fontColor(color)
        .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .borderRadius(12)
    .backgroundColor($r('app.color.surface_card'))
    .clickEffect(AppMotion.CLICK_CARD)
    .accessibilityText(label)
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  private renameSheet() {
    Scroll() {
      Column({ space: 14 }) {
        Text('重命名文档')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')

        TextInput({ text: this.renameInput, placeholder: '请输入新的文档标题' })
          .height(46)
          .borderRadius(12)
          .backgroundColor($r('app.color.surface_input'))
          .onChange((val: string) => {
            this.renameInput = val;
          })

        if (this.suggestedRenameTitle.length > 0 && this.suggestedRenameTitle !== this.renameInput.trim()) {
          Row({ space: 8 }) {
            Text('推荐：')
              .fontSize(12)
              .fontColor($r('app.color.ink_tertiary'))
            Text(this.suggestedRenameTitle)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .constraintSize({ minHeight: 40 })
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(10)
          .backgroundColor($r('app.color.brand_primary_soft'))
          .clickEffect(AppMotion.CLICK_CHIP)
          .onClick(() => {
            this.renameInput = this.suggestedRenameTitle;
          })
        }

        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .padding({ top: 8, bottom: 8 })
            .fontColor($r('app.color.ink_primary'))
            .backgroundColor($r('app.color.surface_card'))
            .borderRadius(22)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.showRenameSheet = false;
            })

          Button('保存')
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .padding({ top: 8, bottom: 8 })
            .fontColor(Color.White)
            .backgroundColor($r('app.color.brand_primary'))
            .borderRadius(22)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(async () => {
              if (this.activeDoc !== null && this.renameInput.trim().length > 0) {
                await DocumentRepository.getInstance().renameDocument(this.activeDoc.id, this.renameInput);
                UiFeedback.showToast(this.getUIContext(), '已更新标题');
              }
              this.showRenameSheet = false;
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
    }
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  private newFolderSheet() {
    Scroll() {
      Column({ space: 14 }) {
        Text('新建文件夹')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')

        TextInput({ text: this.newFolderInput, placeholder: '例如：报销单、学习资料' })
          .height(46)
          .borderRadius(12)
          .backgroundColor($r('app.color.surface_input'))
          .onChange((val: string) => {
            this.newFolderInput = val;
          })

        Row({ space: 12 }) {
          Button('取消')
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .padding({ top: 8, bottom: 8 })
            .fontColor($r('app.color.ink_primary'))
            .backgroundColor($r('app.color.surface_card'))
            .borderRadius(22)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.showNewFolderSheet = false;
            })

          Button('创建')
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .padding({ top: 8, bottom: 8 })
            .fontColor(Color.White)
            .backgroundColor($r('app.color.brand_primary'))
            .borderRadius(22)
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(async () => {
              if (this.newFolderInput.trim().length > 0) {
                await DocumentRepository.getInstance().addFolder(this.newFolderInput);
                this.newFolderInput = '';
                UiFeedback.showToast(this.getUIContext(), '文件夹已创建');
              }
              this.showNewFolderSheet = false;
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
    }
    .scrollBar(BarState.Off)
    .width('100%')
  }

  build() {
    Column() {
      // Header bar
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('智能扫描王')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`共 ${this.totalDocCount} 份文档 · ${this.totalPageCount} 页`)
            .fontSize(12)
            .fontColor($r('app.color.ink_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 8 }) {
          // 图标按钮热区 ≥ 40vp，统一采用 HarmonyOS SymbolGlyph 并提供无障碍朗读文本
          Row() {
            SymbolGlyph(
              this.layoutMode === ViewLayoutMode.GRID
                ? $r('sys.symbol.rectangle_split_3x1')
                : $r('sys.symbol.dot_grid_2x2')
            )
              .fontSize(18)
              .fontColor([$r('app.color.ink_primary')])
          }
          .width(40)
          .height(40)
          .borderRadius(12)
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.surface_card'))
          .clickEffect(AppMotion.CLICK_BTN)
          .accessibilityText(this.layoutMode === ViewLayoutMode.GRID ? '切换为列表视图' : '切换为网格视图')
          .onClick(() => {
            this.toggleLayout();
          })

          Row() {
            SymbolGlyph($r('sys.symbol.arrow_left_arrow_right'))
              .fontSize(18)
              .fontColor([$r('app.color.ink_primary')])
          }
          .width(40)
          .height(40)
          .borderRadius(12)
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.surface_card'))
          .clickEffect(AppMotion.CLICK_BTN)
          .accessibilityText('切换排序方式')
          .onClick(() => {
            this.cycleSort();
          })

          Row() {
            SymbolGlyph($r('sys.symbol.picture'))
              .fontSize(18)
              .fontColor([$r('app.color.brand_primary')])
          }
          .width(40)
          .height(40)
          .borderRadius(12)
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.brand_primary_soft'))
          .clickEffect(AppMotion.CLICK_BTN)
          .accessibilityText('从相册导入')
          .onClick(() => {
            this.importQuick();
          })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: Math.max(12, this.topInsetVp + 8), bottom: 10 })
      .bindSheet($$this.showMoreSheet, this.docMoreSheet(), {
        detents: [SheetSize.FIT_CONTENT],
        dragBar: true,
        backgroundColor: $r('app.color.surface_page')
      })

      // Search box (searches title & OCR extracted text!) - 独立节点绑定重命名面板
      Row() {
        Search({ value: this.keyword, placeholder: '搜索文档标题或 OCR 正文内容' })
          .width('100%')
          .height(40)
          .backgroundColor($r('app.color.surface_card'))
          .borderRadius(20)
          .onChange((val: string) => {
            this.keyword = val;
            this.scheduleSearch();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 10 })
      .bindSheet($$this.showRenameSheet, this.renameSheet(), {
        detents: [SheetSize.FIT_CONTENT],
        dragBar: true,
        backgroundColor: $r('app.color.surface_page')
      })

      // Folder filter strip - 独立节点绑定新建文件夹面板
      Scroll() {
        Row({ space: 8 }) {
          this.folderChip(FolderId.ALL, '全部')
          this.folderChip('starred', '收藏')
          ForEach(this.folders, (f: ScanFolder) => {
            this.folderChip(f.id, f.name)
          }, (f: ScanFolder) => f.id)

          Text('+ 新建')
            .fontSize(13)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .constraintSize({ minHeight: 40 })
            .textAlign(TextAlign.Center)
            .borderRadius(20)
            .backgroundColor($r('app.color.brand_primary_soft'))
            .clickEffect(AppMotion.CLICK_CHIP)
            .onClick(() => {
              this.newFolderInput = '';
              this.showNewFolderSheet = true;
            })
        }
        .padding({ left: 16, right: 16, bottom: 10 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .bindSheet($$this.showNewFolderSheet, this.newFolderSheet(), {
        detents: [SheetSize.FIT_CONTENT],
        dragBar: true,
        backgroundColor: $r('app.color.surface_page')
      })

      // Document list / grid
      if (this.docCount === 0) {
        Scroll() {
          EmptyStateView({
            iconSymbol: this.keyword.length > 0 ? $r('sys.symbol.magnifyingglass') : $r('sys.symbol.doc_plaintext'),
            title: this.keyword.length > 0 ? '未找到匹配文档' : '还没有扫描记录',
            subtitle: this.keyword.length > 0
              ? '换个关键词试试，或清除筛选查看全部文档'
              : '支持 AI 边缘识别、透视矫正、签字打码、离线 OCR 与 PDF 压缩导出',
            actionLabel: this.keyword.length > 0 ? '清除搜索' : '开始扫描',
            secondaryActionLabel: this.keyword.length === 0 && this.totalDocCount === 0 ? '从相册导入' : '',
            onAction: () => {
              if (this.keyword.length > 0) {
                this.keyword = '';
                this.refreshList();
              } else {
                this.onRequestScan();
              }
            },
            onSecondaryAction: () => {
              this.importQuick();
            }
          })
        }
        .align(Alignment.Top)
        .layoutWeight(1)
        .width('100%')
      } else if (this.layoutMode === ViewLayoutMode.GRID) {
        Grid() {
          LazyForEach(this.dataSource, (item: DocumentCardItem) => {
            GridItem() {
              DocumentCard({
                docId: item.id,
                title: item.title,
                coverUri: item.coverUri,
                pageCount: item.pageCount,
                hasOcr: item.hasOcr,
                isStarred: item.isStarred,
                updatedAt: item.updatedAt,
                folderName: item.folderName,
                layoutMode: ViewLayoutMode.GRID,
                onOpen: this.handleOpen,
                onToggleStar: this.handleToggleStar,
                onMore: this.handleMore
              })
                .reuseId('doc_grid')
            }
          }, (item: DocumentCardItem) => `${item.id}_${item.updatedAt}_${item.isStarred}_${item.pageCount}`)
        }
        .cachedCount(4)
        .columnsTemplate(this.getGridColumns())
        .columnsGap(12)
        .rowsGap(12)
        .padding({ left: 16, right: 16, top: 4, bottom: 88 })
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
      } else {
        List({ space: 10 }) {
          LazyForEach(this.dataSource, (item: DocumentCardItem) => {
            ListItem() {
              DocumentCard({
                docId: item.id,
                title: item.title,
                coverUri: item.coverUri,
                pageCount: item.pageCount,
                hasOcr: item.hasOcr,
                isStarred: item.isStarred,
                updatedAt: item.updatedAt,
                folderName: item.folderName,
                layoutMode: ViewLayoutMode.LIST,
                onOpen: this.handleOpen,
                onToggleStar: this.handleToggleStar,
                onMore: this.handleMore
              })
                .reuseId('doc_list')
            }
          }, (item: DocumentCardItem) => `${item.id}_${item.updatedAt}_${item.isStarred}_${item.pageCount}`)
        }
        .lanes(this.getEffectiveWidthVp() >= 680 ? 2 : 1, 12)
        .cachedCount(6)
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 88 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.surface_page'))
  }
}
