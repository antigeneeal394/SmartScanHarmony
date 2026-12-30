import { ImageTuneParams, QuadCorners, ScanFilterType } from '../model/ScanModels';
import { EdgeDetector, QuadDetectionResult } from '../core/EdgeDetector';
import { DocumentIntelligence, ImageProcessor, RgbaImage } from '../core/ImageProcessor';
import { IdCardComposer } from '../core/IdCardComposer';
import { PdfBuildOptions, PdfGenerator, PdfImageInput } from '../core/PdfGenerator';
import { BrushStrokeOp, PageAnnotator, SignaturePlacement } from '../core/PageAnnotator';
import { BookSplitter } from '../core/BookSplitter';
import { LongImageStitcher } from '../core/LongImageStitcher';
import { StorageService } from './StorageService';

/**
 * TaskPool 并发任务集合（遵循《TaskPool 使用规范》与《ArkTS 高性能编程实践》）。
 *
 * 规范要点：
 * 1. @Concurrent 函数必须是文件顶层的普通函数，只能访问入参、局部变量与 import 进来的模块，
 *    因此同文件内的函数之间互不调用（否则会被视为闭包）。
 * 2. 入参/返回值需可序列化：这里只传 RgbaImage(interface + Uint8ClampedArray)、QuadCorners、
 *    ImageTuneParams、enum(number) 与字符串路径，不传 PixelMap / Context / class 实例。
 * 3. 子线程中不访问 AppStorage、UI、单例状态；文件路径由主线程预先计算后传入。
 * 4. 单次任务执行时间建议 < 3 分钟（TaskPool 限制），图片已在主线程下采样到 MAX_PROCESSING_SIDE。
 */

/** 透视矫正 -> 90°旋转 -> 水平倾角拉直 -> 滤镜（含白平衡去阴影）-> 5 维调色与锐化 全流程。 */
@Concurrent
export function processScanPipelineTask(
  src: RgbaImage,
  corners: QuadCorners,
  rotation: number,
  filter: ScanFilterType,
  maxSide: number,
  tune: ImageTuneParams
): RgbaImage {
  const warped: RgbaImage = ImageProcessor.warpPerspective(src, corners, maxSide);
  const rotated: RgbaImage = ImageProcessor.rotateRgba(warped, rotation);
  const straightened: RgbaImage = ImageProcessor.rotateFineAngle(rotated, tune.fineAngle);
  const filtered: RgbaImage = ImageProcessor.applyFilter(straightened, filter);
  return ImageProcessor.applyColorTune(filtered, tune);
}

/** 预览阶段 A：透视矫正 -> 90°旋转 -> 水平倾角拉直 -> 滤镜，产出基础图供 5 维调色滑块实时复用。 */
@Concurrent
export function renderBaseStageTask(
  src: RgbaImage,
  corners: QuadCorners,
  rotation: number,
  filter: ScanFilterType,
  maxSide: number,
  fineAngle: number
): RgbaImage {
  const warped: RgbaImage = ImageProcessor.warpPerspective(src, corners, maxSide);
  const rotated: RgbaImage = ImageProcessor.rotateRgba(warped, rotation);
  const straightened: RgbaImage = ImageProcessor.rotateFineAngle(rotated, fineAngle);
  return ImageProcessor.applyFilter(straightened, filter);
}

/** 预览阶段 B：基于已缓存的滤镜基础图仅执行 5 维调色与锐化（跳过透视与滤镜，拖动滑块零卡顿）。 */
@Concurrent
export function applyColorTuneTask(base: RgbaImage, tune: ImageTuneParams): RgbaImage {
  return ImageProcessor.applyColorTune(base, tune);
}

/** 离线一键 AI 分析：推算当前页最佳亮度、对比度、去黄色温、饱和度、锐度与文字拉直角度。 */
@Concurrent
export function analyzeAutoEnhanceTask(
  src: RgbaImage,
  corners: QuadCorners,
  rotation: number,
  filter: ScanFilterType,
  maxSide: number
): ImageTuneParams {
  const warped: RgbaImage = ImageProcessor.warpPerspective(src, corners, maxSide);
  const rotated: RgbaImage = ImageProcessor.rotateRgba(warped, rotation);
  const filtered: RgbaImage = ImageProcessor.applyFilter(rotated, filter);
  return ImageProcessor.analyzeAutoEnhance(filtered);
}

/**
 * 离线一键 AI 场景识别与智能优化：
 * 1) 在未套滤镜的透视矫正原图上分析真实光照阴影、色偏、笔迹色度与文字倾角，识别场景并推荐最优滤镜；
 * 2) 在目标滤镜结果上标定 5 维微调滑块，避免叠加过曝，并保留原图测得的精准倾角。
 */
