import { Point2D, QuadCorners } from '../model/ScanModels';

/**
 * Interactive 4-corner perspective crop overlay using ArkUI Canvas + PanGesture.
 * Corners are normalized [0, 1] relative to the displayed image bounds.
 */
@Component
export struct CropOverlayView {
  @Link @Watch('redraw') corners: QuadCorners;
  @Prop imageWidth: number = 1;
  @Prop imageHeight: number = 1;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasW: number = 0;
  private canvasH: number = 0;
  private activeIndex: number = -1; // 0=TL, 1=TR, 2=BR, 3=BL
  private dragStartX: number = 0;
  private dragStartY: number = 0;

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

    // Crisp teal boundary polygon
    c.save();
    c.strokeStyle = '#00D4A6';
    c.lineWidth = 2.5;
    c.beginPath();
    c.moveTo(tlX, tlY);
    c.lineTo(trX, trY);
    c.lineTo(brX, brY);
    c.lineTo(blX, blY);
    c.closePath();
    c.stroke();

    // Subtle 3x3 perspective alignment guide lines
    c.strokeStyle = 'rgba(0, 212, 166, 0.35)';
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

    // Draggable corner handles
    const xs: number[] = [tlX, trX, brX, blX];
    const ys: number[] = [tlY, trY, brY, blY];
    for (let i = 0; i < 4; i++) {
      const isActive: boolean = i === this.activeIndex;
      const r: number = isActive ? 14 : 11;
      c.beginPath();
      c.arc(xs[i], ys[i], r, 0, Math.PI * 2);
      c.fillStyle = isActive ? '#00D4A6' : 'rgba(255, 255, 255, 0.96)';
      c.fill();
      c.lineWidth = 3;
      c.strokeStyle = '#00D4A6';
      c.stroke();
    }
    c.restore();
  }

  private findClosestCorner(x: number, y: number): number {
    const box: number[] = this.getImageBox();
    let bestIdx: number = -1;
    let bestDist: number = 56; // Generous finger touch radius in vp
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
            this.activeIndex = this.findClosestCorner(f.localX, f.localY);
            if (this.activeIndex >= 0) {
              const p: Point2D = this.getPoint(this.activeIndex);
              this.dragStartX = p.x;
              this.dragStartY = p.y;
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
            const nx: number = this.dragStartX + event.offsetX / box[2];
            const ny: number = this.dragStartY + event.offsetY / box[3];
            // setPoint 会更新 @Link corners 并通过 @Watch('redraw') 自动重绘一次，无需重复绘制
            this.setPoint(this.activeIndex, nx, ny);
          })
          .onActionEnd(() => {
            this.activeIndex = -1;
            this.redraw();
          })
      )
  }
}
