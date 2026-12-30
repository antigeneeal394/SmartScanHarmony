import { image } from '@kit.ImageKit';
import { Point2D, QuadCorners } from '../model/ScanModels';
import { EdgeDetector } from '../core/EdgeDetector';

/**
 * CamScanner-grade interactive 8-handle perspective crop overlay (ArkUI Canvas + PanGesture):
 * - 4 corner handles (0..3) + 4 edge-midpoint handles (4..7) for effortless side sliding
 * - Real-time 2.5x circular magnifier loupe with emerald crosshair (auto-dodges finger side)
 * - Live convexity validation with warning red border when corners cross into a bowtie
 */
@Component
export struct CropOverlayView {
  @Link @Watch('redraw') corners: QuadCorners;
  @Prop imageWidth: number = 1;
  @Prop imageHeight: number = 1;
  @Prop loupePixelW: number = 0;
  @Prop loupePixelH: number = 0;
  /** Non-state getter avoids ArkUI V1 @Prop deep-copy of native PixelMap handles. */
  getLoupePixelMap: () => image.PixelMap | null = () => null;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasW: number = 0;
  private canvasH: number = 0;
  /** -1 = none, 0..3 = TL/TR/BR/BL corners, 4..7 = Top/Right/Bottom/Left edge midpoints */
  private activeIndex: number = -1;
  private dragStartX: number = 0;
  private dragStartY: number = 0;
  private dragStartAX: number = 0;
  private dragStartAY: number = 0;
  private dragStartBX: number = 0;
  private dragStartBY: number = 0;

  private getImageBox(): number[] {
    if (this.canvasW <= 0 || this.canvasH <= 0 || this.imageWidth <= 0 || this.imageHeight <= 0) {
      return [0, 0, this.canvasW, this.canvasH];
    }
    const ratio: number = Math.min(this.canvasW / this.imageWidth, this.canvasH / this.imageHeight);
    const drawW: number = this.imageWidth * ratio;
    const drawH: number = this.imageHeight * ratio;
    const ox: number = (this.canvasW - drawW) * 0.5;
    const oy: number = (this.canvasH - drawH) * 0.5;
    return [ox, oy, drawW, drawH];
  }

  private getPoint(idx: number): Point2D {
    if (idx === 0) {
      return this.corners.topLeft;
    }
    if (idx === 1) {
      return this.corners.topRight;
    }
    if (idx === 2) {
      return this.corners.bottomRight;
    }
    return this.corners.bottomLeft;
  }

  private getHandleNormalizedPoint(handleIdx: number): Point2D {
    if (handleIdx < 4) {
      return this.getPoint(handleIdx);
    }
    const edgeA: number = handleIdx - 4;
    const edgeB: number = (edgeA + 1) % 4;
    const pa: Point2D = this.getPoint(edgeA);
    const pb: Point2D = this.getPoint(edgeB);
    return { x: (pa.x + pb.x) * 0.5, y: (pa.y + pb.y) * 0.5 };
  }

  private setPoint(idx: number, nx: number, ny: number): void {
    const clamped: Point2D = {
      x: Math.max(0.0, Math.min(1.0, nx)),
      y: Math.max(0.0, Math.min(1.0, ny))
    };
    this.corners = {
      topLeft: idx === 0 ? clamped : this.corners.topLeft,
      topRight: idx === 1 ? clamped : this.corners.topRight,
      bottomRight: idx === 2 ? clamped : this.corners.bottomRight,
      bottomLeft: idx === 3 ? clamped : this.corners.bottomLeft
    };
  }

  private setEdgePair(idxA: number, ax: number, ay: number, idxB: number, bx: number, by: number): void {
    const pa: Point2D = { x: Math.max(0.0, Math.min(1.0, ax)), y: Math.max(0.0, Math.min(1.0, ay)) };
    const pb: Point2D = { x: Math.max(0.0, Math.min(1.0, bx)), y: Math.max(0.0, Math.min(1.0, by)) };
    const pts: Point2D[] = [
      this.corners.topLeft,
      this.corners.topRight,
      this.corners.bottomRight,
      this.corners.bottomLeft
    ];
    pts[idxA] = pa;
    pts[idxB] = pb;
    this.corners = {
      topLeft: pts[0],
      topRight: pts[1],
      bottomRight: pts[2],
      bottomLeft: pts[3]
    };
  }

