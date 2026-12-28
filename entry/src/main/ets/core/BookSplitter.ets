import { ScanFilterType } from '../model/ScanModels';
import { ImageProcessor, RgbaImage } from './ImageProcessor';

/**
 * 纯 ArkTS 书页对开拆分引擎（对标 vFlat / 布丁扫描 / 扫描全能王书籍双页模式）。
 *
 * 1. detectGutterRatio：在图像中间 35%~65% 区域寻找最暗垂直投影谷值（书脊装订阴影），
 *    背景均匀时平滑回退到 0.50；
 * 2. splitSpread：按中缝拆成左右两张独立单页，可选“去书脊阴影”提亮内侧暗带，再应用扫描滤镜。
 */
export class BookSplitter {
  /**
   * 检测摊开书页的中缝归一化 X 比例（0.35 ~ 0.65）。
   */
  public static detectGutterRatio(src: RgbaImage): number {
    const w: number = src.width;
    const h: number = src.height;
    if (w < 32 || h < 32) {
      return 0.5;
    }

    const startX: number = Math.floor(w * 0.35);
    const endX: number = Math.ceil(w * 0.65);
    const startY: number = Math.floor(h * 0.08);
    const endY: number = Math.ceil(h * 0.92);
    const spanY: number = Math.max(1, endY - startY);
    const data: Uint8ClampedArray = src.data;

    const colCount: number = endX - startX + 1;
    const colLum: Float32Array = new Float32Array(colCount);
    let totalLum: number = 0;

    for (let x = startX; x <= endX; x++) {
      let sum: number = 0;
      for (let y = startY; y < endY; y++) {
        const idx: number = (y * w + x) * 4;
        sum += 0.299 * data[idx] + 0.587 * data[idx + 1] + 0.114 * data[idx + 2];
      }
      const avg: number = sum / spanY;
      colLum[x - startX] = avg;
      totalLum += avg;
    }

    const meanLum: number = totalLum / colCount;
    const halfWin: number = Math.max(2, Math.floor(w * 0.01));

    let bestIdx: number = Math.floor(colCount / 2);
    let bestScore: number = Number.MAX_VALUE;
    let minRawLum: number = 255;

    for (let i = 0; i < colCount; i++) {
      let winSum: number = 0;
      let winCnt: number = 0;
      const lo: number = Math.max(0, i - halfWin);
      const hi: number = Math.min(colCount - 1, i + halfWin);
      for (let k = lo; k <= hi; k++) {
        winSum += colLum[k];
        winCnt++;
      }
      const smooth: number = winSum / winCnt;
      if (smooth < minRawLum) {
        minRawLum = smooth;
      }
      // 轻微居中偏置：中缝对比度很弱时优先贴近 50%
      const ratio: number = (startX + i) / w;
      const centerPenalty: number = Math.abs(ratio - 0.5) * 18;
      const score: number = smooth + centerPenalty;
      if (score < bestScore) {
        bestScore = score;
        bestIdx = i;
      }
    }

    // 若整段亮度非常均匀（无明显书脊暗谷），直接返回中线 0.50
    if (meanLum - minRawLum < 8) {
      return 0.5;
    }
    const detected: number = (startX + bestIdx) / w;
    return Math.max(0.35, Math.min(0.65, Math.round(detected * 1000) / 1000));
  }

