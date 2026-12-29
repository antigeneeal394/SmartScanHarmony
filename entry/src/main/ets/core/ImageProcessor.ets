import { ImageTuneParams, QuadCorners, ScanFilterType, createDefaultTune } from '../model/ScanModels';
import { EdgeDetector } from './EdgeDetector';

export interface RgbaImage {
  data: Uint8ClampedArray;
  width: number;
  height: number;
}

/**
 * Pure-ArkTS offline AI document image processing engine:
 * - 4-point Homography perspective correction with bilinear sampling
 * - Offline AI text-line skew detection (-15° ~ +15°) & fine-angle straightening
 * - 6 CamScanner-style enhancement filters with automatic paper white balance & shadow removal
 * - Full offline color grading (brightness, contrast, color warmth, saturation, unsharp mask)
 * - One-tap offline AI Auto-Enhance parameter analyzer
 */
export class ImageProcessor {
  /**
   * Computes destination rectangle dimensions preserving natural document proportions.
   */
  public static estimateOutputSize(
    srcWidth: number,
    srcHeight: number,
    corners: QuadCorners,
    maxSide: number = 1800
  ): [number, number] {
    const q: QuadCorners = EdgeDetector.sortAndClampCorners(corners);
    const tlx: number = q.topLeft.x * srcWidth;
    const tly: number = q.topLeft.y * srcHeight;
    const trx: number = q.topRight.x * srcWidth;
    const try_: number = q.topRight.y * srcHeight;
    const brx: number = q.bottomRight.x * srcWidth;
    const bry: number = q.bottomRight.y * srcHeight;
    const blx: number = q.bottomLeft.x * srcWidth;
    const bly: number = q.bottomLeft.y * srcHeight;

    const topW: number = Math.hypot(trx - tlx, try_ - tly);
    const bottomW: number = Math.hypot(brx - blx, bry - bly);
    const leftH: number = Math.hypot(blx - tlx, bly - tly);
    const rightH: number = Math.hypot(brx - trx, bry - try_);

    let outW: number = Math.max(16, Math.round(Math.max(topW, bottomW)));
    let outH: number = Math.max(16, Math.round(Math.max(leftH, rightH)));

    const longest: number = Math.max(outW, outH);
    if (longest > maxSide) {
      const ratio: number = maxSide / longest;
      outW = Math.max(16, Math.round(outW * ratio));
      outH = Math.max(16, Math.round(outH * ratio));
    }
    return [outW, outH];
  }

  /**
   * Applies perspective warp mapping the quadrilateral `corners` to a flat rectangle.
   */
  public static warpPerspective(
    src: RgbaImage,
    corners: QuadCorners,
    maxSide: number = 1800
  ): RgbaImage {
    const q: QuadCorners = EdgeDetector.sortAndClampCorners(corners);
    if (EdgeDetector.isFullFrame(q)) {
      const copy: Uint8ClampedArray = new Uint8ClampedArray(src.data);
      return { data: copy, width: src.width, height: src.height };
    }

    const dims: [number, number] = ImageProcessor.estimateOutputSize(src.width, src.height, q, maxSide);
    const dstW: number = dims[0];
    const dstH: number = dims[1];

    // Map destination rectangle corners -> source quadrilateral pixel coords.
    const srcPts: number[][] = [
      [0, 0],
      [dstW - 1, 0],
      [dstW - 1, dstH - 1],
      [0, dstH - 1]
    ];
    const dstPts: number[][] = [
      [q.topLeft.x * (src.width - 1), q.topLeft.y * (src.height - 1)],
      [q.topRight.x * (src.width - 1), q.topRight.y * (src.height - 1)],
      [q.bottomRight.x * (src.width - 1), q.bottomRight.y * (src.height - 1)],
      [q.bottomLeft.x * (src.width - 1), q.bottomLeft.y * (src.height - 1)]
    ];

    const h: number[] | null = ImageProcessor.computeHomography(srcPts, dstPts);
    if (h === null) {
      const fallback: Uint8ClampedArray = new Uint8ClampedArray(src.data);
      return { data: fallback, width: src.width, height: src.height };
    }

    const out: Uint8ClampedArray = new Uint8ClampedArray(dstW * dstH * 4);
    const sw: number = src.width;
    const sh: number = src.height;
    const sdata: Uint8ClampedArray = src.data;

    for (let y = 0; y < dstH; y++) {
      for (let x = 0; x < dstW; x++) {
        const denom: number = h[6] * x + h[7] * y + 1.0;
        const sx: number = (h[0] * x + h[1] * y + h[2]) / denom;
        const sy: number = (h[3] * x + h[4] * y + h[5]) / denom;
        const oIdx: number = (y * dstW + x) * 4;

        if (sx < 0 || sy < 0 || sx > sw - 1 || sy > sh - 1) {
          out[oIdx] = 255;
          out[oIdx + 1] = 255;
          out[oIdx + 2] = 255;
          out[oIdx + 3] = 255;
          continue;
        }

        const x0: number = Math.floor(sx);
        const y0: number = Math.floor(sy);
        const x1: number = Math.min(sw - 1, x0 + 1);
        const y1: number = Math.min(sh - 1, y0 + 1);
        const dx: number = sx - x0;
        const dy: number = sy - y0;

        const w00: number = (1 - dx) * (1 - dy);
        const w10: number = dx * (1 - dy);
        const w01: number = (1 - dx) * dy;
        const w11: number = dx * dy;

        const i00: number = (y0 * sw + x0) * 4;
        const i10: number = (y0 * sw + x1) * 4;
        const i01: number = (y1 * sw + x0) * 4;
        const i11: number = (y1 * sw + x1) * 4;

        out[oIdx] = ImageProcessor.clampByte(
          sdata[i00] * w00 + sdata[i10] * w10 + sdata[i01] * w01 + sdata[i11] * w11
        );
        out[oIdx + 1] = ImageProcessor.clampByte(
          sdata[i00 + 1] * w00 + sdata[i10 + 1] * w10 + sdata[i01 + 1] * w01 + sdata[i11 + 1] * w11
        );
        out[oIdx + 2] = ImageProcessor.clampByte(
          sdata[i00 + 2] * w00 + sdata[i10 + 2] * w10 + sdata[i01 + 2] * w01 + sdata[i11 + 2] * w11
        );
        out[oIdx + 3] = 255;
      }
    }

    return { data: out, width: dstW, height: dstH };
  }

