import { Point2D, QuadCorners, createDefaultCorners } from '../model/ScanModels';

export interface QuadDetectionResult {
  corners: QuadCorners;
  /** 0..1 综合几何-梯度-色差置信度（>= 0.50 表示高置信度锁定纸张边缘） */
  confidence: number;
  /** 命中的离线检测策略：'lab_region' | 'hough_lines' | 'gradient_hull' | 'full_frame' */
  method: string;
}

interface WorkingBuffers {
  sw: number;
  sh: number;
  rBuf: Float32Array;
  gBuf: Float32Array;
  bBuf: Float32Array;
  gray: Float32Array;
  labL: Float32Array;
  labA: Float32Array;
  labB: Float32Array;
  gx: Float32Array;
  gy: Float32Array;
  mag: Float32Array;
  maxMag: number;
}

interface HoughLine {
  thetaIdx: number;
  theta: number;
  rho: number;
  nx: number;
  ny: number;
  c: number;
  votes: number;
}

interface ScoredCandidate {
  corners: QuadCorners;
  score: number;
  method: string;
}

/**
 * Pure-ArkTS offline AI document quadrilateral detector and sub-pixel edge snapper.
 *
 * 4-stage multi-hypothesis offline computer vision pipeline (zero network / zero native dependency):
 * 1. Multi-Prototype Perceptual Oklab Segmentation + Morphological Close/Open:
 *    Models all 4 image borders independently in perceptual Oklab space so two-tone/shadowed/cluttered
 *    desks are cleanly rejected while dark headers/stamps inside the paper stay intact;
 * 2. Oriented Multi-Channel Hough Straight-Edge Quad Finder:
 *    Uses Gaussian-smoothed multi-channel color Sobel + Canny NMS + gradient-guided Hough voting
 *    to lock onto faint straight paper borders even on white-on-white or busy backgrounds;
 * 3. Unified Physical Multi-Cue Candidate Scorer:
 *    Scores every hypothesis across directional edge alignment (incl. weakest-side penalty),
 *    inside-vs-outside Lab contrast, interior margin homogeneity, and corner orthogonality;
 * 4. Full-Resolution Sub-Pixel Gradient-Peak Edge Snapping:
 *    Casts normal scanlines directly on the input RGBA resolution with parabolic sub-pixel peak
 *    refinement and RANSAC line re-intersection to eliminate quantization margin slivers.
 */
export class EdgeDetector {
  private static srgbLinearLut: Float32Array | null = null;

  private static getSrgbLinearLut(): Float32Array {
    if (EdgeDetector.srgbLinearLut === null) {
      const lut: Float32Array = new Float32Array(256);
      for (let i = 0; i < 256; i++) {
        const v: number = i / 255.0;
        lut[i] = v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
      }
      EdgeDetector.srgbLinearLut = lut;
    }
    return EdgeDetector.srgbLinearLut;
  }

  /**
   * Detects the most likely document boundary quadrilateral from an RGBA image buffer.
   * Backward-compatible entry point returning the refined QuadCorners directly.
   */
  public static detectCorners(
    rgba: Uint8ClampedArray,
    width: number,
    height: number
  ): QuadCorners {
    return EdgeDetector.detectCornersDetailed(rgba, width, height).corners;
  }

  /**
   * Multi-hypothesis offline document detector returning corners, confidence (0..1), and winning strategy.
   */
  public static detectCornersDetailed(
    rgba: Uint8ClampedArray,
    width: number,
    height: number
  ): QuadDetectionResult {
    if (width < 24 || height < 24 || rgba.length < width * height * 4) {
      return {
        corners: createDefaultCorners(),
        confidence: 0,
        method: 'full_frame'
      };
    }

    const work: WorkingBuffers = EdgeDetector.buildWorkingBuffers(rgba, width, height);
    const candidates: ScoredCandidate[] = [];

    // Hypothesis 1: 4-side adaptive Oklab separation + morphological close/open + RANSAC quad.
    const labQuad: QuadCorners | null = EdgeDetector.detectLabComponentQuad(work);
    let labScore: number = 0;
    if (labQuad !== null && EdgeDetector.isReasonableQuad(labQuad)) {
      const sorted: QuadCorners = EdgeDetector.sortAndClampCorners(labQuad);
      labScore = EdgeDetector.scoreQuadCandidate(work, sorted);
      candidates.push({
        corners: sorted,
        score: labScore,
        method: 'lab_region'
      });
    }

    // When Hypothesis 1 already has unmistakable 4-side physical edge+contrast lock (>= 0.80),
    // skip redundant fallback hypotheses and proceed straight to full-res sub-pixel edge snapping.
    if (labScore < 0.80) {
      // Hypothesis 2: Oriented multi-channel Hough straight-line quad finder (excels on white-on-white & cluttered desks).
      const houghQuad: QuadCorners | null = EdgeDetector.detectHoughQuad(work);
      if (houghQuad !== null && EdgeDetector.isReasonableQuad(houghQuad)) {
        const sorted: QuadCorners = EdgeDetector.sortAndClampCorners(houghQuad);
        candidates.push({
          corners: sorted,
          score: EdgeDetector.scoreQuadCandidate(work, sorted),
          method: 'hough_lines'
        });
      }

      // Hypothesis 3: Multi-channel gradient NMS hull fallback.
      const gradQuad: QuadCorners | null = EdgeDetector.detectGradientQuad(work);
      if (gradQuad !== null && EdgeDetector.isReasonableQuad(gradQuad)) {
        const sorted: QuadCorners = EdgeDetector.sortAndClampCorners(gradQuad);
        candidates.push({
          corners: sorted,
          score: EdgeDetector.scoreQuadCandidate(work, sorted) * 0.96,
          method: 'gradient_hull'
        });
      }
    }

    let best: ScoredCandidate | null = null;
    for (let i = 0; i < candidates.length; i++) {
      if (best === null || candidates[i].score > best.score) {
        best = candidates[i];
      }
    }

    if (best !== null && best.score >= 0.18) {
      // Stage 4: Full-resolution sub-pixel gradient-peak edge snapping.
      const snapped: QuadCorners = EdgeDetector.snapQuadToImageEdges(rgba, width, height, best.corners);
      const finalScore: number = Math.max(best.score, EdgeDetector.scoreQuadCandidate(work, snapped));
      return {
        corners: EdgeDetector.sortAndClampCorners(snapped),
        confidence: Math.max(0, Math.min(1, finalScore)),
        method: best.method
      };
    }

    return {
      corners: {
        topLeft: { x: 0.04, y: 0.04 },
        topRight: { x: 0.96, y: 0.04 },
        bottomRight: { x: 0.96, y: 0.96 },
        bottomLeft: { x: 0.04, y: 0.96 }
      },
      confidence: 0.1,
      method: 'full_frame'
    };
  }

