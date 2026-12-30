import { common } from '@kit.AbilityKit';
import { picker, fileIo } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { AppConstants } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppSettings, PdfCompressionLevel, ScanDocument, generateId } from '../model/ScanModels';
import { PdfBuildOptions } from '../core/PdfGenerator';
import { StorageService } from './StorageService';
import { ImageIOService, ProcessedScanOutput } from './ImageIOService';
import { buildPdfFileTask } from './ConcurrentTasks';
import { taskpool } from '@kit.ArkTS';
import { KnockSharePayload, KnockShareService } from './KnockShareService';

export interface GeneratedPdfResult {
  pdfPath: string;
  fileSizeBytes: number;
  pageCount: number;
  compression: PdfCompressionLevel;
}

export interface GeneratedLongImageResult {
  imagePath: string;
  fileSizeBytes: number;
  width: number;
  height: number;
}

const PHOTO_PICKER_SYSCAP: string = 'SystemCapability.FileManagement.PhotoAccessHelper.Core';
const FILE_PICKER_SYSCAP: string = 'SystemCapability.FileManagement.UserFileService';
const SYSTEM_SHARE_SYSCAP: string = 'SystemCapability.Collaboration.SystemShare';
const PASTEBOARD_SYSCAP: string = 'SystemCapability.MiscServices.Pasteboard';

/**
 * Handles gallery importing, multi-page PDF generation (with compression tiers),
 * vertical long-image stitching, DocumentViewPicker saving, Share Kit system sharing,
 * and pasteboard copying (all HarmonyOS 5.0+ zero-permission APIs).
 */
export class ExportShareService {
  private static checkCap(syscap: string): boolean {
    try {
      return canIUse(syscap);
    } catch (err) {
      Logger.warn('ExportShareService', `canIUse(${syscap}) failed: ${JSON.stringify(err)}`);
      return false;
    }
  }

  /**
   * Opens system PhotoViewPicker (no permission required on HarmonyOS 5.0+)
   * and copies selected photos into the app sandbox.
   */
  public static async pickImagesFromGallery(maxCount: number = AppConstants.MAX_BATCH_IMPORT): Promise<string[]> {
    if (!ExportShareService.checkCap(PHOTO_PICKER_SYSCAP)) {
      throw new Error('当前设备不支持图库选择器');
    }
    const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = maxCount;
    const photoPicker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
    let result: photoAccessHelper.PhotoSelectResult;
    try {
      result = await photoPicker.select(options);
    } catch (err) {
      Logger.error('ExportShareService', `photoPicker.select failed: ${JSON.stringify(err)}`);
      throw new Error('打开系统图库失败');
    }
    const savedPaths: string[] = [];
    for (let i = 0; i < result.photoUris.length; i++) {
      const uri: string = result.photoUris[i];
      const sandboxPath: string = await StorageService.copyUriToSandboxAsync(uri, `${generateId('orig')}_${i}.jpg`);
      savedPaths.push(sandboxPath);
    }
    return savedPaths;
  }

