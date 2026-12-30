import { ImageTuneParams, QuadCorners, ScanFilterType, createDefaultTune } from '../model/ScanModels';
import { EdgeDetector } from './EdgeDetector';

export interface RgbaImage {
  data: Uint8ClampedArray;
  width: number;
  height: number;
}

export interface DocumentIntelligence {
  tune: ImageTuneParams;
  recommendedFilter: ScanFilterType;
  /** 'handwritten_exam' | 'whiteboard' | 'heavy_shadow' | 'yellow_paper' | 'standard_doc' */
  sceneType: string;
  sceneLabel: string;
  shadowStrength: number;
  handwritingScore: number;
  needsOcrPreprocess: boolean;
}

interface MorphBgGrid {
  r: Float32Array;
  g: Float32Array;
  b: Float32Array;
  gw: number;
  gh: number;
}

/**
 * Pure-ArkTS offline AI document image processing engine (CamScanner-parity):
 * - Zhang & He (2007) 3D perspective aspect-ratio recovery + clamped Catmull-Rom bicubic homography warp
 * - Offline AI text-line skew detection (-15° ~ +15°) & fine-angle straightening
 * - 2D morphological RGB illumination field normalization (halo-free shadow & yellow-cast removal)
 * - Sauvola integral-variance adaptive binarization with isolated speckle suppression
 * - 8 CamScanner-style offline modes including Remove Handwriting (试卷去手写) & Whiteboard/PPT
 * - Full 5-axis offline color grading & one-tap offline AI Auto-Enhance analyzer
 */
export class ImageProcessor {
  /**
   * Recovers the physical 3D width/height aspect ratio of a photographed rectangular document
   * from its 4 image corners using the Zhang & He (2007) ray-orthogonality constraint.
   * Prevents oblique-angle A4/ID/receipt shots from looking squashed or stretched.
   */
  public static estimatePerspectiveAspectRatio(
    srcWidth: number,
    srcHeight: number,
    corners: QuadCorners
  ): number {
    const q: QuadCorners = EdgeDetector.sortAndClampCorners(corners);
    const u0: number = srcWidth * 0.5;
    const v0: number = srcHeight * 0.5;

    // Centered coordinates: m1=TL, m2=TR, m3=BL, m4=BR (Zhang & He notation)
    const x1: number = q.topLeft.x * srcWidth - u0;
    const y1: number = q.topLeft.y * srcHeight - v0;
    const x2: number = q.topRight.x * srcWidth - u0;
    const y2: number = q.topRight.y * srcHeight - v0;
    const x3: number = q.bottomLeft.x * srcWidth - u0;
    const y3: number = q.bottomLeft.y * srcHeight - v0;
    const x4: number = q.bottomRight.x * srcWidth - u0;
    const y4: number = q.bottomRight.y * srcHeight - v0;

    const topW: number = Math.hypot(x2 - x1, y2 - y1);
    const bottomW: number = Math.hypot(x4 - x3, y4 - y3);
    const leftH: number = Math.hypot(x3 - x1, y3 - y1);
    const rightH: number = Math.hypot(x4 - x2, y4 - y2);
    const naiveRatio: number = Math.max(1, Math.max(topW, bottomW)) / Math.max(1, Math.max(leftH, rightH));

    // Solve k2*(m2 - m4) + k3*(m3 - m4) = (m1 - m4)
    const a11: number = x2 - x4;
    const a12: number = x3 - x4;
    const a21: number = y2 - y4;
    const a22: number = y3 - y4;
    const det: number = a11 * a22 - a12 * a21;
    if (Math.abs(det) < 1e-4) {
      return naiveRatio;
    }
    const b1: number = x1 - x4;
    const b2: number = y1 - y4;
    const k2: number = (b1 * a22 - a12 * b2) / det;
    const k3: number = (a11 * b2 - b1 * a21) / det;
    if (k2 <= 0.1 || k3 <= 0.1 || k2 > 10 || k3 > 10) {
      return naiveRatio;
    }

    const ux: number = k2 * x2 - x1;
    const uy: number = k2 * y2 - y1;
    const vx: number = k3 * x3 - x1;
    const vy: number = k3 * y3 - y1;
    const dk2: number = k2 - 1;
    const dk3: number = k3 - 1;

    // Estimate focal length f from orthogonality u·v = 0 when tilted on both axes;
    // fall back to typical smartphone wide-lens focal prior (~1.0 * maxDim) for single-axis tilt.
    const maxDim: number = Math.max(srcWidth, srcHeight);
    let fSq: number = maxDim * maxDim;
    const fDenom: number = dk2 * dk3;
    if (Math.abs(fDenom) > 1e-3) {
      const estFSq: number = -(ux * vx + uy * vy) / fDenom;
      const minFSq: number = (0.55 * maxDim) * (0.55 * maxDim);
      const maxFSq: number = (2.4 * maxDim) * (2.4 * maxDim);
      if (estFSq >= minFSq && estFSq <= maxFSq) {
        fSq = estFSq;
      }
    }

    const uNormSq: number = ux * ux + uy * uy + fSq * dk2 * dk2;
    const vNormSq: number = vx * vx + vy * vy + fSq * dk3 * dk3;
    if (uNormSq <= 1e-3 || vNormSq <= 1e-3) {
      return naiveRatio;
    }
    const estRatio: number = Math.sqrt(uNormSq / vNormSq);
    const minRatio: number = Math.max(0.2, naiveRatio * 0.4);
    const maxRatio: number = Math.min(5.0, naiveRatio * 2.5);
    return Math.max(minRatio, Math.min(maxRatio, estRatio));
  }