  /**
   * Builds a box-averaged working grid (<= 180px on longest side) with perceptual Oklab
   * channels and Gaussian-smoothed multi-channel color Sobel gradients.
   */
  private static buildWorkingBuffers(
    rgba: Uint8ClampedArray,
    width: number,
    height: number
  ): WorkingBuffers {
    const maxDim: number = Math.max(width, height);
    const scale: number = maxDim > 180 ? 180 / maxDim : 1.0;
    const sw: number = Math.max(16, Math.round(width * scale));
    const sh: number = Math.max(16, Math.round(height * scale));
    const total: number = sw * sh;

    const rBuf: Float32Array = new Float32Array(total);
    const gBuf: Float32Array = new Float32Array(total);
    const bBuf: Float32Array = new Float32Array(total);
    const gray: Float32Array = new Float32Array(total);
    const labL: Float32Array = new Float32Array(total);
    const labA: Float32Array = new Float32Array(total);
    const labB: Float32Array = new Float32Array(total);
    const linLut: Float32Array = EdgeDetector.getSrgbLinearLut();

    // Anti-aliased 2x2 sub-cell box downsampling removes text moire & sensor noise cleanly.
    const cellW: number = width / sw;
    const cellH: number = height / sh;
    for (let y = 0; y < sh; y++) {
      const sy0: number = Math.min(height - 1, Math.floor((y + 0.25) * cellH));
      const sy1: number = Math.min(height - 1, Math.floor((y + 0.75) * cellH));
      const row0: number = sy0 * width;
      const row1: number = sy1 * width;
      const dstRow: number = y * sw;
      for (let x = 0; x < sw; x++) {
        const sx0: number = Math.min(width - 1, Math.floor((x + 0.25) * cellW));
        const sx1: number = Math.min(width - 1, Math.floor((x + 0.75) * cellW));
        const i00: number = (row0 + sx0) * 4;
        const i10: number = (row0 + sx1) * 4;
        const i01: number = (row1 + sx0) * 4;
        const i11: number = (row1 + sx1) * 4;

        const r: number = (rgba[i00] + rgba[i10] + rgba[i01] + rgba[i11]) * 0.25;
        const g: number = (rgba[i00 + 1] + rgba[i10 + 1] + rgba[i01 + 1] + rgba[i11 + 1]) * 0.25;
        const b: number = (rgba[i00 + 2] + rgba[i10 + 2] + rgba[i01 + 2] + rgba[i11 + 2]) * 0.25;
        const o: number = dstRow + x;
        rBuf[o] = r;
        gBuf[o] = g;
        bBuf[o] = b;
        gray[o] = 0.299 * r + 0.587 * g + 0.114 * b;

        // Perceptual Oklab conversion scaled to ~[0..255] dynamic range.
        const lr: number = linLut[(r + 0.5) | 0];
        const lg: number = linLut[(g + 0.5) | 0];
        const lb: number = linLut[(b + 0.5) | 0];
        const l_: number = Math.cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
        const m_: number = Math.cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
        const s_: number = Math.cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
        labL[o] = (0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_) * 255.0;
        labA[o] = (1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_) * 255.0;
        labB[o] = (0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_) * 255.0;
      }
    }

    // 3x3 Gaussian pre-smoothing suppresses wood grain & paper texture prior to Sobel.
    const rSm: Float32Array = EdgeDetector.gaussianBlur3x3(rBuf, sw, sh);
    const gSm: Float32Array = EdgeDetector.gaussianBlur3x3(gBuf, sw, sh);
    const bSm: Float32Array = EdgeDetector.gaussianBlur3x3(bBuf, sw, sh);

    const gx: Float32Array = new Float32Array(total);
    const gy: Float32Array = new Float32Array(total);
    const mag: Float32Array = new Float32Array(total);
    let maxMag: number = 0;

    // Multi-channel color Sobel: preserves both brightness edges and iso-luminant color edges.
    for (let y = 1; y < sh - 1; y++) {
      const rUp: number = (y - 1) * sw;
      const rMid: number = y * sw;
      const rDn: number = (y + 1) * sw;
      for (let x = 1; x < sw - 1; x++) {
        const xm: number = x - 1;
        const xp: number = x + 1;

        const gxR: number =
          -rSm[rUp + xm] + rSm[rUp + xp] - 2 * rSm[rMid + xm] + 2 * rSm[rMid + xp] - rSm[rDn + xm] + rSm[rDn + xp];
        const gyR: number =
          -rSm[rUp + xm] - 2 * rSm[rUp + x] - rSm[rUp + xp] + rSm[rDn + xm] + 2 * rSm[rDn + x] + rSm[rDn + xp];

        const gxG: number =
          -gSm[rUp + xm] + gSm[rUp + xp] - 2 * gSm[rMid + xm] + 2 * gSm[rMid + xp] - gSm[rDn + xm] + gSm[rDn + xp];
        const gyG: number =
          -gSm[rUp + xm] - 2 * gSm[rUp + x] - gSm[rUp + xp] + gSm[rDn + xm] + 2 * gSm[rDn + x] + gSm[rDn + xp];

        const gxB: number =
          -bSm[rUp + xm] + bSm[rUp + xp] - 2 * bSm[rMid + xm] + 2 * bSm[rMid + xp] - bSm[rDn + xm] + bSm[rDn + xp];
        const gyB: number =
          -bSm[rUp + xm] - 2 * bSm[rUp + x] - bSm[rUp + xp] + bSm[rDn + xm] + 2 * bSm[rDn + x] + bSm[rDn + xp];

        const mR: number = gxR * gxR + gyR * gyR;
        const mG: number = gxG * gxG + gyG * gyG;
        const mB: number = gxB * gxB + gyB * gyB;

        // Dominant channel supplies signed orientation; combined norm supplies perceptual strength.
        let domGx: number = gxG;
        let domGy: number = gyG;
        let domSq: number = mG;
        if (mR > domSq) {
          domGx = gxR;
          domGy = gyR;
          domSq = mR;
        }
        if (mB > domSq) {
          domGx = gxB;
          domGy = gyB;
          domSq = mB;
        }
        const m: number = Math.sqrt(Math.max(domSq, (mR + mG + mB) * 0.42));
        const i: number = rMid + x;
        const scaleDir: number = domSq > 1e-4 ? m / Math.sqrt(domSq) : 0;
        gx[i] = domGx * scaleDir;
        gy[i] = domGy * scaleDir;
        mag[i] = m;
        if (m > maxMag) {
          maxMag = m;
        }
      }
    }

    return {
      sw: sw,
      sh: sh,
      rBuf: rBuf,
      gBuf: gBuf,
      bBuf: bBuf,
      gray: gray,
      labL: labL,
      labA: labA,
      labB: labB,
      gx: gx,
      gy: gy,
      mag: mag,
      maxMag: maxMag
    };
  }

  private static gaussianBlur3x3(src: Float32Array, sw: number, sh: number): Float32Array {
    const out: Float32Array = new Float32Array(src.length);
    for (let x = 0; x < sw; x++) {
      out[x] = src[x];
      out[(sh - 1) * sw + x] = src[(sh - 1) * sw + x];
    }
    for (let y = 1; y < sh - 1; y++) {
      const rUp: number = (y - 1) * sw;
      const rMid: number = y * sw;
      const rDn: number = (y + 1) * sw;
      out[rMid] = src[rMid];
      out[rMid + sw - 1] = src[rMid + sw - 1];
      for (let x = 1; x < sw - 1; x++) {
        out[rMid + x] = (
          src[rUp + x - 1] + 2 * src[rUp + x] + src[rUp + x + 1] +
          2 * src[rMid + x - 1] + 4 * src[rMid + x] + 2 * src[rMid + x + 1] +
          src[rDn + x - 1] + 2 * src[rDn + x] + src[rDn + x + 1]
        ) * 0.0625;
      }
    }
    return out;
  }

