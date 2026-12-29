import { RgbaImage, ImageProcessor } from './ImageProcessor';

/**
 * Composes front and back ID card images onto an A4 printable canvas at accurate
 * 1:1 physical ratio (85.6mm x 54.0mm on 210mm x 297mm paper).
 */
export class IdCardComposer {
  public static readonly CARD_WIDTH_MM: number = 85.6;
  public static readonly CARD_HEIGHT_MM: number = 54.0;
  public static readonly A4_WIDTH_MM: number = 210.0;
  public static readonly A4_HEIGHT_MM: number = 297.0;

  public static composeA4(
    front: RgbaImage | null,
    back: RgbaImage | null,
    canvasWidth: number = 1240,
    watermarkLines: boolean = false
  ): RgbaImage {
    const safeCanvasW: number = Number.isFinite(canvasWidth) ? canvasWidth : 1240;
    const w: number = Math.max(400, Math.round(safeCanvasW));
    const h: number = Math.round((w * IdCardComposer.A4_HEIGHT_MM) / IdCardComposer.A4_WIDTH_MM);
    const data: Uint8ClampedArray = new Uint8ClampedArray(w * h * 4);
    // Pure white A4 sheet
    for (let i = 0; i < data.length; i += 4) {
      data[i] = 255;
      data[i + 1] = 255;
      data[i + 2] = 255;
      data[i + 3] = 255;
    }

    const cardW: number = Math.round((w * IdCardComposer.CARD_WIDTH_MM) / IdCardComposer.A4_WIDTH_MM);
    const cardH: number = Math.round((h * IdCardComposer.CARD_HEIGHT_MM) / IdCardComposer.A4_HEIGHT_MM);
    const gapY: number = Math.round(h * 0.08);
    const startX: number = Math.round((w - cardW) * 0.5);
    const totalCardsH: number = cardH * 2 + gapY;
    const frontY: number = Math.round((h - totalCardsH) * 0.45);
    const backY: number = frontY + cardH + gapY;

    if (front !== null) {
      IdCardComposer.blitScaled(data, w, h, front, startX, frontY, cardW, cardH);
    } else {
      IdCardComposer.drawDashedPlaceholder(data, w, h, startX, frontY, cardW, cardH);
    }
    IdCardComposer.drawBorder(data, w, h, startX, frontY, cardW, cardH, 2, 200, 208, 216);

    if (back !== null) {
      IdCardComposer.blitScaled(data, w, h, back, startX, backY, cardW, cardH);
    } else {
      IdCardComposer.drawDashedPlaceholder(data, w, h, startX, backY, cardW, cardH);
    }
    IdCardComposer.drawBorder(data, w, h, startX, backY, cardW, cardH, 2, 200, 208, 216);

    // Optional anti-misuse diagonal faint watermark stripes over card areas.
    if (watermarkLines) {
      IdCardComposer.drawSecurityHatch(data, w, h, startX, frontY, cardW, cardH);
      IdCardComposer.drawSecurityHatch(data, w, h, startX, backY, cardW, cardH);
    }

    return { data, width: w, height: h };
  }

  private static blitScaled(
    dst: Uint8ClampedArray,
    dstW: number,
    dstH: number,
    src: RgbaImage,
    ox: number,
    oy: number,
    boxW: number,
    boxH: number
  ): void {
    if (src.width <= 0 || src.height <= 0 || src.data.length < src.width * src.height * 4) {
      return;
    }
    // Aspect-fit inside target card rectangle while keeping clean white margins.
    const ratio: number = Math.min(boxW / src.width, boxH / src.height);
    const drawW: number = Math.max(1, Math.round(src.width * ratio));
    const drawH: number = Math.max(1, Math.round(src.height * ratio));
    const px0: number = ox + Math.round((boxW - drawW) * 0.5);
    const py0: number = oy + Math.round((boxH - drawH) * 0.5);

    for (let y = 0; y < drawH; y++) {
      const dy: number = py0 + y;
      if (dy < 0 || dy >= dstH) {
        continue;
      }
      const sy: number = Math.min(src.height - 1, (y * (src.height - 1)) / Math.max(1, drawH - 1));
      const y0: number = Math.floor(sy);
      const y1: number = Math.min(src.height - 1, y0 + 1);
      const wy: number = sy - y0;

      for (let x = 0; x < drawW; x++) {
        const dx: number = px0 + x;
        if (dx < 0 || dx >= dstW) {
          continue;
        }
        const sx: number = Math.min(src.width - 1, (x * (src.width - 1)) / Math.max(1, drawW - 1));
        const x0: number = Math.floor(sx);
        const x1: number = Math.min(src.width - 1, x0 + 1);
        const wx: number = sx - x0;

        const i00: number = (y0 * src.width + x0) * 4;
        const i10: number = (y0 * src.width + x1) * 4;
        const i01: number = (y1 * src.width + x0) * 4;
        const i11: number = (y1 * src.width + x1) * 4;
        const di: number = (dy * dstW + dx) * 4;

        const w00: number = (1 - wx) * (1 - wy);
        const w10: number = wx * (1 - wy);
        const w01: number = (1 - wx) * wy;
        const w11: number = wx * wy;

        dst[di] = ImageProcessor.clampByte(src.data[i00] * w00 + src.data[i10] * w10 + src.data[i01] * w01 + src.data[i11] * w11);
        dst[di + 1] = ImageProcessor.clampByte(src.data[i00 + 1] * w00 + src.data[i10 + 1] * w10 + src.data[i01 + 1] * w01 + src.data[i11 + 1] * w11);
        dst[di + 2] = ImageProcessor.clampByte(src.data[i00 + 2] * w00 + src.data[i10 + 2] * w10 + src.data[i01 + 2] * w01 + src.data[i11 + 2] * w11);
        dst[di + 3] = 255;
      }
    }
  }