  /**
   * Solves the 3x3 homography matrix H (with h22 = 1) via Gaussian elimination with partial pivoting.
   */
  public static computeHomography(src: number[][], dst: number[][]): number[] | null {
    const a: number[][] = [];
    const b: number[] = [];
    for (let i = 0; i < 4; i++) {
      const sx: number = src[i][0];
      const sy: number = src[i][1];
      const dx: number = dst[i][0];
      const dy: number = dst[i][1];
      a.push([sx, sy, 1, 0, 0, 0, -dx * sx, -dx * sy]);
      b.push(dx);
      a.push([0, 0, 0, sx, sy, 1, -dy * sx, -dy * sy]);
      b.push(dy);
    }

    const n: number = 8;
    for (let col = 0; col < n; col++) {
      let pivotRow: number = col;
      let maxAbs: number = Math.abs(a[col][col]);
      for (let row = col + 1; row < n; row++) {
        const val: number = Math.abs(a[row][col]);
        if (val > maxAbs) {
          maxAbs = val;
          pivotRow = row;
        }
      }
      if (maxAbs < 1e-10) {
        return null;
      }
      if (pivotRow !== col) {
        const tmpRow: number[] = a[col];
        a[col] = a[pivotRow];
        a[pivotRow] = tmpRow;
        const tmpVal: number = b[col];
        b[col] = b[pivotRow];
        b[pivotRow] = tmpVal;
      }

      const pivot: number = a[col][col];
      for (let row = col + 1; row < n; row++) {
        const factor: number = a[row][col] / pivot;
        for (let k = col; k < n; k++) {
          a[row][k] -= factor * a[col][k];
        }
        b[row] -= factor * b[col];
      }
    }

    const x: number[] = new Array<number>(n).fill(0);
    for (let row = n - 1; row >= 0; row--) {
      let sum: number = b[row];
      for (let k = row + 1; k < n; k++) {
        sum -= a[row][k] * x[k];
      }
      x[row] = sum / a[row][row];
    }
    return x;
  }

  /**
   * Rotates an RGBA image clockwise by 0, 90, 180, or 270 degrees.
   */
  public static rotateRgba(src: RgbaImage, degrees: number): RgbaImage {
    const norm: number = ((degrees % 360) + 360) % 360;
    if (norm === 0) {
      return { data: new Uint8ClampedArray(src.data), width: src.width, height: src.height };
    }
    const sw: number = src.width;
    const sh: number = src.height;
    const dw: number = norm === 180 ? sw : sh;
    const dh: number = norm === 180 ? sh : sw;
    const out: Uint8ClampedArray = new Uint8ClampedArray(dw * dh * 4);
    const s: Uint8ClampedArray = src.data;

    for (let y = 0; y < sh; y++) {
      for (let x = 0; x < sw; x++) {
        let dx: number = x;
        let dy: number = y;
        if (norm === 90) {
          dx = sh - 1 - y;
          dy = x;
        } else if (norm === 180) {
          dx = sw - 1 - x;
          dy = sh - 1 - y;
        } else if (norm === 270) {
          dx = y;
          dy = sw - 1 - x;
        }
        const si: number = (y * sw + x) * 4;
        const di: number = (dy * dw + dx) * 4;
        out[di] = s[si];
        out[di + 1] = s[si + 1];
        out[di + 2] = s[si + 2];
        out[di + 3] = s[si + 3];
      }
    }
    return { data: out, width: dw, height: dh };
  }