  /**
   * Hypothesis 1: 4-side adaptive Oklab background modeling + Morphological Close/Open.
   * Tolerates two-tone desks (e.g. wood + dark mousepad), colored desks, and documents touching one edge.
   */
  private static detectLabComponentQuad(work: WorkingBuffers): QuadCorners | null {
    const sw: number = work.sw;
    const sh: number = work.sh;
    const total: number = sw * sh;
    const labL: Float32Array = work.labL;
    const labA: Float32Array = work.labA;
    const labB: Float32Array = work.labB;

    // Estimate paper prototype from the central 36% x 36% interior (upper-brightness median ignores text ink).
    const cx0: number = Math.floor(sw * 0.30);
    const cx1: number = Math.floor(sw * 0.70);
    const cy0: number = Math.floor(sh * 0.30);
    const cy1: number = Math.floor(sh * 0.70);
    const cL: number[] = [];
    const cA: number[] = [];
    const cB: number[] = [];
    for (let y = cy0; y <= cy1; y += 2) {
      const row: number = y * sw;
      for (let x = cx0; x <= cx1; x += 2) {
        const i: number = row + x;
        cL.push(labL[i]);
        cA.push(labA[i]);
        cB.push(labB[i]);
      }
    }
    // 68th percentile luminance represents clean paper surface even on text-heavy pages.
    const centerL: number = EdgeDetector.quantileValue(cL, 0.68);
    const centerA: number = EdgeDetector.medianValue(cA);
    const centerB: number = EdgeDetector.medianValue(cB);

    // Build 4 independent border prototypes + global border prototype.
    const marginX: number = Math.max(1, Math.floor(sw * 0.03));
    const marginY: number = Math.max(1, Math.floor(sh * 0.03));
    const sideL: number[][] = [[], [], [], []];
    const sideA: number[][] = [[], [], [], []];
    const sideB: number[][] = [[], [], [], []];
    const allL: number[] = [];
    const allA: number[] = [];
    const allB: number[] = [];

    for (let x = Math.floor(sw * 0.08); x < Math.ceil(sw * 0.92); x += 2) {
      const tIdx: number = marginY * sw + x;
      const bIdx: number = (sh - 1 - marginY) * sw + x;
      sideL[0].push(labL[tIdx]); sideA[0].push(labA[tIdx]); sideB[0].push(labB[tIdx]);
      sideL[2].push(labL[bIdx]); sideA[2].push(labA[bIdx]); sideB[2].push(labB[bIdx]);
      allL.push(labL[tIdx], labL[bIdx]); allA.push(labA[tIdx], labA[bIdx]); allB.push(labB[tIdx], labB[bIdx]);
    }
    for (let y = Math.floor(sh * 0.08); y < Math.ceil(sh * 0.92); y += 2) {
      const lIdx: number = y * sw + marginX;
      const rIdx: number = y * sw + (sw - 1 - marginX);
      sideL[3].push(labL[lIdx]); sideA[3].push(labA[lIdx]); sideB[3].push(labB[lIdx]);
      sideL[1].push(labL[rIdx]); sideA[1].push(labA[rIdx]); sideB[1].push(labB[rIdx]);
      allL.push(labL[lIdx], labL[rIdx]); allA.push(labA[lIdx], labA[rIdx]); allB.push(labB[lIdx], labB[rIdx]);
    }

    // Keep every border prototype that differs meaningfully from the document center (filters out edges where paper touches frame).
    const bgClusters: number[][] = [];
    for (let s = 0; s < 4; s++) {
      if (sideL[s].length < 4) {
        continue;
      }
      const mL: number = EdgeDetector.medianValue(sideL[s]);
      const mA: number = EdgeDetector.medianValue(sideA[s]);
      const mB: number = EdgeDetector.medianValue(sideB[s]);
      const dCenter: number = EdgeDetector.oklabDist(mL, mA, mB, centerL, centerA, centerB);
      if (dCenter >= 12.0) {
        bgClusters.push([mL, mA, mB]);
      }
    }
    if (bgClusters.length === 0) {
      const gL: number = EdgeDetector.medianValue(allL);
      const gA: number = EdgeDetector.medianValue(allA);
      const gB: number = EdgeDetector.medianValue(allB);
      if (EdgeDetector.oklabDist(gL, gA, gB, centerL, centerA, centerB) < 10.0) {
        return null;
      }
      bgClusters.push([gL, gA, gB]);
    }

    // Distance to nearest valid background prototype: low on ALL desk zones (even two-tone desks!), high on paper.
    const distMap: Float32Array = new Float32Array(total);
    const hist: Int32Array = new Int32Array(256);
    const clusterCount: number = bgClusters.length;
    let centerDistSum: number = 0;
    let centerCount: number = 0;

    for (let y = 0; y < sh; y++) {
      const row: number = y * sw;
      for (let x = 0; x < sw; x++) {
        const i: number = row + x;
        const pL: number = labL[i];
        const pA: number = labA[i];
        const pB: number = labB[i];
        let minD: number = 255.0;
        for (let k = 0; k < clusterCount; k++) {
          const c: number[] = bgClusters[k];
          const d: number = EdgeDetector.oklabDist(pL, pA, pB, c[0], c[1], c[2]);
          if (d < minD) {
            minD = d;
          }
        }
        // Boost score slightly when pixel is also close to the document paper prototype.
        const paperD: number = EdgeDetector.oklabDist(pL, pA, pB, centerL, centerA, centerB);
        let score: number = minD;
        if (paperD > minD * 1.45 && pL < centerL - 25) {
          // Dark foreground ink/photo inside paper or dark shadow outside: let morphological closing recover interior ink.
          score = minD * 0.72;
        }
        const clamped: number = score > 255 ? 255 : score;
        distMap[i] = clamped;
        hist[clamped | 0]++;
        if (x >= cx0 && x <= cx1 && y >= cy0 && y <= cy1) {
          centerDistSum += clamped;
          centerCount++;
        }
      }
    }

    const centerMeanDist: number = centerCount > 0 ? centerDistSum / centerCount : 0;
    if (centerMeanDist < 12) {
      return null;
    }

    const otsuThr: number = EdgeDetector.computeOtsuThreshold(hist, total);
    const threshold: number = Math.max(12, Math.min(centerMeanDist * 0.76, Math.max(otsuThr, centerMeanDist * 0.42)));

    const rawMask: Uint8Array = new Uint8Array(total);
    for (let i = 0; i < total; i++) {
      rawMask[i] = distMap[i] >= threshold ? 1 : 0;
    }

    // Morphological Close (dilate -> erode) fills dark text/stamps inside paper;
    // then Open (erode -> dilate) severs thin pens, fingers, or lamp glare bridges on the border.
    const closed: Uint8Array = EdgeDetector.binaryMorph(EdgeDetector.binaryMorph(rawMask, sw, sh, true), sw, sh, false);
    const mask: Uint8Array = EdgeDetector.binaryMorph(EdgeDetector.binaryMorph(closed, sw, sh, false), sw, sh, true);

    // Isolate the dominant center-overlapping connected component.
    const labels: Int32Array = new Int32Array(total);
    const queue: Int32Array = new Int32Array(total);
    let bestLabel: number = 0;
    let bestScore: number = 0;
    let curLabel: number = 0;
    const minArea: number = Math.floor(total * 0.10);

    for (let y = 1; y < sh - 1; y++) {
      for (let x = 1; x < sw - 1; x++) {
        const start: number = y * sw + x;
        if (mask[start] === 0 || labels[start] !== 0) {
          continue;
        }
        curLabel++;
        let head: number = 0;
        let tail: number = 0;
        queue[tail++] = start;
        labels[start] = curLabel;
        let area: number = 0;
        let centerHits: number = 0;
        let borderHits: number = 0;

        while (head < tail) {
          const cur: number = queue[head++];
          area++;
          const cy: number = Math.floor(cur / sw);
          const cx: number = cur - cy * sw;
          if (cx >= cx0 && cx <= cx1 && cy >= cy0 && cy <= cy1) {
            centerHits++;
          }
          if (cx <= 1 || cx >= sw - 2 || cy <= 1 || cy >= sh - 2) {
            borderHits++;
          }
          const n0: number = cur - 1;
          const n1: number = cur + 1;
          const n2: number = cur - sw;
          const n3: number = cur + sw;
          if (cx > 0 && mask[n0] === 1 && labels[n0] === 0) {
            labels[n0] = curLabel;
            queue[tail++] = n0;
          }
          if (cx < sw - 1 && mask[n1] === 1 && labels[n1] === 0) {
            labels[n1] = curLabel;
            queue[tail++] = n1;
          }
          if (cy > 0 && mask[n2] === 1 && labels[n2] === 0) {
            labels[n2] = curLabel;
            queue[tail++] = n2;
          }
          if (cy < sh - 1 && mask[n3] === 1 && labels[n3] === 0) {
            labels[n3] = curLabel;
            queue[tail++] = n3;
          }
        }

        const perimeterRef: number = (sw + sh) * 2;
        if (area >= minArea && centerHits > 0 && borderHits < perimeterRef * 0.88) {
          const compScore: number = area + centerHits * 3.0;
          if (compScore > bestScore) {
            bestScore = compScore;
            bestLabel = curLabel;
          }
        }
      }
    }

    if (bestLabel === 0) {
      return null;
    }

    const boundary: Point2D[] = [];
    const invW: number = 1 / Math.max(1, sw - 1);
    const invH: number = 1 / Math.max(1, sh - 1);
    for (let y = 1; y < sh - 1; y++) {
      for (let x = 1; x < sw - 1; x++) {
        const i: number = y * sw + x;
        if (labels[i] !== bestLabel) {
          continue;
        }
        if (
          labels[i - 1] !== bestLabel ||
          labels[i + 1] !== bestLabel ||
          labels[i - sw] !== bestLabel ||
          labels[i + sw] !== bestLabel
        ) {
          boundary.push({ x: x * invW, y: y * invH });
        }
      }
    }

    if (boundary.length < 12) {
      return null;
    }

    const hull: Point2D[] = EdgeDetector.computeConvexHull(boundary);
    const roughQuad: QuadCorners | null = EdgeDetector.fitMaxAreaQuadFromHull(hull);
    if (roughQuad === null) {
      return null;
    }
    const refined: QuadCorners | null = EdgeDetector.refineQuadByEdgeLines(boundary, roughQuad);
    if (refined !== null && EdgeDetector.isReasonableQuad(refined)) {
      return refined;
    }
    return roughQuad;
  }

