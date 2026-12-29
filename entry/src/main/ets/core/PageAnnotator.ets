import { Point2D, SignatureStroke } from '../model/ScanModels';
import { ImageProcessor, RgbaImage } from './ImageProcessor';

export enum BrushToolType {
  /** 智能取纸色涂白擦除（去污渍、去手写批注、去手指印） */
  ERASE_CLEANUP = 0,
  /** 隐私马赛克永久像素打码（遮盖手机号、身份证号、金额等） */
  MOSAIC = 1
}

/** 一条画笔涂抹操作（所有字段均纯值可序列化，供 TaskPool 子线程使用）。 */
export interface BrushStrokeOp {
  tool: BrushToolType;
  /** 归一化坐标点（0..1） */
  points: Point2D[];
  /** 画笔半径占图像短边的比例（0.01..0.10） */
  radiusRatio: number;
}

/** 一次手写签名落章操作（纯矢量笔画 + 归一化位置与尺寸）。 */
export interface SignaturePlacement {
  strokes: SignatureStroke[];
  /** 签名框中心点（归一化 0..1） */
  centerX: number;
  centerY: number;
  /** 签名框宽度占图像宽度的比例（0.10..0.75） */
  widthRatio: number;
  /** 签名框宽高比（w / h） */
  aspectRatio: number;
  /** 墨水 RGB (0..255) */
  r: number;
  g: number;
  b: number;
  /** 笔画粗细占签名框高度的比例（默认约 0.045） */
  strokeWidthRatio: number;
}

/**
 * 纯 ArkTS 扫描页二次编辑引擎：手写电子签名光栅化 + 智能取纸色涂白擦除 + 永久像素马赛克。
 * 零外部依赖，可在 TaskPool 子线程安全运行并独立做单元测试。
 */
export class PageAnnotator {
  public static parseHexColor(hex: string): number[] {
    const clean: string = hex.replace('#', '').trim();
    if (clean.length === 6) {
      const r: number = parseInt(clean.substring(0, 2), 16);
      const g: number = parseInt(clean.substring(2, 4), 16);
      const b: number = parseInt(clean.substring(4, 6), 16);
      if (!isNaN(r) && !isNaN(g) && !isNaN(b)) {
        return [r, g, b];
      }
    }
    return [17, 24, 39]; // 默认深墨黑 #111827
  }

  /**
   * 依次将涂白擦除、马赛克打码与手写签名合成到新拷贝的 RGBA 图像中。
   */
  public static applyAnnotations(
    src: RgbaImage,
    brushOps: BrushStrokeOp[],
    signatures: SignaturePlacement[]
  ): RgbaImage {
    const w: number = src.width;
    const h: number = src.height;
    const out: Uint8ClampedArray = new Uint8ClampedArray(src.data);
    if (w <= 0 || h <= 0 || out.length < w * h * 4) {
      return { data: out, width: w, height: h };
    }

    const minSide: number = Math.min(w, h);
    for (let i = 0; i < brushOps.length; i++) {
      const op: BrushStrokeOp = brushOps[i];
      if (op.points.length === 0) {
        continue;
      }
      const safeRadiusRatio: number = Number.isFinite(op.radiusRatio) ? op.radiusRatio : 0.03;
      const radiusPx: number = Math.max(4, Math.round(minSide * Math.max(0.008, Math.min(0.12, safeRadiusRatio))));
      if (op.tool === BrushToolType.ERASE_CLEANUP) {
        PageAnnotator.applyEraseStroke(out, w, h, op.points, radiusPx);
      } else {
        PageAnnotator.applyMosaicStroke(out, w, h, op.points, radiusPx);
      }
    }

    for (let i = 0; i < signatures.length; i++) {
      PageAnnotator.renderSignature(out, w, h, signatures[i]);
    }

    return { data: out, width: w, height: h };
  }