  /**
   * Offline AI Auto-Deskew: estimates the clockwise correction angle (-15° ~ +15°)
   * required to make tilted text lines strictly horizontal via horizontal projection energy.
   * Returns 0 when already straight or when no clear text-line structure is detected.
   */
  public static detectSkewAngle(src: RgbaImage): number {
    const w: number = src.width;
    const h: number = src.height;
    if (w < 32 || h < 32) {
      return 0;
    }

    const maxSide: number = 220;
    const longest: number = Math.max(w, h);
    const scale: number = longest > maxSide ? maxSide / longest : 1.0;
    const sw: number = Math.max(24, Math.round(w * scale));
    const sh: number = Math.max(24, Math.round(h * scale));
    const stride: number = sw + 1;
    const gray: Uint8Array = new Uint8Array(sw * sh);
    const integral: Float64Array = new Float64Array((sw + 1) * (sh + 1));
    const sdata: Uint8ClampedArray = src.data;

    for (let y = 0; y < sh; y++) {
      const sy: number = Math.min(h - 1, Math.floor((y * h) / sh));
      let rowSum: number = 0;
      for (let x = 0; x < sw; x++) {
        const sx: number = Math.min(w - 1, Math.floor((x * w) / sw));
        const idx: number = (sy * w + sx) * 4;
        const g: number = Math.round(0.299 * sdata[idx] + 0.587 * sdata[idx + 1] + 0.114 * sdata[idx + 2]);
        gray[y * sw + x] = g;
        rowSum += g;
        integral[(y + 1) * stride + (x + 1)] = integral[y * stride + (x + 1)] + rowSum;
      }
    }

    // Extract adaptive ink pixels in interior region (8%..92%) to avoid border edges.
    const rad: number = Math.max(5, Math.round(Math.min(sw, sh) * 0.045));
    const xMin: number = Math.floor(sw * 0.08);
    const xMax: number = Math.ceil(sw * 0.92);
    const yMin: number = Math.floor(sh * 0.08);
    const yMax: number = Math.ceil(sh * 0.92);
    const cx: number = sw * 0.5;
    const cy: number = sh * 0.5;

    const rawX: number[] = [];
    const rawY: number[] = [];
    for (let y = yMin; y < yMax; y++) {
      const y0: number = Math.max(0, y - rad);
      const y1: number = Math.min(sh - 1, y + rad);
      for (let x = xMin; x < xMax; x++) {
        const x0: number = Math.max(0, x - rad);
        const x1: number = Math.min(sw - 1, x + rad);
        const cnt: number = (x1 - x0 + 1) * (y1 - y0 + 1);
        const sum: number =
          integral[(y1 + 1) * stride + (x1 + 1)] -
          integral[y0 * stride + (x1 + 1)] -
          integral[(y1 + 1) * stride + x0] +
          integral[y0 * stride + x0];
        const mean: number = sum / cnt;
        const g: number = gray[y * sw + x];
        if (g < mean * 0.88 && mean - g > 10) {
          rawX.push(x - cx);
          rawY.push(y - cy);
        }
      }
    }

    if (rawX.length < 60) {
      return 0;
    }

    // Cap sample count to ~3200 points so angle sweep stays ultra-fast (<5ms).
    const step: number = rawX.length > 3200 ? Math.ceil(rawX.length / 3200) : 1;
    const ptsCount: number = Math.ceil(rawX.length / step);
    const ptsX: Float32Array = new Float32Array(ptsCount);
    const ptsY: Float32Array = new Float32Array(ptsCount);
    let k: number = 0;
    for (let i = 0; i < rawX.length; i += step) {
      ptsX[k] = rawX[i];
      ptsY[k] = rawY[i];
      k++;
    }

    const maxR: number = Math.ceil(Math.hypot(sw, sh) * 0.5) + 4;
    const bins: Int32Array = new Int32Array(maxR * 2 + 2);

    const zeroScore: number = ImageProcessor.computeProjectionEnergy(ptsX, ptsY, k, 0, maxR, bins);
    let bestAngle: number = 0;
    let bestScore: number = zeroScore;

    // Coarse search: -15° to +15° at 1.0° steps
    for (let deg = -15; deg <= 15; deg += 1) {
      const score: number = ImageProcessor.computeProjectionEnergy(ptsX, ptsY, k, deg, maxR, bins);
      if (score > bestScore) {
        bestScore = score;
        bestAngle = deg;
      }
    }

    // Fine search around best coarse angle at 0.25° precision
    const fineStart: number = Math.max(-15, bestAngle - 1.25);
    const fineEnd: number = Math.min(15, bestAngle + 1.25);
    for (let deg = fineStart; deg <= fineEnd + 0.001; deg += 0.25) {
      const score: number = ImageProcessor.computeProjectionEnergy(ptsX, ptsY, k, deg, maxR, bins);
      if (score > bestScore) {
        bestScore = score;
        bestAngle = deg;
      }
    }

    // Require clear energy gain over 0° to prevent false tilt on straight or non-text images.
    if (Math.abs(bestAngle) < 0.5 || bestScore < zeroScore * 1.04) {
      return 0;
    }
    return Math.round(bestAngle * 2) / 2;
  }

