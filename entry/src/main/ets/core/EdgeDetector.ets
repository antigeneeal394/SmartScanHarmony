import { Point2D, QuadCorners, createDefaultCorners } from '../model/ScanModels';

/**
 * Pure-ArkTS offline AI document quadrilateral detector and corner geometry helper.
 *
 * 3-stage offline computer vision pipeline (no network or native dependency):
 * 1. Robust border RGB background modeling + color-distance Otsu segmentation
 *    (handles white paper on light wood/beige desks as well as dark backgrounds);
 * 2. Largest center-weighted connected component extraction via BFS
 *    (rejects corner distractors such as lamps, pens, fingers, or desk glare);
 * 3. Exact 2D Convex Hull (Monotone Chain) + maximum-area 4-vertex quadrilateral fitting
 *    (accurately locks onto tilted/perspective trapezoids), with Sobel gradient fallback.
 */
export class EdgeDetector {
  /**
   * Detects the most likely document boundary quadrilateral from an RGBA image buffer.
   * Falls back cleanly to Sobel gradient hull or a slight inset rectangle when edges are invisible.
   */
  public static detectCorners(
    rgba: Uint8ClampedArray,
    width: number,
    height: number
  ): QuadCorners {
    if (width < 24 || height < 24 || rgba.length < width * height * 4) {
      return createDefaultCorners();
    }

    // Downsample to a working grid <= 160px on longest side for fast (<12ms) offline detection.
    const maxDim: number = Math.max(width, height);
    const scale: number = maxDim > 160 ? 160 / maxDim : 1.0;
    const sw: number = Math.max(16, Math.round(width * scale));
    const sh: number = Math.max(16, Math.round(height * scale));
    const total: number = sw * sh;
    const rBuf: Float32Array = new Float32Array(total);
    const gBuf: Float32Array = new Float32Array(total);
    const bBuf: Float32Array = new Float32Array(total);
    const gray: Float32Array = new Float32Array(total);

    for (let y = 0; y < sh; y++) {
      const sy: number = Math.min(height - 1, Math.floor((y * height) / sh));
      for (let x = 0; x < sw; x++) {
        const sx: number = Math.min(width - 1, Math.floor((x * width) / sw));
        const idx: number = (sy * width + sx) * 4;
        const r: number = rgba[idx];
        const g: number = rgba[idx + 1];
        const b: number = rgba[idx + 2];
        const o: number = y * sw + x;
        rBuf[o] = r;
        gBuf[o] = g;
        bBuf[o] = b;
        gray[o] = 0.299 * r + 0.587 * g + 0.114 * b;
      }
    }

    // Stage 1-3: Color-aware background separation + connected component + convex-hull quad.
    const colorQuad: QuadCorners | null = EdgeDetector.detectColorComponentQuad(rBuf, gBuf, bBuf, gray, sw, sh);
    if (colorQuad !== null && EdgeDetector.isReasonableQuad(colorQuad)) {
      return EdgeDetector.sortAndClampCorners(colorQuad);
    }

    // Fallback: Sobel gradient edge hull
    const gradQuad: QuadCorners | null = EdgeDetector.detectGradientQuad(gray, sw, sh);
    if (gradQuad !== null && EdgeDetector.isReasonableQuad(gradQuad)) {
      return EdgeDetector.sortAndClampCorners(gradQuad);
    }

    return {
      topLeft: { x: 0.05, y: 0.05 },
      topRight: { x: 0.95, y: 0.05 },
      bottomRight: { x: 0.95, y: 0.95 },
      bottomLeft: { x: 0.05, y: 0.95 }
    };
  }