  /**
   * Builds a multi-page PDF from document pages using pure-ArkTS PdfGenerator.
   * 支持 3 档体积控制（HIGH 高清 / STANDARD 标准 / COMPACT 小体积）。
   * 文件读取 + PDF 拼装 + 写盘在 TaskPool 子线程执行（buildPdfFileTask）。
   */
  public static async generateDocumentPdf(
    doc: ScanDocument,
    settings: AppSettings,
    compression: PdfCompressionLevel = PdfCompressionLevel.HIGH
  ): Promise<GeneratedPdfResult> {
    if (doc.pages.length === 0) {
      throw new Error('当前文档没有可导出的页面');
    }
    const paths: string[] = [];
    const widths: number[] = [];
    const heights: number[] = [];
    const tempFiles: string[] = [];

    try {
      for (let i = 0; i < doc.pages.length; i++) {
        const page = doc.pages[i];
        const srcPath: string = page.processedPath.length > 0 ? page.processedPath : page.originalPath;
        if (compression === PdfCompressionLevel.HIGH) {
          paths.push(srcPath);
          widths.push(page.width);
          heights.push(page.height);
        } else {
          const maxSide: number = compression === PdfCompressionLevel.COMPACT ? 1000 : 1400;
          const quality: number = compression === PdfCompressionLevel.COMPACT ? 58 : 76;
          const tmpPath: string = StorageService.buildExportFilePath(`${generateId('cmp')}_${i}.jpg`);
          const recompressed: ProcessedScanOutput = await ImageIOService.recompressToJpegFile(
            srcPath,
            tmpPath,
            maxSide,
            quality
          );
          tempFiles.push(tmpPath);
          paths.push(recompressed.processedPath);
          widths.push(recompressed.width);
          heights.push(recompressed.height);
        }
      }

      const options: PdfBuildOptions = {
        title: doc.title,
        pageSize: settings.pageSize,
        marginPt: 18,
        watermarkText: settings.watermarkText,
        includePageNumbers: settings.includePageNumbers,
        author: '智能扫描王 SmartScan'
      };
      const cleanedTitle: string = doc.title.replace(/[\\/:*?"<>|]/g, '_').trim().substring(0, 64);
      const safeTitle: string = cleanedTitle.length > 0 ? cleanedTitle : 'scan';
      const suffix: string = compression === PdfCompressionLevel.HIGH ? '' : `_${compression}`;
      const outPath: string = StorageService.buildExportFilePath(`${safeTitle}${suffix}_${Date.now()}.pdf`);
      const sizeResult: Object = await taskpool.execute(buildPdfFileTask, paths, widths, heights, options, outPath);

      return {
        pdfPath: outPath,
        fileSizeBytes: sizeResult as number,
        pageCount: doc.pages.length,
        compression: compression
      };
    } catch (err) {
      Logger.error('ExportShareService', `generateDocumentPdf failed: ${JSON.stringify(err)}`);
      throw new Error('生成 PDF 文档失败');
    } finally {
      for (let i = 0; i < tempFiles.length; i++) {
        StorageService.deleteFileSafe(tempFiles[i]);
      }
    }
  }

  /**
   * 将多页文档垂直拼接为一张高清长图 JPEG（便于微信/群聊直接查看）。
   */
  public static async generateLongImage(
    doc: ScanDocument,
    quality: number = AppConstants.DEFAULT_JPEG_QUALITY
  ): Promise<GeneratedLongImageResult> {
    if (doc.pages.length === 0) {
      throw new Error('当前文档没有可拼接的页面');
    }
    const paths: string[] = [];
    for (let i = 0; i < doc.pages.length; i++) {
      const p = doc.pages[i];
      paths.push(p.processedPath.length > 0 ? p.processedPath : p.originalPath);
    }
    const cleanedTitle: string = doc.title.replace(/[\\/:*?"<>|]/g, '_').trim().substring(0, 64);
    const safeTitle: string = cleanedTitle.length > 0 ? cleanedTitle : 'scan';
    const outPath: string = StorageService.buildExportFilePath(`${safeTitle}_long_${Date.now()}.jpg`);
    const out: ProcessedScanOutput = await ImageIOService.stitchPagesToLongImage(paths, outPath, quality);
    return {
      imagePath: out.processedPath,
      fileSizeBytes: StorageService.getFileSize(out.processedPath),
      width: out.width,
      height: out.height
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
    if (!ExportShareService.checkCap(FILE_PICKER_SYSCAP)) {
      throw new Error('当前设备不支持文件保存选择器');
    }
    const saveOptions: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    saveOptions.newFileNames = [suggestedFileName];
    saveOptions.fileSuffixChoices = suffixChoices;
    const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    let uris: string[];
    try {
      uris = await docPicker.save(saveOptions);
    } catch (err) {
      Logger.error('ExportShareService', `docPicker.save failed: ${JSON.stringify(err)}`);
      throw new Error('打开文件保存选择器失败');
    }
    if (!uris || uris.length === 0) {
      return false;
    }

    let src: fileIo.File | null = null;
    let dst: fileIo.File | null = null;
    try {
      src = await fileIo.open(sandboxFilePath, fileIo.OpenMode.READ_ONLY);
      dst = await fileIo.open(
        uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      await fileIo.copyFile(src.fd, dst.fd);
      return true;
    } catch (err) {
      Logger.error('ExportShareService', `saveFileToUserDirectory copy failed: ${JSON.stringify(err)}`);
      throw new Error('保存文件到系统目录失败');
    } finally {
      if (src !== null) {
        try {
          await fileIo.close(src);
        } catch (e) {
          Logger.warn('ExportShareService', `close src doc failed: ${JSON.stringify(e)}`);
        }
      }
      if (dst !== null) {
        try {
          await fileIo.close(dst);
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
    if (!ExportShareService.checkCap(SYSTEM_SHARE_SYSCAP)) {
      throw new Error('当前设备不支持系统分享面板');
    }
    try {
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
    } catch (err) {
      Logger.error('ExportShareService', `shareSandboxFile failed: ${JSON.stringify(err)}`);
      throw new Error('拉起系统分享面板失败');
    }
  }

  public static async sharePlainText(
    context: common.UIAbilityContext,
    title: string,
    content: string
  ): Promise<void> {
    if (!ExportShareService.checkCap(SYSTEM_SHARE_SYSCAP)) {
      throw new Error('当前设备不支持系统分享面板');
    }
    try {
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
    } catch (err) {
      Logger.error('ExportShareService', `sharePlainText failed: ${JSON.stringify(err)}`);
      throw new Error('拉起文本分享面板失败');
    }
  }

  public static async copyTextToClipboard(text: string): Promise<void> {
    if (!ExportShareService.checkCap(PASTEBOARD_SYSCAP)) {
      throw new Error('当前设备不支持剪贴板服务');
    }
    try {
      const pasteData: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      const systemPasteboard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      await systemPasteboard.setData(pasteData);
    } catch (err) {
      Logger.error('ExportShareService', `copyTextToClipboard failed: ${JSON.stringify(err)}`);
      throw new Error('复制到剪贴板失败');
    }
  }
}