  private static drawBorder(
    dst: Uint8ClampedArray,
    dstW: number,
    dstH: number,
    ox: number,
    oy: number,
    boxW: number,
    boxH: number,
    thickness: number,
    r: number,
    g: number,
    b: number
  ): void {
    for (let t = 0; t < thickness; t++) {
      const top: number = oy + t;
      const bot: number = oy + boxH - 1 - t;
      for (let x = ox; x < ox + boxW; x++) {
        IdCardComposer.setPixel(dst, dstW, dstH, x, top, r, g, b);
        IdCardComposer.setPixel(dst, dstW, dstH, x, bot, r, g, b);
      }
      const left: number = ox + t;
      const right: number = ox + boxW - 1 - t;
      for (let y = oy; y < oy + boxH; y++) {
        IdCardComposer.setPixel(dst, dstW, dstH, left, y, r, g, b);
        IdCardComposer.setPixel(dst, dstW, dstH, right, y, r, g, b);
      }
    }
  }

  private static drawDashedPlaceholder(
    dst: Uint8ClampedArray,
    dstW: number,
    dstH: number,
    ox: number,
    oy: number,
    boxW: number,
    boxH: number
  ): void {
    const yStart: number = Math.max(0, oy + 2);
    const yEnd: number = Math.min(dstH, oy + boxH - 2);
    const xStart: number = Math.max(0, ox + 2);
    const xEnd: number = Math.min(dstW, ox + boxW - 2);
    for (let y = yStart; y < yEnd; y++) {
      for (let x = xStart; x < xEnd; x++) {
        const i: number = (y * dstW + x) * 4;
        dst[i] = 244;
        dst[i + 1] = 246;
        dst[i + 2] = 248;
        dst[i + 3] = 255;
      }
    }
  }

  private static drawSecurityHatch(
    dst: Uint8ClampedArray,
    dstW: number,
    dstH: number,
    ox: number,
    oy: number,
    boxW: number,
    boxH: number
  ): void {
    const yStart: number = Math.max(0, oy);
    const yEnd: number = Math.min(dstH, oy + boxH);
    const xStart: number = Math.max(0, ox);
    const xEnd: number = Math.min(dstW, ox + boxW);
    for (let y = yStart; y < yEnd; y++) {
      for (let x = xStart; x < xEnd; x++) {
        if ((x + y) % 44 < 2) {
          const i: number = (y * dstW + x) * 4;
          dst[i] = ImageProcessor.clampByte(dst[i] * 0.85 + 32);
          dst[i + 1] = ImageProcessor.clampByte(dst[i + 1] * 0.85 + 36);
          dst[i + 2] = ImageProcessor.clampByte(dst[i + 2] * 0.85 + 40);
        }
      }
    }
  }

  private static setPixel(
    dst: Uint8ClampedArray,
    dstW: number,
    dstH: number,
    x: number,
    y: number,
    r: number,
    g: number,
    b: number
  ): void {
    if (x < 0 || x >= dstW || y < 0 || y >= dstH) {
      return;
    }
    const i: number = (y * dstW + x) * 4;
    dst[i] = r;
    dst[i + 1] = g;
    dst[i + 2] = b;
    dst[i + 3] = 255;
  }
}