  private static computeProjectionEnergy(
    ptsX: Float32Array,
    ptsY: Float32Array,
    count: number,
    angleDeg: number,
    offset: number,
    bins: Int32Array
  ): number {
    bins.fill(0);
    const rad: number = (angleDeg * Math.PI) / 180;
    const s: number = Math.sin(rad);
    const c: number = Math.cos(rad);
    const limit: number = bins.length - 1;
    let minBin: number = limit;
    let maxBin: number = 0;
    for (let i = 0; i < count; i++) {
      const yRot: number = Math.round(ptsX[i] * s + ptsY[i] * c) + offset;
      if (yRot >= 0 && yRot <= limit) {
        bins[yRot]++;
        if (yRot < minBin) {
          minBin = yRot;
        }
        if (yRot > maxBin) {
          maxBin = yRot;
        }
      }
    }
    let energy: number = 0;
    for (let b = minBin; b <= maxBin; b++) {
      const v: number = bins[b];
      energy += v * v;
    }
    return energy;
  }

  /**
   * Rotates an RGBA image clockwise by a fine angle (-15° ~ +15°) around its center
   * with bilinear interpolation and automatic paper-color background fill (no black corners).
   */
  public static rotateFineAngle(src: RgbaImage, angleDeg: number): RgbaImage {
    const clamped: number = Math.max(-15, Math.min(15, angleDeg));
    if (Math.abs(clamped) < 0.1) {
      return src;
    }
    const w: number = src.width;
    const h: number = src.height;
    const s: Uint8ClampedArray = src.data;
    const out: Uint8ClampedArray = new Uint8ClampedArray(w * h * 4);
    const bg: number[] = ImageProcessor.estimatePaperColor(src);
    const bgR: number = bg[0];
    const bgG: number = bg[1];
    const bgB: number = bg[2];

    const rad: number = (clamped * Math.PI) / 180;
    const cosA: number = Math.cos(rad);
    const sinA: number = Math.sin(rad);
    const cx: number = (w - 1) * 0.5;
    const cy: number = (h - 1) * 0.5;

    for (let y = 0; y < h; y++) {
      const uy: number = y - cy;
      for (let x = 0; x < w; x++) {
        const ux: number = x - cx;
        // Inverse of clockwise rotation R(+rad) is R(-rad).
        const sx: number = cx + ux * cosA + uy * sinA;
        const sy: number = cy - ux * sinA + uy * cosA;
        const oi: number = (y * w + x) * 4;

        if (sx < 0 || sy < 0 || sx > w - 1 || sy > h - 1) {
          out[oi] = bgR;
          out[oi + 1] = bgG;
          out[oi + 2] = bgB;
          out[oi + 3] = 255;
          continue;
        }

        const x0: number = Math.floor(sx);
        const y0: number = Math.floor(sy);
        const x1: number = Math.min(w - 1, x0 + 1);
        const y1: number = Math.min(h - 1, y0 + 1);
        const dx: number = sx - x0;
        const dy: number = sy - y0;
        const w00: number = (1 - dx) * (1 - dy);
        const w10: number = dx * (1 - dy);
        const w01: number = (1 - dx) * dy;
        const w11: number = dx * dy;
        const i00: number = (y0 * w + x0) * 4;
        const i10: number = (y0 * w + x1) * 4;
        const i01: number = (y1 * w + x0) * 4;
        const i11: number = (y1 * w + x1) * 4;

        out[oi] = ImageProcessor.clampByte(s[i00] * w00 + s[i10] * w10 + s[i01] * w01 + s[i11] * w11);
        out[oi + 1] = ImageProcessor.clampByte(s[i00 + 1] * w00 + s[i10 + 1] * w10 + s[i01 + 1] * w01 + s[i11 + 1] * w11);
        out[oi + 2] = ImageProcessor.clampByte(s[i00 + 2] * w00 + s[i10 + 2] * w10 + s[i01 + 2] * w01 + s[i11 + 2] * w11);
        out[oi + 3] = 255;
      }
    }
    return { data: out, width: w, height: h };
  }

  /** Estimates paper white RGB from the brightest 15% pixels (used for auto white-balance & fill). */
  private static estimatePaperColor(src: RgbaImage): number[] {
    const s: Uint8ClampedArray = src.data;
    const totalPixels: number = src.width * src.height;
    const step: number = Math.max(1, Math.floor(totalPixels / 4000));
    const hist: Int32Array = new Int32Array(256);
    let sampled: number = 0;

    for (let p = 0; p < totalPixels; p += step) {
      const i: number = p * 4;
      const lum: number = Math.round(0.299 * s[i] + 0.587 * s[i + 1] + 0.114 * s[i + 2]);
      hist[Math.min(255, Math.max(0, lum))]++;
      sampled++;
    }

    // Find 85th percentile luminance threshold (paper background).
    const targetCount: number = Math.floor(sampled * 0.85);
    let acc: number = 0;
    let p85: number = 180;
    for (let v = 0; v < 256; v++) {
      acc += hist[v];
      if (acc >= targetCount) {
        p85 = v;
        break;
      }
    }

    let sumR: number = 0;
    let sumG: number = 0;
    let sumB: number = 0;
    let cnt: number = 0;
    for (let p = 0; p < totalPixels; p += step) {
      const i: number = p * 4;
      const lum: number = 0.299 * s[i] + 0.587 * s[i + 1] + 0.114 * s[i + 2];
      if (lum >= p85) {
        sumR += s[i];
        sumG += s[i + 1];
        sumB += s[i + 2];
        cnt++;
      }
    }
    if (cnt === 0) {
      return [255, 255, 255];
    }
    return [
      ImageProcessor.clampByte(sumR / cnt),
      ImageProcessor.clampByte(sumG / cnt),
      ImageProcessor.clampByte(sumB / cnt)
    ];
  }