  private redraw(): void {
    if (this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    const box: number[] = this.getImageBox();
    const ox: number = box[0];
    const oy: number = box[1];
    const dw: number = box[2];
    const dh: number = box[3];

    const c: CanvasRenderingContext2D = this.ctx;
    c.clearRect(0, 0, this.canvasW, this.canvasH);

    const tlX: number = ox + this.corners.topLeft.x * dw;
    const tlY: number = oy + this.corners.topLeft.y * dh;
    const trX: number = ox + this.corners.topRight.x * dw;
    const trY: number = oy + this.corners.topRight.y * dh;
    const brX: number = ox + this.corners.bottomRight.x * dw;
    const brY: number = oy + this.corners.bottomRight.y * dh;
    const blX: number = ox + this.corners.bottomLeft.x * dw;
    const blY: number = oy + this.corners.bottomLeft.y * dh;

    const convex: boolean = EdgeDetector.isConvexQuad(this.corners);
    const accentColor: string = convex ? '#00D4A6' : '#EF4444';
    const guideColor: string = convex ? 'rgba(0, 212, 166, 0.35)' : 'rgba(239, 68, 68, 0.35)';

    // Dim area outside the selected quadrilateral using even-odd path fill.
    c.save();
    c.fillStyle = 'rgba(0, 0, 0, 0.48)';
    c.beginPath();
    c.rect(0, 0, this.canvasW, this.canvasH);
    c.moveTo(tlX, tlY);
    c.lineTo(trX, trY);
    c.lineTo(brX, brY);
    c.lineTo(blX, blY);
    c.closePath();
    c.fill('evenodd');
    c.restore();

    // Crisp boundary polygon
    c.save();
    c.strokeStyle = accentColor;
    c.lineWidth = 2.5;
    c.beginPath();
    c.moveTo(tlX, tlY);
    c.lineTo(trX, trY);
    c.lineTo(brX, brY);
    c.lineTo(blX, blY);
    c.closePath();
    c.stroke();

    // Subtle 3x3 perspective alignment guide lines
    c.strokeStyle = guideColor;
    c.lineWidth = 1;
    const fracs: number[] = [1 / 3, 2 / 3];
    for (let i = 0; i < fracs.length; i++) {
      const t: number = fracs[i];
      c.beginPath();
      c.moveTo(tlX + (trX - tlX) * t, tlY + (trY - tlY) * t);
      c.lineTo(blX + (brX - blX) * t, blY + (brY - blY) * t);
      c.stroke();

      c.beginPath();
      c.moveTo(tlX + (blX - tlX) * t, tlY + (blY - tlY) * t);
      c.lineTo(trX + (brX - trX) * t, trY + (brY - trY) * t);
      c.stroke();
    }

    const xs: number[] = [tlX, trX, brX, blX];
    const ys: number[] = [tlY, trY, brY, blY];

    // 4 edge-midpoint pill handles (indices 4..7)
    for (let e = 0; e < 4; e++) {
      const x1: number = xs[e];
      const y1: number = ys[e];
      const x2: number = xs[(e + 1) % 4];
      const y2: number = ys[(e + 1) % 4];
      const edgeLen: number = Math.hypot(x2 - x1, y2 - y1);
      if (edgeLen < 48) {
        continue;
      }
      const mx: number = (x1 + x2) * 0.5;
      const my: number = (y1 + y2) * 0.5;
      const angle: number = Math.atan2(y2 - y1, x2 - x1);
      const isEdgeActive: boolean = this.activeIndex === (4 + e);
      const halfBar: number = isEdgeActive ? 14 : 11;

      c.save();
      c.translate(mx, my);
      c.rotate(angle);
      c.lineCap = 'round';
      c.beginPath();
      c.moveTo(-halfBar, 0);
      c.lineTo(halfBar, 0);
      c.lineWidth = isEdgeActive ? 8 : 6.5;
      c.strokeStyle = accentColor;
      c.stroke();
      c.lineWidth = isEdgeActive ? 4 : 3.2;
      c.strokeStyle = isEdgeActive ? '#FFFFFF' : 'rgba(255, 255, 255, 0.96)';
      c.stroke();
      c.restore();
    }

    // 4 draggable corner handles (indices 0..3)
    for (let i = 0; i < 4; i++) {
      const isActive: boolean = i === this.activeIndex;
      const r: number = isActive ? 14 : 11;
      c.beginPath();
      c.arc(xs[i], ys[i], r, 0, Math.PI * 2);
      c.fillStyle = isActive ? accentColor : 'rgba(255, 255, 255, 0.96)';
      c.fill();
      c.lineWidth = 3;
      c.strokeStyle = accentColor;
      c.stroke();
    }

    // Real-time 2.5x magnifier loupe while dragging any handle
    if (this.activeIndex >= 0) {
      this.drawMagnifierLoupe(c, accentColor);
    }
    c.restore();
  }

  private drawMagnifierLoupe(c: CanvasRenderingContext2D, accentColor: string): void {
    const pm: image.PixelMap | null = this.getLoupePixelMap();
    if (pm === null || this.loupePixelW <= 16 || this.loupePixelH <= 16) {
      return;
    }
    const normPt: Point2D = this.getHandleNormalizedPoint(this.activeIndex);
    const box: number[] = this.getImageBox();
    const handleCanvasX: number = box[0] + normPt.x * box[2];

    const minDim: number = Math.min(this.canvasW, this.canvasH);
    const loupeR: number = Math.max(30, Math.min(52, Math.round(minDim * 0.14)));
    const margin: number = Math.max(10, Math.min(16, Math.round(minDim * 0.04)));
    // Automatically place loupe on the opposite top side so user's finger never covers it.
    const placeRight: boolean = handleCanvasX < this.canvasW * 0.5;
    const cx: number = placeRight ? (this.canvasW - loupeR - margin) : (loupeR + margin);
    const cy: number = loupeR + margin;

    const srcSpan: number = Math.max(36, Math.round(Math.min(this.loupePixelW, this.loupePixelH) * 0.16));
    const px: number = normPt.x * this.loupePixelW;
    const py: number = normPt.y * this.loupePixelH;
    const sx: number = Math.max(0, Math.min(this.loupePixelW - srcSpan, px - srcSpan * 0.5));
    const sy: number = Math.max(0, Math.min(this.loupePixelH - srcSpan, py - srcSpan * 0.5));

    c.save();
    // Circular clip
    c.beginPath();
    c.arc(cx, cy, loupeR, 0, Math.PI * 2);
    c.fillStyle = '#0F172A';
    c.fill();
    c.clip();

    try {
      c.drawImage(
        pm,
        sx,
        sy,
        srcSpan,
        srcSpan,
        cx - loupeR,
        cy - loupeR,
        loupeR * 2,
        loupeR * 2
      );
    } catch (_e) {
      // PixelMap may be released concurrently during page transition; ignore safely.
    }

    // Exact crosshair aligned to the handle position inside the clamped source window
    const relX: number = cx - loupeR + ((px - sx) / srcSpan) * (loupeR * 2);
    const relY: number = cy - loupeR + ((py - sy) / srcSpan) * (loupeR * 2);
    c.strokeStyle = accentColor;
    c.lineWidth = 1.4;
    c.beginPath();
    c.moveTo(relX - 18, relY);
    c.lineTo(relX - 4, relY);
    c.moveTo(relX + 4, relY);
    c.lineTo(relX + 18, relY);
    c.moveTo(relX, relY - 18);
    c.lineTo(relX, relY - 4);
    c.moveTo(relX, relY + 4);
    c.lineTo(relX, relY + 18);
    c.stroke();

    c.beginPath();
    c.arc(relX, relY, 3, 0, Math.PI * 2);
    c.fillStyle = accentColor;
    c.fill();
    c.restore();

    // Crisp outer ring
    c.save();
    c.beginPath();
    c.arc(cx, cy, loupeR, 0, Math.PI * 2);
    c.lineWidth = 3;
    c.strokeStyle = accentColor;
    c.stroke();
    c.restore();
  }

  private findClosestHandle(x: number, y: number): number {
    const box: number[] = this.getImageBox();
    let bestIdx: number = -1;
    let bestDist: number = 56; // Generous finger touch radius in vp

    // Prioritize 4 corner handles first
    for (let i = 0; i < 4; i++) {
      const p: Point2D = this.getPoint(i);
      const px: number = box[0] + p.x * box[2];
      const py: number = box[1] + p.y * box[3];
      const d: number = Math.hypot(x - px, y - py);
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    if (bestIdx >= 0 && bestDist <= 38) {
      return bestIdx;
    }

    // Check 4 edge-midpoint handles
    let edgeBestDist: number = Math.min(bestDist, 44);
    for (let e = 0; e < 4; e++) {
      const p: Point2D = this.getHandleNormalizedPoint(4 + e);
      const px: number = box[0] + p.x * box[2];
      const py: number = box[1] + p.y * box[3];
      const d: number = Math.hypot(x - px, y - py);
      if (d < edgeBestDist) {
        edgeBestDist = d;
        bestIdx = 4 + e;
      }
    }
    return bestIdx;
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .onReady(() => {
        this.canvasW = this.ctx.width;
        this.canvasH = this.ctx.height;
        this.redraw();
      })
      .onAreaChange((_oldVal: Area, newVal: Area) => {
        this.canvasW = Number(newVal.width);
        this.canvasH = Number(newVal.height);
        this.redraw();
      })
      .gesture(
        PanGesture({ distance: 1 })
          .onActionStart((event: GestureEvent) => {
            if (event.fingerList.length === 0) {
              return;
            }
            const f: FingerInfo = event.fingerList[0];
            this.activeIndex = this.findClosestHandle(f.localX, f.localY);
            if (this.activeIndex >= 0 && this.activeIndex < 4) {
              const p: Point2D = this.getPoint(this.activeIndex);
              this.dragStartX = p.x;
              this.dragStartY = p.y;
              this.redraw();
            } else if (this.activeIndex >= 4) {
              const edgeA: number = this.activeIndex - 4;
              const edgeB: number = (edgeA + 1) % 4;
              const pa: Point2D = this.getPoint(edgeA);
              const pb: Point2D = this.getPoint(edgeB);
              this.dragStartAX = pa.x;
              this.dragStartAY = pa.y;
              this.dragStartBX = pb.x;
              this.dragStartBY = pb.y;
              this.redraw();
            }
          })
          .onActionUpdate((event: GestureEvent) => {
            if (this.activeIndex < 0) {
              return;
            }
            const box: number[] = this.getImageBox();
            if (box[2] <= 1 || box[3] <= 1) {
              return;
            }
            const dnx: number = event.offsetX / box[2];
            const dny: number = event.offsetY / box[3];
            if (this.activeIndex < 4) {
              // setPoint 更新 @Link corners 并通过 @Watch('redraw') 自动重绘
              this.setPoint(this.activeIndex, this.dragStartX + dnx, this.dragStartY + dny);
            } else {
              const edgeA: number = this.activeIndex - 4;
              const edgeB: number = (edgeA + 1) % 4;
              this.setEdgePair(
                edgeA,
                this.dragStartAX + dnx,
                this.dragStartAY + dny,
                edgeB,
                this.dragStartBX + dnx,
                this.dragStartBY + dny
              );
            }
          })
          .onActionEnd(() => {
            this.activeIndex = -1;
            this.redraw();
          })
      )
  }
}
