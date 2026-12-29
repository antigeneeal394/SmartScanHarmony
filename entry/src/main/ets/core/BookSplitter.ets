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
    const safeRatio: number = Number.isFinite(splitRatio) ? splitRatio : 0.5;
    const clampedRatio: number = Math.max(0.25, Math.min(0.75, safeRatio));
    const splitX: number = Math.max(4, Math.min(w - 4, Math.round(w * clampedRatio)));

    let leftPage: RgbaImage = BookSplitter.cropHorizontal(src, 0, splitX);
    let rightPage: RgbaImage = BookSplitter.cropHorizontal(src, splitX, w);

    if (brightenSpine) {
      // 左页书脊在右侧（spineOnRight=true），右页书脊在左侧（spineOnRight=false）
      // 先按柱面展平补偿中缝透视压缩，再做分通道 RGB 书脊阴影消除
      leftPage = BookSplitter.dewarpSpineCurvature(leftPage, true);
      rightPage = BookSplitter.dewarpSpineCurvature(rightPage, false);
      leftPage = BookSplitter.liftSpineShadow(leftPage, true);
      rightPage = BookSplitter.liftSpineShadow(rightPage, false);
    }

    const finalLeft: RgbaImage = ImageProcessor.applyFilter(leftPage, filter);
    const finalRight: RgbaImage = ImageProcessor.applyFilter(rightPage, filter);
    return [finalLeft, finalRight];
  }

  /**
   * 柱面书页弧度展平（Closed-form Cylindrical Spine Dewarp）：
   * 补偿摊开书页靠近装订中缝处的柱面下陷透视压缩，平滑拉伸内侧被压扁的文字，
   * 严格双射且保持左右页边距完整不裁切。
   */
  public static dewarpSpineCurvature(
    page: RgbaImage,
    spineOnRight: boolean,
    strength: number = 0.24
  ): RgbaImage {
    const w: number = page.width;
    const h: number = page.height;
    const safeStrength: number = Number.isFinite(strength) ? strength : 0.24;
    const alpha: number = Math.max(0, Math.min(0.45, safeStrength));
    if (w < 24 || h < 8 || alpha < 0.01) {
      return page;
    }

    const tau: number = 0.14;
    const normDenom: number = 1.0 - alpha * tau * (1.0 - Math.exp(-1.0 / tau));
    const xMap: Float32Array = new Float32Array(w);
    const maxX: number = w - 1;

    for (let x = 0; x < w; x++) {
      // t = 0 在书脊处，t = 1 在外侧页边
      const t: number = spineOnRight ? (maxX - x) / maxX : x / maxX;
      const s: number = (t - alpha * tau * (1.0 - Math.exp(-t / tau))) / normDenom;
      const srcT: number = Math.max(0, Math.min(1, s));
      xMap[x] = spineOnRight ? maxX * (1.0 - srcT) : maxX * srcT;
    }

    const src: Uint8ClampedArray = page.data;
    const out: Uint8ClampedArray = new Uint8ClampedArray(src.length);

    for (let y = 0; y < h; y++) {
      const rowBase: number = y * w;
      for (let x = 0; x < w; x++) {
        const sx: number = xMap[x];
        const x0: number = Math.floor(sx);
        const x1: number = Math.min(maxX, x0 + 1);
        const dx: number = sx - x0;
        const w0: number = 1.0 - dx;
        const i0: number = (rowBase + x0) * 4;
        const i1: number = (rowBase + x1) * 4;
        const oi: number = (rowBase + x) * 4;

        out[oi] = ImageProcessor.clampByte(src[i0] * w0 + src[i1] * dx);
        out[oi + 1] = ImageProcessor.clampByte(src[i0 + 1] * w0 + src[i1 + 1] * dx);
        out[oi + 2] = ImageProcessor.clampByte(src[i0 + 2] * w0 + src[i1 + 2] * dx);
        out[oi + 3] = 255;
      }
    }

    return { data: out, width: w, height: h };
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
   * 分通道 RGB 书脊阴影柔和补偿：
   * 采样页中平坦区域（距书脊 18%~26%）作为参考纸色 RGB，对靠近书脊 18% 区域逐列提取 82% 分位纸色，
   * 经高斯平滑后分通道除法提亮并按余弦包络无痕过渡，同时消除暗带与褐灰偏色。
   */
  private static liftSpineShadow(page: RgbaImage, spineOnRight: boolean): RgbaImage {
    const w: number = page.width;
    const h: number = page.height;
    const bandW: number = Math.max(6, Math.floor(w * 0.18));
    if (bandW >= w) {
      return page;
    }

    const data: Uint8ClampedArray = page.data;
    // 取书脊带外侧 3 列均值作为稳定平坦纸色参考 RGB
    let refR: number = 0;
    let refG: number = 0;
    let refB: number = 0;
    const refOffsets: number[] = [bandW + 2, Math.min(w - 1, bandW + Math.max(4, Math.floor(w * 0.04))),
      Math.min(w - 1, bandW + Math.max(6, Math.floor(w * 0.08)))];
    for (let i = 0; i < refOffsets.length; i++) {
      const rx: number = spineOnRight ? Math.max(0, w - 1 - refOffsets[i]) : Math.min(w - 1, refOffsets[i]);
      const rgb: number[] = BookSplitter.columnPaperRgb(data, w, h, rx);
      refR += rgb[0];
      refG += rgb[1];
      refB += rgb[2];
    }
    refR /= refOffsets.length;
    refG /= refOffsets.length;
    refB /= refOffsets.length;
    if (0.299 * refR + 0.587 * refG + 0.114 * refB < 40) {
      return page;
    }

    const colR: Float32Array = new Float32Array(bandW);
    const colG: Float32Array = new Float32Array(bandW);
    const colB: Float32Array = new Float32Array(bandW);
    for (let offset = 0; offset < bandW; offset++) {
      const x: number = spineOnRight ? (w - 1 - offset) : offset;
      const rgb: number[] = BookSplitter.columnPaperRgb(data, w, h, x);
      colR[offset] = rgb[0];
      colG[offset] = rgb[1];
      colB[offset] = rgb[2];
    }

    // 5-tap 高斯平滑列曲线，避免文字稀疏列引起的竖条纹
    const smR: Float32Array = BookSplitter.smoothProfile(colR);
    const smG: Float32Array = BookSplitter.smoothProfile(colG);
    const smB: Float32Array = BookSplitter.smoothProfile(colB);

    const out: Uint8ClampedArray = new Uint8ClampedArray(data);
    for (let offset = 0; offset < bandW; offset++) {
      const x: number = spineOnRight ? (w - 1 - offset) : offset;
      // 余弦平滑衰减：书脊处 100% 补偿，带边缘平滑归 0 无接缝
      const blend: number = 0.5 * (1.0 + Math.cos((offset / bandW) * Math.PI));
      const rawGR: number = smR[offset] > 18 && smR[offset] < refR ? Math.min(2.2, refR / smR[offset]) : 1.0;
      const rawGG: number = smG[offset] > 18 && smG[offset] < refG ? Math.min(2.2, refG / smG[offset]) : 1.0;
      const rawGB: number = smB[offset] > 18 && smB[offset] < refB ? Math.min(2.2, refB / smB[offset]) : 1.0;

      const gR: number = 1.0 + (rawGR - 1.0) * blend;
      const gG: number = 1.0 + (rawGG - 1.0) * blend;
      const gB: number = 1.0 + (rawGB - 1.0) * blend;
      if (gR <= 1.01 && gG <= 1.01 && gB <= 1.01) {
        continue;
      }

      for (let y = 0; y < h; y++) {
        const idx: number = (y * w + x) * 4;
        out[idx] = ImageProcessor.clampByte(out[idx] * gR);
        out[idx + 1] = ImageProcessor.clampByte(out[idx + 1] * gG);
        out[idx + 2] = ImageProcessor.clampByte(out[idx + 2] * gB);
      }
    }
    return { data: out, width: w, height: h };
  }

  private static smoothProfile(arr: Float32Array): Float32Array {
    const n: number = arr.length;
    const out: Float32Array = new Float32Array(n);
    for (let i = 0; i < n; i++) {
      const i0: number = Math.max(0, i - 2);
      const i1: number = Math.max(0, i - 1);
      const i3: number = Math.min(n - 1, i + 1);
      const i4: number = Math.min(n - 1, i + 2);
      out[i] = (arr[i0] + arr[i1] * 4 + arr[i] * 6 + arr[i3] * 4 + arr[i4]) / 16;
    }
    return out;
  }

  private static columnPaperRgb(data: Uint8ClampedArray, w: number, h: number, x: number): number[] {
    const step: number = Math.max(1, Math.floor(h / 48));
    const rs: number[] = [];
    const gs: number[] = [];
    const bs: number[] = [];
    for (let y = 0; y < h; y += step) {
      const idx: number = (y * w + x) * 4;
      rs.push(data[idx]);
      gs.push(data[idx + 1]);
      bs.push(data[idx + 2]);
    }
    if (rs.length === 0) {
      return [240, 240, 240];
    }
    rs.sort((a: number, b: number) => a - b);
    gs.sort((a: number, b: number) => a - b);
    bs.sort((a: number, b: number) => a - b);
    const k: number = Math.min(rs.length - 1, Math.floor(rs.length * 0.82));
    return [rs[k], gs[k], bs[k]];
  }
}
