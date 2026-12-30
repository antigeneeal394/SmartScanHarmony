import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { taskpool } from '@kit.ArkTS';
import { AppConstants } from '../common/Constants';
import { Logger } from '../common/Logger';
import { ImageTuneParams, QuadCorners, ScanFilterType, createDefaultTune, generateId } from '../model/ScanModels';
import { QuadDetectionResult } from '../core/EdgeDetector';
import { DocumentIntelligence, RgbaImage } from '../core/ImageProcessor';
import { BrushStrokeOp, SignaturePlacement } from '../core/PageAnnotator';
import { StorageService } from './StorageService';
import {
  analyzeAutoEnhanceTask,
  analyzeDocumentIntelligenceTask,
  applyAnnotationsTask,
  applyColorTuneTask,
  composeIdCardTask,
  detectBookGutterTask,
  detectCornersDetailedTask,
  detectCornersTask,
  prepareOcrImageTask,
  processScanPipelineTask,
  renderBaseStageTask,
  snapCornersTask,
  splitBookSpreadTask,
  stitchLongImageTask
} from './ConcurrentTasks';

export interface ProcessedScanOutput {
  processedPath: string;
  width: number;
  height: number;
}

/**
 * Bridges HarmonyOS @kit.ImageKit (ImageSource / PixelMap / ImagePacker) with
 * the pure-ArkTS EdgeDetector, ImageProcessor, IdCardComposer, PageAnnotator,
 * BookSplitter, and LongImageStitcher engines.
 *
 * 性能规范：解码/编码由系统异步 Native 接口完成；所有逐像素 CPU 密集运算通过
 * TaskPool（见 ConcurrentTasks.ets）在子线程执行，避免阻塞 UI 主线程导致丢帧/AppFreeze。
 */