  /**
   * 智能涂白擦除：围绕笔画包围盒外圈采样较亮的 75% 分位像素作为局部纸色，
   * 以羽化笔触柔和覆盖污渍/手写痕迹，使纸底色自然衔接。
   */
  private static applyEraseStroke(
    data: Uint8ClampedArray,
    w: number,
    h: number,
    points: Point2D[],
    radiusPx: number
  ): void {
    const pxPts: number[][] = PageAnnotator.toPixelPoints(points, w, h);
    const bounds: number[] = PageAnnotator.computeBounds(pxPts, radiusPx + 4, w, h);
    const paperRgb: number[] = PageAnnotator.samplePaperColor(data, w, h, bounds, radiusPx);

    const minX: number = bounds[0];
    const minY: number = bounds[1];
    const maxX: number = bounds[2];
    const maxY: number = bounds[3];
    const feather: number = Math.max(2, Math.round(radiusPx * 0.22));
    const innerR: number = Math.max(1, radiusPx - feather);
    const pr: number = paperRgb[0];
    const pg: number = paperRgb[1];
    const pb: number = paperRgb[2];

    for (let y = minY; y <= maxY; y++) {
      for (let x = minX; x <= maxX; x++) {
        const dist: number = PageAnnotator.minDistanceToPolyline(x, y, pxPts);
        if (dist <= radiusPx) {
          const alpha: number = dist <= innerR ? 1.0 : Math.max(0, (radiusPx - dist) / feather);
          const idx: number = (y * w + x) * 4;
          data[idx] = ImageProcessor.clampByte(data[idx] * (1 - alpha) + pr * alpha);
          data[idx + 1] = ImageProcessor.clampByte(data[idx + 1] * (1 - alpha) + pg * alpha);
          data[idx + 2] = ImageProcessor.clampByte(data[idx + 2] * (1 - alpha) + pb * alpha);
          data[idx + 3] = 255;
        }
      }
    }
  }

  /**
   * 永久马赛克打码：对笔画覆盖的像素按固定块大小（minSide * 1.8%，至少 8px）
   * 替换为对应块内的像素均值，确保敏感信息在像素级不可恢复。
   */
  private static applyMosaicStroke(
    data: Uint8ClampedArray,
    w: number,
    h: number,
    points: Point2D[],
    radiusPx: number
  ): void {
    const pxPts: number[][] = PageAnnotator.toPixelPoints(points, w, h);
    const bounds: number[] = PageAnnotator.computeBounds(pxPts, radiusPx + 2, w, h);
    const minX: number = bounds[0];
    const minY: number = bounds[1];
    const maxX: number = bounds[2];
    const maxY: number = bounds[3];

    const blockSize: number = Math.max(8, Math.round(Math.min(w, h) * 0.018));
    const startBx: number = Math.floor(minX / blockSize);
    const endBx: number = Math.floor(maxX / blockSize);
    const startBy: number = Math.floor(minY / blockSize);
    const endBy: number = Math.floor(maxY / blockSize);

    // 读取快照避免前一块写入影响相邻块边界
    const snapshot: Uint8ClampedArray = new Uint8ClampedArray(data);

    for (let by = startBy; by <= endBy; by++) {
      const y0: number = by * blockSize;
      const y1: number = Math.min(h - 1, y0 + blockSize - 1);
      for (let bx = startBx; bx <= endBx; bx++) {
        const x0: number = bx * blockSize;
        const x1: number = Math.min(w - 1, x0 + blockSize - 1);
        const cx: number = (x0 + x1) * 0.5;
        const cy: number = (y0 + y1) * 0.5;
        // 快速剔除与笔画距离过远的块
        if (PageAnnotator.minDistanceToPolyline(cx, cy, pxPts) > radiusPx + blockSize * 0.85) {
          continue;
        }

        let sumR: number = 0;
        let sumG: number = 0;
        let sumB: number = 0;
        let count: number = 0;
        for (let y = y0; y <= y1; y++) {
          for (let x = x0; x <= x1; x++) {
            const idx: number = (y * w + x) * 4;
            sumR += snapshot[idx];
            sumG += snapshot[idx + 1];
            sumB += snapshot[idx + 2];
            count++;
          }
        }
        if (count === 0) {
          continue;
        }
        const avgR: number = Math.round(sumR / count);
        const avgG: number = Math.round(sumG / count);
        const avgB: number = Math.round(sumB / count);

        for (let y = y0; y <= y1; y++) {
          for (let x = x0; x <= x1; x++) {
            if (PageAnnotator.minDistanceToPolyline(x, y, pxPts) <= radiusPx) {
              const idx: number = (y * w + x) * 4;
              data[idx] = avgR;
              data[idx + 1] = avgG;
              data[idx + 2] = avgB;
              data[idx + 3] = 255;
            }
          }
        }
      }
    }
  }

