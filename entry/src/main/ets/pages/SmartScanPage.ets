import { promptAction } from '@kit.ArkUI';
import {
  DocType,
  DocumentScanner,
  DocumentScannerConfig,
  EditTab,
  FilterId,
  SaveOption,
  ShootingMode
} from '@kit.VisionKit';
import { FolderId, RouteName } from '../common/Constants';
import { Logger } from '../common/Logger';
import {
  DocumentDetailRouteParam,
  ScanFilterType,
  ScanLaunchMode,
  ScanPage,
  SmartScanRouteParam,
  createDefaultCorners,
  defaultScanTitle,
  generateId
} from '../model/ScanModels';
import { DocumentRepository } from '../service/DocumentRepository';
import { StorageService } from '../service/StorageService';

/**
 * Native HarmonyOS 5.0+ Document Scanner backed by @kit.VisionKit DocumentScanner.
 * Supports AI edge detection, automatic shutter, multi-page capture, and sheet-to-Excel extraction.
 */
@Component
export struct SmartScanPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @Prop routeParam: SmartScanRouteParam = { mode: ScanLaunchMode.DOCUMENT, targetDocId: '' };
  private docScanConfig: DocumentScannerConfig = new DocumentScannerConfig();

  aboutToAppear(): void {
    const isSheet: boolean = this.routeParam.mode === ScanLaunchMode.SHEET;
    const repo = DocumentRepository.getInstance();
    const defaultFilter = repo.getSettings().defaultFilter;

    this.docScanConfig.supportType = isSheet ? [DocType.DOC, DocType.SHEET] : [DocType.DOC];
    this.docScanConfig.isGallerySupported = true;
    this.docScanConfig.editTabs = [EditTab.ROTATE_TAB, EditTab.DELETE_TAB, EditTab.RESHOOT_TAB];
    this.docScanConfig.defaultShootingMode = ShootingMode.AUTO;
    this.docScanConfig.isShareable = true;
    this.docScanConfig.saveOptions = isSheet ? [SaveOption.JPG, SaveOption.EXCEL] : [SaveOption.JPG, SaveOption.PDF];
    this.docScanConfig.maxShotCount = 20;

    if (defaultFilter === ScanFilterType.BLACK_WHITE) {
      this.docScanConfig.defaultFilterId = FilterId.MONOCHROME;
    } else if (defaultFilter === ScanFilterType.ORIGINAL) {
      this.docScanConfig.defaultFilterId = FilterId.ORIGINAL;
    } else {
      this.docScanConfig.defaultFilterId = FilterId.STRENGTHEN;
    }
  }

  private async handleScanResult(code: number, saveType: SaveOption, uris: string[]): Promise<void> {
    Logger.info('SmartScanPage', `onResult code=${code}, saveType=${saveType}, uris=${uris.length}`);
    if (code !== 200 || uris.length === 0) {
      this.pageStack.pop();
      return;
    }

    if (saveType === SaveOption.EXCEL) {
      promptAction.showToast({ message: `表格识别成功，已生成 ${uris.length} 个 Excel 文件` });
      this.pageStack.pop();
      return;
    }

    if (saveType === SaveOption.PDF) {
      promptAction.showToast({ message: '系统扫描已导出 PDF，可分享或保存' });
      this.pageStack.pop();
      return;
    }

    // Copy Vision Kit JPEG results into app sandbox and save to DocumentRepository
    try {
      const repo: DocumentRepository = DocumentRepository.getInstance();
      const pages: ScanPage[] = [];
      for (let i = 0; i < uris.length; i++) {
        const localPath: string = await StorageService.copyUriToSandboxAsync(uris[i], `${generateId('scan')}_${i}.jpg`);
        pages.push({
          id: generateId('pg'),
          originalPath: localPath,
          processedPath: localPath,
          width: 0,
          height: 0,
          rotation: 0,
          filter: repo.getSettings().defaultFilter,
          corners: createDefaultCorners(),
          ocrText: '',
          createdAt: Date.now()
        });
      }

      if (this.routeParam.targetDocId.length > 0) {
        await repo.appendPagesToDocument(this.routeParam.targetDocId, pages);
        promptAction.showToast({ message: `已添加 ${pages.length} 页到当前文档` });
        this.pageStack.pop();
      } else {
        const created = await repo.createDocument(defaultScanTitle('AI扫描'), pages, FolderId.DEFAULT);
        const param: DocumentDetailRouteParam = { docId: created.id };
        this.pageStack.replacePathByName(RouteName.DOCUMENT_DETAIL, param);
      }
    } catch (err) {
      Logger.error('SmartScanPage', `save scan result failed: ${JSON.stringify(err)}`);
      promptAction.showToast({ message: '保存扫描结果失败，请重试' });
      this.pageStack.pop();
    }
  }

  build() {
    NavDestination() {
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
    }
    .hideTitleBar(true)
  }
}
