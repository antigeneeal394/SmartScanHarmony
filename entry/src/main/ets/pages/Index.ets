import { common } from '@kit.AbilityKit';
import { AppConstants, RouteName, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import {
  BookSplitRouteParam,
  CropEnhanceRouteParam,
  DocumentDetailRouteParam,
  OcrResultRouteParam,
  PageAnnotateRouteParam,
  PdfPreviewRouteParam,
  ScanFilterType,
  ScanLaunchMode,
  SmartScanRouteParam,
  defaultScanTitle
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ExportShareService } from '../service/ExportShareService';
import { DocumentsHomePage } from './DocumentsHomePage';
import { ToolboxPage } from './ToolboxPage';
import { SettingsPage } from './SettingsPage';
import { SmartScanPage } from './SmartScanPage';
import { CropEnhancePage } from './CropEnhancePage';
import { DocumentDetailPage } from './DocumentDetailPage';
import { OcrResultPage } from './OcrResultPage';
import { IdCardScanPage } from './IdCardScanPage';
import { PdfPreviewPage } from './PdfPreviewPage';
import { PrivacyPolicyPage } from './PrivacyPolicyPage';
import { PageAnnotatePage } from './PageAnnotatePage';
import { BookSplitPage } from './BookSplitPage';
import { PrivacyAgreementDialog } from '../components/PrivacyAgreementDialog';

@Entry
@Component
struct Index {
  @Provide('pageStack') pageStack: NavPathStack = new NavPathStack();
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;
  @StorageProp(StorageKey.WINDOW_WIDTH_VP) windowWidthVp: number = 390;
  @State currentTab: number = 0;
  @State ready: boolean = false;
  @State showQuickScanSheet: boolean = false;
  @State privacyPending: boolean = false;
  private tabsController: TabsController = new TabsController();
  private isPickingGallery: boolean = false;

  private isLargeScreen(): boolean {
    return this.windowWidthVp >= AppConstants.LARGE_BREAKPOINT_VP;
  }

  private privacyDialog: CustomDialogController = new CustomDialogController({
    builder: PrivacyAgreementDialog({
      onAgree: () => {
        this.onPrivacyAgreed();
      },
      onDisagree: () => {
        this.onPrivacyDisagreed();
      }
    }),
    autoCancel: false,
    customStyle: true,
    alignment: DialogAlignment.Center,
    // 拦截侧滑/返回键关闭，用户必须明确选择"同意"或"不同意"
    onWillDismiss: (action: DismissDialogAction) => {
      Logger.info('Index', `privacy dialog dismiss intercepted, reason=${action.reason}`);
    }
  });

  aboutToAppear(): void {
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      this.privacyPending = true;
      this.privacyDialog.open();
      return;
    }
    DocumentRepository.getInstance().isPrivacyAgreed(context)
      .then((agreed: boolean) => {
        if (agreed) {
          this.initRepository();
        } else {
          this.privacyPending = true;
          this.privacyDialog.open();
        }
      })
      .catch((err: Error) => {
        Logger.error('Index', `read privacy state failed: ${err.message}`);
        this.privacyPending = true;
        this.privacyDialog.open();
      });
  }

  /** 用户同意隐私政策后才初始化数据层（同意前不做任何数据处理）。 */
  private initRepository(): void {
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      this.ready = true;
      return;
    }
    DocumentRepository.getInstance().init(context)
      .then(() => {
        this.ready = true;
      })
      .catch((err: Error) => {
        Logger.error('Index', `Repository init failed: ${err.message}`);
        this.ready = true;
      });
  }

  private onPrivacyAgreed(): void {
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    this.privacyPending = false;
    if (context !== null) {
      DocumentRepository.getInstance().setPrivacyAgreed(context, true)
        .catch((err: Error) => {
          Logger.warn('Index', `persist privacy agreement failed: ${err.message}`);
        });
    }
    this.initRepository();
  }

  /** 不同意：说明影响，由用户主动选择退出或重新查看，不强制退出、不反复弹窗。 */
  private onPrivacyDisagreed(): void {
    UiFeedback.showConfirmDialog(
      this.getUIContext(),
      '温馨提示',
      '智能扫描王需要您同意《隐私政策》后才能提供扫描服务。所有图片与识别文字仅在本机处理，不会上传至任何服务器。',
      '退出应用',
      '再次查看',
      false,
      () => {
        this.privacyDialog.open();
      },
      () => {
        const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
        if (context !== null) {
          context.terminateSelf().catch((err: Error) => {
            Logger.warn('Index', `terminateSelf failed: ${err.message}`);
          });
        }
      },
      false
    );
  }

  private openAiScanner(mode: ScanLaunchMode): void {
    this.showQuickScanSheet = false;
    const param: SmartScanRouteParam = {
      mode: mode,
      targetDocId: ''
    };
    this.pageStack.pushPathByName(RouteName.SMART_SCAN, param);
  }

  private async importFromGallery(initialFilter?: ScanFilterType, titlePrefix: string = '相册导入'): Promise<void> {
    if (this.isPickingGallery) {
      return;
    }
    this.isPickingGallery = true;
    this.showQuickScanSheet = false;
    try {
      const paths: string[] = await ExportShareService.pickImagesFromGallery();
      if (paths.length === 0) {
        return;
      }
      const param: CropEnhanceRouteParam = {
        imagePaths: paths,
        targetDocId: '',
        editingPageId: '',
        suggestedTitle: defaultScanTitle(titlePrefix),
        initialFilter: initialFilter
      };
      this.pageStack.pushPathByName(RouteName.CROP_ENHANCE, param);
    } catch (err) {
      Logger.warn('Index', `importFromGallery failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '未选择图片或导入失败');
    } finally {
      this.isPickingGallery = false;
    }
  }

  private switchTab(index: number): void {
    if (this.currentTab === index) {
      return;
    }
    this.currentTab = index;
    this.tabsController.changeIndex(index);
  }

  @Builder
  private pageMap(name: string, param: Object) {
    if (name === RouteName.SMART_SCAN) {
      SmartScanPage({ routeParam: param as SmartScanRouteParam })
    } else if (name === RouteName.CROP_ENHANCE) {
      CropEnhancePage({ routeParam: param as CropEnhanceRouteParam })
    } else if (name === RouteName.DOCUMENT_DETAIL) {
      DocumentDetailPage({ routeParam: param as DocumentDetailRouteParam })
    } else if (name === RouteName.OCR_RESULT) {
      OcrResultPage({ routeParam: param as OcrResultRouteParam })
    } else if (name === RouteName.ID_CARD_SCAN) {
      IdCardScanPage()
    } else if (name === RouteName.PDF_PREVIEW) {
      PdfPreviewPage({ routeParam: param as PdfPreviewRouteParam })
    } else if (name === RouteName.PRIVACY_POLICY) {
      PrivacyPolicyPage()
    } else if (name === RouteName.PAGE_ANNOTATE) {
      PageAnnotatePage({ routeParam: param as PageAnnotateRouteParam })
    } else if (name === RouteName.BOOK_SPLIT) {
      BookSplitPage({ routeParam: param as BookSplitRouteParam })
    }
  }

  @Builder
  private quickScanSheetBuilder() {
    Scroll() {
      Column({ space: 12 }) {
        Text('新建扫描')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')
          .padding({ top: 4 })

        this.quickActionItem($r('sys.symbol.camera'), 'AI 拍照扫描', '自动识别纸张边缘、去畸变与多页连拍', $r('app.color.brand_primary'), () => {
          this.openAiScanner(ScanLaunchMode.DOCUMENT);
        })
        this.quickActionItem($r('sys.symbol.picture'), '从相册导入', '批量选图、离线 AI 矫正、自动拉直与调色', $r('app.color.brand_accent'), () => {
          this.importFromGallery();
        })
        this.quickActionItem($r('sys.symbol.ai_edit'), '试卷去手写', '离线擦除蓝红手写与铅笔迹，还原干净试卷', $r('app.color.brand_primary'), () => {
          this.importFromGallery(ScanFilterType.REMOVE_HANDWRITING, '试卷去手写');
        })
        this.quickActionItem($r('sys.symbol.person_crop_circle_fill'), '证件 1:1 合成', '身份证正反面拼版至 A4 并支持防盗水印', $r('app.color.badge_id'), () => {
          this.showQuickScanSheet = false;
          this.pageStack.pushPathByName(RouteName.ID_CARD_SCAN, null);
        })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: Math.max(20, this.bottomInsetVp + 16) })
    }
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  private quickActionItem(
    icon: Resource,
    title: string,
    desc: string,
    accent: ResourceColor,
    onTap: () => void
  ) {
    Row({ space: 14 }) {
      Column() {
        SymbolGlyph(icon)
          .fontSize(22)
          .fontColor([accent])
      }
      .width(46)
      .height(46)
      .borderRadius(12)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.surface_input'))

      Column({ space: 3 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_primary'))
        Text(desc)
          .fontSize(12)
          .fontColor($r('app.color.ink_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(18)
        .fontColor([accent])
    }
    .width('100%')
    .padding(12)
    .accessibilityText(`${title}，${desc}`)
    .borderRadius(14)
    .backgroundColor($r('app.color.surface_card'))
    .border({ width: 0.6, color: $r('app.color.border_subtle') })
    .clickEffect(AppMotion.CLICK_CARD)
    .onClick(() => {
      onTap();
    })
  }

  /**
   * 严格遵循《HarmonyOS 多端适配指南 — 导航栏》：
   * - sm/md 断点（< 840vp 手机/折叠屏）：底部 3 页签栏，宽屏居中限幅 560vp；
   * - lg 断点（>= 840vp 平板/宽横屏）：自动切换为左侧 84vp 侧边导航栏，释放宝贵纵向空间。
   * - Tabs 始终保持同一组件树节点不重建，旋转屏幕或展开折叠屏时零状态丢失。
   */
  @Builder
  private bottomNavBar() {
    Row() {
      Row() {
        this.tabItem(0, $r('sys.symbol.folder_fill'), $r('app.string.tab_docs'))
        this.tabItem(1, $r('sys.symbol.square_fill_grid_2x2'), $r('app.string.tab_tools'))
        this.tabItem(2, $r('sys.symbol.gearshape'), $r('app.string.tab_settings'))
      }
      .width('100%')
      .height('100%')
      .constraintSize({ maxWidth: 560 })
    }
    .width('100%')
    .height(58 + this.bottomInsetVp)
    .padding({ bottom: this.bottomInsetVp })
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.surface_elevated'))
    .border({ width: { top: 0.5 }, color: $r('app.color.border_subtle') })
  }

  @Builder
  private sideNavRail() {
    Column({ space: 12 }) {
      this.railTabItem(0, $r('sys.symbol.folder_fill'), $r('app.string.tab_docs'))
      this.railTabItem(1, $r('sys.symbol.square_fill_grid_2x2'), $r('app.string.tab_tools'))
      this.railTabItem(2, $r('sys.symbol.gearshape'), $r('app.string.tab_settings'))
    }
    .width(84)
    .height('100%')
    .padding({
      top: Math.max(20, this.topInsetVp + 14),
      bottom: Math.max(16, this.bottomInsetVp + 10),
      left: 8,
      right: 8
    })
    .justifyContent(FlexAlign.Start)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.surface_elevated'))
    .border({ width: { right: 0.5 }, color: $r('app.color.border_subtle') })
    .position({ x: 0, y: 0 })
  }

  @Builder
  private railTabItem(index: number, icon: Resource, label: Resource) {
    Column({ space: 4 }) {
      SymbolGlyph(icon)
        .fontSize(22)
        .fontColor([this.currentTab === index ? $r('app.color.brand_primary') : $r('app.color.ink_secondary')])
      Text(label)
        .fontSize(11)
        .fontWeight(this.currentTab === index ? FontWeight.Bold : FontWeight.Regular)
        .fontColor(this.currentTab === index ? $r('app.color.brand_primary') : $r('app.color.ink_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(60)
    .borderRadius(14)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.currentTab === index ? $r('app.color.brand_primary_soft') : Color.Transparent)
    .clickEffect(AppMotion.CLICK_BTN)
    .accessibilityText(label)
    .onClick(() => {
      this.switchTab(index);
    })
  }

  @Builder
  private tabItem(index: number, icon: Resource, label: Resource) {
    Column({ space: 2 }) {
      SymbolGlyph(icon)
        .fontSize(20)
        .fontColor([this.currentTab === index ? $r('app.color.brand_primary') : $r('app.color.ink_secondary')])
        .scale({ x: this.currentTab === index ? 1.08 : 1.0, y: this.currentTab === index ? 1.08 : 1.0 })
        .animation({ curve: AppMotion.snappySpring() })
      Text(label)
        .fontSize(11)
        .fontWeight(this.currentTab === index ? FontWeight.Bold : FontWeight.Regular)
        .fontColor(this.currentTab === index ? $r('app.color.brand_primary') : $r('app.color.ink_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .clickEffect(AppMotion.CLICK_BTN)
    .accessibilityText(label)
    .onClick(() => {
      this.switchTab(index);
    })
  }

  build() {
    Navigation(this.pageStack) {
      Column() {
        if (!this.ready) {
          Column({ space: 12 }) {
            LoadingProgress()
              .width(36)
              .height(36)
              .color($r('app.color.brand_primary'))
            Text(this.privacyPending ? '' : '正在初始化智能扫描王...')
              .fontSize(13)
              .fontColor($r('app.color.ink_secondary'))
          }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
        } else {
          Stack({ alignContent: Alignment.BottomEnd }) {
            // 使用原生 Tabs 保活三大主页面：切换 Tab 零销毁重建、保留列表滚动位置与解码缓存、原生顺滑切页
            Tabs({ barPosition: BarPosition.End, index: this.currentTab, controller: this.tabsController }) {
              TabContent() {
                DocumentsHomePage({
                  onRequestScan: () => {
                    this.showQuickScanSheet = true;
                  }
                })
              }

              TabContent() {
                ToolboxPage()
              }

              TabContent() {
                SettingsPage()
              }
            }
            .barHeight(0)
            .scrollable(false)
            .animationDuration(240)
            .animationMode(AnimationMode.ACTION_FIRST)
            .onChange((idx: number) => {
              this.currentTab = idx;
            })
            .width('100%')
            .height('100%')
            .padding({
              left: this.isLargeScreen() ? 84 : 0,
              bottom: this.isLargeScreen() ? 0 : (58 + this.bottomInsetVp)
            })

            // 文档首页专属悬浮扫描 FAB（工具箱自带顶部扫描主卡、设置页保持静谧无干扰）
            if (this.currentTab === 0) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.camera'))
                  .fontSize(20)
                  .fontColor([Color.White])
                Text('扫描')
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Color.White)
              }
              .height(52)
              .padding({ left: 18, right: 20 })
              .borderRadius(26)
              .justifyContent(FlexAlign.Center)
              .backgroundColor($r('app.color.brand_primary'))
              .shadow({ radius: 14, color: $r('app.color.scan_fab_shadow'), offsetX: 0, offsetY: 6 })
              .margin({
                right: 18,
                bottom: this.isLargeScreen() ? Math.max(24, this.bottomInsetVp + 16) : (72 + this.bottomInsetVp)
              })
              .clickEffect(AppMotion.CLICK_FAB)
              .accessibilityText('新建扫描')
              .transition(AppMotion.panelTransition())
              .onClick(() => {
                this.showQuickScanSheet = true;
              })
            }

            if (this.isLargeScreen()) {
              this.sideNavRail()
            } else {
              this.bottomNavBar()
            }
          }
          .layoutWeight(1)
          .width('100%')
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: this.leftInsetVp, right: this.rightInsetVp })
      .backgroundColor($r('app.color.surface_page'))
      .bindSheet($$this.showQuickScanSheet, this.quickScanSheetBuilder(), {
        detents: [SheetSize.FIT_CONTENT],
        dragBar: true,
        backgroundColor: $r('app.color.surface_page')
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.surface_page'))
    .hideTitleBar(true)
    .mode(NavigationMode.Stack)
    .navDestination(this.pageMap)
  }
}