  /**
   * Hypothesis 2: Gradient-guided Oriented Hough Straight-Edge Quadrilateral Finder.
   * Excels on white paper over light/white desks, glossy whiteboards, and cluttered backgrounds
   * where global color segmentation or convex edge hulls break down.
   */
  private static detectHoughQuad(work: WorkingBuffers): QuadCorners | null {
    const sw: number = work.sw;
    const sh: number = work.sh;
    const gxBuf: Float32Array = work.gx;
    const gyBuf: Float32Array = work.gy;
    const mag: Float32Array = work.mag;
    const maxMag: number = work.maxMag;

    if (maxMag < 16) {
      return null;
    }

    // Extract 4-direction Canny NMS edgelets with adaptive percentile threshold.
    const nmsMag: Float32Array = new Float32Array(sw * sh);
    const nmsVals: number[] = [];
    const lowFloor: number = Math.max(10, maxMag * 0.08);
    for (let y = 2; y < sh - 2; y++) {
      const row: number = y * sw;
      for (let x = 2; x < sw - 2; x++) {
        const i: number = row + x;
        const m: number = mag[i];
        if (m < lowFloor) {
          continue;
        }
        const ax: number = Math.abs(gxBuf[i]);
        const ay: number = Math.abs(gyBuf[i]);
        let n1: number = 0;
        let n2: number = 0;
        if (ax > ay * 2.414) {
          n1 = mag[i - 1];
          n2 = mag[i + 1];
        } else if (ay > ax * 2.414) {
          n1 = mag[i - sw];
          n2 = mag[i + sw];
        } else if (gxBuf[i] * gyBuf[i] > 0) {
          n1 = mag[i - sw - 1];
          n2 = mag[i + sw + 1];
        } else {
          n1 = mag[i - sw + 1];
          n2 = mag[i + sw - 1];
        }
        if (m >= n1 && m >= n2) {
          nmsMag[i] = m;
          nmsVals.push(m);
        }
      }
    }

    if (nmsVals.length < 40) {
      return null;
    }

    // Keep strongest 45% of NMS edgelets (adapts automatically to faint white-on-white borders).
    const thr: number = Math.max(lowFloor, EdgeDetector.quantileValue(nmsVals, 0.55));
    const thetaBins: number = 90; // 2-degree step across [0, 180)
    const diag: number = Math.hypot(sw, sh);
    const rhoStep: number = 1.5;
    const rhoHalf: number = Math.ceil(diag / rhoStep) + 2;
    const rhoBins: number = rhoHalf * 2 + 1;
    const acc: Float32Array = new Float32Array(thetaBins * rhoBins);

    const cosLut: Float32Array = new Float32Array(thetaBins);
    const sinLut: Float32Array = new Float32Array(thetaBins);
    for (let t = 0; t < thetaBins; t++) {
      const ang: number = (t * Math.PI) / thetaBins;
      cosLut[t] = Math.cos(ang);
      sinLut[t] = Math.sin(ang);
    }

    // Oriented voting: each edgelet votes ONLY into the 3 theta bins around its gradient normal.
    const cx: number = sw * 0.5;
    const cy: number = sh * 0.5;
    const invPiScale: number = thetaBins / Math.PI;
    const invRhoStep: number = 1.0 / rhoStep;

    for (let y = 2; y < sh - 2; y++) {
      const row: number = y * sw;
      const dy: number = y - cy;
      for (let x = 2; x < sw - 2; x++) {
        const i: number = row + x;
        const m: number = nmsMag[i];
        if (m < thr) {
          continue;
        }
        // Soft-cap extreme high-contrast text edges so continuous paper borders win over short dark glyphs.
        const weight: number = Math.min(m, thr * 2.5);
        let ang: number = Math.atan2(gyBuf[i], gxBuf[i]);
        if (ang < 0) {
          ang += Math.PI;
        }
        const centerBin: number = Math.floor(ang * invPiScale + 0.5) % thetaBins;
        const dx: number = x - cx;

        for (let dt = -1; dt <= 1; dt++) {
          const tb: number = (centerBin + dt + thetaBins) % thetaBins;
          const rho: number = dx * cosLut[tb] + dy * sinLut[tb];
          const rb: number = Math.round(rho * invRhoStep) + rhoHalf;
          if (rb >= 0 && rb < rhoBins) {
            const w: number = dt === 0 ? weight : weight * 0.5;
            acc[tb * rhoBins + rb] += w;
          }
        }
      }
    }

    // 2D Non-Maximum Suppression in Hough space -> top 22 distinct straight lines.
    const peaks: HoughLine[] = [];
    const minVotes: number = thr * Math.min(sw, sh) * 0.14;
    const invW: number = 1 / Math.max(1, sw - 1);
    const invH: number = 1 / Math.max(1, sh - 1);

    for (let t = 0; t < thetaBins; t++) {
      const tRow: number = t * rhoBins;
      for (let r = 2; r < rhoBins - 2; r++) {
        const val: number = acc[tRow + r];
        if (val < minVotes) {
          continue;
        }
        let isPeak: boolean = true;
        for (let dt = -3; dt <= 3 && isPeak; dt++) {
          const nt: number = (t + dt + thetaBins) % thetaBins;
          const nRow: number = nt * rhoBins;
          for (let dr = -4; dr <= 4; dr++) {
            if (dt === 0 && dr === 0) {
              continue;
            }
            const nr: number = r + dr;
            if (nr >= 0 && nr < rhoBins && acc[nRow + nr] > val) {
              isPeak = false;
              break;
            }
          }
        }
        if (isPeak) {
          const theta: number = (t * Math.PI) / thetaBins;
          const rho: number = (r - rhoHalf) * rhoStep;
          const nxPix: number = cosLut[t];
          const nyPix: number = sinLut[t];
          // Convert pixel-centered line (nxPix*(x-cx) + nyPix*(y-cy) = rho) into normalized [0,1] coords:
          // nxPix*(u*(sw-1) - cx) + nyPix*(v*(sh-1) - cy) - rho = 0
          const aNorm: number = nxPix * (sw - 1);
          const bNorm: number = nyPix * (sh - 1);
          const cNorm: number = -(nxPix * cx + nyPix * cy + rho);
          const normLen: number = Math.max(1e-6, Math.hypot(aNorm, bNorm));
          peaks.push({
            thetaIdx: t,
            theta: theta,
            rho: rho,
            nx: aNorm / normLen,
            ny: bNorm / normLen,
            c: cNorm / normLen,
            votes: val
          });
        }
      }
    }

    if (peaks.length < 4) {
      return null;
    }

    peaks.sort((a: HoughLine, b: HoughLine): number => b.votes - a.votes);
    const topPeaks: HoughLine[] = peaks.slice(0, Math.min(20, peaks.length));

    // Partition peaks into two near-orthogonal line families (handles both upright and tilted documents).
    let bestFamA: HoughLine[] = [];
    let bestFamB: HoughLine[] = [];
    let bestFamScore: number = -1;
    const maxSeed: number = Math.min(6, topPeaks.length);

    for (let s = 0; s < maxSeed; s++) {
      const refTheta: number = topPeaks[s].theta;
      const famA: HoughLine[] = [];
      const famB: HoughLine[] = [];
      let sumV: number = 0;
      for (let i = 0; i < topPeaks.length; i++) {
        const line: HoughLine = topPeaks[i];
        const diff: number = EdgeDetector.angleDiffPi(line.theta, refTheta);
        if (diff <= 0.44) {
          // Within ~25 deg of family A
          famA.push(line);
          sumV += line.votes;
        } else if (Math.abs(diff - Math.PI * 0.5) <= 0.44) {
          // Within ~25 deg of orthogonal family B
          famB.push(line);
          sumV += line.votes;
        }
      }
      if (famA.length >= 2 && famB.length >= 2 && sumV > bestFamScore) {
        bestFamScore = sumV;
        bestFamA = famA.slice(0, 6);
        bestFamB = famB.slice(0, 6);
      }
    }

    if (bestFamA.length < 2 || bestFamB.length < 2) {
      return null;
    }

    const minSepNorm: number = 0.22;
    let bestQuad: QuadCorners | null = null;
    let bestQuadScore: number = -1;

    for (let i = 0; i < bestFamA.length; i++) {
      const la1: HoughLine = bestFamA[i];
      for (let j = i + 1; j < bestFamA.length; j++) {
        const la2: HoughLine = bestFamA[j];
        // Quick parallel separation check at image center (0.5, 0.5)
        const d1: number = la1.nx * 0.5 + la1.ny * 0.5 + la1.c;
        const d2: number = la2.nx * 0.5 + la2.ny * 0.5 + la2.c;
        if (Math.abs(d1 - d2) < minSepNorm && Math.abs(d1 + d2) < minSepNorm) {
          continue;
        }
        const lA1: number[] = [la1.nx, la1.ny, la1.c];
        const lA2: number[] = [la2.nx, la2.ny, la2.c];

        for (let u = 0; u < bestFamB.length; u++) {
          const lb1: HoughLine = bestFamB[u];
          for (let v = u + 1; v < bestFamB.length; v++) {
            const lb2: HoughLine = bestFamB[v];
            const e1: number = lb1.nx * 0.5 + lb1.ny * 0.5 + lb1.c;
            const e2: number = lb2.nx * 0.5 + lb2.ny * 0.5 + lb2.c;
            if (Math.abs(e1 - e2) < minSepNorm && Math.abs(e1 + e2) < minSepNorm) {
              continue;
            }
            const lB1: number[] = [lb1.nx, lb1.ny, lb1.c];
            const lB2: number[] = [lb2.nx, lb2.ny, lb2.c];

            const p0: Point2D | null = EdgeDetector.intersectLines(lA1, lB1);
            const p1: Point2D | null = EdgeDetector.intersectLines(lA1, lB2);
            const p2: Point2D | null = EdgeDetector.intersectLines(lA2, lB2);
            const p3: Point2D | null = EdgeDetector.intersectLines(lA2, lB1);
            if (p0 === null || p1 === null || p2 === null || p3 === null) {
              continue;
            }
            if (
              p0.x < -0.05 || p0.x > 1.05 || p0.y < -0.05 || p0.y > 1.05 ||
              p1.x < -0.05 || p1.x > 1.05 || p1.y < -0.05 || p1.y > 1.05 ||
              p2.x < -0.05 || p2.x > 1.05 || p2.y < -0.05 || p2.y > 1.05 ||
              p3.x < -0.05 || p3.x > 1.05 || p3.y < -0.05 || p3.y > 1.05
            ) {
              continue;
            }

            const cand: QuadCorners = EdgeDetector.sortAndClampCorners({
              topLeft: p0,
              topRight: p1,
              bottomRight: p2,
              bottomLeft: p3
            });
            if (!EdgeDetector.isReasonableQuad(cand)) {
              continue;
            }
            if (!EdgeDetector.hasPlausibleCornerAngles(cand, 42, 138)) {
              continue;
            }

            const sc: number = EdgeDetector.scoreQuadCandidate(work, cand);
            if (sc > bestQuadScore) {
              bestQuadScore = sc;
              bestQuad = cand;
            }
          }
        }
      }
    }

    // Refine winning Hough quad against exact NMS edge points for maximum sub-grid accuracy.
    if (bestQuad !== null) {
      const strongPts: Point2D[] = [];
      for (let y = 2; y < sh - 2; y++) {
        const row: number = y * sw;
        for (let x = 2; x < sw - 2; x++) {
          if (nmsMag[row + x] >= thr) {
            strongPts.push({ x: x * invW, y: y * invH });
          }
        }
      }
      const refined: QuadCorners | null = EdgeDetector.refineQuadByEdgeLines(strongPts, bestQuad);
      if (refined !== null && EdgeDetector.isReasonableQuad(refined)) {
        const refScore: number = EdgeDetector.scoreQuadCandidate(work, refined);
        if (refScore >= bestQuadScore * 0.96) {
          return refined;
        }
      }
    }
    return bestQuad;
  }