  /**
   * 将摊开双页拆分为 [左页, 右页]。
   */
  public static splitSpread(
    src: RgbaImage,
    splitRatio: number,
    filter: ScanFilterType,
    brightenSpine: boolean
  ): RgbaImage[] {
    const w: number = src.width;
    const h: number = src.height;
    if (w < 16 || h < 16) {
      return [src];
    }
    const clampedRatio: number = Math.max(0.25, Math.min(0.75, splitRatio));
    const splitX: number = Math.max(4, Math.min(w - 4, Math.round(w * clampedRatio)));

    let leftPage: RgbaImage = BookSplitter.cropHorizontal(src, 0, splitX);
    let rightPage: RgbaImage = BookSplitter.cropHorizontal(src, splitX, w);

    if (brightenSpine) {
      // 左页书脊在右侧（rightEdge=true），右页书脊在左侧（rightEdge=false）
      leftPage = BookSplitter.liftSpineShadow(leftPage, true);
      rightPage = BookSplitter.liftSpineShadow(rightPage, false);
    }

    const finalLeft: RgbaImage = ImageProcessor.applyFilter(leftPage, filter);
    const finalRight: RgbaImage = ImageProcessor.applyFilter(rightPage, filter);
    return [finalLeft, finalRight];
  }

  private static cropHorizontal(src: RgbaImage, xStart: number, xEnd: number): RgbaImage {
    const newW: number = Math.max(1, xEnd - xStart);
    const h: number = src.height;
    const out: Uint8ClampedArray = new Uint8ClampedArray(newW * h * 4);
    const srcW: number = src.width;
    const s: Uint8ClampedArray = src.data;

    for (let y = 0; y < h; y++) {
      const srcRow: number = (y * srcW + xStart) * 4;
      const dstRow: number = y * newW * 4;
      for (let x = 0; x < newW * 4; x++) {
        out[dstRow + x] = s[srcRow + x];
      }
    }
    return { data: out, width: newW, height: h };
  }

  /**
   * 书脊阴影柔和补偿：比较页中干净区域与靠近书脊 14% 区域各列的亮底色（80% 分位），
   * 用平滑除法增益消除装订弯曲处的暗带而不漂白文字。
   */
  private static liftSpineShadow(page: RgbaImage, spineOnRight: boolean): RgbaImage {
    const w: number = page.width;
    const h: number = page.height;
    const bandW: number = Math.max(4, Math.floor(w * 0.14));
    if (bandW >= w) {
      return page;
    }

    const data: Uint8ClampedArray = page.data;
    const refX: number = spineOnRight ? Math.max(0, w - bandW - 2) : Math.min(w - 1, bandW + 2);
    const refBright: number = BookSplitter.columnPaperBrightness(data, w, h, refX);
    if (refBright < 40) {
      return page;
    }

    const out: Uint8ClampedArray = new Uint8ClampedArray(data);
    for (let offset = 0; offset < bandW; offset++) {
      const x: number = spineOnRight ? (w - 1 - offset) : offset;
      const colBright: number = BookSplitter.columnPaperBrightness(data, w, h, x);
      if (colBright <= 15 || colBright >= refBright) {
        continue;
      }
      // 距离书脊越近补偿越明显，增益上限 1.65 防止放大噪声
      const falloff: number = 1.0 - offset / bandW;
      const rawGain: number = Math.min(1.65, refBright / colBright);
      const gain: number = 1.0 + (rawGain - 1.0) * (0.35 + 0.65 * falloff);

      for (let y = 0; y < h; y++) {
        const idx: number = (y * w + x) * 4;
        out[idx] = ImageProcessor.clampByte(out[idx] * gain);
        out[idx + 1] = ImageProcessor.clampByte(out[idx + 1] * gain);
        out[idx + 2] = ImageProcessor.clampByte(out[idx + 2] * gain);
      }
    }
    return { data: out, width: w, height: h };
  }

  private static columnPaperBrightness(data: Uint8ClampedArray, w: number, h: number, x: number): number {
    const step: number = Math.max(1, Math.floor(h / 48));
    const samples: number[] = [];
    for (let y = 0; y < h; y += step) {
      const idx: number = (y * w + x) * 4;
      samples.push(0.299 * data[idx] + 0.587 * data[idx + 1] + 0.114 * data[idx + 2]);
    }
    if (samples.length === 0) {
      return 240;
    }
    samples.sort((a: number, b: number) => a - b);
    return samples[Math.min(samples.length - 1, Math.floor(samples.length * 0.8))];
  }
}