  /**
   * Computes destination rectangle dimensions preserving physical 3D document proportions.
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

    const rawW: number = Math.max(16, Math.max(topW, bottomW));
    const rawH: number = Math.max(16, Math.max(leftH, rightH));
    const aspect: number = ImageProcessor.estimatePerspectiveAspectRatio(srcWidth, srcHeight, q);

    let outW: number = Math.round(rawW);
    let outH: number = Math.round(rawH);
    if (aspect >= 1.0) {
      outW = Math.max(16, Math.round(Math.max(rawW, rawH * aspect)));
      outH = Math.max(16, Math.round(outW / aspect));
    } else {
      outH = Math.max(16, Math.round(Math.max(rawH, rawW / aspect)));
      outW = Math.max(16, Math.round(outH * aspect));
    }

    const longest: number = Math.max(outW, outH);
    if (longest > maxSide) {
      const ratio: number = maxSide / longest;
      outW = Math.max(16, Math.round(outW * ratio));
      outH = Math.max(16, Math.round(outH * ratio));
    }
    return [outW, outH];
  }

  /**
   * Applies perspective warp mapping the quadrilateral `corners` to a flat rectangle
   * using anti-ringing clamped Catmull-Rom bicubic interpolation for crisp small text.
   */
  public static warpPerspective(
    src: RgbaImage,
    corners: QuadCorners,
    maxSide: number = 1800
  ): RgbaImage {
    if (src.width <= 0 || src.height <= 0 || src.data.length < src.width * src.height * 4) {
      return { data: new Uint8ClampedArray(0), width: 0, height: 0 };
    }
    const q: QuadCorners = EdgeDetector.sortAndClampCorners(corners);
    if (EdgeDetector.isFullFrame(q)) {
      const copy: Uint8ClampedArray = new Uint8ClampedArray(src.data);
      return { data: copy, width: src.width, height: src.height };
    }

    const safeMaxSide: number = Number.isFinite(maxSide) && maxSide > 0 ? maxSide : 1800;
    const dims: [number, number] = ImageProcessor.estimateOutputSize(src.width, src.height, q, safeMaxSide);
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
    const maxXInterior: number = sw - 2;
    const maxYInterior: number = sh - 2;
    const h0: number = h[0];
    const h1: number = h[1];
    const h2: number = h[2];
    const h3: number = h[3];
    const h4: number = h[4];
    const h5: number = h[5];
    const h6: number = h[6];
    const h7: number = h[7];

    for (let y = 0; y < dstH; y++) {
      const hyNumX: number = h1 * y + h2;
      const hyNumY: number = h4 * y + h5;
      const hyDen: number = h7 * y + 1.0;
      const outRow: number = y * dstW;
      for (let x = 0; x < dstW; x++) {
        const denom: number = h6 * x + hyDen;
        const invDen: number = 1.0 / denom;
        const sx: number = (h0 * x + hyNumX) * invDen;
        const sy: number = (h3 * x + hyNumY) * invDen;
        const oIdx: number = (outRow + x) * 4;

        if (sx < 0 || sy < 0 || sx > sw - 1 || sy > sh - 1) {
          out[oIdx] = 255;
          out[oIdx + 1] = 255;
          out[oIdx + 2] = 255;
          out[oIdx + 3] = 255;
          continue;
        }

        const x0: number = sx | 0;
        const y0: number = sy | 0;
        const dx: number = sx - x0;
        const dy: number = sy - y0;

        if (x0 >= 1 && y0 >= 1 && x0 < maxXInterior && y0 < maxYInterior) {
          // Clamped Catmull-Rom bicubic interpolation: crisp text strokes with zero Gibbs ringing.
          const dx2: number = dx * dx;
          const dx3: number = dx2 * dx;
          const wx0: number = -0.5 * dx + dx2 - 0.5 * dx3;
          const wx1: number = 1.0 - 2.5 * dx2 + 1.5 * dx3;
          const wx2: number = 0.5 * dx + 2.0 * dx2 - 1.5 * dx3;
          const wx3: number = -0.5 * dx2 + 0.5 * dx3;

          const dy2: number = dy * dy;
          const dy3: number = dy2 * dy;
          const wy0: number = -0.5 * dy + dy2 - 0.5 * dy3;
          const wy1: number = 1.0 - 2.5 * dy2 + 1.5 * dy3;
          const wy2: number = 0.5 * dy + 2.0 * dy2 - 1.5 * dy3;
          const wy3: number = -0.5 * dy2 + 0.5 * dy3;

          const r0: number = ((y0 - 1) * sw + (x0 - 1)) * 4;
          const r1: number = (y0 * sw + (x0 - 1)) * 4;
          const r2: number = ((y0 + 1) * sw + (x0 - 1)) * 4;
          const r3: number = ((y0 + 2) * sw + (x0 - 1)) * 4;

          for (let c = 0; c < 3; c++) {
            const p0: number = sdata[r0 + c] * wx0 + sdata[r0 + 4 + c] * wx1 + sdata[r0 + 8 + c] * wx2 + sdata[r0 + 12 + c] * wx3;
            const p1: number = sdata[r1 + c] * wx0 + sdata[r1 + 4 + c] * wx1 + sdata[r1 + 8 + c] * wx2 + sdata[r1 + 12 + c] * wx3;
            const p2: number = sdata[r2 + c] * wx0 + sdata[r2 + 4 + c] * wx1 + sdata[r2 + 8 + c] * wx2 + sdata[r2 + 12 + c] * wx3;
            const p3: number = sdata[r3 + c] * wx0 + sdata[r3 + 4 + c] * wx1 + sdata[r3 + 8 + c] * wx2 + sdata[r3 + 12 + c] * wx3;
            let val: number = p0 * wy0 + p1 * wy1 + p2 * wy2 + p3 * wy3;

            // Clamp to 2x2 neighborhood bounds to prevent halo overshoot on sharp ink edges.
            const c00: number = sdata[r1 + 4 + c];
            const c10: number = sdata[r1 + 8 + c];
            const c01: number = sdata[r2 + 4 + c];
            const c11: number = sdata[r2 + 8 + c];
            const lo0: number = c00 < c10 ? c00 : c10;
            const lo1: number = c01 < c11 ? c01 : c11;
            const lo: number = lo0 < lo1 ? lo0 : lo1;
            const hi0: number = c00 > c10 ? c00 : c10;
            const hi1: number = c01 > c11 ? c01 : c11;
            const hi: number = hi0 > hi1 ? hi0 : hi1;
            if (val < lo) {
              val = lo;
            } else if (val > hi) {
              val = hi;
            }
            out[oIdx + c] = (val + 0.5) | 0;
          }
          out[oIdx + 3] = 255;
        } else {
          const x1: number = x0 + 1 < sw ? x0 + 1 : sw - 1;
          const y1: number = y0 + 1 < sh ? y0 + 1 : sh - 1;
          const invDx: number = 1.0 - dx;
          const invDy: number = 1.0 - dy;
          const w00: number = invDx * invDy;
          const w10: number = dx * invDy;
          const w01: number = invDx * dy;
          const w11: number = dx * dy;
          const i00: number = (y0 * sw + x0) * 4;
          const i10: number = (y0 * sw + x1) * 4;
          const i01: number = (y1 * sw + x0) * 4;
          const i11: number = (y1 * sw + x1) * 4;

          out[oIdx] = (sdata[i00] * w00 + sdata[i10] * w10 + sdata[i01] * w01 + sdata[i11] * w11 + 0.5) | 0;
          out[oIdx + 1] = (sdata[i00 + 1] * w00 + sdata[i10 + 1] * w10 + sdata[i01 + 1] * w01 + sdata[i11 + 1] * w11 + 0.5) | 0;
          out[oIdx + 2] = (sdata[i00 + 2] * w00 + sdata[i10 + 2] * w10 + sdata[i01 + 2] * w01 + sdata[i11 + 2] * w11 + 0.5) | 0;
          out[oIdx + 3] = 255;
        }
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
    if (src.width <= 0 || src.height <= 0 || src.data.length < src.width * src.height * 4) {
      return { data: new Uint8ClampedArray(0), width: 0, height: 0 };
    }
    const safeDeg: number = Number.isFinite(degrees) ? Math.round(degrees) : 0;
    const norm: number = ((safeDeg % 360) + 360) % 360;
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
   * by fusing horizontal ink-line projection energy (optimal for paragraphs) with
   * weighted Sobel gradient-orientation consensus (optimal for tables, invoices, forms, and sparse layouts).
   * Returns 0 when already straight or when no clear structural alignment is detected.
   */
  public static detectSkewAngle(src: RgbaImage): number {
    const w: number = src.width;
    const h: number = src.height;
    if (w < 32 || h < 32 || src.data.length < w * h * 4) {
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

    // Cue 1: Weighted Sobel gradient-orientation histogram in [-15°, +15°] (0.5° resolution).
    // Captures tilted table grids, forms, underlines, and sparse headings even when few ink dots exist.
    const gradConsensus: number[] = ImageProcessor.detectSkewByGradientHistogram(gray, sw, sh);
    const gradAngle: number = gradConsensus[0];
    const gradRatio: number = gradConsensus[1];

    // Cue 2: Adaptive-threshold ink horizontal projection energy in interior region (8%..92%).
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

    let projAngle: number = 0;
    let projGain: number = 1.0;
    let zeroPeakRatio: number = 1.0;
    if (rawX.length >= 60) {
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
      let sumCoarse: number = 0;
      let cntCoarse: number = 0;

      // Coarse search: -15° to +15° at 1.0° steps
      for (let deg = -15; deg <= 15; deg += 1) {
        const score: number = ImageProcessor.computeProjectionEnergy(ptsX, ptsY, k, deg, maxR, bins);
        sumCoarse += score;
        cntCoarse++;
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

      projAngle = bestAngle;
      projGain = zeroScore > 0 ? bestScore / zeroScore : 1.0;
      const meanCoarse: number = cntCoarse > 0 ? sumCoarse / cntCoarse : zeroScore;
      zeroPeakRatio = meanCoarse > 0 ? zeroScore / meanCoarse : 1.0;
    }

    // If horizontal text lines already form a clear peak right at 0° (e.g. straight or italic text),
    // do not let slanted vertical glyph strokes trigger a false rotation.
    if (rawX.length >= 60 && Math.abs(projAngle) < 0.75 && zeroPeakRatio >= 1.12) {
      return 0;
    }

    const projValid: boolean = Math.abs(projAngle) >= 0.5 && projGain >= 1.04;
    const gradValid: boolean = Math.abs(gradAngle) >= 0.5 && gradRatio >= 1.65;

    if (projValid && gradValid) {
      if (Math.abs(projAngle - gradAngle) <= 2.2) {
        const fused: number = projAngle * 0.65 + gradAngle * 0.35;
        return Math.round(fused * 2) / 2;
      }
      if (gradRatio > 2.6 && projGain < 1.12) {
        return Math.round(gradAngle * 2) / 2;
      }
      return Math.round(projAngle * 2) / 2;
    }
    if (projValid) {
      return Math.round(projAngle * 2) / 2;
    }
    if (gradValid) {
      return Math.round(gradAngle * 2) / 2;
    }
    return 0;
  }

  /**
   * Computes a weighted Sobel gradient-orientation histogram in [-15°, +15°] (step 0.5°).
   * Weights horizontal baselines/rules 2x over vertical edges to stay robust on italic text.
   * Returns [bestCorrectionAngleDeg, peakOverZeroRatio].
   */
  private static detectSkewByGradientHistogram(gray: Uint8Array, sw: number, sh: number): number[] {
    const binCount: number = 61; // -15.0 .. +15.0 at 0.5 deg
    const hist: Float32Array = new Float32Array(binCount);
    const xMin: number = Math.max(2, Math.floor(sw * 0.08));
    const xMax: number = Math.min(sw - 2, Math.ceil(sw * 0.92));
    const yMin: number = Math.max(2, Math.floor(sh * 0.08));
    const yMax: number = Math.min(sh - 2, Math.ceil(sh * 0.92));
    const radToDeg: number = 180.0 / Math.PI;
    let totalWeight: number = 0;

    for (let y = yMin; y < yMax; y++) {
      const rUp: number = (y - 1) * sw;
      const rMid: number = y * sw;
      const rDn: number = (y + 1) * sw;
      for (let x = xMin; x < xMax; x++) {
        const xm: number = x - 1;
        const xp: number = x + 1;
        const gx: number =
          -gray[rUp + xm] + gray[rUp + xp] - 2 * gray[rMid + xm] + 2 * gray[rMid + xp] - gray[rDn + xm] + gray[rDn + xp];
        const gy: number =
          -gray[rUp + xm] - 2 * gray[rUp + x] - gray[rUp + xp] + gray[rDn + xm] + 2 * gray[rDn + x] + gray[rDn + xp];
        const magSq: number = gx * gx + gy * gy;
        if (magSq < 900) {
          continue;
        }
        const mag: number = Math.sqrt(magSq);
        const ax: number = Math.abs(gx);
        const ay: number = Math.abs(gy);
        let corrDeg: number = 999;
        let axisWeight: number = 1.0;
        if (ay > ax * 2.5) {
          // Near-horizontal edge (text baseline or horizontal table rule): correction = atan2(gx, gy)
          corrDeg = Math.atan2(gy >= 0 ? gx : -gx, ay) * radToDeg;
          axisWeight = 2.0;
        } else if (ax > ay * 2.5) {
          // Near-vertical edge (vertical table column or page margin): correction = -atan2(gy, gx)
          corrDeg = -Math.atan2(gx >= 0 ? gy : -gy, ax) * radToDeg;
          axisWeight = 1.0;
        }
        if (corrDeg >= -15.0 && corrDeg <= 15.0) {
          const wVal: number = mag * axisWeight;
          const fIdx: number = (corrDeg + 15.0) * 2.0;
          const b0: number = Math.floor(fIdx);
          const frac: number = fIdx - b0;
          if (b0 >= 0 && b0 < binCount) {
            hist[b0] += wVal * (1.0 - frac);
          }
          if (b0 + 1 >= 0 && b0 + 1 < binCount) {
            hist[b0 + 1] += wVal * frac;
          }
          totalWeight += wVal;
        }
      }
    }

    if (totalWeight < 2400) {
      return [0, 1.0];
    }

    // 3-bin triangular smooth to suppress discretization jitter.
    const smooth: Float32Array = new Float32Array(binCount);
    for (let i = 0; i < binCount; i++) {
      const l: number = i > 0 ? hist[i - 1] : hist[i];
      const r: number = i + 1 < binCount ? hist[i + 1] : hist[i];
      smooth[i] = l * 0.25 + hist[i] * 0.5 + r * 0.25;
    }

    let bestBin: number = 30;
    let bestVal: number = smooth[30];
    for (let i = 0; i < binCount; i++) {
      if (smooth[i] > bestVal) {
        bestVal = smooth[i];
        bestBin = i;
      }
    }

    const zeroVal: number = Math.max(1e-3, smooth[30]);
    const meanVal: number = totalWeight / binCount;
    const ratioZero: number = bestVal / zeroVal;
    const ratioMean: number = bestVal / Math.max(1e-3, meanVal);
    if (ratioMean < 3.0) {
      return [0, 1.0];
    }
    return [-15.0 + bestBin * 0.5, ratioZero];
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
    if (src.width <= 0 || src.height <= 0 || src.data.length < src.width * src.height * 4) {
      return { data: new Uint8ClampedArray(0), width: 0, height: 0 };
    }
    const safeDeg: number = Number.isFinite(angleDeg) ? angleDeg : 0;
    const clamped: number = Math.max(-15, Math.min(15, safeDeg));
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
    const maxW: number = w - 1;
    const maxH: number = h - 1;

    for (let y = 0; y < h; y++) {
      const uy: number = y - cy;
      // Inverse of clockwise rotation R(+rad) is R(-rad), stepped linearly along x.
      let sx: number = cx - cx * cosA + uy * sinA;
      let sy: number = cy + cx * sinA + uy * cosA;
      const outRow: number = y * w;
      for (let x = 0; x < w; x++) {
        const oi: number = (outRow + x) * 4;
        if (sx < 0 || sy < 0 || sx > maxW || sy > maxH) {
          out[oi] = bgR;
          out[oi + 1] = bgG;
          out[oi + 2] = bgB;
          out[oi + 3] = 255;
        } else {
          const x0: number = sx | 0;
          const y0: number = sy | 0;
          const x1: number = x0 < maxW ? x0 + 1 : maxW;
          const y1: number = y0 < maxH ? y0 + 1 : maxH;
          const dx: number = sx - x0;
          const dy: number = sy - y0;
          const invDx: number = 1.0 - dx;
          const invDy: number = 1.0 - dy;
          const w00: number = invDx * invDy;
          const w10: number = dx * invDy;
          const w01: number = invDx * dy;
          const w11: number = dx * dy;
          const i00: number = (y0 * w + x0) * 4;
          const i10: number = (y0 * w + x1) * 4;
          const i01: number = (y1 * w + x0) * 4;
          const i11: number = (y1 * w + x1) * 4;

          out[oi] = (s[i00] * w00 + s[i10] * w10 + s[i01] * w01 + s[i11] * w11 + 0.5) | 0;
          out[oi + 1] = (s[i00 + 1] * w00 + s[i10 + 1] * w10 + s[i01 + 1] * w01 + s[i11 + 1] * w11 + 0.5) | 0;
          out[oi + 2] = (s[i00 + 2] * w00 + s[i10 + 2] * w10 + s[i01 + 2] * w01 + s[i11 + 2] * w11 + 0.5) | 0;
          out[oi + 3] = 255;
        }
        sx += cosA;
        sy -= sinA;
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
   * Applies one of the 8 CamScanner-parity document scan filters without mutating the source buffer.
   */
  public static applyFilter(src: RgbaImage, filter: ScanFilterType): RgbaImage {
    if (src.width <= 0 || src.height <= 0 || src.data.length < src.width * src.height * 4) {
      return { data: new Uint8ClampedArray(0), width: 0, height: 0 };
    }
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
    if (filter === ScanFilterType.REMOVE_HANDWRITING) {
      return ImageProcessor.applyRemoveHandwriting(src);
    }
    if (filter === ScanFilterType.WHITEBOARD) {
      return ImageProcessor.applyWhiteboard(src);
    }
    return ImageProcessor.applyEnhancedColor(src);
  }

  private static applyGrayscale(src: RgbaImage): RgbaImage {
    const out: Uint8ClampedArray = new Uint8ClampedArray(src.data.length);
    const s: Uint8ClampedArray = src.data;
    const len: number = s.length;
    for (let i = 0; i < len; i += 4) {
      const y: number = 0.299 * s[i] + 0.587 * s[i + 1] + 0.114 * s[i + 2];
      // Slight S-curve contrast boost for cleaner document text.
      const raw: number = (y - 128) * 1.18 + 134;
      const v: number = raw <= 0 ? 0 : (raw >= 255 ? 255 : (raw + 0.5) | 0);
      out[i] = v;
      out[i + 1] = v;
      out[i + 2] = v;
      out[i + 3] = 255;
    }
    return { data: out, width: src.width, height: src.height };
  }

  /**
   * 2D Morphological Closing RGB Illumination Surface Estimator:
   * 1) Downsamples onto a coarse <= 96px grid taking the bright top-quartile paper sample per cell;
   * 2) Runs luminance-guided RGB Morphological Closing (Dilate -> Erode):
   *    - Dilation completely erases dark text, bold headings, barcodes, logos, and red stamps;
   *    - Erosion restores the true underlying shadow/color ramp without re-introducing text;
   * 3) Smooths with 2-pass separable box blur to yield a halo-free per-channel RGB background field.
   */
  private static computeMorphologicalBgField(src: RgbaImage): MorphBgGrid {
    const w: number = src.width;
    const h: number = src.height;
    const s: Uint8ClampedArray = src.data;
    const longest: number = Math.max(w, h);
    const scale: number = longest > 96 ? 96 / longest : 1.0;
    const gw: number = Math.max(8, Math.round(w * scale));
    const gh: number = Math.max(8, Math.round(h * scale));
    const total: number = gw * gh;

    const rGrid: Float32Array = new Float32Array(total);
    const gGrid: Float32Array = new Float32Array(total);
    const bGrid: Float32Array = new Float32Array(total);

    for (let gy = 0; gy < gh; gy++) {
      const y0: number = Math.floor((gy * h) / gh);
      const y1: number = Math.max(y0 + 1, Math.floor(((gy + 1) * h) / gh));
      const stepY: number = Math.max(1, Math.floor((y1 - y0) / 4));
      for (let gx = 0; gx < gw; gx++) {
        const x0: number = Math.floor((gx * w) / gw);
        const x1: number = Math.max(x0 + 1, Math.floor(((gx + 1) * w) / gw));
        const stepX: number = Math.max(1, Math.floor((x1 - x0) / 4));

        // Pick the brightest paper pixel in the cell (immune to thin text & stamps).
        let bestLum: number = -1;
        let br: number = 255;
        let bg: number = 255;
        let bb: number = 255;
        for (let y = y0; y < y1; y += stepY) {
          for (let x = x0; x < x1; x += stepX) {
            const idx: number = (y * w + x) * 4;
            const cr: number = s[idx];
            const cg: number = s[idx + 1];
            const cb: number = s[idx + 2];
            const lum: number = 0.299 * cr + 0.587 * cg + 0.114 * cb;
            if (lum > bestLum) {
              bestLum = lum;
              br = cr;
              bg = cg;
              bb = cb;
            }
          }
        }
        const o: number = gy * gw + gx;
        rGrid[o] = br;
        gGrid[o] = bg;
        bGrid[o] = bb;
      }
    }

    // Morphological Closing: Dilate(rMorph) -> Erode(rMorph) guided by luminance so RGB stays coherent.
    const rMorph: number = Math.max(3, Math.round(Math.min(gw, gh) * 0.11));
    const dilated: MorphBgGrid = ImageProcessor.morphFilterGrid(
      { r: rGrid, g: gGrid, b: bGrid, gw: gw, gh: gh },
      rMorph,
      true
    );
    const closed: MorphBgGrid = ImageProcessor.morphFilterGrid(dilated, rMorph, false);

    // 2-pass separable smooth filter for continuous gradient illumination.
    const rBlur: number = Math.max(2, Math.round(Math.min(gw, gh) * 0.05));
    const smooth1: MorphBgGrid = ImageProcessor.boxBlurGrid(closed, rBlur);
    return ImageProcessor.boxBlurGrid(smooth1, rBlur);
  }

  /** Separable 2D luminance-guided RGB morphological dilation (isDilate=true) or erosion (false). */
  private static morphFilterGrid(grid: MorphBgGrid, radius: number, isDilate: boolean): MorphBgGrid {
    const gw: number = grid.gw;
    const gh: number = grid.gh;
    const total: number = gw * gh;
    const hr: Float32Array = new Float32Array(total);
    const hg: Float32Array = new Float32Array(total);
    const hb: Float32Array = new Float32Array(total);
    const lum: Float32Array = new Float32Array(total);

    for (let i = 0; i < total; i++) {
      lum[i] = 0.299 * grid.r[i] + 0.587 * grid.g[i] + 0.114 * grid.b[i];
    }

    // Horizontal pass
    for (let y = 0; y < gh; y++) {
      const row: number = y * gw;
      for (let x = 0; x < gw; x++) {
        const x0: number = Math.max(0, x - radius);
        const x1: number = Math.min(gw - 1, x + radius);
        let bestIdx: number = row + x0;
        let bestVal: number = lum[bestIdx];
        for (let k = x0 + 1; k <= x1; k++) {
          const idx: number = row + k;
          const v: number = lum[idx];
          if (isDilate ? v > bestVal : v < bestVal) {
            bestVal = v;
            bestIdx = idx;
          }
        }
        const o: number = row + x;
        hr[o] = grid.r[bestIdx];
        hg[o] = grid.g[bestIdx];
        hb[o] = grid.b[bestIdx];
      }
    }

    const lumH: Float32Array = new Float32Array(total);
    for (let i = 0; i < total; i++) {
      lumH[i] = 0.299 * hr[i] + 0.587 * hg[i] + 0.114 * hb[i];
    }

    const outR: Float32Array = new Float32Array(total);
    const outG: Float32Array = new Float32Array(total);
    const outB: Float32Array = new Float32Array(total);

    // Vertical pass
    for (let x = 0; x < gw; x++) {
      for (let y = 0; y < gh; y++) {
        const y0: number = Math.max(0, y - radius);
        const y1: number = Math.min(gh - 1, y + radius);
        let bestIdx: number = y0 * gw + x;
        let bestVal: number = lumH[bestIdx];
        for (let k = y0 + 1; k <= y1; k++) {
          const idx: number = k * gw + x;
          const v: number = lumH[idx];
          if (isDilate ? v > bestVal : v < bestVal) {
            bestVal = v;
            bestIdx = idx;
          }
        }
        const o: number = y * gw + x;
        outR[o] = hr[bestIdx];
        outG[o] = hg[bestIdx];
        outB[o] = hb[bestIdx];
      }
    }

    return { r: outR, g: outG, b: outB, gw: gw, gh: gh };
  }

  /** Separable 2D box blur on an RGB coarse background grid. */
  private static boxBlurGrid(grid: MorphBgGrid, radius: number): MorphBgGrid {
    const gw: number = grid.gw;
    const gh: number = grid.gh;
    const total: number = gw * gh;
    const tr: Float32Array = new Float32Array(total);
    const tg: Float32Array = new Float32Array(total);
    const tb: Float32Array = new Float32Array(total);

    for (let y = 0; y < gh; y++) {
      const row: number = y * gw;
      for (let x = 0; x < gw; x++) {
        const x0: number = Math.max(0, x - radius);
        const x1: number = Math.min(gw - 1, x + radius);
        const invCnt: number = 1 / (x1 - x0 + 1);
        let sr: number = 0;
        let sg: number = 0;
        let sb: number = 0;
        for (let k = x0; k <= x1; k++) {
          const idx: number = row + k;
          sr += grid.r[idx];
          sg += grid.g[idx];
          sb += grid.b[idx];
        }
        const o: number = row + x;
        tr[o] = sr * invCnt;
        tg[o] = sg * invCnt;
        tb[o] = sb * invCnt;
      }
    }

    const outR: Float32Array = new Float32Array(total);
    const outG: Float32Array = new Float32Array(total);
    const outB: Float32Array = new Float32Array(total);

    for (let x = 0; x < gw; x++) {
      for (let y = 0; y < gh; y++) {
        const y0: number = Math.max(0, y - radius);
        const y1: number = Math.min(gh - 1, y + radius);
        const invCnt: number = 1 / (y1 - y0 + 1);
        let sr: number = 0;
        let sg: number = 0;
        let sb: number = 0;
        for (let k = y0; k <= y1; k++) {
          const idx: number = k * gw + x;
          sr += tr[idx];
          sg += tg[idx];
          sb += tb[idx];
        }
        const o: number = y * gw + x;
        outR[o] = sr * invCnt;
        outG[o] = sg * invCnt;
        outB[o] = sb * invCnt;
      }
    }
    return { r: outR, g: outG, b: outB, gw: gw, gh: gh };
  }

  /**
   * Divides the full-res image by the bilinearly upsampled 2D morphological RGB background field.
   * Simultaneously neutralizes spatially uneven warm/cool color casts AND shadows with zero text halos.
   */
  private static normalizeWithMorphBg(src: RgbaImage): Uint8ClampedArray {
    const w: number = src.width;
    const h: number = src.height;
    const s: Uint8ClampedArray = src.data;
    const bg: MorphBgGrid = ImageProcessor.computeMorphologicalBgField(src);
    const gw: number = bg.gw;
    const gh: number = bg.gh;
    const bgR: Float32Array = bg.r;
    const bgG: Float32Array = bg.g;
    const bgB: Float32Array = bg.b;

    const out: Uint8ClampedArray = new Uint8ClampedArray(s.length);
    const scaleX: number = gw > 1 ? (gw - 1) / Math.max(1, w - 1) : 0;
    const scaleY: number = gh > 1 ? (gh - 1) / Math.max(1, h - 1) : 0;
    const maxGx: number = gw - 1;
    const maxGy: number = gh - 1;

    for (let y = 0; y < h; y++) {
      const fy: number = y * scaleY;
      const y0: number = fy | 0;
      const y1: number = y0 < maxGy ? y0 + 1 : maxGy;
      const dy: number = fy - y0;
      const invDy: number = 1.0 - dy;
      const row0: number = y0 * gw;
      const row1: number = y1 * gw;
      const outRow: number = y * w;

      for (let x = 0; x < w; x++) {
        const fx: number = x * scaleX;
        const x0: number = fx | 0;
        const x1: number = x0 < maxGx ? x0 + 1 : maxGx;
        const dx: number = fx - x0;
        const invDx: number = 1.0 - dx;

        const w00: number = invDx * invDy;
        const w10: number = dx * invDy;
        const w01: number = invDx * dy;
        const w11: number = dx * dy;

        const i00: number = row0 + x0;
        const i10: number = row0 + x1;
        const i01: number = row1 + x0;
        const i11: number = row1 + x1;

        let lr: number = bgR[i00] * w00 + bgR[i10] * w10 + bgR[i01] * w01 + bgR[i11] * w11;
        let lg: number = bgG[i00] * w00 + bgG[i10] * w10 + bgG[i01] * w01 + bgG[i11] * w11;
        let lb: number = bgB[i00] * w00 + bgB[i10] * w10 + bgB[i01] * w01 + bgB[i11] * w11;
        if (lr < 36) {
          lr = 36;
        }
        if (lg < 36) {
          lg = 36;
        }
        if (lb < 36) {
          lb = 36;
        }

        let gainR: number = 252.0 / lr;
        let gainG: number = 252.0 / lg;
        let gainB: number = 252.0 / lb;
        if (gainR > 3.2) {
          gainR = 3.2;
        }
        if (gainG > 3.2) {
          gainG = 3.2;
        }
        if (gainB > 3.2) {
          gainB = 3.2;
        }

        const oi: number = (outRow + x) * 4;
        const vr: number = s[oi] * gainR;
        const vg: number = s[oi + 1] * gainG;
        const vb: number = s[oi + 2] * gainB;
        out[oi] = vr >= 255 ? 255 : (vr + 0.5) | 0;
        out[oi + 1] = vg >= 255 ? 255 : (vg + 0.5) | 0;
        out[oi + 2] = vb >= 255 ? 255 : (vb + 0.5) | 0;
        out[oi + 3] = 255;
      }
    }
    return out;
  }

  /**
   * Sauvola integral-variance adaptive binarization + 8-neighbor isolated despeckle:
   * - Pre-flattens shadows via 2D morphological closing so thin ink survives deep folds;
   * - Computes exact O(1) local mean and std-dev via integral(I) and integral(I^2);
   * - Protects solid bold headers from hollowing and eliminates pepper speckles on clean paper.
   */
  private static applyAdaptiveBlackWhite(src: RgbaImage): RgbaImage {
    const w: number = src.width;
    const h: number = src.height;
    const norm: Uint8ClampedArray = ImageProcessor.normalizeWithMorphBg(src);
    const total: number = w * h;
    const gray: Uint8Array = new Uint8Array(total);
    const stride: number = w + 1;
    const integral: Float64Array = new Float64Array((w + 1) * (h + 1));
    const integralSq: Float64Array = new Float64Array((w + 1) * (h + 1));

    for (let y = 0; y < h; y++) {
      let rowSum: number = 0;
      let rowSq: number = 0;
      const gRow: number = y * w;
      const upRow: number = y * stride;
      const curRow: number = (y + 1) * stride;
      for (let x = 0; x < w; x++) {
        const si: number = (gRow + x) * 4;
        const g: number = (0.299 * norm[si] + 0.587 * norm[si + 1] + 0.114 * norm[si + 2] + 0.5) | 0;
        gray[gRow + x] = g;
        rowSum += g;
        rowSq += g * g;
        const xNext: number = x + 1;
        integral[curRow + xNext] = integral[upRow + xNext] + rowSum;
        integralSq[curRow + xNext] = integralSq[upRow + xNext] + rowSq;
      }
    }

    const radius: number = Math.max(8, Math.round(Math.min(w, h) * 0.038));
    const inkMask: Uint8Array = new Uint8Array(total);
    const invR: number = 0.22 / 128.0;

    for (let y = 0; y < h; y++) {
      const y0: number = y > radius ? y - radius : 0;
      const y1: number = y + radius < h ? y + radius : h - 1;
      const hWin: number = y1 - y0 + 1;
      const rTop: number = y0 * stride;
      const rBot: number = (y1 + 1) * stride;
      const gRow: number = y * w;
      for (let x = 0; x < w; x++) {
        const p: number = gRow + x;
        const g: number = gray[p];
        if (g < 105) {
          // Solid dark ink guard: never hollows out bold titles, logos, or QR blocks.
          inkMask[p] = 1;
          continue;
        }
        const x0: number = x > radius ? x - radius : 0;
        const x1: number = x + radius < w ? x + radius : w - 1;
        const count: number = (x1 - x0 + 1) * hWin;
        const x1Next: number = x1 + 1;
        const cBR: number = rBot + x1Next;
        const cTR: number = rTop + x1Next;
        const cBL: number = rBot + x0;
        const cTL: number = rTop + x0;

        const sum: number = integral[cBR] - integral[cTR] - integral[cBL] + integral[cTL];
        const sumSq: number = integralSq[cBR] - integralSq[cTR] - integralSq[cBL] + integralSq[cTL];
        const invCnt: number = 1.0 / count;
        const mean: number = sum * invCnt;
        const variance: number = sumSq * invCnt - mean * mean;
        const stdDev: number = variance > 0 ? Math.sqrt(variance) : 0;

        if (stdDev < 7.5 && g > 195) {
          // Uniform blank paper guard: eliminates paper texture grain.
          inkMask[p] = 0;
        } else {
          // Sauvola threshold: T = mean * (1 + k * (stdDev / R - 1)), k = 0.22, R = 128
          const thr: number = mean * (0.78 + invR * stdDev);
          inkMask[p] = g < thr && mean - g > 9 ? 1 : 0;
        }
      }
    }

    // 1-pass isolated speckle suppression: clears stray 1px pepper dots while preserving all real strokes.
    const out: Uint8ClampedArray = new Uint8ClampedArray(w * h * 4);
    const maxX: number = w - 1;
    const maxY: number = h - 1;
    for (let y = 0; y < h; y++) {
      const gRow: number = y * w;
      const interiorY: boolean = y > 0 && y < maxY;
      for (let x = 0; x < w; x++) {
        const p: number = gRow + x;
        let isInk: boolean = inkMask[p] === 1;
        if (isInk && interiorY && x > 0 && x < maxX) {
          const nCount: number =
            inkMask[p - w - 1] + inkMask[p - w] + inkMask[p - w + 1] +
            inkMask[p - 1] + inkMask[p + 1] +
            inkMask[p + w - 1] + inkMask[p + w] + inkMask[p + w + 1];
          if (nCount <= 1) {
            isInk = false;
          }
        }
        const v: number = isInk ? 18 : 255;
        const oi: number = p * 4;
        out[oi] = v;
        out[oi + 1] = v;
        out[oi + 2] = v;
        out[oi + 3] = 255;
      }
    }

    return { data: out, width: w, height: h };
  }

  /**
   * Halo-free 2D morphological RGB illumination normalizer:
   * Removes spatially uneven warm/cool casts, hand shadows, and folds while keeping bold text & red stamps crisp.
   */
  private static applyDeShadow(src: RgbaImage, inkSaver: boolean): RgbaImage {
    const w: number = src.width;
    const h: number = src.height;
    const norm: Uint8ClampedArray = ImageProcessor.normalizeWithMorphBg(src);
    const len: number = norm.length;

    if (inkSaver) {
      for (let i = 0; i < len; i += 4) {
        const r: number = norm[i];
        const g: number = norm[i + 1];
        const b: number = norm[i + 2];
        const l: number = 0.299 * r + 0.587 * g + 0.114 * b;
        if (l > 205) {
          norm[i] = 255;
          norm[i + 1] = 255;
          norm[i + 2] = 255;
        } else {
          // Lighten mid-tones slightly to reduce printer toner consumption.
          const rr: number = r * 0.65 + 75;
          const gg: number = g * 0.65 + 75;
          const bb: number = b * 0.65 + 75;
          norm[i] = rr >= 255 ? 255 : (rr + 0.5) | 0;
          norm[i + 1] = gg >= 255 ? 255 : (gg + 0.5) | 0;
          norm[i + 2] = bb >= 255 ? 255 : (bb + 0.5) | 0;
        }
        norm[i + 3] = 255;
      }
    } else {
      for (let i = 0; i < len; i += 4) {
        const r: number = norm[i];
        const g: number = norm[i + 1];
        const b: number = norm[i + 2];
        const maxRG: number = r > g ? r : g;
        const cMax: number = maxRG > b ? maxRG : b;
        const minRG: number = r < g ? r : g;
        const minC: number = minRG < b ? minRG : b;
        if (minC > 228 && cMax - minC < 24) {
          norm[i] = 255;
          norm[i + 1] = 255;
          norm[i + 2] = 255;
        } else {
          const rr: number = (r - 128) * 1.12 + 128;
          const gg: number = (g - 128) * 1.12 + 128;
          const bb: number = (b - 128) * 1.12 + 128;
          norm[i] = rr <= 0 ? 0 : (rr >= 255 ? 255 : (rr + 0.5) | 0);
          norm[i + 1] = gg <= 0 ? 0 : (gg >= 255 ? 255 : (gg + 0.5) | 0);
          norm[i + 2] = bb <= 0 ? 0 : (bb >= 255 ? 255 : (bb + 0.5) | 0);
        }
        norm[i + 3] = 255;
      }
    }

    return { data: norm, width: w, height: h };
  }

  /**
   * "Magic Color" enhanced scan mode: halo-free RGB illumination normalization,
   * boosted ink contrast, vivid stamps/signatures, and edge-preserving unsharp mask.
   */
  private static applyEnhancedColor(src: RgbaImage): RgbaImage {
    const base: RgbaImage = ImageProcessor.applyDeShadow(src, false);
    const w: number = base.width;
    const h: number = base.height;
    // base.data is freshly allocated inside applyDeShadow; transform in-place to save peak RAM.
    const b: Uint8ClampedArray = base.data;
    const len: number = b.length;

    for (let i = 0; i < len; i += 4) {
      const r: number = b[i];
      const g: number = b[i + 1];
      const bl: number = b[i + 2];
      const lum: number = 0.299 * r + 0.587 * g + 0.114 * bl;
      const cr: number = (lum + (r - lum) * 1.24 - 128) * 1.18 + 131;
      const cg: number = (lum + (g - lum) * 1.24 - 128) * 1.18 + 131;
      const cb: number = (lum + (bl - lum) * 1.24 - 128) * 1.18 + 131;
      b[i] = cr <= 0 ? 0 : (cr >= 255 ? 255 : (cr + 0.5) | 0);
      b[i + 1] = cg <= 0 ? 0 : (cg >= 255 ? 255 : (cg + 0.5) | 0);
      b[i + 2] = cb <= 0 ? 0 : (cb >= 255 ? 255 : (cb + 0.5) | 0);
      b[i + 3] = 255;
    }

    return ImageProcessor.applyUnsharpMask({ data: b, width: w, height: h }, 0.28, 3);
  }

  /**
   * CamScanner-style offline "试卷去手写" (Remove Handwriting / Clean Exam Paper):
   * 1) Halo-free morphological RGB paper whitening;
   * 2) Detects chromatic handwriting strokes (blue/red/green/purple ballpoint, gel pen, highlighter)
   *    and applies 1px anti-fringe dilation to erase colored edge halos cleanly;
   * 3) Suppresses faint gray pencil strokes while restoring crisp black printed text & tables.
   */
  private static applyRemoveHandwriting(src: RgbaImage): RgbaImage {
    const w: number = src.width;
    const h: number = src.height;
    const norm: Uint8ClampedArray = ImageProcessor.normalizeWithMorphBg(src);
    const total: number = w * h;
    const colorMask: Uint8Array = new Uint8Array(total);
    const lumBuf: Uint8Array = new Uint8Array(total);

    for (let p = 0; p < total; p++) {
      const i: number = p * 4;
      const r: number = norm[i];
      const g: number = norm[i + 1];
      const b: number = norm[i + 2];
      const maxRG: number = r > g ? r : g;
      const cMax: number = maxRG > b ? maxRG : b;
      const minRG: number = r < g ? r : g;
      const cMin: number = minRG < b ? minRG : b;
      const chroma: number = cMax - cMin;
      lumBuf[p] = (0.299 * r + 0.587 * g + 0.114 * b + 0.5) | 0;

      // Chromatic pen ink: blue/red/green/purple ballpoint, gel pen, or highlighter.
      // Black printed ink has very low chroma (< 24) and is strictly preserved.
      if (chroma > 28 && cMax > 24 && chroma > 0.14 * cMax) {
        colorMask[p] = 1;
      }
    }

    // 1px anti-fringe dilation around colored handwriting strokes (avoids eating into pure black text).
    const expanded: Uint8Array = new Uint8Array(colorMask);
    const maxY: number = h - 1;
    const maxX: number = w - 1;
    for (let y = 1; y < maxY; y++) {
      const rowBase: number = y * w;
      for (let x = 1; x < maxX; x++) {
        const p: number = rowBase + x;
        if (colorMask[p] === 1 || lumBuf[p] < 65) {
          continue;
        }
        if (
          colorMask[p - 1] === 1 ||
          colorMask[p + 1] === 1 ||
          colorMask[p - w] === 1 ||
          colorMask[p + w] === 1
        ) {
          expanded[p] = 1;
        }
      }
    }

    // Precompute 256-entry anti-aliased ink luminance ramp LUT (erases faint gray pencil >= 146).
    const inkLut: Uint8Array = new Uint8Array(256);
    for (let l = 0; l < 256; l++) {
      if (l < 146) {
        const t: number = Math.max(0, Math.min(1, (l - 42) / 104));
        inkLut[l] = ImageProcessor.clampByte(18 + t * t * 237);
      } else {
        inkLut[l] = 255;
      }
    }

    for (let p = 0; p < total; p++) {
      const oi: number = p * 4;
      const v: number = expanded[p] === 1 ? 255 : inkLut[lumBuf[p]];
      norm[oi] = v;
      norm[oi + 1] = v;
      norm[oi + 2] = v;
      norm[oi + 3] = 255;
    }

    return ImageProcessor.applyUnsharpMask({ data: norm, width: w, height: h }, 0.22, 4);
  }

  /**
   * CamScanner-style offline "白板/PPT" mode:
   * Eliminates whiteboard/projector glare to crisp pure white while strongly boosting
   * dry-erase marker colors (red/blue/green) and sharpening slide typography.
   */
  private static applyWhiteboard(src: RgbaImage): RgbaImage {
    const w: number = src.width;
    const h: number = src.height;
    const norm: Uint8ClampedArray = ImageProcessor.normalizeWithMorphBg(src);
    const len: number = norm.length;

    // Precompute 256-entry gamma-1.24 LUT (eliminates 3x Math.pow per pixel on 4.3MP scans).
    const gammaLut: Uint8Array = new Uint8Array(256);
    for (let v = 0; v < 256; v++) {
      gammaLut[v] = ImageProcessor.clampByte(Math.pow(v / 255.0, 1.24) * 255.0);
    }

    for (let i = 0; i < len; i += 4) {
      const r: number = norm[i];
      const g: number = norm[i + 1];
      const b: number = norm[i + 2];
      const maxRG: number = r > g ? r : g;
      const cMax: number = maxRG > b ? maxRG : b;
      const minRG: number = r < g ? r : g;
      const cMin: number = minRG < b ? minRG : b;
      const chroma: number = cMax - cMin;
      const lum: number = 0.299 * r + 0.587 * g + 0.114 * b;

      if (lum > 220 && chroma < 24) {
        norm[i] = 255;
        norm[i + 1] = 255;
        norm[i + 2] = 255;
        norm[i + 3] = 255;
        continue;
      }

      // Deepen faint dry-erase marker ink & boost vividness (Rec.601 luminance-preserving).
      const sat: number = chroma > 18 ? 1.52 : 1.08;
      const sr: number = lum + (r - lum) * sat;
      const sg: number = lum + (g - lum) * sat;
      const sb: number = lum + (b - lum) * sat;

      const ir: number = sr <= 0 ? 0 : (sr >= 255 ? 255 : (sr + 0.5) | 0);
      const ig: number = sg <= 0 ? 0 : (sg >= 255 ? 255 : (sg + 0.5) | 0);
      const ib: number = sb <= 0 ? 0 : (sb >= 255 ? 255 : (sb + 0.5) | 0);

      norm[i] = gammaLut[ir];
      norm[i + 1] = gammaLut[ig];
      norm[i + 2] = gammaLut[ib];
      norm[i + 3] = 255;
    }

    return ImageProcessor.applyUnsharpMask({ data: norm, width: w, height: h }, 0.35, 3);
  }

  /**
   * Edge-preserving 3x3 unsharp mask: sharpens printed/handwritten strokes while ignoring tiny paper grain.
   */
  private static applyUnsharpMask(src: RgbaImage, strength: number, threshold: number): RgbaImage {
    if (strength <= 0.01 || src.width < 3 || src.height < 3) {
      return src;
    }
    const w: number = src.width;
    const h: number = src.height;
    const inp: Uint8ClampedArray = src.data;
    const out: Uint8ClampedArray = new Uint8ClampedArray(inp);
    const scale: number = strength * 2.2;
    const negThreshold: number = -threshold;
    const rowStride: number = w * 4;
    const maxY: number = h - 1;
    const maxX: number = w - 1;

    for (let y = 1; y < maxY; y++) {
      let idx: number = (y * w + 1) * 4;
      for (let x = 1; x < maxX; x++) {
        const up: number = idx - rowStride;
        const dn: number = idx + rowStride;
        const lt: number = idx - 4;
        const rt: number = idx + 4;

        const r0: number = inp[idx];
        const dr: number = r0 - (inp[up] + inp[dn] + inp[lt] + inp[rt]) * 0.25;
        if (dr >= threshold || dr <= negThreshold) {
          const vr: number = r0 + dr * scale;
          out[idx] = vr <= 0 ? 0 : (vr >= 255 ? 255 : (vr + 0.5) | 0);
        }

        const g0: number = inp[idx + 1];
        const dg: number = g0 - (inp[up + 1] + inp[dn + 1] + inp[lt + 1] + inp[rt + 1]) * 0.25;
        if (dg >= threshold || dg <= negThreshold) {
          const vg: number = g0 + dg * scale;
          out[idx + 1] = vg <= 0 ? 0 : (vg >= 255 ? 255 : (vg + 0.5) | 0);
        }

        const b0: number = inp[idx + 2];
        const db: number = b0 - (inp[up + 2] + inp[dn + 2] + inp[lt + 2] + inp[rt + 2]) * 0.25;
        if (db >= threshold || db <= negThreshold) {
          const vb: number = b0 + db * scale;
          out[idx + 2] = vb <= 0 ? 0 : (vb >= 255 ? 255 : (vb + 0.5) | 0);
        }

        idx += 4;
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
    if (src.width <= 0 || src.height <= 0 || src.data.length < src.width * src.height * 4) {
      return { data: new Uint8ClampedArray(0), width: 0, height: 0 };
    }
    const safeB: number = Number.isFinite(tune.brightness) ? tune.brightness : 0;
    const safeC: number = Number.isFinite(tune.contrast) ? tune.contrast : 0;
    const safeW: number = Number.isFinite(tune.warmth) ? tune.warmth : 0;
    const safeS: number = Number.isFinite(tune.saturation) ? tune.saturation : 0;
    const safeSh: number = Number.isFinite(tune.sharpness) ? tune.sharpness : 0;

    const bVal: number = Math.max(-50, Math.min(50, Math.round(safeB)));
    const cVal: number = Math.max(-50, Math.min(50, Math.round(safeC)));
    const wVal: number = Math.max(-50, Math.min(50, Math.round(safeW)));
    const sVal: number = Math.max(-50, Math.min(50, Math.round(safeS)));
    const shVal: number = Math.max(0, Math.min(100, Math.round(safeSh)));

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

      if (sVal === 0) {
        // Pre-baked channel byte LUTs when saturation is untouched: 3 array lookups per pixel!
        const rLut: Uint8Array = new Uint8Array(256);
        const gLut: Uint8Array = new Uint8Array(256);
        const bLut: Uint8Array = new Uint8Array(256);
        for (let v = 0; v < 256; v++) {
          rLut[v] = ImageProcessor.clampByte(lut[v] + rWarm);
          gLut[v] = ImageProcessor.clampByte(lut[v] + gWarm);
          bLut[v] = ImageProcessor.clampByte(lut[v] + bWarm);
        }
        for (let i = 0; i < len; i += 4) {
          out[i] = rLut[data[i]];
          out[i + 1] = gLut[data[i + 1]];
          out[i + 2] = bLut[data[i + 2]];
          out[i + 3] = data[i + 3];
        }
      } else {
        // Saturation: -50 -> 0.0 (grayscale), 0 -> 1.0, +50 -> 2.0
        const satFactor: number = 1.0 + sVal / 50;
        for (let i = 0; i < len; i += 4) {
          const r0: number = lut[data[i]] + rWarm;
          const g0: number = lut[data[i + 1]] + gWarm;
          const b0: number = lut[data[i + 2]] + bWarm;
          const lum: number = 0.299 * r0 + 0.587 * g0 + 0.114 * b0;
          const r: number = lum + (r0 - lum) * satFactor;
          const g: number = lum + (g0 - lum) * satFactor;
          const bl: number = lum + (b0 - lum) * satFactor;
          out[i] = r <= 0 ? 0 : (r >= 255 ? 255 : (r + 0.5) | 0);
          out[i + 1] = g <= 0 ? 0 : (g >= 255 ? 255 : (g + 0.5) | 0);
          out[i + 2] = bl <= 0 ? 0 : (bl >= 255 ? 255 : (bl + 0.5) | 0);
          out[i + 3] = data[i + 3];
        }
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
    if (w < 16 || h < 16 || src.data.length < w * h * 4) {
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

    // 6. Auto deskew angle from hybrid projection + gradient orientation consensus.
    tune.fineAngle = ImageProcessor.detectSkewAngle(src);

    return tune;
  }

  /**
   * 离线 AI 文档场景智能识别与增强推荐（零云端、端侧 <15ms）：
   * 基于 4x4 空间分块光照场差异（阴影强度）、纸面白平衡色偏、黑字/蓝红手写笔迹色度占比与背景灰阶，
   * 自动识别「手写试卷 / 会议白板 / 阴影不均文档 / 泛黄暖光纸张 / 标准文档」并推荐最佳滤镜与参数。
   */
  public static analyzeDocumentIntelligence(src: RgbaImage): DocumentIntelligence {
    const baseTune: ImageTuneParams = ImageProcessor.analyzeAutoEnhance(src);
    const w: number = src.width;
    const h: number = src.height;
    if (w < 24 || h < 24 || src.data.length < w * h * 4) {
      return {
        tune: baseTune,
        recommendedFilter: ScanFilterType.ENHANCED,
        sceneType: 'standard_doc',
        sceneLabel: '标准文档',
        shadowStrength: 0,
        handwritingScore: 0,
        needsOcrPreprocess: false
      };
    }

    const s: Uint8ClampedArray = src.data;
    const totalPixels: number = w * h;
    const step: number = Math.max(1, Math.floor(totalPixels / 6000));
    const hist: Int32Array = new Int32Array(256);
    let sampled: number = 0;

    // 4x4 spatial grid paper brightness estimation (88th percentile proxy via bright-top mean per tile)
    const gridN: number = 4;
    const tileBuckets: number[][] = [];
    for (let i = 0; i < gridN * gridN; i++) {
      tileBuckets.push([]);
    }

    for (let p = 0; p < totalPixels; p += step) {
      const i: number = p * 4;
      const lum: number = Math.round(0.299 * s[i] + 0.587 * s[i + 1] + 0.114 * s[i + 2]);
      const cl: number = lum < 0 ? 0 : (lum > 255 ? 255 : lum);
      hist[cl]++;
      sampled++;

      const py: number = Math.floor(p / w);
      const px: number = p - py * w;
      const gx: number = Math.min(gridN - 1, Math.floor((px * gridN) / w));
      const gy: number = Math.min(gridN - 1, Math.floor((py * gridN) / h));
      tileBuckets[gy * gridN + gx].push(cl);
    }

    const p5: number = ImageProcessor.percentileFromHist(hist, sampled, 0.05);
    const p80: number = ImageProcessor.percentileFromHist(hist, sampled, 0.80);
    const p92: number = ImageProcessor.percentileFromHist(hist, sampled, 0.92);
    const dynamicSpan: number = p92 - p5;

    let minBlockBg: number = 255;
    let maxBlockBg: number = 0;
    for (let b = 0; b < tileBuckets.length; b++) {
      const arr: number[] = tileBuckets[b];
      if (arr.length < 10) {
        continue;
      }
      arr.sort((a: number, c: number): number => a - c);
      const bgVal: number = arr[Math.min(arr.length - 1, Math.floor(arr.length * 0.88))];
      if (bgVal < minBlockBg) {
        minBlockBg = bgVal;
      }
      if (bgVal > maxBlockBg) {
        maxBlockBg = bgVal;
      }
    }
    const shadowSpan: number = maxBlockBg > minBlockBg ? maxBlockBg - minBlockBg : 0;
    const shadowStrength: number = Math.max(0, Math.min(1, (shadowSpan - 14) / 62));

    // Paper highlight white-balance
    let hiR: number = 0;
    let hiG: number = 0;
    let hiB: number = 0;
    let hiCnt: number = 0;
    for (let p = 0; p < totalPixels; p += step) {
      const i: number = p * 4;
      const lum: number = 0.299 * s[i] + 0.587 * s[i + 1] + 0.114 * s[i + 2];
      if (lum >= p80 && lum <= 253) {
        hiR += s[i];
        hiG += s[i + 1];
        hiB += s[i + 2];
        hiCnt++;
      }
    }
    let wbR: number = 1;
    let wbG: number = 1;
    let wbB: number = 1;
    let rbDiff: number = 0;
    if (hiCnt > 0) {
      const avgR: number = Math.max(40, hiR / hiCnt);
      const avgG: number = Math.max(40, hiG / hiCnt);
      const avgB: number = Math.max(40, hiB / hiCnt);
      const avgLum: number = 0.299 * avgR + 0.587 * avgG + 0.114 * avgB;
      wbR = avgLum / avgR;
      wbG = avgLum / avgG;
      wbB = avgLum / avgB;
      rbDiff = avgR - avgB;
    }

    // Ink & pen chroma classification after paper white balance
    let darkNeutral: number = 0;
    let bluePen: number = 0;
    let redPen: number = 0;
    let vividMarker: number = 0;
    for (let p = 0; p < totalPixels; p += step) {
      const i: number = p * 4;
      const nr: number = Math.min(255, s[i] * wbR);
      const ng: number = Math.min(255, s[i + 1] * wbG);
      const nb: number = Math.min(255, s[i + 2] * wbB);
      const lum: number = 0.299 * nr + 0.587 * ng + 0.114 * nb;
      const cMax: number = Math.max(nr, Math.max(ng, nb));
      const cMin: number = Math.min(nr, Math.min(ng, nb));
      const chroma: number = cMax - cMin;

      if (lum < 110 && chroma < 24) {
        darkNeutral++;
      }
      if (nb - nr > 28 && nb - ng > 12 && nb > 75 && lum < 215) {
        bluePen++;
      }
      if (nr - nb > 38 && nr - ng > 26 && nr > 95 && lum < 215) {
        redPen++;
      }
      if (chroma > 36 && lum < 225) {
        vividMarker++;
      }
    }

    const invSampled: number = sampled > 0 ? 1.0 / sampled : 0;
    const darkRatio: number = darkNeutral * invSampled;
    const blueRatio: number = bluePen * invSampled;
    const redRatio: number = redPen * invSampled;
    const vividRatio: number = vividMarker * invSampled;
    const handwritingScore: number = Math.max(0, Math.min(1, (blueRatio * 140 + redRatio * 55)));

    let recommendedFilter: ScanFilterType = ScanFilterType.ENHANCED;
    let sceneType: string = 'standard_doc';
    let sceneLabel: string = '标准文档';

    // 1) Glossy mid-gray/cool whiteboard with saturated markers
    if (p80 >= 150 && p80 <= 218 && rbDiff <= 8 && shadowSpan < 40 && vividRatio >= 0.008 && darkRatio < 0.065) {
      recommendedFilter = ScanFilterType.WHITEBOARD;
      sceneType = 'whiteboard';
      sceneLabel = '会议白板/PPT';
    } else if (p80 >= 180 && darkRatio >= 0.004 && blueRatio >= 0.003 && blueRatio < 0.35) {
      // 2) Printed paper with clear blue handwritten answers (+ optional red grading)
      recommendedFilter = ScanFilterType.REMOVE_HANDWRITING;
      sceneType = 'handwritten_exam';
      sceneLabel = '手写试卷/批注';
    } else if (shadowStrength >= 0.42) {
      // 3) Strong uneven lighting or cast desk shadow
      recommendedFilter = ScanFilterType.DE_SHADOW;
      sceneType = 'heavy_shadow';
      sceneLabel = '阴影不均文档';
    } else if (rbDiff >= 18 && p92 >= 160) {
      // 4) Warm incandescent light or yellowed paper
      recommendedFilter = ScanFilterType.DE_SHADOW;
      sceneType = 'yellow_paper';
      sceneLabel = '泛黄暖光纸张';
    }

    const needsOcrPreprocess: boolean = p92 < 198 || dynamicSpan < 115 || shadowStrength >= 0.42 || rbDiff >= 20;

    return {
      tune: baseTune,
      recommendedFilter: recommendedFilter,
      sceneType: sceneType,
      sceneLabel: sceneLabel,
      shadowStrength: shadowStrength,
      handwritingScore: handwritingScore,
      needsOcrPreprocess: needsOcrPreprocess
    };
  }

  /**
   * 离线 OCR 自适应前置增强：仅在检测到图像偏暗、低对比或存在明显阴影时启用去阴影与保边锐化，
   * 提升端侧文字识别准确率；若图像本身已清晰则零开销直接返回。
   */
  public static prepareForOcr(src: RgbaImage): RgbaImage {
    if (src.width < 32 || src.height < 32 || src.data.length < src.width * src.height * 4) {
      return src;
    }
    const intel: DocumentIntelligence = ImageProcessor.analyzeDocumentIntelligence(src);
    if (!intel.needsOcrPreprocess) {
      return src;
    }
    const cleaned: RgbaImage = ImageProcessor.applyDeShadow(src, false);
    return ImageProcessor.applyUnsharpMask(cleaned, 0.25, 4);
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
    if (!Number.isFinite(value) || value <= 0) {
      return 0;
    }
    if (value >= 255) {
      return 255;
    }
    return Math.round(value);
  }
}