  /**
   * Applies one of the 6 document scan filters without mutating the source buffer.
   */
  public static applyFilter(src: RgbaImage, filter: ScanFilterType): RgbaImage {
    if (filter === ScanFilterType.ORIGINAL) {
      return { data: new Uint8ClampedArray(src.data), width: src.width, height: src.height };
    }
    if (filter === ScanFilterType.GRAYSCALE) {
      return ImageProcessor.applyGrayscale(src);
    }
    if (filter === ScanFilterType.BLACK_WHITE) {
      return ImageProcessor.applyAdaptiveBlackWhite(src);
    }
    if (filter === ScanFilterType.DE_SHADOW) {
      return ImageProcessor.applyDeShadow(src, false);
    }
    if (filter === ScanFilterType.INK_SAVER) {
      return ImageProcessor.applyDeShadow(src, true);
    }
    return ImageProcessor.applyEnhancedColor(src);
  }

  private static applyGrayscale(src: RgbaImage): RgbaImage {
    const out: Uint8ClampedArray = new Uint8ClampedArray(src.data.length);
    const s: Uint8ClampedArray = src.data;
    for (let i = 0; i < s.length; i += 4) {
      const y: number = 0.299 * s[i] + 0.587 * s[i + 1] + 0.114 * s[i + 2];
      // Slight S-curve contrast boost for cleaner document text.
      const v: number = ImageProcessor.clampByte((y - 128) * 1.18 + 134);
      out[i] = v;
      out[i + 1] = v;
      out[i + 2] = v;
      out[i + 3] = 255;
    }
    return { data: out, width: src.width, height: src.height };
  }

  /**
   * Integral-image adaptive local thresholding (Bradley-Roth algorithm)
   * keeps dark ink sharp even across heavy diagonal lighting shadows.
   */
  private static applyAdaptiveBlackWhite(src: RgbaImage): RgbaImage {
    const w: number = src.width;
    const h: number = src.height;
    const s: Uint8ClampedArray = src.data;
    const gray: Uint8Array = new Uint8Array(w * h);
    const integral: Float64Array = new Float64Array((w + 1) * (h + 1));
    const stride: number = w + 1;

    for (let y = 0; y < h; y++) {
      let rowSum: number = 0;
      for (let x = 0; x < w; x++) {
        const si: number = (y * w + x) * 4;
        const g: number = Math.round(0.299 * s[si] + 0.587 * s[si + 1] + 0.114 * s[si + 2]);
        gray[y * w + x] = g;
        rowSum += g;
        integral[(y + 1) * stride + (x + 1)] = integral[y * stride + (x + 1)] + rowSum;
      }
    }

    const radius: number = Math.max(8, Math.round(Math.min(w, h) * 0.045));
    const sensitivity: number = 0.86;
    const out: Uint8ClampedArray = new Uint8ClampedArray(s.length);

    for (let y = 0; y < h; y++) {
      const y0: number = Math.max(0, y - radius);
      const y1: number = Math.min(h - 1, y + radius);
      for (let x = 0; x < w; x++) {
        const x0: number = Math.max(0, x - radius);
        const x1: number = Math.min(w - 1, x + radius);
        const count: number = (x1 - x0 + 1) * (y1 - y0 + 1);
        const sum: number =
          integral[(y1 + 1) * stride + (x1 + 1)] -
          integral[y0 * stride + (x1 + 1)] -
          integral[(y1 + 1) * stride + x0] +
          integral[y0 * stride + x0];
        const localMean: number = sum / count;
        const g: number = gray[y * w + x];
        // Clean paper regions with very small drop remain crisp white.
        const isInk: boolean = g < localMean * sensitivity && localMean - g > 10;
        const v: number = isInk ? 18 : 255;
        const oi: number = (y * w + x) * 4;
        out[oi] = v;
        out[oi + 1] = v;
        out[oi + 2] = v;
        out[oi + 3] = 255;
      }
    }

    return { data: out, width: w, height: h };
  }