export class ImageIOService {
  /** 仅读取图片头部的宽高（不解码像素），用于预览/编辑画布坐标换算。 */
  public static async getImageDimensions(filePath: string): Promise<number[]> {
    let imageSource: image.ImageSource | null = null;
    try {
      imageSource = image.createImageSource(filePath);
      const info: image.ImageInfo = await imageSource.getImageInfo();
      return [info.size.width, info.size.height];
    } catch (err) {
      Logger.warn('ImageIOService', `getImageDimensions failed: ${JSON.stringify(err)}`);
      return [1000, 1400];
    } finally {
      if (imageSource !== null) {
        try {
          await imageSource.release();
        } catch (e) {
          Logger.warn('ImageIOService', `getImageDimensions release failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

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
    try {
      const buf: ArrayBuffer = img.data.buffer.slice(img.data.byteOffset, img.data.byteOffset + img.data.byteLength);
      const opts: image.InitializationOptions = {
        size: { width: img.width, height: img.height },
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true
      };
      return await image.createPixelMap(buf, opts);
    } catch (err) {
      Logger.error('ImageIOService', `rgbaToPixelMap failed: ${JSON.stringify(err)}`);
      throw new Error('图像位图创建失败');
    }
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
      file = await fileIo.open(
        targetPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      await fileIo.write(file.fd, data);
      return targetPath;
    } catch (err) {
      Logger.error('ImageIOService', `saveRgbaAsJpeg failed: ${JSON.stringify(err)}`);
      throw new Error('保存扫描图片失败');
    } finally {
      if (file !== null) {
        try {
          await fileIo.close(file);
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

  /**
   * 按指定长边上限与 JPEG 质量将原图重压缩为导出临时文件（用于 PDF 压缩档位，全异步不阻塞主线程）。
   */
  public static async recompressToJpegFile(
    sourcePath: string,
    targetPath: string,
    maxSide: number,
    quality: number
  ): Promise<ProcessedScanOutput> {
    let imageSource: image.ImageSource | null = null;
    let pixelMap: image.PixelMap | null = null;
    let packer: image.ImagePacker | null = null;
    let file: fileIo.File | null = null;
    try {
      imageSource = image.createImageSource(sourcePath);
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
      pixelMap = await imageSource.createPixelMap({
        editable: false,
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredSize: { width: targetW, height: targetH }
      });
      const pmInfo: image.ImageInfo = await pixelMap.getImageInfo();
      packer = image.createImagePacker();
      const safeQuality: number = Math.max(40, Math.min(98, Math.round(quality)));
      const data: ArrayBuffer = await packer.packToData(pixelMap, {
        format: 'image/jpeg',
        quality: safeQuality
      });
      file = await fileIo.open(
        targetPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      await fileIo.write(file.fd, data);
      return {
        processedPath: targetPath,
        width: pmInfo.size.width,
        height: pmInfo.size.height
      };
    } catch (err) {
      Logger.error('ImageIOService', `recompressToJpegFile failed: ${JSON.stringify(err)}`);
      throw new Error('图像重压缩失败');
    } finally {
      if (file !== null) {
        try {
          await fileIo.close(file);
        } catch (e) {
          Logger.warn('ImageIOService', `close recompressed jpeg failed: ${JSON.stringify(e)}`);
        }
      }
      if (packer !== null) {
        try {
          await packer.release();
        } catch (e) {
          Logger.warn('ImageIOService', `recompress packer release failed: ${JSON.stringify(e)}`);
        }
      }
      if (pixelMap !== null) {
        try {
          await pixelMap.release();
        } catch (e) {
          Logger.warn('ImageIOService', `recompress pixelMap release failed: ${JSON.stringify(e)}`);
        }
      }
      if (imageSource !== null) {
        try {
          await imageSource.release();
        } catch (e) {
          Logger.warn('ImageIOService', `recompress imageSource release failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  public static async detectDocumentCorners(filePath: string): Promise<QuadCorners> {
    const preview: RgbaImage = await ImageIOService.decodeToRgba(filePath, 480);
    return await ImageIOService.detectCornersFromRgba(preview);
  }

  /** 多假设离线 AI 边缘检测（返回四角坐标、置信度 0..1 与命中策略），高分辨率支持亚像素边缘吸附。 */
  public static async detectDocumentCornersDetailed(filePath: string): Promise<QuadDetectionResult> {
    const preview: RgbaImage = await ImageIOService.decodeToRgba(filePath, 480);
    return await ImageIOService.detectCornersDetailedFromRgba(preview);
  }

  /** 直接对已解码的缩略 RGBA 执行边缘检测，避免同一张图重复磁盘解码。 */
  public static async detectCornersFromRgba(preview: RgbaImage): Promise<QuadCorners> {
    try {
      const task: taskpool.Task = new taskpool.Task(detectCornersTask, preview.data, preview.width, preview.height);
      task.setTransferList([]);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      return result as QuadCorners;
    } catch (err) {
      Logger.error('ImageIOService', `detectCornersFromRgba failed: ${JSON.stringify(err)}`);
      throw new Error('文档边缘检测失败');
    }
  }

  /** 直接对已解码的 RGBA 执行多假设离线边缘检测与亚像素吸附，返回详细置信度。 */
  public static async detectCornersDetailedFromRgba(preview: RgbaImage): Promise<QuadDetectionResult> {
    try {
      const task: taskpool.Task = new taskpool.Task(
        detectCornersDetailedTask,
        preview.data,
        preview.width,
        preview.height
      );
      task.setTransferList([]);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      return result as QuadDetectionResult;
    } catch (err) {
      Logger.error('ImageIOService', `detectCornersDetailedFromRgba failed: ${JSON.stringify(err)}`);
      throw new Error('文档边缘检测失败');
    }
  }

  /** 对用户手动摆放的四角执行全分辨率亚像素梯度峰值磁吸微调。 */
  public static async snapCornersFromRgba(
    preview: RgbaImage,
    approxCorners: QuadCorners
  ): Promise<QuadCorners> {
    try {
      const task: taskpool.Task = new taskpool.Task(
        snapCornersTask,
        preview.data,
        preview.width,
        preview.height,
        approxCorners
      );
      task.setTransferList([]);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      return result as QuadCorners;
    } catch (err) {
      Logger.error('ImageIOService', `snapCornersFromRgba failed: ${JSON.stringify(err)}`);
      throw new Error('边缘磁吸微调失败');
    }
  }

  /**
   * 离线 OCR 专用解码与自适应前置增强（最高 2048px）：
   * 检测到暗光/阴影/低对比时在 TaskPool 中自动去阴影与微锐化，再转成 PixelMap 供端侧 OCR 模型识别；
   * 若增强路径异常，则安全降级回原始高清解码，确保 OCR 永不中断。
   */
  public static async decodeAndPrepareOcrPixelMap(filePath: string): Promise<image.PixelMap> {
    try {
      const rgba: RgbaImage = await ImageIOService.decodeToRgba(filePath, 2048);
      const task: taskpool.Task = new taskpool.Task(prepareOcrImageTask, rgba);
      const prepared: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      return await ImageIOService.rgbaToPixelMap(prepared as RgbaImage);
    } catch (err) {
      Logger.warn('ImageIOService', `decodeAndPrepareOcrPixelMap fallback direct decode: ${JSON.stringify(err)}`);
      return await ImageIOService.decodeToPixelMap(filePath, 2048);
    }
  }

  /**
   * Full offline processing pipeline:
   * decode -> perspective warp -> 90° rotate -> fine-angle deskew -> scan filter -> 5-axis color tune -> save JPEG.
   */
  public static async processAndSaveScan(
    originalPath: string,
    corners: QuadCorners,
    rotation: number,
    filter: ScanFilterType,
    quality: number = AppConstants.DEFAULT_JPEG_QUALITY,
    tune: ImageTuneParams = createDefaultTune()
  ): Promise<ProcessedScanOutput> {
    const src: RgbaImage = await ImageIOService.decodeToRgba(originalPath, AppConstants.MAX_PROCESSING_SIDE);
    const filtered: RgbaImage = await ImageIOService.runPipeline(src, corners, rotation, filter,
      AppConstants.MAX_PROCESSING_SIDE, tune, taskpool.Priority.HIGH);
    const outPath: string = StorageService.buildScanFilePath(`${generateId('proc')}.jpg`);
    await ImageIOService.saveRgbaAsJpeg(filtered, outPath, quality);
    return {
      processedPath: outPath,
      width: filtered.width,
      height: filtered.height
    };
  }

  /**
   * Fast preview PixelMap generation for real-time filter, deskew & color tuning in CropEnhancePage.
   */
  public static async renderFilterPreview(
    originalPath: string,
    corners: QuadCorners,
    rotation: number,
    filter: ScanFilterType,
    tune: ImageTuneParams = createDefaultTune()
  ): Promise<image.PixelMap> {
    const src: RgbaImage = await ImageIOService.decodeToRgba(originalPath, 760);
    return await ImageIOService.renderFilterPreviewFromRgba(src, corners, rotation, filter, tune);
  }

  /**
   * 基于缓存的预览源 RGBA 直接切换滤镜/调色/拉直，跳过磁盘 I/O 与 JPEG 解码实现零卡顿切换。
   * 注意：TaskPool 默认 transfer 转移 ArrayBuffer 会使主线程缓存失活（byteLength 变为 0），
   * 因此此处显式设置 keepSourceBuffer=true（task.setTransferList([])）保留主线程缓存。
   */
  public static async renderFilterPreviewFromRgba(
    src: RgbaImage,
    corners: QuadCorners,
    rotation: number,
    filter: ScanFilterType,
    tune: ImageTuneParams = createDefaultTune()
  ): Promise<image.PixelMap> {
    const filtered: RgbaImage = await ImageIOService.runPipeline(src, corners, rotation, filter, 760,
      tune, taskpool.Priority.HIGH, true);
    return await ImageIOService.rgbaToPixelMap(filtered);
  }

  /**
   * 预览阶段 A：在 TaskPool 中执行透视矫正 + 90°旋转 + 水平拉直 + 扫描滤镜，
   * 显式 setTransferList([]) 保留主线程 src 缓存，返回可供 5 维调色滑块实时复用的基础图。
   */
  public static async renderFilterBaseFromRgba(
    src: RgbaImage,
    corners: QuadCorners,
    rotation: number,
    filter: ScanFilterType,
    fineAngle: number
  ): Promise<RgbaImage> {
    try {
      const task: taskpool.Task = new taskpool.Task(
        renderBaseStageTask,
        src,
        corners,
        rotation,
        filter,
        760,
        fineAngle
      );
      task.setTransferList([]);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      return result as RgbaImage;
    } catch (err) {
      Logger.error('ImageIOService', `renderFilterBaseFromRgba failed: ${JSON.stringify(err)}`);
      throw new Error('滤镜预览渲染失败');
    }
  }

  /**
   * 预览阶段 B：仅对已缓存的滤镜基础图执行 5 维调色与锐化（拖动滑块跳过透视与滤镜，延迟降低 15~25 倍）。
   * 显式 setTransferList([]) 保留主线程 base 缓存。
   */
  public static async renderColorTunePreviewFromRgba(
    base: RgbaImage,
    tune: ImageTuneParams
  ): Promise<image.PixelMap> {
    const needsColorTune: boolean =
      tune.brightness !== 0 ||
      tune.contrast !== 0 ||
      tune.warmth !== 0 ||
      tune.saturation !== 0 ||
      tune.sharpness !== 0;
    if (!needsColorTune) {
      return await ImageIOService.rgbaToPixelMap(base);
    }
    try {
      const task: taskpool.Task = new taskpool.Task(applyColorTuneTask, base, tune);
      task.setTransferList([]);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      return await ImageIOService.rgbaToPixelMap(result as RgbaImage);
    } catch (err) {
      Logger.error('ImageIOService', `renderColorTunePreviewFromRgba failed: ${JSON.stringify(err)}`);
      throw new Error('调色预览渲染失败');
    }
  }

  /**
   * 离线一键 AI 分析当前页的亮度、对比度、去黄色温、饱和度、锐度与文字倾角拉直参数。
   * 显式 setTransferList([]) 保护主线程缓存 src.data 不被 TaskPool 转移清空。
   */
  public static async analyzeAutoEnhanceFromRgba(
    src: RgbaImage,
    corners: QuadCorners,
    rotation: number,
    filter: ScanFilterType
  ): Promise<ImageTuneParams> {
    try {
      const task: taskpool.Task = new taskpool.Task(
        analyzeAutoEnhanceTask,
        src,
        corners,
        rotation,
        filter,
        640
      );
      task.setTransferList([]);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      return result as ImageTuneParams;
    } catch (err) {
      Logger.error('ImageIOService', `analyzeAutoEnhanceFromRgba failed: ${JSON.stringify(err)}`);
      throw new Error('离线 AI 图像分析失败');
    }
  }

  /**
   * 离线一键 AI 场景识别与智能优化（手写试卷 / 白板 / 阴影不均 / 泛黄纸张 / 标准文档）：
   * 返回推荐滤镜、场景标签与标定后的 6 维调色+拉直参数，显式 setTransferList([]) 保护主线程缓存。
   */
  public static async analyzeDocumentIntelligenceFromRgba(
    src: RgbaImage,
    corners: QuadCorners,
    rotation: number,
    activeFilter: ScanFilterType
  ): Promise<DocumentIntelligence> {
    try {
      const task: taskpool.Task = new taskpool.Task(
        analyzeDocumentIntelligenceTask,
        src,
        corners,
        rotation,
        activeFilter,
        640
      );
      task.setTransferList([]);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      return result as DocumentIntelligence;
    } catch (err) {
      Logger.error('ImageIOService', `analyzeDocumentIntelligenceFromRgba failed: ${JSON.stringify(err)}`);
      throw new Error('离线 AI 场景识别失败');
    }
  }

  /** 将手写签名、涂白擦除、隐私马赛克永久合成至扫描页（TaskPool 子线程执行）。 */
  public static async applyAnnotationsAndSave(
    sourcePath: string,
    brushOps: BrushStrokeOp[],
    signatures: SignaturePlacement[],
    quality: number = AppConstants.DEFAULT_JPEG_QUALITY
  ): Promise<ProcessedScanOutput> {
    const src: RgbaImage = await ImageIOService.decodeToRgba(sourcePath, AppConstants.MAX_PROCESSING_SIDE);
    let annotated: RgbaImage;
    try {
      const task: taskpool.Task = new taskpool.Task(applyAnnotationsTask, src, brushOps, signatures);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      annotated = result as RgbaImage;
    } catch (err) {
      Logger.error('ImageIOService', `applyAnnotationsAndSave task failed: ${JSON.stringify(err)}`);
      throw new Error('批注合成失败');
    }
    const outPath: string = StorageService.buildScanFilePath(`${generateId('annot')}.jpg`);
    await ImageIOService.saveRgbaAsJpeg(annotated, outPath, quality);
    return {
      processedPath: outPath,
      width: annotated.width,
      height: annotated.height
    };
  }

  /** 检测摊开书页的中缝位置比例（0.35 ~ 0.65）。 */
  public static async detectBookGutter(filePath: string): Promise<number> {
    const preview: RgbaImage = await ImageIOService.decodeToRgba(filePath, 480);
    try {
      const result: Object = await taskpool.execute(detectBookGutterTask, preview);
      return result as number;
    } catch (err) {
      Logger.error('ImageIOService', `detectBookGutter failed: ${JSON.stringify(err)}`);
      throw new Error('书页中缝检测失败');
    }
  }

  /** 将摊开双页按中缝拆分为左右两页并分别保存。 */
  public static async splitBookSpreadAndSave(
    filePath: string,
    splitRatio: number,
    filter: ScanFilterType,
    brightenSpine: boolean,
    quality: number = AppConstants.DEFAULT_JPEG_QUALITY
  ): Promise<ProcessedScanOutput[]> {
    const src: RgbaImage = await ImageIOService.decodeToRgba(filePath, 2200);
    let halves: RgbaImage[];
    try {
      const task: taskpool.Task = new taskpool.Task(splitBookSpreadTask, src, splitRatio, filter, brightenSpine);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      halves = result as RgbaImage[];
    } catch (err) {
      Logger.error('ImageIOService', `splitBookSpreadAndSave task failed: ${JSON.stringify(err)}`);
      throw new Error('书页拆分失败');
    }
    const outputs: ProcessedScanOutput[] = [];
    for (let i = 0; i < halves.length; i++) {
      const sideTag: string = i === 0 ? 'book_l' : 'book_r';
      const outPath: string = StorageService.buildScanFilePath(`${generateId(sideTag)}.jpg`);
      await ImageIOService.saveRgbaAsJpeg(halves[i], outPath, quality);
      outputs.push({
        processedPath: outPath,
        width: halves[i].width,
        height: halves[i].height
      });
    }
    return outputs;
  }

  /** 将多页扫描件垂直拼接为一张高清长图 JPEG（保存在导出目录）。 */
  public static async stitchPagesToLongImage(
    imagePaths: string[],
    targetPath: string,
    quality: number = AppConstants.DEFAULT_JPEG_QUALITY
  ): Promise<ProcessedScanOutput> {
    const decoded: RgbaImage[] = [];
    // 多页时适度限制单页解码宽度以控制内存峰值
    const perPageMaxSide: number = imagePaths.length > 6 ? 900 : 1200;
    for (let i = 0; i < imagePaths.length; i++) {
      decoded.push(await ImageIOService.decodeToRgba(imagePaths[i], perPageMaxSide));
    }
    const targetWidth: number = imagePaths.length > 6 ? 860 : 1080;
    let stitched: RgbaImage;
    try {
      const task: taskpool.Task = new taskpool.Task(stitchLongImageTask, decoded, targetWidth, 16);
      const result: Object = await taskpool.execute(task, taskpool.Priority.HIGH);
      stitched = result as RgbaImage;
    } catch (err) {
      Logger.error('ImageIOService', `stitchPagesToLongImage task failed: ${JSON.stringify(err)}`);
      throw new Error('拼接长图失败');
    }
    await ImageIOService.saveRgbaAsJpeg(stitched, targetPath, quality);
    return {
      processedPath: targetPath,
      width: stitched.width,
      height: stitched.height
    };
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
    tune: ImageTuneParams,
    priority: taskpool.Priority,
    keepSourceBuffer: boolean = false
  ): Promise<RgbaImage> {
    try {
      const task: taskpool.Task = new taskpool.Task(
        processScanPipelineTask,
        src,
        corners,
        rotation,
        filter,
        maxSide,
        tune
      );
      if (keepSourceBuffer) {
        task.setTransferList([]);
      }
      const result: Object = await taskpool.execute(task, priority);
      return result as RgbaImage;
    } catch (err) {
      Logger.error('ImageIOService', `runPipeline failed: ${JSON.stringify(err)}`);
      throw new Error('图像处理管线执行失败');
    }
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
    let sheet: RgbaImage;
    try {
      const result: Object = await taskpool.execute(composeIdCardTask, frontImg, backImg, 1240, applyWatermarkLines, filter);
      sheet = result as RgbaImage;
    } catch (err) {
      Logger.error('ImageIOService', `composeIdCardSheet task failed: ${JSON.stringify(err)}`);
      throw new Error('证件拼版合成失败');
    }
    const outPath: string = StorageService.buildScanFilePath(`${generateId('idcard')}.jpg`);
    await ImageIOService.saveRgbaAsJpeg(sheet, outPath, 92);
    return {
      processedPath: outPath,
      width: sheet.width,
      height: sheet.height
    };
  }
}
