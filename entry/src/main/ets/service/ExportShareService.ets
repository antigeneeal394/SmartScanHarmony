import { common } from '@kit.AbilityKit';
import { picker, fileIo } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { AppConstants } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppSettings, ScanDocument, generateId } from '../model/ScanModels';
import { PdfBuildOptions } from '../core/PdfGenerator';
import { StorageService } from './StorageService';
import { buildPdfFileTask } from './ConcurrentTasks';
import { taskpool } from '@kit.ArkTS';
import { KnockSharePayload, KnockShareService } from './KnockShareService';

export interface GeneratedPdfResult {
  pdfPath: string;
  fileSizeBytes: number;
  pageCount: number;
}

/**
 * Handles gallery importing, multi-page PDF generation, DocumentViewPicker saving,
 * Share Kit system sharing, and pasteboard copying (all HarmonyOS 5.0+ zero-permission APIs).
 */
export class ExportShareService {
  /**
   * Opens system PhotoViewPicker (no permission required on HarmonyOS 5.0+)
   * and copies selected photos into the app sandbox.
   */
  public static async pickImagesFromGallery(maxCount: number = AppConstants.MAX_BATCH_IMPORT): Promise<string[]> {
    const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = maxCount;
    const photoPicker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
    const result: photoAccessHelper.PhotoSelectResult = await photoPicker.select(options);
    const savedPaths: string[] = [];
    for (let i = 0; i < result.photoUris.length; i++) {
      const uri: string = result.photoUris[i];
      const sandboxPath: string = StorageService.copyUriToSandbox(uri, `${generateId('orig')}_${i}.jpg`);
      savedPaths.push(sandboxPath);
    }
    return savedPaths;
  }

  /**
   * Builds a multi-page PDF from document pages using pure-ArkTS PdfGenerator.
   * 文件读取 + PDF 拼装 + 写盘在 TaskPool 子线程执行（buildPdfFileTask），主线程只负责路径计算。
   */
  public static async generateDocumentPdf(doc: ScanDocument, settings: AppSettings): Promise<GeneratedPdfResult> {
    if (doc.pages.length === 0) {
      throw new Error('当前文档没有可导出的页面');
    }
    const paths: string[] = [];
    const widths: number[] = [];
    const heights: number[] = [];
    for (let i = 0; i < doc.pages.length; i++) {
      const page = doc.pages[i];
      paths.push(page.processedPath.length > 0 ? page.processedPath : page.originalPath);
      widths.push(page.width);
      heights.push(page.height);
    }
    const options: PdfBuildOptions = {
      title: doc.title,
      pageSize: settings.pageSize,
      marginPt: 18,
      watermarkText: settings.watermarkText,
      includePageNumbers: settings.includePageNumbers,
      author: '智扫扫描 SmartScan'
    };
    const safeTitle: string = doc.title.replace(/[\\/:*?"<>|]/g, '_').substring(0, 64);
    const outPath: string = StorageService.buildExportFilePath(`${safeTitle}_${Date.now()}.pdf`);
    const sizeResult: Object = await taskpool.execute(buildPdfFileTask, paths, widths, heights, options, outPath);

    return {
      pdfPath: outPath,
      fileSizeBytes: sizeResult as number,
      pageCount: doc.pages.length
    };
  }

  /**
   * Lets user save a PDF or text file to any public folder via system DocumentViewPicker.
   */
  public static async saveFileToUserDirectory(
    context: common.UIAbilityContext,
    sandboxFilePath: string,
    suggestedFileName: string,
    suffixChoices: string[]
  ): Promise<boolean> {
    const saveOptions: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    saveOptions.newFileNames = [suggestedFileName];
    saveOptions.fileSuffixChoices = suffixChoices;
    const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const uris: string[] = await docPicker.save(saveOptions);
    if (!uris || uris.length === 0) {
      return false;
    }

    const bytes: Uint8Array = StorageService.readFileBytes(sandboxFilePath);
    let dst: fileIo.File | null = null;
    try {
      dst = fileIo.openSync(
        uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const copyBuf: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      fileIo.writeSync(dst.fd, copyBuf);
      return true;
    } finally {
      if (dst !== null) {
        try {
          fileIo.closeSync(dst);
        } catch (e) {
          Logger.warn('ExportShareService', `close saved doc failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  /**
   * Launches the HarmonyOS 5.0+ system share panel for a sandbox PDF or image file.
   * 与碰一碰分享共用 SharedData 构造（含 thumbnailUri 预览图），分享面板中同样包含“华为分享”附近设备。
   */
  public static async shareSandboxFile(
    context: common.UIAbilityContext,
    sandboxPath: string,
    title: string,
    isPdf: boolean,
    thumbnailPath?: string
  ): Promise<void> {
    const payload: KnockSharePayload = {
      filePath: sandboxPath,
      isPdf: isPdf,
      thumbnailPath: thumbnailPath !== undefined ? thumbnailPath : (isPdf ? '' : sandboxPath)
    };
    const shareData: systemShare.SharedData = KnockShareService.buildFileSharedData(payload, title);
    const controller: systemShare.ShareController = new systemShare.ShareController(shareData);
    await controller.show(context, {
      previewMode: isPdf ? systemShare.SharePreviewMode.DEFAULT : systemShare.SharePreviewMode.DETAIL,
      selectionMode: systemShare.SelectionMode.SINGLE
    });
  }

  public static async sharePlainText(
    context: common.UIAbilityContext,
    title: string,
    content: string
  ): Promise<void> {
    const shareData: systemShare.SharedData = new systemShare.SharedData({
      utd: utd.UniformDataType.PLAIN_TEXT,
      content: content,
      title: title
    });
    const controller: systemShare.ShareController = new systemShare.ShareController(shareData);
    await controller.show(context, {
      previewMode: systemShare.SharePreviewMode.DEFAULT,
      selectionMode: systemShare.SelectionMode.SINGLE
    });
  }

  public static async copyTextToClipboard(text: string): Promise<void> {
    const pasteData: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    const systemPasteboard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
    await systemPasteboard.setData(pasteData);
  }
}