  /**
   * Two-stage offline paper illumination normalizer:
   * 1) Global paper white-balance (neutralizes warm/yellow or cold indoor lamp casts while keeping red stamps vivid);
   * 2) Integral-image local illumination field division (removes shadows, hand casts, and page folds).
   */
  private static applyDeShadow(src: RgbaImage, inkSaver: boolean): RgbaImage {
    const w: number = src.width;
    const h: number = src.height;
    const s: Uint8ClampedArray = src.data;

    // Stage 1: Automatic global paper white balance from brightest 15% paper sample.
    const paper: number[] = ImageProcessor.estimatePaperColor(src);
    const pMax: number = Math.max(80, Math.max(paper[0], Math.max(paper[1], paper[2])));
    const wbR: number = Math.max(0.85, Math.min(1.65, pMax / Math.max(40, paper[0])));
    const wbG: number = Math.max(0.85, Math.min(1.65, pMax / Math.max(40, paper[1])));
    const wbB: number = Math.max(0.85, Math.min(1.65, pMax / Math.max(40, paper[2])));

    // Stage 2: Smooth local illumination estimation on white-balanced luminance.
    const stride: number = w + 1;
    const integral: Float64Array = new Float64Array((w + 1) * (h + 1));

    for (let y = 0; y < h; y++) {
      let rowSum: number = 0;
      for (let x = 0; x < w; x++) {
        const si: number = (y * w + x) * 4;
        const wr: number = Math.min(255, s[si] * wbR);
        const wg: number = Math.min(255, s[si + 1] * wbG);
        const wb: number = Math.min(255, s[si + 2] * wbB);
        const lum: number = 0.299 * wr + 0.587 * wg + 0.114 * wb;
        rowSum += lum;
        integral[(y + 1) * stride + (x + 1)] = integral[y * stride + (x + 1)] + rowSum;
      }
    }

    const radius: number = Math.max(12, Math.round(Math.min(w, h) * 0.08));
    const out: Uint8ClampedArray = new Uint8ClampedArray(s.length);

    for (let y = 0; y < h; y++) {
      const y0: number = Math.max(0, y - radius);
      const y1: number = Math.min(h - 1, y + radius);
      for (let x = 0; x < w; x++) {
        const x0: number = Math.max(0, x - radius);
        const x1: number = Math.min(w - 1, x + radius);
        const count: number = (x1 - x0 + 1) * (y1 - y0 + 1);
        const bgSum: number =
          integral[(y1 + 1) * stride + (x1 + 1)] -
          integral[y0 * stride + (x1 + 1)] -
          integral[(y1 + 1) * stride + x0] +
          integral[y0 * stride + x0];
        const bg: number = Math.max(40, bgSum / count);
        const gain: number = Math.min(2.6, 248.0 / bg);

        const oi: number = (y * w + x) * 4;
        let r: number = Math.min(255, s[oi] * wbR) * gain;
        let g: number = Math.min(255, s[oi + 1] * wbG) * gain;
        let b: number = Math.min(255, s[oi + 2] * wbB) * gain;

        if (inkSaver) {
          const l: number = 0.299 * r + 0.587 * g + 0.114 * b;
          if (l > 205) {
            r = 255;
            g = 255;
            b = 255;
          } else {
            // Lighten mid-tones slightly to reduce printer toner consumption.
            r = r * 0.65 + 75;
            g = g * 0.65 + 75;
            b = b * 0.65 + 75;
          }
        } else {
          r = r > 228 ? 255 : (r - 128) * 1.12 + 128;
          g = g > 228 ? 255 : (g - 128) * 1.12 + 128;
          b = b > 228 ? 255 : (b - 128) * 1.12 + 128;
        }

        out[oi] = ImageProcessor.clampByte(r);
        out[oi + 1] = ImageProcessor.clampByte(g);
        out[oi + 2] = ImageProcessor.clampByte(b);
        out[oi + 3] = 255;
      }
    }

    return { data: out, width: w, height: h };
  }

  /**
   * "Magic Color" enhanced scan mode: white-balances & normalizes paper to crisp white,
   * boosts ink contrast, preserves vivid stamps/signatures, and applies light unsharp masking.
   */
  private static applyEnhancedColor(src: RgbaImage): RgbaImage {
    const base: RgbaImage = ImageProcessor.applyDeShadow(src, false);
    const w: number = base.width;
    const h: number = base.height;
    const b: Uint8ClampedArray = base.data;
    const out: Uint8ClampedArray = new Uint8ClampedArray(b.length);

    for (let i = 0; i < b.length; i += 4) {
      const r: number = b[i];
      const g: number = b[i + 1];
      const bl: number = b[i + 2];
      const avg: number = (r + g + bl) / 3;
      const sat: number = 1.24;
      const cr: number = (avg + (r - avg) * sat - 128) * 1.2 + 132;
      const cg: number = (avg + (g - avg) * sat - 128) * 1.2 + 132;
      const cb: number = (avg + (bl - avg) * sat - 128) * 1.2 + 132;
      out[i] = ImageProcessor.clampByte(cr);
      out[i + 1] = ImageProcessor.clampByte(cg);
      out[i + 2] = ImageProcessor.clampByte(cb);
      out[i + 3] = 255;
    }

    return ImageProcessor.applyUnsharpMask({ data: out, width: w, height: h }, 0.28, 3);
  }

