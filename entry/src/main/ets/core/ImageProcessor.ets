import { QuadCorners, ScanFilterType } from '../model/ScanModels';
import { EdgeDetector } from './EdgeDetector';

export interface RgbaImage {
  data: Uint8ClampedArray;
  width: number;
  height: number;
}

/**
 * Pure-ArkTS document image processing engine:
 * - 4-point Homography perspective correction with bilinear sampling
 * - 6 CamScanner-style enhancement filters (including adaptive thresholding & de-shadowing)
 * - 90-degree rotation and brightness/contrast tuning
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
   * Estimates smooth paper illumination field via integral box blur and divides out shadows.
   */
  private static applyDeShadow(src: RgbaImage, inkSaver: boolean): RgbaImage {
    const w: number = src.width;
    const h: number = src.height;
    const s: Uint8ClampedArray = src.data;
    const stride: number = w + 1;
    const integral: Float64Array = new Float64Array((w + 1) * (h + 1));

    for (let y = 0; y < h; y++) {
      let rowSum: number = 0;
      for (let x = 0; x < w; x++) {
        const si: number = (y * w + x) * 4;
        const lum: number = 0.299 * s[si] + 0.587 * s[si + 1] + 0.114 * s[si + 2];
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
        let r: number = s[oi] * gain;
        let g: number = s[oi + 1] * gain;
        let b: number = s[oi + 2] * gain;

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
   * "Magic Color" enhanced scan mode: normalizes background white, boosts ink contrast,
   * preserves stamps/signatures in vivid color, and applies light unsharp masking.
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

    // Mild 3x3 sharpening pass for crisp printed characters.
    const sharpened: Uint8ClampedArray = new Uint8ClampedArray(out);
    const strength: number = 0.25;
    for (let y = 1; y < h - 1; y++) {
      for (let x = 1; x < w - 1; x++) {
        const idx: number = (y * w + x) * 4;
        const up: number = ((y - 1) * w + x) * 4;
        const dn: number = ((y + 1) * w + x) * 4;
        const lt: number = (y * w + (x - 1)) * 4;
        const rt: number = (y * w + (x + 1)) * 4;
        for (let c = 0; c < 3; c++) {
          const lap: number = 4 * out[idx + c] - out[up + c] - out[dn + c] - out[lt + c] - out[rt + c];
          sharpened[idx + c] = ImageProcessor.clampByte(out[idx + c] + lap * strength);
        }
      }
    }

    return { data: sharpened, width: w, height: h };
  }

  /**
   * 亮度 / 对比度微调（-50 ~ +50）。
   * 两者均为 0 时零拷贝直接返回原图；对比度围绕 128 中灰缩放，亮度线性平移。
   */
  public static adjustBrightnessContrast(src: RgbaImage, brightness: number, contrast: number): RgbaImage {
    const bClamped: number = Math.max(-50, Math.min(50, Math.round(brightness)));
    const cClamped: number = Math.max(-50, Math.min(50, Math.round(contrast)));
    if (bClamped === 0 && cClamped === 0) {
      return src;
    }
    const w: number = src.width;
    const h: number = src.height;
    const len: number = w * h * 4;
    const out: Uint8ClampedArray = new Uint8ClampedArray(len);
    const data: Uint8ClampedArray = src.data;
    const delta: number = bClamped * 1.8;
    // c in [-50, 50] -> factor in [0.33, 3.0]
    const factor: number = (100 + cClamped) / (100 - cClamped);

    // Build 256-entry LUT for O(1) per-channel lookup (fast on high-res scans).
    const lut: Uint8ClampedArray = new Uint8ClampedArray(256);
    for (let v = 0; v < 256; v++) {
      const adjusted: number = (v - 128) * factor + 128 + delta;
      lut[v] = ImageProcessor.clampByte(adjusted);
    }

    for (let i = 0; i < len; i += 4) {
      out[i] = lut[data[i]];
      out[i + 1] = lut[data[i + 1]];
      out[i + 2] = lut[data[i + 2]];
      out[i + 3] = data[i + 3];
    }
    return { data: out, width: w, height: h };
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
