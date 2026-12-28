import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { taskpool } from '@kit.ArkTS';
import { AppConstants } from '../common/Constants';
import { Logger } from '../common/Logger';
import { QuadCorners, ScanFilterType, generateId } from '../model/ScanModels';
import { RgbaImage } from '../core/ImageProcessor';
import { StorageService } from './StorageService';
import {
  composeIdCardTask,
  detectCornersTask,
  processScanPipelineTask
} from './ConcurrentTasks';

export interface ProcessedScanOutput {
  processedPath: string;
  width: number;
  height: number;
}

/**
 * Bridges HarmonyOS @kit.ImageKit (ImageSource / PixelMap / ImagePacker) with
 * the pure-ArkTS EdgeDetector, ImageProcessor, and IdCardComposer engines.
 *
 * 性能规范：解码/编码由系统异步 Native 接口完成；所有逐像素 CPU 密集运算通过
 * TaskPool（见 ConcurrentTasks.ets）在子线程执行，避免阻塞 UI 主线程导致丢帧/AppFreeze。
 */
export class ImageIOService {
  /**
   * Decodes an image file into an RGBA buffer downsampled so longest side <= maxSide.
   */
  public static async decodeToRgba(filePath: string, maxSide: number = AppConstants.MAX_PROCESSING_SIDE): Promise<RgbaImage> {
    let imageSource: image.ImageSource | null = null;
    let pixelMap: image.PixelMap | null = null;
    try {
      imageSource = image.createImageSource(filePath);
      const info: image.ImageInfo = await imageSource.getImageInfo();
      const origW: number = info.size.width;
      const origH: number = info.size.height;
      const longest: number = Math.max(origW, origH);
      let targetW: number = origW;
      let targetH: number = origH;
      if (longest > maxSide && maxSide > 0) {
        const scale: number = maxSide / longest;
        targetW = Math.max(16, Math.round(origW * scale));
        targetH = Math.max(16, Math.round(origH * scale));
      }

      const decodeOpts: image.DecodingOptions = {
        editable: true,
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredSize: { width: targetW, height: targetH }
      };
      pixelMap = await imageSource.createPixelMap(decodeOpts);
      const pmInfo: image.ImageInfo = await pixelMap.getImageInfo();
      const w: number = pmInfo.size.width;
      const h: number = pmInfo.size.height;
      const buffer: ArrayBuffer = new ArrayBuffer(w * h * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      return {
        data: new Uint8ClampedArray(buffer),
        width: w,
        height: h
      };
    } finally {
      if (pixelMap !== null) {
        try {
          await pixelMap.release();
        } catch (e) {
          Logger.warn('ImageIOService', `pixelMap release failed: ${JSON.stringify(e)}`);
        }
      }
      if (imageSource !== null) {
        try {
          await imageSource.release();
        } catch (e) {
          Logger.warn('ImageIOService', `imageSource release failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  /**
   * Decodes a file directly into a PixelMap suitable for previewing or OCR.
   */
  public static async decodeToPixelMap(filePath: string, maxSide: number = AppConstants.MAX_PROCESSING_SIDE): Promise<image.PixelMap> {
    const rgba: RgbaImage = await ImageIOService.decodeToRgba(filePath, maxSide);
    return ImageIOService.rgbaToPixelMap(rgba);
  }

  public static async rgbaToPixelMap(img: RgbaImage): Promise<image.PixelMap> {
    const buf: ArrayBuffer = img.data.buffer.slice(img.data.byteOffset, img.data.byteOffset + img.data.byteLength);
    const opts: image.InitializationOptions = {
      size: { width: img.width, height: img.height },
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: true
    };
    return await image.createPixelMap(buf, opts);
  }

  public static async saveRgbaAsJpeg(
    img: RgbaImage,
    targetPath: string,
    quality: number = AppConstants.DEFAULT_JPEG_QUALITY
  ): Promise<string> {
    let pixelMap: image.PixelMap | null = null;
    let packer: image.ImagePacker | null = null;
    let file: fileIo.File | null = null;
    try {
      pixelMap = await ImageIOService.rgbaToPixelMap(img);
      packer = image.createImagePacker();
      const safeQuality: number = Math.max(40, Math.min(100, Math.round(quality)));
      const packOpts: image.PackingOption = {
        format: 'image/jpeg',
        quality: safeQuality
      };
      const data: ArrayBuffer = await packer.packToData(pixelMap, packOpts);
      file = fileIo.openSync(
        targetPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      fileIo.writeSync(file.fd, data);
      return targetPath;
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          Logger.warn('ImageIOService', `close jpeg failed: ${JSON.stringify(e)}`);
        }
      }
      if (packer !== null) {
        try {
          await packer.release();
        } catch (e) {
          Logger.warn('ImageIOService', `packer release failed: ${JSON.stringify(e)}`);
        }
      }
      if (pixelMap !== null) {
        try {
          await pixelMap.release();
        } catch (e) {
          Logger.warn('ImageIOService', `saveRgbaAsJpeg pixelMap release failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  public static async detectDocumentCorners(filePath: string): Promise<QuadCorners> {
    const preview: RgbaImage = await ImageIOService.decodeToRgba(filePath, 420);
    const result: Object = await taskpool.execute(detectCornersTask, preview.data, preview.width, preview.height);
    return result as QuadCorners;
  }

  /**
   * Full processing pipeline: decode -> perspective warp -> rotate -> scan filter -> save JPEG.
   */
  public static async processAndSaveScan(
    originalPath: string,
    corners: QuadCorners,
    rotation: number,
    filter: ScanFilterType,
    quality: number = AppConstants.DEFAULT_JPEG_QUALITY
  ): Promise<ProcessedScanOutput> {
    const src: RgbaImage = await ImageIOService.decodeToRgba(originalPath, AppConstants.MAX_PROCESSING_SIDE);
    const filtered: RgbaImage = await ImageIOService.runPipeline(src, corners, rotation, filter,
      AppConstants.MAX_PROCESSING_SIDE, taskpool.Priority.HIGH);
    const outPath: string = StorageService.buildScanFilePath(`${generateId('proc')}.jpg`);
    await ImageIOService.saveRgbaAsJpeg(filtered, outPath, quality);
    return {
      processedPath: outPath,
      width: filtered.width,
      height: filtered.height
    };
  }

  /**
   * Fast preview PixelMap generation for real-time filter switching in CropEnhancePage.
   */
  public static async renderFilterPreview(
    originalPath: string,
    corners: QuadCorners,
    rotation: number,
    filter: ScanFilterType
  ): Promise<image.PixelMap> {
    const src: RgbaImage = await ImageIOService.decodeToRgba(originalPath, 760);
    const filtered: RgbaImage = await ImageIOService.runPipeline(src, corners, rotation, filter, 760,
      taskpool.Priority.HIGH);
    return await ImageIOService.rgbaToPixelMap(filtered);
  }

  private static emptyImage(): RgbaImage {
    return { data: new Uint8ClampedArray(0), width: 0, height: 0 };
  }

  private static async runPipeline(
    src: RgbaImage,
    corners: QuadCorners,
    rotation: number,
    filter: ScanFilterType,
    maxSide: number,
    priority: taskpool.Priority
  ): Promise<RgbaImage> {
    const task: taskpool.Task = new taskpool.Task(processScanPipelineTask, src, corners, rotation, filter, maxSide);
    const result: Object = await taskpool.execute(task, priority);
    return result as RgbaImage;
  }

  /**
   * Composes front and back ID card photos onto a 1:1 physical-scale A4 sheet JPEG.
   */
  public static async composeIdCardSheet(
    frontPath: string,
    backPath: string,
    applyWatermarkLines: boolean,
    filter: ScanFilterType
  ): Promise<ProcessedScanOutput> {
    let frontImg: RgbaImage = ImageIOService.emptyImage();
    let backImg: RgbaImage = ImageIOService.emptyImage();
    if (frontPath.length > 0) {
      frontImg = await ImageIOService.decodeToRgba(frontPath, 960);
    }
    if (backPath.length > 0) {
      backImg = await ImageIOService.decodeToRgba(backPath, 960);
    }
    const result: Object = await taskpool.execute(composeIdCardTask, frontImg, backImg, 1240, applyWatermarkLines, filter);
    const sheet: RgbaImage = result as RgbaImage;
    const outPath: string = StorageService.buildScanFilePath(`${generateId('idcard')}.jpg`);
    await ImageIOService.saveRgbaAsJpeg(sheet, outPath, 92);
    return {
      processedPath: outPath,
      width: sheet.width,
      height: sheet.height
    };
  }
}