  /**
   * Hypothesis 3: Multi-channel gradient NMS convex hull fallback.
   */
  private static detectGradientQuad(work: WorkingBuffers): QuadCorners | null {
    const sw: number = work.sw;
    const sh: number = work.sh;
    const mag: Float32Array = work.mag;
    const gxBuf: Float32Array = work.gx;
    const gyBuf: Float32Array = work.gy;
    const maxMag: number = work.maxMag;

    if (maxMag < 24) {
      return null;
    }

    const edgeThr: number = maxMag * 0.26;
    const edgePts: Point2D[] = [];
    const invW: number = 1 / Math.max(1, sw - 1);
    const invH: number = 1 / Math.max(1, sh - 1);

    for (let y = 2; y < sh - 2; y++) {
      const row: number = y * sw;
      for (let x = 2; x < sw - 2; x++) {
        const i: number = row + x;
        const m: number = mag[i];
        if (m < edgeThr) {
          continue;
        }
        const ax: number = Math.abs(gxBuf[i]);
        const ay: number = Math.abs(gyBuf[i]);
        let n1: number = 0;
        let n2: number = 0;
        if (ax > ay * 2.414) {
          n1 = mag[i - 1];
          n2 = mag[i + 1];
        } else if (ay > ax * 2.414) {
          n1 = mag[i - sw];
          n2 = mag[i + sw];
        } else if (gxBuf[i] * gyBuf[i] > 0) {
          n1 = mag[i - sw - 1];
          n2 = mag[i + sw + 1];
        } else {
          n1 = mag[i - sw + 1];
          n2 = mag[i + sw - 1];
        }
        if (m >= n1 && m >= n2) {
          edgePts.push({ x: x * invW, y: y * invH });
        }
      }
    }

    if (edgePts.length < 36) {
      return null;
    }

    const hull: Point2D[] = EdgeDetector.computeConvexHull(edgePts);
    const rough: QuadCorners | null = EdgeDetector.fitMaxAreaQuadFromHull(hull);
    if (rough === null) {
      return null;
    }
    const refined: QuadCorners | null = EdgeDetector.refineQuadByEdgeLines(edgePts, rough);
    if (refined !== null && EdgeDetector.isReasonableQuad(refined)) {
      return refined;
    }
    return rough;
  }

  /**
   * Unified multi-cue physical scorer evaluating how faithfully a candidate quad sits on a real document:
   * 1. Directional normal-gradient alignment along all 4 sides (heavily penalizing any missing edge);
   * 2. Inside-vs-Outside perceptual Oklab jump + interior margin uniformity;
   * 3. Geometric plausibility (angles, area, center overlap).
   */
  private static scoreQuadCandidate(work: WorkingBuffers, quad: QuadCorners): number {
    const sw: number = work.sw;
    const sh: number = work.sh;
    const gxBuf: Float32Array = work.gx;
    const gyBuf: Float32Array = work.gy;
    const labL: Float32Array = work.labL;
    const labA: Float32Array = work.labA;
    const labB: Float32Array = work.labB;
    const normGradRef: number = Math.max(36, work.maxMag * 0.42);

    const v: Point2D[] = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft];
    const cx: number = (v[0].x + v[1].x + v[2].x + v[3].x) * 0.25;
    const cy: number = (v[0].y + v[1].y + v[2].y + v[3].y) * 0.25;

    let edgeMean: number = 0;
    let edgeMin: number = 1.0;
    let contrastMean: number = 0;
    let contrastMin: number = 1.0;
    const innerLums: number[] = [];
    const samplesPerSide: number = 18;

    for (let s = 0; s < 4; s++) {
      const a: Point2D = v[s];
      const b: Point2D = v[(s + 1) % 4];
      const dxPix: number = (b.x - a.x) * (sw - 1);
      const dyPix: number = (b.y - a.y) * (sh - 1);
      const lenPix: number = Math.hypot(dxPix, dyPix);
      if (lenPix < 8) {
        return 0;
      }
      // Outward unit normal in pixel space
      let nx: number = -dyPix / lenPix;
      let ny: number = dxPix / lenPix;
      const mx: number = (a.x + b.x) * 0.5;
      const my: number = (a.y + b.y) * 0.5;
      if (nx * (mx - cx) + ny * (my - cy) < 0) {
        nx = -nx;
        ny = -ny;
      }

      let sideGradSum: number = 0;
      let sideDeltaSum: number = 0;
      let sideDeltaCnt: number = 0;
      const probeDist: number = Math.max(2.5, Math.min(sw, sh) * 0.032);

      for (let k = 0; k < samplesPerSide; k++) {
        const t: number = 0.08 + (0.84 * k) / (samplesPerSide - 1);
        const px: number = (a.x + (b.x - a.x) * t) * (sw - 1);
        const py: number = (a.y + (b.y - a.y) * t) * (sh - 1);

        // Search +/- 1px normal jitter for strongest directional normal gradient
        let bestAlign: number = 0;
        for (let off = -1; off <= 1; off++) {
          const ix: number = Math.max(1, Math.min(sw - 2, Math.round(px + nx * off)));
          const iy: number = Math.max(1, Math.min(sh - 2, Math.round(py + ny * off)));
          const idx: number = iy * sw + ix;
          const proj: number = Math.abs(gxBuf[idx] * nx + gyBuf[idx] * ny);
          if (proj > bestAlign) {
            bestAlign = proj;
          }
        }
        sideGradSum += Math.min(1.0, bestAlign / normGradRef);

        // Compare inside strip vs outside strip in perceptual Oklab
        const inX: number = Math.max(0, Math.min(sw - 1, Math.round(px - nx * probeDist)));
        const inY: number = Math.max(0, Math.min(sh - 1, Math.round(py - ny * probeDist)));
        const outX: number = Math.round(px + nx * probeDist);
        const outY: number = Math.round(py + ny * probeDist);
        const inIdx: number = inY * sw + inX;
        innerLums.push(labL[inIdx]);

        if (outX >= 0 && outX < sw && outY >= 0 && outY < sh) {
          const outIdx: number = outY * sw + outX;
          const de: number = EdgeDetector.oklabDist(
            labL[inIdx], labA[inIdx], labB[inIdx],
            labL[outIdx], labA[outIdx], labB[outIdx]
          );
          sideDeltaSum += Math.min(1.0, de / 38.0);
          sideDeltaCnt++;
        }
      }

      const sEdge: number = sideGradSum / samplesPerSide;
      const sContrast: number = sideDeltaCnt > 0 ? sideDeltaSum / sideDeltaCnt : 0.25;
      edgeMean += sEdge;
      if (sEdge < edgeMin) {
        edgeMin = sEdge;
      }
      contrastMean += sContrast;
      if (sContrast < contrastMin) {
        contrastMin = sContrast;
      }
    }

    edgeMean *= 0.25;
    contrastMean *= 0.25;

    // Interior paper margin uniformity: low std-dev along inside strips indicates true uniform paper boundary.
    let lumSum: number = 0;
    for (let i = 0; i < innerLums.length; i++) {
      lumSum += innerLums[i];
    }
    const lumMean: number = innerLums.length > 0 ? lumSum / innerLums.length : 128;
    let varSum: number = 0;
    for (let i = 0; i < innerLums.length; i++) {
      const diff: number = innerLums[i] - lumMean;
      varSum += diff * diff;
    }
    const lumStd: number = Math.sqrt(varSum / Math.max(1, innerLums.length));
    const uniformity: number = Math.max(0, 1.0 - lumStd / 58.0);

    // Geometry plausibility: area, angle orthogonality, center coverage.
    const area: number = EdgeDetector.computeQuadArea(quad);
    let areaScore: number = 1.0;
    if (area < 0.16) {
      areaScore = Math.max(0.2, area / 0.16);
    } else if (area > 0.94) {
      areaScore = Math.max(0.45, 1.0 - (area - 0.94) * 6.0);
    }
    const angleScore: number = EdgeDetector.computeAngleOrthogonalityScore(quad);
    const centerDist: number = Math.hypot(cx - 0.5, cy - 0.5);
    const centerScore: number = Math.max(0.2, 1.0 - centerDist * 1.4);

    const edgeComposite: number = edgeMean * 0.55 + edgeMin * 0.45;
    const contrastComposite: number = (contrastMean * 0.60 + contrastMin * 0.40) * 0.72 + uniformity * 0.28;
    const geomComposite: number = angleScore * 0.50 + areaScore * 0.30 + centerScore * 0.20;