@Concurrent
export function analyzeDocumentIntelligenceTask(
  src: RgbaImage,
  corners: QuadCorners,
  rotation: number,
  activeFilter: ScanFilterType,
  maxSide: number
): DocumentIntelligence {
  const warped: RgbaImage = ImageProcessor.warpPerspective(src, corners, maxSide);
  const rotated: RgbaImage = ImageProcessor.rotateRgba(warped, rotation);
  const rawIntel: DocumentIntelligence = ImageProcessor.analyzeDocumentIntelligence(rotated);
  const targetFilter: ScanFilterType =
    (activeFilter === ScanFilterType.ORIGINAL || activeFilter === ScanFilterType.ENHANCED)
      ? rawIntel.recommendedFilter
      : activeFilter;
  const filtered: RgbaImage = ImageProcessor.applyFilter(rotated, targetFilter);
  const postTune: ImageTuneParams = ImageProcessor.analyzeAutoEnhance(filtered);
  if (Math.abs(rawIntel.tune.fineAngle) >= 0.5) {
    postTune.fineAngle = rawIntel.tune.fineAngle;
  }
  return {
    tune: postTune,
    recommendedFilter: rawIntel.recommendedFilter,
    sceneType: rawIntel.sceneType,
    sceneLabel: rawIntel.sceneLabel,
    shadowStrength: rawIntel.shadowStrength,
    handwritingScore: rawIntel.handwritingScore,
    needsOcrPreprocess: rawIntel.needsOcrPreprocess
  };
}

/** 文档四角边缘检测（多假设 Oklab 区域 + 方向 Hough 直线 + 亚像素边缘吸附）。 */
@Concurrent
export function detectCornersTask(data: Uint8ClampedArray, width: number, height: number): QuadCorners {
  return EdgeDetector.detectCorners(data, width, height);
}

/** 文档四角边缘检测（返回四角坐标、置信度 0..1 与命中策略）。 */
@Concurrent
export function detectCornersDetailedTask(
  data: Uint8ClampedArray,
  width: number,
  height: number
): QuadDetectionResult {
  return EdgeDetector.detectCornersDetailed(data, width, height);
}

/** 对用户粗调后的裁剪框执行全分辨率亚像素梯度峰值磁吸微调。 */
@Concurrent
export function snapCornersTask(
  data: Uint8ClampedArray,
  width: number,
  height: number,
  approxCorners: QuadCorners
): QuadCorners {
  return EdgeDetector.snapQuadToImageEdges(data, width, height, approxCorners);
}

/** 离线 OCR 自适应前置增强（仅在图像偏暗、低对比或存在阴影时去阴影与微锐化）。 */
@Concurrent
export function prepareOcrImageTask(src: RgbaImage): RgbaImage {
  return ImageProcessor.prepareForOcr(src);
}

/**
 * 证件正反面 1:1 拼版到 A4（含滤镜与防盗水印线）。
 * TaskPool(API 12) 的可变参数类型为 Object[]，不接受 null，因此用 width === 0 的空图表示"缺失"。
 */
@Concurrent
export function composeIdCardTask(
  front: RgbaImage,
  back: RgbaImage,
  sheetWidth: number,
  applyWatermarkLines: boolean,
  filter: ScanFilterType
): RgbaImage {
  const f: RgbaImage | null = front.width > 0 ? ImageProcessor.applyFilter(front, filter) : null;
  const b: RgbaImage | null = back.width > 0 ? ImageProcessor.applyFilter(back, filter) : null;
  return IdCardComposer.composeA4(f, b, sheetWidth, applyWatermarkLines);
}

/** 扫描页二次编辑：手写签名、智能取纸色涂白擦除、永久像素马赛克。 */
@Concurrent
export function applyAnnotationsTask(
  src: RgbaImage,
  brushOps: BrushStrokeOp[],
  signatures: SignaturePlacement[]
): RgbaImage {
  return PageAnnotator.applyAnnotations(src, brushOps, signatures);
}

/** 摊开书页自动检测书脊中缝比例（0.35 ~ 0.65）。 */
@Concurrent
export function detectBookGutterTask(src: RgbaImage): number {
  return BookSplitter.detectGutterRatio(src);
}

/** 书页对开拆分：按中缝拆成 [左页, 右页] 并可选去书脊阴影与滤镜增强。 */
@Concurrent
export function splitBookSpreadTask(
  src: RgbaImage,
  splitRatio: number,
  filter: ScanFilterType,
  brightenSpine: boolean
): RgbaImage[] {
  return BookSplitter.splitSpread(src, splitRatio, filter, brightenSpine);
}

/** 多页文档垂直拼接高清长图。 */
@Concurrent
export function stitchLongImageTask(pages: RgbaImage[], targetWidth: number, gapPx: number): RgbaImage {
  return LongImageStitcher.stitchVertical(pages, targetWidth, gapPx);
}

/**
 * 读取多页 JPEG -> 生成 PDF -> 写入 outPath，返回文件字节数。
 * 文件 I/O 与 PDF 拼装全部在子线程完成，避免主线程同步 I/O 造成卡顿。
 */
@Concurrent
export function buildPdfFileTask(
  imagePaths: string[],
  widths: number[],
  heights: number[],
  options: PdfBuildOptions,
  outPath: string
): number {
  const inputs: PdfImageInput[] = [];
  for (let i = 0; i < imagePaths.length; i++) {
    const bytes: Uint8Array = StorageService.readFileBytes(imagePaths[i]);
    inputs.push({
      jpegBytes: bytes,
      width: widths[i] > 0 ? widths[i] : undefined,
      height: heights[i] > 0 ? heights[i] : undefined
    });
  }
  const pdfBytes: Uint8Array = PdfGenerator.buildPdf(inputs, options);
  StorageService.writeBytes(outPath, pdfBytes);
  return pdfBytes.length;
}

/** 统计目录占用字节数（递归遍历文件，避免在主线程同步 I/O）。 */
@Concurrent
export function computeDirBytesTask(dirPath: string): number {
  return StorageService.getDirTotalBytes(dirPath);
}