  /**
   * Edge-preserving 3x3 unsharp mask: sharpens printed/handwritten strokes while ignoring tiny paper grain.
   */
  private static applyUnsharpMask(src: RgbaImage, strength: number, threshold: number): RgbaImage {
    if (strength <= 0.01) {
      return src;
    }
    const w: number = src.width;
    const h: number = src.height;
    const inp: Uint8ClampedArray = src.data;
    const out: Uint8ClampedArray = new Uint8ClampedArray(inp);

    for (let y = 1; y < h - 1; y++) {
      for (let x = 1; x < w - 1; x++) {
        const idx: number = (y * w + x) * 4;
        const up: number = ((y - 1) * w + x) * 4;
        const dn: number = ((y + 1) * w + x) * 4;
        const lt: number = (y * w + (x - 1)) * 4;
        const rt: number = (y * w + (x + 1)) * 4;
        for (let c = 0; c < 3; c++) {
          const avg: number = (inp[up + c] + inp[dn + c] + inp[lt + c] + inp[rt + c]) * 0.25;
          const diff: number = inp[idx + c] - avg;
          if (Math.abs(diff) >= threshold) {
            out[idx + c] = ImageProcessor.clampByte(inp[idx + c] + diff * strength * 2.2);
          }
        }
      }
    }
    return { data: out, width: w, height: h };
  }

  /**
   * 完整离线调亮与专业调色引擎：
   * - 亮度（-50 ~ +50，含温和伽马提亮防灰暗）
   * - 对比度（-50 ~ +50）
   * - 色温（-50 冷白去黄 ~ +50 暖调护眼，亮度守恒）
   * - 饱和度（-50 ~ +50，Rec.601 亮度守恒色度缩放）
   * - 细节锐化（0 ~ 100，保边 Unsharp Mask）
   * 所有参数均为 0 时零拷贝直接返回原图。
   */
  public static applyColorTune(src: RgbaImage, tune: ImageTuneParams): RgbaImage {
    const bVal: number = Math.max(-50, Math.min(50, Math.round(tune.brightness)));
    const cVal: number = Math.max(-50, Math.min(50, Math.round(tune.contrast)));
    const wVal: number = Math.max(-50, Math.min(50, Math.round(tune.warmth)));
    const sVal: number = Math.max(-50, Math.min(50, Math.round(tune.saturation)));
    const shVal: number = Math.max(0, Math.min(100, Math.round(tune.sharpness)));

    if (bVal === 0 && cVal === 0 && wVal === 0 && sVal === 0 && shVal === 0) {
      return src;
    }

    let current: RgbaImage = src;
    if (bVal !== 0 || cVal !== 0 || wVal !== 0 || sVal !== 0) {
      const w: number = src.width;
      const h: number = src.height;
      const len: number = w * h * 4;
      const data: Uint8ClampedArray = src.data;
      const out: Uint8ClampedArray = new Uint8ClampedArray(len);

      // Build brightness+contrast LUT (smooth gamma-assisted brightening + linear shift + contrast).
      const linearShift: number = bVal * 0.85;
      const gamma: number = bVal > 0 ? Math.pow(0.68, bVal / 50) : Math.pow(1.45, -bVal / 50);
      const contrastFactor: number = (100 + cVal) / (100 - cVal);
      const lut: Float32Array = new Float32Array(256);
      for (let v = 0; v < 256; v++) {
        const lifted: number = bVal !== 0 ? Math.pow(v / 255, gamma) * 255 + linearShift : v;
        lut[v] = (lifted - 128) * contrastFactor + 128;
      }

      // Warmth: positive = warm (+R, -B); negative = cool/de-yellow (-R, +B).
      const rWarm: number = wVal * 0.65;
      const gWarm: number = wVal * 0.12;
      const bWarm: number = -wVal * 0.78;
      // Saturation: -50 -> 0.0 (grayscale), 0 -> 1.0, +50 -> 2.0
      const satFactor: number = 1.0 + sVal / 50;

      for (let i = 0; i < len; i += 4) {
        let r: number = lut[data[i]] + rWarm;
        let g: number = lut[data[i + 1]] + gWarm;
        let bl: number = lut[data[i + 2]] + bWarm;

        if (sVal !== 0) {
          const lum: number = 0.299 * r + 0.587 * g + 0.114 * bl;
          r = lum + (r - lum) * satFactor;
          g = lum + (g - lum) * satFactor;
          bl = lum + (bl - lum) * satFactor;
        }

        out[i] = ImageProcessor.clampByte(r);
        out[i + 1] = ImageProcessor.clampByte(g);
        out[i + 2] = ImageProcessor.clampByte(bl);
        out[i + 3] = data[i + 3];
      }
      current = { data: out, width: w, height: h };
    }

    if (shVal > 0) {
      const strength: number = (shVal / 100) * 0.75;
      current = ImageProcessor.applyUnsharpMask(current, strength, 4);
    }
    return current;
  }

