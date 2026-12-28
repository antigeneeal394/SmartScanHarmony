import { Point2D, QuadCorners, createDefaultCorners } from '../model/ScanModels';

/**
 * Pure-ArkTS document quadrilateral detector and corner geometry helper.
 * Works directly on RGBA byte buffers without external native dependencies.
 */
export class EdgeDetector {
  /**
   * Detects the most likely document boundary quadrilateral from an RGBA image buffer.
   * Falls back cleanly to a slight inset rectangle when contrast is low.
   */
  public static detectCorners(
    rgba: Uint8ClampedArray,
    width: number,
    height: number
  ): QuadCorners {
    if (width < 24 || height < 24 || rgba.length < width * height * 4) {
      return createDefaultCorners();
    }

    // Downsample to a working size <= 160px on the longest edge for fast detection.
    const maxDim: number = Math.max(width, height);
    const scale: number = maxDim > 160 ? 160 / maxDim : 1.0;
    const sw: number = Math.max(16, Math.round(width * scale));
    const sh: number = Math.max(16, Math.round(height * scale));
    const gray: Float32Array = new Float32Array(sw * sh);

    for (let y = 0; y < sh; y++) {
      const sy: number = Math.min(height - 1, Math.floor((y * height) / sh));
      for (let x = 0; x < sw; x++) {
        const sx: number = Math.min(width - 1, Math.floor((x * width) / sw));
        const idx: number = (sy * width + sx) * 4;
        const r: number = rgba[idx];
        const g: number = rgba[idx + 1];
        const b: number = rgba[idx + 2];
        gray[y * sw + x] = 0.299 * r + 0.587 * g + 0.114 * b;
      }
    }

    // Estimate border luminance median-like mean to distinguish light paper from background.
    let borderSum: number = 0;
    let borderCount: number = 0;
    const marginX: number = Math.max(1, Math.floor(sw * 0.04));
    const marginY: number = Math.max(1, Math.floor(sh * 0.04));
    for (let x = 0; x < sw; x++) {
      borderSum += gray[marginY * sw + x];
      borderSum += gray[(sh - 1 - marginY) * sw + x];
      borderCount += 2;
    }
    for (let y = 0; y < sh; y++) {
      borderSum += gray[y * sw + marginX];
      borderSum += gray[y * sw + (sw - 1 - marginX)];
      borderCount += 2;
    }
    const borderMean: number = borderCount > 0 ? borderSum / borderCount : 0;

    // Sample center luminance to see if foreground document is brighter than background.
    let centerSum: number = 0;
    let centerCount: number = 0;
    const cx0: number = Math.floor(sw * 0.28);
    const cx1: number = Math.floor(sw * 0.72);
    const cy0: number = Math.floor(sh * 0.28);
    const cy1: number = Math.floor(sh * 0.72);
    for (let y = cy0; y <= cy1; y++) {
      for (let x = cx0; x <= cx1; x++) {
        centerSum += gray[y * sw + x];
        centerCount++;
      }
    }
    const centerMean: number = centerCount > 0 ? centerSum / centerCount : 255;
    const contrastDiff: number = centerMean - borderMean;

    if (contrastDiff > 22) {
      const lumQuad: QuadCorners | null = EdgeDetector.detectBrightPaperQuad(gray, sw, sh, borderMean + contrastDiff * 0.42);
      if (lumQuad !== null && EdgeDetector.isReasonableQuad(lumQuad)) {
        return EdgeDetector.sortAndClampCorners(lumQuad);
      }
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

  private static detectBrightPaperQuad(
    gray: Float32Array,
    sw: number,
    sh: number,
    threshold: number
  ): QuadCorners | null {
    // Score each foreground pixel by distance toward the 4 image corners.
    let tlBest: number = Number.POSITIVE_INFINITY;
    let trBest: number = Number.POSITIVE_INFINITY;
    let brBest: number = Number.POSITIVE_INFINITY;
    let blBest: number = Number.POSITIVE_INFINITY;

    let tlX: number = 0;
    let tlY: number = 0;
    let trX: number = sw - 1;
    let trY: number = 0;
    let brX: number = sw - 1;
    let brY: number = sh - 1;
    let blX: number = 0;
    let blY: number = sh - 1;
    let hits: number = 0;

    for (let y = 1; y < sh - 1; y++) {
      for (let x = 1; x < sw - 1; x++) {
        // Require a tiny 3x3 bright core to reject single specular pixels.
        const val: number = gray[y * sw + x];
        if (val < threshold) {
          continue;
        }
        const n1: number = gray[(y - 1) * sw + x];
        const n2: number = gray[(y + 1) * sw + x];
        const n3: number = gray[y * sw + (x - 1)];
        const n4: number = gray[y * sw + (x + 1)];
        if (n1 < threshold || n2 < threshold || n3 < threshold || n4 < threshold) {
          continue;
        }
        hits++;
        const nx: number = x / (sw - 1);
        const ny: number = y / (sh - 1);
        const dTL: number = nx + ny;
        const dTR: number = (1 - nx) + ny;
        const dBR: number = (1 - nx) + (1 - ny);
        const dBL: number = nx + (1 - ny);
        if (dTL < tlBest) {
          tlBest = dTL;
          tlX = x;
          tlY = y;
        }
        if (dTR < trBest) {
          trBest = dTR;
          trX = x;
          trY = y;
        }
        if (dBR < brBest) {
          brBest = dBR;
          brX = x;
          brY = y;
        }
        if (dBL < blBest) {
          blBest = dBL;
          blX = x;
          blY = y;
        }
      }
    }

    if (hits < sw * sh * 0.08) {
      return null;
    }

    return {
      topLeft: { x: tlX / (sw - 1), y: tlY / (sh - 1) },
      topRight: { x: trX / (sw - 1), y: trY / (sh - 1) },
      bottomRight: { x: brX / (sw - 1), y: brY / (sh - 1) },
      bottomLeft: { x: blX / (sw - 1), y: blY / (sh - 1) }
    };
  }

  private static detectGradientQuad(
    gray: Float32Array,
    sw: number,
    sh: number
  ): QuadCorners | null {
    const mag: Float32Array = new Float32Array(sw * sh);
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
        mag[y * sw + x] = m;
        if (m > maxMag) {
          maxMag = m;
        }
      }
    }

    if (maxMag < 35) {
      return null;
    }

    const edgeThr: number = maxMag * 0.35;
    let minSum: number = Number.POSITIVE_INFINITY;
    let maxSum: number = Number.NEGATIVE_INFINITY;
    let minDiff: number = Number.POSITIVE_INFINITY;
    let maxDiff: number = Number.NEGATIVE_INFINITY;
    let tl: Point2D = { x: 0.05, y: 0.05 };
    let tr: Point2D = { x: 0.95, y: 0.05 };
    let br: Point2D = { x: 0.95, y: 0.95 };
    let bl: Point2D = { x: 0.05, y: 0.95 };
    let edgeCount: number = 0;

    for (let y = 2; y < sh - 2; y++) {
      for (let x = 2; x < sw - 2; x++) {
        if (mag[y * sw + x] < edgeThr) {
          continue;
        }
        edgeCount++;
        const nx: number = x / (sw - 1);
        const ny: number = y / (sh - 1);
        const sum: number = nx + ny;
        const diff: number = nx - ny;
        if (sum < minSum) {
          minSum = sum;
          tl = { x: nx, y: ny };
        }
        if (sum > maxSum) {
          maxSum = sum;
          br = { x: nx, y: ny };
        }
        if (diff > maxDiff) {
          maxDiff = diff;
          tr = { x: nx, y: ny };
        }
        if (diff < minDiff) {
          minDiff = diff;
          bl = { x: nx, y: ny };
        }
      }
    }

    if (edgeCount < 40) {
      return null;
    }

    return { topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl };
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

  public static isReasonableQuad(corners: QuadCorners): boolean {
    const area: number = EdgeDetector.computeQuadArea(corners);
    if (area < 0.12 || area > 0.995) {
      return false;
    }
    const pts: Point2D[] = [
      corners.topLeft,
      corners.topRight,
      corners.bottomRight,
      corners.bottomLeft
    ];
    // Verify convexity via consistent cross-product signs.
    let pos: boolean = false;
    let neg: boolean = false;
    for (let i = 0; i < 4; i++) {
      const a: Point2D = pts[i];
      const b: Point2D = pts[(i + 1) % 4];
      const c: Point2D = pts[(i + 2) % 4];
      const cross: number = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
      if (cross > 0.0001) {
        pos = true;
      } else if (cross < -0.0001) {
        neg = true;
      }
      if (pos && neg) {
        return false;
      }
    }
    return true;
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
    return {
      x: Math.max(0.0, Math.min(1.0, p.x)),
      y: Math.max(0.0, Math.min(1.0, p.y))
    };
  }
}