    return edgeComposite * 0.50 + contrastComposite * 0.32 + geomComposite * 0.18;
  }

  /**
   * Stage 4 / Standalone API: Sub-pixel gradient-peak edge snapping on high-resolution RGBA buffers.
   * Casts normal scanlines along all 4 sides, refines each peak via parabolic interpolation,
   * enforces consistent border polarity, refits each side via RANSAC+PCA, and intersects adjacent sides.
   */
  public static snapQuadToImageEdges(
    rgba: Uint8ClampedArray,
    width: number,
    height: number,
    approxCorners: QuadCorners
  ): QuadCorners {
    const sorted: QuadCorners = EdgeDetector.sortAndClampCorners(approxCorners);
    if (width < 40 || height < 40 || rgba.length < width * height * 4 || !EdgeDetector.isConvexQuad(sorted)) {
      return sorted;
    }

    const v: Point2D[] = [sorted.topLeft, sorted.topRight, sorted.bottomRight, sorted.bottomLeft];
    const cx: number = (v[0].x + v[1].x + v[2].x + v[3].x) * 0.25;
    const cy: number = (v[0].y + v[1].y + v[2].y + v[3].y) * 0.25;
    const searchR: number = Math.max(4, Math.min(14, Math.round(Math.min(width, height) * 0.022)));
    const profileLen: number = searchR * 2 + 1;
    const samplesPerSide: number = 28;
    const maxW: number = width - 1;
    const maxH: number = height - 1;
    const invW: number = 1.0 / Math.max(1, maxW);
    const invH: number = 1.0 / Math.max(1, maxH);

    const refinedLines: number[][] = [];
    const signedDeriv: Float32Array = new Float32Array(profileLen);
    const colorMag: Float32Array = new Float32Array(profileLen);

    for (let s = 0; s < 4; s++) {
      const a: Point2D = v[s];
      const b: Point2D = v[(s + 1) % 4];
      const ax: number = a.x * maxW;
      const ay: number = a.y * maxH;
      const bx: number = b.x * maxW;
      const by: number = b.y * maxH;
      const edgeLen: number = Math.hypot(bx - ax, by - ay);
      if (edgeLen < 16) {
        refinedLines.push(EdgeDetector.lineFromTwoPoints(a, b));
        continue;
      }

      // Outward unit normal in pixel coordinates
      let nx: number = -(by - ay) / edgeLen;
      let ny: number = (bx - ax) / edgeLen;
      const mx: number = (a.x + b.x) * 0.5;
      const my: number = (a.y + b.y) * 0.5;
      if (nx * (mx - cx) + ny * (my - cy) < 0) {
        nx = -nx;
        ny = -ny;
      }

      // First pass: accumulate polarity vote (outside - inside luminance) so shadows/text inside paper don't hijack snap.
      let polaritySum: number = 0;
      const candPos: Point2D[] = [];
      const candMag: number[] = [];
      const candSign: number[] = [];

      for (let k = 0; k < samplesPerSide; k++) {
        const t: number = 0.09 + (0.82 * k) / (samplesPerSide - 1);
        const px: number = ax + (bx - ax) * t;
        const py: number = ay + (by - ay) * t;

        let bestK: number = 0;
        let bestScore: number = 0;
        for (let off = -searchR; off <= searchR; off++) {
          const xPrev: number = Math.max(0, Math.min(maxW, Math.round(px + nx * (off - 1))));
          const yPrev: number = Math.max(0, Math.min(maxH, Math.round(py + ny * (off - 1))));
          const xNext: number = Math.max(0, Math.min(maxW, Math.round(px + nx * (off + 1))));
          const yNext: number = Math.max(0, Math.min(maxH, Math.round(py + ny * (off + 1))));
          const iPrev: number = (yPrev * width + xPrev) * 4;
          const iNext: number = (yNext * width + xNext) * 4;

          const dr: number = rgba[iNext] - rgba[iPrev];
          const dg: number = rgba[iNext + 1] - rgba[iPrev + 1];
          const db: number = rgba[iNext + 2] - rgba[iPrev + 2];
          const lumDiff: number = 0.299 * dr + 0.587 * dg + 0.114 * db;
          const cNorm: number = Math.sqrt(dr * dr + dg * dg + db * db) * 0.58;
          const idx: number = off + searchR;
          signedDeriv[idx] = lumDiff;
          // Gentle proximity bias keeps lock on the document boundary rather than distant background lines.
          const proxBias: number = 1.0 - (Math.abs(off) / (searchR + 2)) * 0.18;
          const sVal: number = Math.max(Math.abs(lumDiff), cNorm) * proxBias;
          colorMag[idx] = sVal;
          if (sVal > bestScore) {
            bestScore = sVal;
            bestK = off;
          }
        }

        if (bestScore < 10) {
          continue;
        }

        // Parabolic sub-pixel peak refinement around bestK
        let subOff: number = bestK;
        const pIdx: number = bestK + searchR;
        if (pIdx > 0 && pIdx < profileLen - 1) {
          const vl: number = colorMag[pIdx - 1];
          const vc: number = colorMag[pIdx];
          const vr: number = colorMag[pIdx + 1];
          const denom: number = vl - 2 * vc + vr;
          if (Math.abs(denom) > 1e-4) {
            const delta: number = 0.5 * (vl - vr) / denom;
            if (delta > -0.6 && delta < 0.6) {
              subOff = bestK + delta;
            }
          }
        }

        const sx: number = (px + nx * subOff) * invW;
        const sy: number = (py + ny * subOff) * invH;
        const signVal: number = signedDeriv[pIdx] >= 0 ? 1 : -1;
        polaritySum += signedDeriv[pIdx];
        candPos.push({ x: sx, y: sy });
        candMag.push(bestScore);
        candSign.push(signVal);
      }

      if (candPos.length < 7) {
        refinedLines.push(EdgeDetector.lineFromTwoPoints(a, b));
        continue;
      }

      const medMag: number = EdgeDetector.medianValue(candMag);
      const minKeepMag: number = Math.max(9, medMag * 0.35);
      const dominantSign: number = polaritySum >= 0 ? 1 : -1;
      const usePolarityFilter: boolean = Math.abs(polaritySum) > medMag * candPos.length * 0.28;

      const kept: Point2D[] = [];
      for (let i = 0; i < candPos.length; i++) {
        if (candMag[i] >= minKeepMag && (!usePolarityFilter || candSign[i] === dominantSign)) {
          kept.push(candPos[i]);
        }
      }

      if (kept.length >= 6) {
        refinedLines.push(EdgeDetector.fitRobustLine(kept, a, b));
      } else {
        refinedLines.push(EdgeDetector.lineFromTwoPoints(a, b));
      }
    }

    const tl: Point2D | null = EdgeDetector.intersectLines(refinedLines[3], refinedLines[0]);
    const tr: Point2D | null = EdgeDetector.intersectLines(refinedLines[0], refinedLines[1]);
    const br: Point2D | null = EdgeDetector.intersectLines(refinedLines[1], refinedLines[2]);
    const bl: Point2D | null = EdgeDetector.intersectLines(refinedLines[2], refinedLines[3]);
    if (tl === null || tr === null || br === null || bl === null) {
      return sorted;
    }

    const snappedPts: Point2D[] = [tl, tr, br, bl];
    for (let i = 0; i < 4; i++) {
      const sp: Point2D = snappedPts[i];
      if (!Number.isFinite(sp.x) || !Number.isFinite(sp.y) || sp.x < -0.02 || sp.x > 1.02 || sp.y < -0.02 || sp.y > 1.02) {
        return sorted;
      }
      if (Math.hypot(sp.x - v[i].x, sp.y - v[i].y) > 0.045) {
        return sorted;
      }
    }

    const snapped: QuadCorners = EdgeDetector.sortAndClampCorners({
      topLeft: tl,
      topRight: tr,
      bottomRight: br,
      bottomLeft: bl
    });
    return EdgeDetector.isReasonableQuad(snapped) ? snapped : sorted;
  }

  private static oklabDist(l1: number, a1: number, b1: number, l2: number, a2: number, b2: number): number {
    const dl: number = l1 - l2;
    const da: number = (a1 - a2) * 1.45;
    const db: number = (b1 - b2) * 1.45;
    return Math.sqrt(dl * dl + da * da + db * db);
  }

  private static binaryMorph(src: Uint8Array, sw: number, sh: number, isDilate: boolean): Uint8Array {
    const out: Uint8Array = new Uint8Array(src.length);
    for (let y = 1; y < sh - 1; y++) {
      const rUp: number = (y - 1) * sw;
      const rMid: number = y * sw;
      const rDn: number = (y + 1) * sw;
      for (let x = 1; x < sw - 1; x++) {
        const xm: number = x - 1;
        const xp: number = x + 1;
        if (isDilate) {
          out[rMid + x] = (
            src[rUp + xm] | src[rUp + x] | src[rUp + xp] |
            src[rMid + xm] | src[rMid + x] | src[rMid + xp] |
            src[rDn + xm] | src[rDn + x] | src[rDn + xp]
          );
        } else {
          out[rMid + x] = (
            src[rUp + xm] & src[rUp + x] & src[rUp + xp] &
            src[rMid + xm] & src[rMid + x] & src[rMid + xp] &
            src[rDn + xm] & src[rDn + x] & src[rDn + xp]
          );
        }
      }
    }
    return out;
  }

  private static angleDiffPi(a: number, b: number): number {
    let d: number = Math.abs(a - b) % Math.PI;
    if (d > Math.PI * 0.5) {
      d = Math.PI - d;
    }
    return d;
  }

  private static hasPlausibleCornerAngles(quad: QuadCorners, minDeg: number, maxDeg: number): boolean {
    const pts: Point2D[] = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft];
    for (let i = 0; i < 4; i++) {
      const prev: Point2D = pts[(i + 3) % 4];
      const curr: Point2D = pts[i];
      const next: Point2D = pts[(i + 1) % 4];
      const v1x: number = prev.x - curr.x;
      const v1y: number = prev.y - curr.y;
      const v2x: number = next.x - curr.x;
      const v2y: number = next.y - curr.y;
      const l1: number = Math.hypot(v1x, v1y);
      const l2: number = Math.hypot(v2x, v2y);
      if (l1 < 0.08 || l2 < 0.08) {
        return false;
      }
      const cosA: number = Math.max(-1, Math.min(1, (v1x * v2x + v1y * v2y) / (l1 * l2)));
      const deg: number = (Math.acos(cosA) * 180) / Math.PI;
      if (deg < minDeg || deg > maxDeg) {
        return false;
      }
    }
    return true;
  }

  private static computeAngleOrthogonalityScore(quad: QuadCorners): number {
    const pts: Point2D[] = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft];
    let devSum: number = 0;
    for (let i = 0; i < 4; i++) {
      const prev: Point2D = pts[(i + 3) % 4];
      const curr: Point2D = pts[i];
      const next: Point2D = pts[(i + 1) % 4];
      const v1x: number = prev.x - curr.x;
      const v1y: number = prev.y - curr.y;
      const v2x: number = next.x - curr.x;
      const v2y: number = next.y - curr.y;
      const l1: number = Math.max(1e-6, Math.hypot(v1x, v1y));
      const l2: number = Math.max(1e-6, Math.hypot(v2x, v2y));
      const cosA: number = Math.max(-1, Math.min(1, (v1x * v2x + v1y * v2y) / (l1 * l2)));
      const deg: number = (Math.acos(cosA) * 180) / Math.PI;
      devSum += Math.abs(deg - 90);
    }
    return Math.max(0.1, 1.0 - (devSum * 0.25) / 48.0);
  }

  private static medianValue(vals: number[]): number {
    return EdgeDetector.quantileValue(vals, 0.5);
  }

  private static quantileValue(vals: number[], q: number): number {
    if (vals.length === 0) {
      return 0;
    }
    const sorted: number[] = vals.slice().sort((a: number, b: number): number => a - b);
    const idx: number = Math.max(0, Math.min(sorted.length - 1, Math.floor(sorted.length * q)));
    return sorted[idx];
  }

  private static computeOtsuThreshold(hist: Int32Array, total: number): number {
    let sumAll: number = 0;
    for (let i = 0; i < 256; i++) {
      sumAll += i * hist[i];
    }
    let sumB: number = 0;
    let wB: number = 0;
    let maxVar: number = -1;
    let bestT: number = 28;
    for (let t = 0; t < 256; t++) {
      wB += hist[t];
      if (wB === 0) {
        continue;
      }
      const wF: number = total - wB;
      if (wF === 0) {
        break;
      }
      sumB += t * hist[t];
      const mB: number = sumB / wB;
      const mF: number = (sumAll - sumB) / wF;
      const diff: number = mB - mF;
      const betweenVar: number = wB * wF * diff * diff;
      if (betweenVar > maxVar) {
        maxVar = betweenVar;
        bestT = t;
      }
    }
    return bestT;
  }

  /** Andrew's Monotone Chain 2D Convex Hull in O(N log N). */
  private static computeConvexHull(points: Point2D[]): Point2D[] {
    if (points.length <= 3) {
      return points.slice();
    }
    const pts: Point2D[] = points.slice().sort((a: Point2D, b: Point2D): number => {
      if (a.x !== b.x) {
        return a.x - b.x;
      }
      return a.y - b.y;
    });

    const lower: Point2D[] = [];
    for (let i = 0; i < pts.length; i++) {
      const p: Point2D = pts[i];
      while (lower.length >= 2 && EdgeDetector.cross2D(lower[lower.length - 2], lower[lower.length - 1], p) <= 0) {
        lower.pop();
      }
      lower.push(p);
    }

    const upper: Point2D[] = [];
    for (let i = pts.length - 1; i >= 0; i--) {
      const p: Point2D = pts[i];
      while (upper.length >= 2 && EdgeDetector.cross2D(upper[upper.length - 2], upper[upper.length - 1], p) <= 0) {
        upper.pop();
      }
      upper.push(p);
    }

    lower.pop();
    upper.pop();
    for (let i = 0; i < upper.length; i++) {
      lower.push(upper[i]);
    }
    return lower;
  }

  private static cross2D(o: Point2D, a: Point2D, b: Point2D): number {
    return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
  }

  /**
   * Finds the maximum-area inscribed 4-vertex quadrilateral on a convex hull.
   * Reduces dense hulls evenly to <= 28 vertices first so exact search runs in <0.5ms.
   */
  private static fitMaxAreaQuadFromHull(hull: Point2D[]): QuadCorners | null {
    if (hull.length < 4) {
      return null;
    }
    let work: Point2D[] = hull;
    if (hull.length > 28) {
      work = EdgeDetector.simplifyClosedPolygon(hull, 28);
    }
    const m: number = work.length;
    if (m < 4) {
      return null;
    }

    let bestArea: number = -1;
    let bestI: number = 0;
    let bestJ: number = 1;
    let bestK: number = 2;
    let bestL: number = 3;

    for (let i = 0; i < m - 2; i++) {
      const pi: Point2D = work[i];
      for (let k = i + 2; k < m; k++) {
        if (i === 0 && k === m - 1) {
          continue;
        }
        const pk: Point2D = work[k];
        let maxA1: number = -1;
        let argJ: number = i + 1;
        for (let j = i + 1; j < k; j++) {
          const a1: number = Math.abs(EdgeDetector.cross2D(pi, work[j], pk));
          if (a1 > maxA1) {
            maxA1 = a1;
            argJ = j;
          }
        }
        let maxA2: number = -1;
        let argL: number = (k + 1) % m;
        for (let step = 1; step < m - (k - i); step++) {
          const l: number = (k + step) % m;
          const a2: number = Math.abs(EdgeDetector.cross2D(pk, work[l], pi));
          if (a2 > maxA2) {
            maxA2 = a2;
            argL = l;
          }
        }
        const quadArea2: number = maxA1 + maxA2;
        if (quadArea2 > bestArea) {
          bestArea = quadArea2;
          bestI = i;
          bestJ = argJ;
          bestK = k;
          bestL = argL;
        }
      }
    }

    return EdgeDetector.sortAndClampCorners({
      topLeft: work[bestI],
      topRight: work[bestJ],
      bottomRight: work[bestK],
      bottomLeft: work[bestL]
    });
  }

  /** Iteratively removes the vertex contributing the smallest triangle area until <= maxVertices remain. */
  private static simplifyClosedPolygon(poly: Point2D[], maxVertices: number): Point2D[] {
    const pts: Point2D[] = poly.slice();
    while (pts.length > maxVertices) {
      let minIdx: number = 0;
      let minArea: number = Number.POSITIVE_INFINITY;
      const n: number = pts.length;
      for (let i = 0; i < n; i++) {
        const prev: Point2D = pts[(i - 1 + n) % n];
        const curr: Point2D = pts[i];
        const next: Point2D = pts[(i + 1) % n];
        const area: number = Math.abs(EdgeDetector.cross2D(prev, curr, next));
        if (area < minArea) {
          minArea = area;
          minIdx = i;
        }
      }
      pts.splice(minIdx, 1);
    }
    return pts;
  }

  /**
   * 4-side robust line fitting & corner intersection refinement:
   * Assigns interior edge points (ignoring 6% corner zones) to the 4 sides,
   * fits a deterministic RANSAC + orthogonal PCA line per side, and intersects adjacent sides
   * to recover exact sharp corners even when a corner is curled, rounded, or occluded by a thumb.
   */
  public static refineQuadByEdgeLines(boundary: Point2D[], initial: QuadCorners): QuadCorners | null {
    const sorted: QuadCorners = EdgeDetector.sortAndClampCorners(initial);
    const v: Point2D[] = [sorted.topLeft, sorted.topRight, sorted.bottomRight, sorted.bottomLeft];
    const sidePts: Point2D[][] = [[], [], [], []];

    for (let pIdx = 0; pIdx < boundary.length; pIdx++) {
      const p: Point2D = boundary[pIdx];
      let bestSide: number = -1;
      let bestDist: number = 0.10;
      for (let s = 0; s < 4; s++) {
        const a: Point2D = v[s];
        const b: Point2D = v[(s + 1) % 4];
        const dx: number = b.x - a.x;
        const dy: number = b.y - a.y;
        const lenSq: number = dx * dx + dy * dy;
        if (lenSq < 1e-6) {
          continue;
        }
        const t: number = ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq;
        if (t < 0.06 || t > 0.94) {
          continue;
        }
        const len: number = Math.sqrt(lenSq);
        const perpDist: number = Math.abs((p.x - a.x) * dy - (p.y - a.y) * dx) / len;
        if (perpDist < bestDist) {
          bestDist = perpDist;
          bestSide = s;
        }
      }
      if (bestSide >= 0) {
        sidePts[bestSide].push(p);
      }
    }

    const lines: number[][] = [];
    for (let s = 0; s < 4; s++) {
      const a: Point2D = v[s];
      const b: Point2D = v[(s + 1) % 4];
      const line: number[] = EdgeDetector.fitRobustLine(sidePts[s], a, b);
      lines.push(line);
    }

    const tl: Point2D | null = EdgeDetector.intersectLines(lines[3], lines[0]);
    const tr: Point2D | null = EdgeDetector.intersectLines(lines[0], lines[1]);
    const br: Point2D | null = EdgeDetector.intersectLines(lines[1], lines[2]);
    const bl: Point2D | null = EdgeDetector.intersectLines(lines[2], lines[3]);
    if (tl === null || tr === null || br === null || bl === null) {
      return null;
    }

    const candidates: Point2D[] = [tl, tr, br, bl];
    for (let i = 0; i < 4; i++) {
      const c: Point2D = candidates[i];
      if (c.x < -0.04 || c.x > 1.04 || c.y < -0.04 || c.y > 1.04) {
        return null;
      }
      const drift: number = Math.hypot(c.x - v[i].x, c.y - v[i].y);
      if (drift > 0.22) {
        return null;
      }
    }

    return EdgeDetector.sortAndClampCorners({
      topLeft: tl,
      topRight: tr,
      bottomRight: br,
      bottomLeft: bl
    });
  }

  /**
   * Deterministic strided 2-point RANSAC consensus + orthogonal PCA refit on inliers.
   * Tolerates >40% outliers along a document edge (thumbs, curled corners, tears, or shadows).
   */
  private static fitRobustLine(pts: Point2D[], fallbackA: Point2D, fallbackB: Point2D): number[] {
    const n: number = pts.length;
    if (n < 6) {
      return EdgeDetector.lineFromTwoPoints(fallbackA, fallbackB);
    }

    const anchorCount: number = Math.min(10, n);
    const anchors: number[] = [];
    for (let i = 0; i < anchorCount; i++) {
      anchors.push(Math.floor((i * (n - 1)) / Math.max(1, anchorCount - 1)));
    }

    const inlierThr: number = 0.013;
    let bestLine: number[] = EdgeDetector.fitPcaLine(pts);
    let bestInliers: number = -1;
    let bestErrSum: number = Number.POSITIVE_INFINITY;

    for (let a = 0; a < anchors.length; a++) {
      const pa: Point2D = pts[anchors[a]];
      for (let b = a + 1; b < anchors.length; b++) {
        const pb: Point2D = pts[anchors[b]];
        if (Math.hypot(pb.x - pa.x, pb.y - pa.y) < 0.03) {
          continue;
        }
        const cand: number[] = EdgeDetector.lineFromTwoPoints(pa, pb);
        let cnt: number = 0;
        let errSum: number = 0;
        for (let k = 0; k < n; k++) {
          const d: number = Math.abs(cand[0] * pts[k].x + cand[1] * pts[k].y + cand[2]);
          if (d <= inlierThr) {
            cnt++;
            errSum += d;
          }
        }
        if (cnt > bestInliers || (cnt === bestInliers && errSum < bestErrSum)) {
          bestInliers = cnt;
          bestErrSum = errSum;
          bestLine = cand;
        }
      }
    }

    if (bestInliers < 5) {
      return EdgeDetector.fitPcaLine(pts);
    }
    const inliers: Point2D[] = [];
    for (let k = 0; k < n; k++) {
      const d: number = Math.abs(bestLine[0] * pts[k].x + bestLine[1] * pts[k].y + bestLine[2]);
      if (d <= inlierThr * 1.15) {
        inliers.push(pts[k]);
      }
    }
    return inliers.length >= 5 ? EdgeDetector.fitPcaLine(inliers) : bestLine;
  }

  private static fitPcaLine(pts: Point2D[]): number[] {
    let mx: number = 0;
    let my: number = 0;
    for (let i = 0; i < pts.length; i++) {
      mx += pts[i].x;
      my += pts[i].y;
    }
    mx /= pts.length;
    my /= pts.length;

    let sxx: number = 0;
    let sxy: number = 0;
    let syy: number = 0;
    for (let i = 0; i < pts.length; i++) {
      const dx: number = pts[i].x - mx;
      const dy: number = pts[i].y - my;
      sxx += dx * dx;
      sxy += dx * dy;
      syy += dy * dy;
    }
    const phi: number = 0.5 * Math.atan2(2 * sxy, sxx - syy);
    const nx: number = -Math.sin(phi);
    const ny: number = Math.cos(phi);
    const c: number = -(nx * mx + ny * my);
    return [nx, ny, c];
  }

  private static lineFromTwoPoints(a: Point2D, b: Point2D): number[] {
    const dx: number = b.x - a.x;
    const dy: number = b.y - a.y;
    const len: number = Math.max(1e-6, Math.hypot(dx, dy));
    const nx: number = -dy / len;
    const ny: number = dx / len;
    const c: number = -(nx * a.x + ny * a.y);
    return [nx, ny, c];
  }

  private static intersectLines(l1: number[], l2: number[]): Point2D | null {
    const det: number = l1[0] * l2[1] - l2[0] * l1[1];
    if (Math.abs(det) < 1e-4) {
      return null;
    }
    const x: number = (l1[1] * l2[2] - l2[1] * l1[2]) / det;
    const y: number = (l2[0] * l1[2] - l1[0] * l2[2]) / det;
    return { x: x, y: y };
  }

  public static sortAndClampCorners(corners: QuadCorners): QuadCorners {
    const pts: Point2D[] = [
      EdgeDetector.clampPoint(corners.topLeft),
      EdgeDetector.clampPoint(corners.topRight),
      EdgeDetector.clampPoint(corners.bottomRight),
      EdgeDetector.clampPoint(corners.bottomLeft)
    ];

    let cx: number = 0;
    let cy: number = 0;
    for (let i = 0; i < 4; i++) {
      cx += pts[i].x;
      cy += pts[i].y;
    }
    cx /= 4;
    cy /= 4;

    pts.sort((a: Point2D, b: Point2D): number => {
      return Math.atan2(a.y - cy, a.x - cx) - Math.atan2(b.y - cy, b.x - cx);
    });

    let tlIndex: number = 0;
    let minSum: number = pts[0].x + pts[0].y;
    for (let i = 1; i < 4; i++) {
      const s: number = pts[i].x + pts[i].y;
      if (s < minSum) {
        minSum = s;
        tlIndex = i;
      }
    }

    return {
      topLeft: pts[tlIndex],
      topRight: pts[(tlIndex + 1) % 4],
      bottomRight: pts[(tlIndex + 2) % 4],
      bottomLeft: pts[(tlIndex + 3) % 4]
    };
  }

  public static computeQuadArea(corners: QuadCorners): number {
    const p: Point2D[] = [
      corners.topLeft,
      corners.topRight,
      corners.bottomRight,
      corners.bottomLeft
    ];
    let area: number = 0;
    for (let i = 0; i < 4; i++) {
      const j: number = (i + 1) % 4;
      area += p[i].x * p[j].y - p[j].x * p[i].y;
    }
    return Math.abs(area) * 0.5;
  }

  /** Checks strict convexity without re-sorting corners (used for live drag validation). */
  public static isConvexQuad(corners: QuadCorners): boolean {
    const pts: Point2D[] = [
      corners.topLeft,
      corners.topRight,
      corners.bottomRight,
      corners.bottomLeft
    ];
    for (let i = 0; i < 4; i++) {
      if (!Number.isFinite(pts[i].x) || !Number.isFinite(pts[i].y)) {
        return false;
      }
    }
    let pos: boolean = false;
    let neg: boolean = false;
    for (let i = 0; i < 4; i++) {
      const a: Point2D = pts[i];
      const b: Point2D = pts[(i + 1) % 4];
      const c: Point2D = pts[(i + 2) % 4];
      const cross: number = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
      if (!Number.isFinite(cross) || Math.abs(cross) <= 0.0001) {
        return false;
      }
      if (cross > 0) {
        pos = true;
      } else {
        neg = true;
      }
      if (pos && neg) {
        return false;
      }
    }
    return true;
  }

  public static isReasonableQuad(corners: QuadCorners): boolean {
    const area: number = EdgeDetector.computeQuadArea(corners);
    if (area < 0.12 || area > 0.995) {
      return false;
    }
    return EdgeDetector.isConvexQuad(corners);
  }

  public static isFullFrame(corners: QuadCorners, epsilon: number = 0.015): boolean {
    return (
      corners.topLeft.x <= epsilon &&
      corners.topLeft.y <= epsilon &&
      corners.topRight.x >= 1 - epsilon &&
      corners.topRight.y >= 1 - epsilon &&
      corners.bottomRight.x >= 1 - epsilon &&
      corners.bottomRight.y >= 1 - epsilon &&
      corners.bottomLeft.x <= epsilon &&
      corners.bottomLeft.y >= 1 - epsilon
    );
  }

  private static clampPoint(p: Point2D): Point2D {
    const x: number = Number.isFinite(p.x) ? p.x : 0.0;
    const y: number = Number.isFinite(p.y) ? p.y : 0.0;
    return {
      x: Math.max(0.0, Math.min(1.0, x)),
      y: Math.max(0.0, Math.min(1.0, y))
    };
  }
}