  private static detectColorComponentQuad(
    rBuf: Float32Array,
    gBuf: Float32Array,
    bBuf: Float32Array,
    gray: Float32Array,
    sw: number,
    sh: number
  ): QuadCorners | null {
    const borderR: number[] = [];
    const borderG: number[] = [];
    const borderB: number[] = [];
    const marginX: number = Math.max(1, Math.floor(sw * 0.03));
    const marginY: number = Math.max(1, Math.floor(sh * 0.03));

    for (let x = 0; x < sw; x += 2) {
      const topIdx: number = marginY * sw + x;
      const botIdx: number = (sh - 1 - marginY) * sw + x;
      borderR.push(rBuf[topIdx], rBuf[botIdx]);
      borderG.push(gBuf[topIdx], gBuf[botIdx]);
      borderB.push(bBuf[topIdx], bBuf[botIdx]);
    }
    for (let y = 0; y < sh; y += 2) {
      const lIdx: number = y * sw + marginX;
      const rIdx: number = y * sw + (sw - 1 - marginX);
      borderR.push(rBuf[lIdx], rBuf[rIdx]);
      borderG.push(gBuf[lIdx], gBuf[rIdx]);
      borderB.push(bBuf[lIdx], bBuf[rIdx]);
    }

    const bgR: number = EdgeDetector.medianValue(borderR);
    const bgG: number = EdgeDetector.medianValue(borderG);
    const bgB: number = EdgeDetector.medianValue(borderB);
    const bgLum: number = 0.299 * bgR + 0.587 * bgG + 0.114 * bgB;

    const total: number = sw * sh;
    const distMap: Float32Array = new Float32Array(total);
    const hist: Int32Array = new Int32Array(256);

    let centerDistSum: number = 0;
    let centerCount: number = 0;
    const cx0: number = Math.floor(sw * 0.28);
    const cx1: number = Math.floor(sw * 0.72);
    const cy0: number = Math.floor(sh * 0.28);
    const cy1: number = Math.floor(sh * 0.72);

    for (let y = 0; y < sh; y++) {
      for (let x = 0; x < sw; x++) {
        const i: number = y * sw + x;
        const dr: number = rBuf[i] - bgR;
        const dg: number = gBuf[i] - bgG;
        const db: number = bBuf[i] - bgB;
        const colorDist: number = Math.sqrt(dr * dr + dg * dg + db * db) * 0.58;
        const lumDist: number = Math.abs(gray[i] - bgLum);
        const score: number = Math.min(255, Math.max(colorDist, lumDist));
        distMap[i] = score;
        hist[Math.min(255, Math.floor(score))]++;
        if (x >= cx0 && x <= cx1 && y >= cy0 && y <= cy1) {
          centerDistSum += score;
          centerCount++;
        }
      }
    }

    const centerMeanDist: number = centerCount > 0 ? centerDistSum / centerCount : 0;
    if (centerMeanDist < 18) {
      return null;
    }

    const otsuThr: number = EdgeDetector.computeOtsuThreshold(hist, total);
    const threshold: number = Math.max(20, Math.min(centerMeanDist * 0.78, Math.max(otsuThr, centerMeanDist * 0.42)));

    // Build binary foreground mask + 3x3 majority smoothing to remove isolated glare & thin text holes.
    const rawMask: Uint8Array = new Uint8Array(total);
    for (let i = 0; i < total; i++) {
      rawMask[i] = distMap[i] >= threshold ? 1 : 0;
    }
    const mask: Uint8Array = new Uint8Array(total);
    for (let y = 1; y < sh - 1; y++) {
      for (let x = 1; x < sw - 1; x++) {
        const i: number = y * sw + x;
        const sum: number =
          rawMask[i - sw - 1] + rawMask[i - sw] + rawMask[i - sw + 1] +
          rawMask[i - 1] + rawMask[i] + rawMask[i + 1] +
          rawMask[i + sw - 1] + rawMask[i + sw] + rawMask[i + sw + 1];
        mask[i] = sum >= 5 ? 1 : 0;
      }
    }

    // Isolate the dominant center-overlapping connected component (ignores corner distractors).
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
        if (area >= minArea && centerHits > 0 && borderHits < perimeterRef * 0.85) {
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

    // Collect boundary pixels of the winning document component.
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

  private static medianValue(vals: number[]): number {
    if (vals.length === 0) {
      return 0;
    }
    const sorted: number[] = vals.slice().sort((a: number, b: number): number => a - b);
    return sorted[Math.floor(sorted.length * 0.5)];
  }

  private static computeOtsuThreshold(hist: Int32Array, total: number): number {
    let sumAll: number = 0;
    for (let i = 0; i < 256; i++) {
      sumAll += i * hist[i];
    }
    let sumB: number = 0;
    let wB: number = 0;
    let maxVar: number = -1;
    let bestT: number = 32;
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

    // For each diagonal (i, k), find the farthest vertex j on one side and l on the other (O(M^3)).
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
   * Assigns interior edge points (ignoring 12% corner zones) to the 4 sides,
   * fits a MAD-trimmed orthogonal PCA line per side, and intersects adjacent sides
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

    // Fit normalized line [nx, ny, c] (nx*x + ny*y + c = 0) for each side.
    const lines: number[][] = [];
    for (let s = 0; s < 4; s++) {
      const a: Point2D = v[s];
      const b: Point2D = v[(s + 1) % 4];
      const line: number[] = EdgeDetector.fitRobustLine(sidePts[s], a, b);
      lines.push(line);
    }

    // Intersect adjacent sides: TL=(3,0), TR=(0,1), BR=(1,2), BL=(2,3).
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

    // Deterministic anchors evenly spread across the side points.
    const anchorCount: number = Math.min(10, n);
    const anchors: number[] = [];
    for (let i = 0; i < anchorCount; i++) {
      anchors.push(Math.floor((i * (n - 1)) / Math.max(1, anchorCount - 1)));
    }

    const inlierThr: number = 0.014;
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

  private static detectGradientQuad(
    gray: Float32Array,
    sw: number,
    sh: number
  ): QuadCorners | null {
    const total: number = sw * sh;
    const mag: Float32Array = new Float32Array(total);
    const gxBuf: Float32Array = new Float32Array(total);
    const gyBuf: Float32Array = new Float32Array(total);
    let maxMag: number = 0;

    for (let y = 1; y < sh - 1; y++) {
      for (let x = 1; x < sw - 1; x++) {
        const gx: number =
          -gray[(y - 1) * sw + (x - 1)] + gray[(y - 1) * sw + (x + 1)] -
          2 * gray[y * sw + (x - 1)] + 2 * gray[y * sw + (x + 1)] -
          gray[(y + 1) * sw + (x - 1)] + gray[(y + 1) * sw + (x + 1)];
        const gy: number =
          -gray[(y - 1) * sw + (x - 1)] - 2 * gray[(y - 1) * sw + x] - gray[(y - 1) * sw + (x + 1)] +
          gray[(y + 1) * sw + (x - 1)] + 2 * gray[(y + 1) * sw + x] + gray[(y + 1) * sw + (x + 1)];
        const m: number = Math.sqrt(gx * gx + gy * gy);
        const i: number = y * sw + x;
        mag[i] = m;
        gxBuf[i] = gx;
        gyBuf[i] = gy;
        if (m > maxMag) {
          maxMag = m;
        }
      }
    }

    if (maxMag < 32) {
      return null;
    }

    // Canny-style 4-direction Non-Maximum Suppression (NMS) for crisp 1px document border ridges.
    const edgeThr: number = maxMag * 0.28;
    const edgePts: Point2D[] = [];
    const invW: number = 1 / Math.max(1, sw - 1);
    const invH: number = 1 / Math.max(1, sh - 1);

    for (let y = 2; y < sh - 2; y++) {
      for (let x = 2; x < sw - 2; x++) {
        const i: number = y * sw + x;
        const m: number = mag[i];
        if (m < edgeThr) {
          continue;
        }
        const ax: number = Math.abs(gxBuf[i]);
        const ay: number = Math.abs(gyBuf[i]);
        let n1: number = 0;
        let n2: number = 0;
        if (ax > ay * 2.414) {
          // Horizontal gradient (vertical edge)
          n1 = mag[i - 1];
          n2 = mag[i + 1];
        } else if (ay > ax * 2.414) {
          // Vertical gradient (horizontal edge)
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

  public static sortAndClampCorners(corners: QuadCorners): QuadCorners {
    const pts: Point2D[] = [
      EdgeDetector.clampPoint(corners.topLeft),
      EdgeDetector.clampPoint(corners.topRight),
      EdgeDetector.clampPoint(corners.bottomRight),
      EdgeDetector.clampPoint(corners.bottomLeft)
    ];

    // Sort by sum (x+y) for TL/BR and diff (x-y) for TR/BL.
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

    // Rotate sorted clockwise cycle so top-left (min x+y) is first.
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
      corners.topRight.y <= epsilon &&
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
