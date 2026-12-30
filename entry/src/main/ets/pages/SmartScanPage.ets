import {
  DocType,
  DocumentScanner,
  DocumentScannerConfig,
  EditTab,
  FilterId,
  SaveOption,
  ShootingMode
} from '@kit.VisionKit';
import { FolderId, RouteName, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import {
  DocumentDetailRouteParam,
  ScanFilterType,
  ScanLaunchMode,
  ScanPage,
  SmartScanRouteParam,
  createDefaultCorners,
  createDefaultTune,
  defaultScanTitle,
  generateId
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { ImageIOService } from '../service/ImageIOService';
import { StorageService } from '../service/StorageService';

/**
 * Native HarmonyOS 5.0+ Document Scanner backed by @kit.VisionKit DocumentScanner.
 * Supports AI edge detection, automatic shutter, multi-page capture, and sheet-to-Excel extraction.
 */
@Component
export struct SmartScanPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.LEFT_INSET_VP) leftInsetVp: number = 0;
  @StorageProp(StorageKey.RIGHT_INSET_VP) rightInsetVp: number = 0;
  @Prop routeParam: SmartScanRouteParam = { mode: ScanLaunchMode.DOCUMENT, targetDocId: '' };
  @State scannerSupported: boolean = false;
  @State isSaving: boolean = false;
  private disposed: boolean = false;
  private docScanConfig: DocumentScannerConfig | null = null;

  aboutToDisappear(): void {
    this.disposed = true;
  }

  aboutToAppear(): void {
    try {
      this.scannerSupported = canIUse('SystemCapability.AI.Component.DocScan');
    } catch (err) {
      Logger.warn('SmartScanPage', `canIUse DocScan failed: ${JSON.stringify(err)}`);
      this.scannerSupported = false;
    }
    if (!this.scannerSupported) {
      return;
    }

    const isSheet: boolean = this.routeParam.mode === ScanLaunchMode.SHEET;
    const repo = DocumentRepository.getInstance();
    const defaultFilter = repo.getSettings().defaultFilter;
    const cfg: DocumentScannerConfig = new DocumentScannerConfig();

    cfg.supportType = isSheet ? [DocType.DOC, DocType.SHEET] : [DocType.DOC];
    cfg.isGallerySupported = true;
    cfg.editTabs = [EditTab.ROTATE_TAB, EditTab.DELETE_TAB, EditTab.RESHOOT_TAB];
    cfg.defaultShootingMode = ShootingMode.AUTO;
    cfg.isShareable = true;
    cfg.saveOptions = isSheet ? [SaveOption.JPG, SaveOption.EXCEL] : [SaveOption.JPG, SaveOption.PDF];
    cfg.maxShotCount = 20;

    if (defaultFilter === ScanFilterType.BLACK_WHITE) {
      cfg.defaultFilterId = FilterId.MONOCHROME;
    } else if (defaultFilter === ScanFilterType.ORIGINAL) {
      cfg.defaultFilterId = FilterId.ORIGINAL;
    } else {
      cfg.defaultFilterId = FilterId.STRENGTHEN;
    }
    this.docScanConfig = cfg;
  }

  private async handleScanResult(code: number, saveType: SaveOption, uris: string[]): Promise<void> {
    Logger.info('SmartScanPage', `onResult code=${code}, saveType=${saveType}, uris=${uris.length}`);
    if (this.disposed || this.isSaving) {
      return;
    }
    if (code !== 200 || uris.length === 0) {
      this.pageStack.pop();
      return;
    }

    if (saveType === SaveOption.EXCEL) {
      UiFeedback.showToast(this.getUIContext(), `表格识别成功，已生成 ${uris.length} 个 Excel 文件`);
      this.pageStack.pop();
      return;
    }

    if (saveType === SaveOption.PDF) {
      UiFeedback.showToast(this.getUIContext(), '系统扫描已导出 PDF，可分享或保存');
      this.pageStack.pop();
      return;
    }

    // Copy Vision Kit JPEG results into app sandbox and save to DocumentRepository
    this.isSaving = true;
    try {
      const repo: DocumentRepository = DocumentRepository.getInstance();
      const pages: ScanPage[] = [];
      for (let i = 0; i < uris.length; i++) {
        const localPath: string = await StorageService.copyUriToSandboxAsync(uris[i], `${generateId('scan')}_${i}.jpg`);
        const dims: number[] = await ImageIOService.getImageDimensions(localPath);
        pages.push({
          id: generateId('pg'),
          originalPath: localPath,
          processedPath: localPath,
          width: dims[0],
          height: dims[1],
          rotation: 0,
          filter: repo.getSettings().defaultFilter,
          corners: createDefaultCorners(),
          ocrText: '',
          createdAt: Date.now(),
          tune: createDefaultTune()
        });
      }
      if (this.disposed) {
        return;
      }

      if (this.routeParam.targetDocId.length > 0) {
        await repo.appendPagesToDocument(this.routeParam.targetDocId, pages);
        if (!this.disposed) {
          UiFeedback.showToast(this.getUIContext(), `已添加 ${pages.length} 页到当前文档`);
          this.pageStack.pop();
        }
      } else {
        const created = await repo.createDocument(defaultScanTitle('AI扫描'), pages, FolderId.DEFAULT);
        if (!this.disposed) {
          const param: DocumentDetailRouteParam = { docId: created.id };
          this.pageStack.replacePathByName(RouteName.DOCUMENT_DETAIL, param);
        }
      }
    } catch (err) {
      Logger.error('SmartScanPage', `save scan result failed: ${JSON.stringify(err)}`);
      if (!this.disposed) {
        UiFeedback.showToast(this.getUIContext(), '保存扫描结果失败，请重试');
        this.pageStack.pop();
      }
    } finally {
      this.isSaving = false;
    }
  }

  build() {
    NavDestination() {
      if (this.scannerSupported && this.docScanConfig !== null) {
        Stack() {
          DocumentScanner({
            scannerConfig: this.docScanConfig,
            onResult: (code: number, saveType: SaveOption, uris: string[]) => {
              this.handleScanResult(code, saveType, uris);
            }
          })
            .width('100%')
            .height('100%')
        }
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Black)
      } else {
        Column({ space: 16 }) {
          SymbolGlyph($r('sys.symbol.camera'))
            .fontSize(48)
            .fontColor([$r('app.color.ink_tertiary')])
          Text('当前设备暂不支持系统 AI 文档扫描')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
          Text('可返回工具箱使用「图片转扫描件」从相册导入并离线四点透视矫正。')
            .fontSize(13)
            .fontColor($r('app.color.ink_secondary'))
            .textAlign(TextAlign.Center)
            .lineHeight(20)
            .padding({ left: 24, right: 24 })
          Button('返回')
            .constraintSize({ minHeight: 44 })
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.brand_primary'))
            .borderRadius(22)
            .padding({ left: 32, right: 32, top: 8, bottom: 8 })
            .clickEffect(AppMotion.CLICK_BTN)
            .onClick(() => {
              this.pageStack.pop();
            })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .padding({
          top: this.topInsetVp,
          bottom: this.bottomInsetVp,
          left: this.leftInsetVp,
          right: this.rightInsetVp
        })
        .backgroundColor($r('app.color.surface_page'))
      }
    }
    .hideTitleBar(true)
    .onBackPressed(() => this.isSaving)
  }
}