  /**
   * 矢量签名反锯齿光栅化：按距离胶囊渲染平滑墨迹并叠加至扫描页。
   */
  private static renderSignature(
    data: Uint8ClampedArray,
    w: number,
    h: number,
    sig: SignaturePlacement
  ): void {
    if (sig.strokes.length === 0) {
      return;
    }
    const rawAspect: number = Number.isFinite(sig.aspectRatio) ? sig.aspectRatio : 2.2;
    const rawWidthRatio: number = Number.isFinite(sig.widthRatio) ? sig.widthRatio : 0.3;
    const rawCenterX: number = Number.isFinite(sig.centerX) ? sig.centerX : 0.5;
    const rawCenterY: number = Number.isFinite(sig.centerY) ? sig.centerY : 0.5;
    const rawStrokeRatio: number = Number.isFinite(sig.strokeWidthRatio) ? sig.strokeWidthRatio : 0.045;
    const aspect: number = rawAspect > 0.2 ? rawAspect : 2.2;
    const boxW: number = Math.max(24, w * Math.max(0.08, Math.min(0.85, rawWidthRatio)));
    const boxH: number = Math.max(16, boxW / aspect);
    const left: number = rawCenterX * w - boxW * 0.5;
    const top: number = rawCenterY * h - boxH * 0.5;
    const strokeRadius: number = Math.max(1.4, boxH * (rawStrokeRatio > 0 ? rawStrokeRatio : 0.045) * 0.5);
    const aaPad: number = 1.2;
    const outerR: number = strokeRadius + aaPad;

    for (let s = 0; s < sig.strokes.length; s++) {
      const pts: Point2D[] = sig.strokes[s].points;
      if (pts.length === 0) {
        continue;
      }
      const pxPts: number[][] = [];
      for (let i = 0; i < pts.length; i++) {
        pxPts.push([
          left + pts[i].x * boxW,
          top + pts[i].y * boxH
        ]);
      }
      const bounds: number[] = PageAnnotator.computeBounds(pxPts, Math.ceil(outerR) + 1, w, h);
      const minX: number = bounds[0];
      const minY: number = bounds[1];
      const maxX: number = bounds[2];
      const maxY: number = bounds[3];

      for (let y = minY; y <= maxY; y++) {
        for (let x = minX; x <= maxX; x++) {
          const dist: number = PageAnnotator.minDistanceToPolyline(x, y, pxPts);
          if (dist <= outerR) {
            const alpha: number = dist <= strokeRadius
              ? 0.96
              : Math.max(0, 0.96 * (outerR - dist) / aaPad);
            if (alpha > 0.01) {
              const idx: number = (y * w + x) * 4;
              data[idx] = ImageProcessor.clampByte(data[idx] * (1 - alpha) + sig.r * alpha);
              data[idx + 1] = ImageProcessor.clampByte(data[idx + 1] * (1 - alpha) + sig.g * alpha);
              data[idx + 2] = ImageProcessor.clampByte(data[idx + 2] * (1 - alpha) + sig.b * alpha);
              data[idx + 3] = 255;
            }
          }
        }
      }
    }
  }