  /**
   * 离线一键「AI 智能优化」参数分析：
   * 综合直方图动态范围（P5/P90）、纸张高光色偏（R-B）、彩度占比、边缘清晰度与文字行倾角，
   * 自动推算最佳的亮度、对比度、去黄色温、饱和度、锐度与拉直角度，100% 端侧离线完成。
   */
  public static analyzeAutoEnhance(src: RgbaImage): ImageTuneParams {
    const tune: ImageTuneParams = createDefaultTune();
    const w: number = src.width;
    const h: number = src.height;
    if (w < 16 || h < 16) {
      return tune;
    }

    const s: Uint8ClampedArray = src.data;
    const totalPixels: number = w * h;
    const step: number = Math.max(1, Math.floor(totalPixels / 6000));
    const hist: Int32Array = new Int32Array(256);
    let sampled: number = 0;

    for (let p = 0; p < totalPixels; p += step) {
      const i: number = p * 4;
      const lum: number = Math.round(0.299 * s[i] + 0.587 * s[i + 1] + 0.114 * s[i + 2]);
      hist[Math.min(255, Math.max(0, lum))]++;
      sampled++;
    }

    const p5: number = ImageProcessor.percentileFromHist(hist, sampled, 0.05);
    const p80: number = ImageProcessor.percentileFromHist(hist, sampled, 0.80);
    const p92: number = ImageProcessor.percentileFromHist(hist, sampled, 0.92);

    // 1. Auto brightness: lift dim/gray paper toward clean bright white (~242).
    if (p92 < 236) {
      tune.brightness = Math.max(0, Math.min(36, Math.round((244 - p92) * 0.48)));
    }

    // 2. Auto contrast: expand flat dynamic range.
    const dynamicSpan: number = p92 - p5;
    if (dynamicSpan < 180) {
      tune.contrast = Math.max(6, Math.min(32, Math.round((190 - dynamicSpan) * 0.28)));
    }

    // 3. Auto warmth (paper white-balance): neutralize yellowed or overly bluish highlights.
    let hiR: number = 0;
    let hiG: number = 0;
    let hiB: number = 0;
    let hiCnt: number = 0;
    for (let p = 0; p < totalPixels; p += step) {
      const i: number = p * 4;
      const lum: number = Math.round(0.299 * s[i] + 0.587 * s[i + 1] + 0.114 * s[i + 2]);
      if (lum >= p80 && lum <= 252) {
        hiR += s[i];
        hiG += s[i + 1];
        hiB += s[i + 2];
        hiCnt++;
      }
    }
    let wbR: number = 1;
    let wbG: number = 1;
    let wbB: number = 1;
    if (hiCnt > 0) {
      const avgR: number = Math.max(40, hiR / hiCnt);
      const avgG: number = Math.max(40, hiG / hiCnt);
      const avgB: number = Math.max(40, hiB / hiCnt);
      const avgLum: number = 0.299 * avgR + 0.587 * avgG + 0.114 * avgB;
      wbR = avgLum / avgR;
      wbG = avgLum / avgG;
      wbB = avgLum / avgB;
      const rbDiff: number = avgR - avgB;
      if (Math.abs(rbDiff) > 8) {
        tune.warmth = Math.max(-36, Math.min(36, Math.round(-rbDiff * 0.65)));
      }
    }

    // 4. Auto saturation: measure chroma AFTER paper white-balance so warm yellow paper
    //    is not misclassified as colorful ink, while red stamps/charts are detected accurately.
    let chromaPixels: number = 0;
    for (let p = 0; p < totalPixels; p += step) {
      const i: number = p * 4;
      const nr: number = s[i] * wbR;
      const ng: number = s[i + 1] * wbG;
      const nb: number = s[i + 2] * wbB;
      const spread: number = Math.max(nr, Math.max(ng, nb)) - Math.min(nr, Math.min(ng, nb));
      if (spread > 32) {
        chromaPixels++;
      }
    }
    const chromaRatio: number = sampled > 0 ? chromaPixels / sampled : 0;
    if (chromaRatio > 0.004 && chromaRatio < 0.45) {
      tune.saturation = 14;
    }

    // 5. Auto sharpness: keep text strokes crisp.
    tune.sharpness = dynamicSpan < 140 ? 40 : 24;

    // 6. Auto deskew angle from text-line projection profile.
    tune.fineAngle = ImageProcessor.detectSkewAngle(src);

    return tune;
  }

  private static percentileFromHist(hist: Int32Array, total: number, ratio: number): number {
    const target: number = Math.floor(total * ratio);
    let acc: number = 0;
    for (let v = 0; v < 256; v++) {
      acc += hist[v];
      if (acc >= target) {
        return v;
      }
    }
    return 255;
  }

  /**
   * 亮度 / 对比度微调（-50 ~ +50，向后兼容旧调用入口）。
   */
  public static adjustBrightnessContrast(src: RgbaImage, brightness: number, contrast: number): RgbaImage {
    const tune: ImageTuneParams = createDefaultTune();
    tune.brightness = brightness;
    tune.contrast = contrast;
    return ImageProcessor.applyColorTune(src, tune);
  }

  public static clampByte(value: number): number {
    if (value <= 0) {
      return 0;
    }
    if (value >= 255) {
      return 255;
    }
    return Math.round(value);
  }
}