  private static samplePaperColor(
    data: Uint8ClampedArray,
    w: number,
    h: number,
    bounds: number[],
    radiusPx: number
  ): number[] {
    const pad: number = Math.max(6, Math.round(radiusPx * 0.6));
    const x0: number = Math.max(0, bounds[0] - pad);
    const y0: number = Math.max(0, bounds[1] - pad);
    const x1: number = Math.min(w - 1, bounds[2] + pad);
    const y1: number = Math.min(h - 1, bounds[3] + pad);
    const step: number = Math.max(1, Math.floor((x1 - x0 + y1 - y0) / 48));

    const rSamples: number[] = [];
    const gSamples: number[] = [];
    const bSamples: number[] = [];

    // 采样外框四条边上的背景像素，过滤掉被墨迹压暗的像素
    for (let x = x0; x <= x1; x += step) {
      PageAnnotator.pushSample(data, w, x, y0, rSamples, gSamples, bSamples);
      PageAnnotator.pushSample(data, w, x, y1, rSamples, gSamples, bSamples);
    }
    for (let y = y0; y <= y1; y += step) {
      PageAnnotator.pushSample(data, w, x0, y, rSamples, gSamples, bSamples);
      PageAnnotator.pushSample(data, w, x1, y, rSamples, gSamples, bSamples);
    }

    if (rSamples.length === 0) {
      return [252, 252, 252];
    }
    rSamples.sort((a: number, b: number) => a - b);
    gSamples.sort((a: number, b: number) => a - b);
    bSamples.sort((a: number, b: number) => a - b);
    // 取 75% 分位，代表干净的纸张亮底色而不受文字笔画干扰
    const pickIdx: number = Math.min(rSamples.length - 1, Math.floor(rSamples.length * 0.75));
    return [rSamples[pickIdx], gSamples[pickIdx], bSamples[pickIdx]];
  }

  private static pushSample(
    data: Uint8ClampedArray,
    w: number,
    x: number,
    y: number,
    rs: number[],
    gs: number[],
    bs: number[]
  ): void {
    const idx: number = (y * w + x) * 4;
    rs.push(data[idx]);
    gs.push(data[idx + 1]);
    bs.push(data[idx + 2]);
  }

  private static toPixelPoints(points: Point2D[], w: number, h: number): number[][] {
    const res: number[][] = [];
    for (let i = 0; i < points.length; i++) {
      res.push([
        Math.max(0, Math.min(w - 1, points[i].x * (w - 1))),
        Math.max(0, Math.min(h - 1, points[i].y * (h - 1)))
      ]);
    }
    return res;
  }

  private static computeBounds(pts: number[][], pad: number, w: number, h: number): number[] {
    let minX: number = w - 1;
    let minY: number = h - 1;
    let maxX: number = 0;
    let maxY: number = 0;
    for (let i = 0; i < pts.length; i++) {
      const px: number = pts[i][0];
      const py: number = pts[i][1];
      if (px < minX) {
        minX = px;
      }
      if (py < minY) {
        minY = py;
      }
      if (px > maxX) {
        maxX = px;
      }
      if (py > maxY) {
        maxY = py;
      }
    }
    return [
      Math.max(0, Math.floor(minX - pad)),
      Math.max(0, Math.floor(minY - pad)),
      Math.min(w - 1, Math.ceil(maxX + pad)),
      Math.min(h - 1, Math.ceil(maxY + pad))
    ];
  }

  private static minDistanceToPolyline(x: number, y: number, pts: number[][]): number {
    if (pts.length === 1) {
      return Math.hypot(x - pts[0][0], y - pts[0][1]);
    }
    let bestSq: number = Number.MAX_VALUE;
    for (let i = 0; i < pts.length - 1; i++) {
      const ax: number = pts[i][0];
      const ay: number = pts[i][1];
      const bx: number = pts[i + 1][0];
      const by: number = pts[i + 1][1];
      const vx: number = bx - ax;
      const vy: number = by - ay;
      const lenSq: number = vx * vx + vy * vy;
      let t: number = 0;
      if (lenSq > 1e-6) {
        t = ((x - ax) * vx + (y - ay) * vy) / lenSq;
        if (t < 0) {
          t = 0;
        } else if (t > 1) {
          t = 1;
        }
      }
      const dx: number = x - (ax + vx * t);
      const dy: number = y - (ay + vy * t);
      const dSq: number = dx * dx + dy * dy;
      if (dSq < bestSq) {
        bestSq = dSq;
      }
    }
    return Math.sqrt(bestSq);
  }
}
