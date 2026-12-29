import { ImageProcessor, RgbaImage } from './ImageProcessor';

/**
 * 纯 ArkTS 多页垂直拼长图引擎（对标扫描全能王 / 布丁扫描“拼长图”导出）。
 *
 * - 将所有页面等比缩放到统一宽度后垂直拼接，页间留浅灰分隔带；
 * - 内置最大总高度保护（默认 10000px），页数较多时自动等比收窄输出宽度，防止大图 OOM。
 */
export class LongImageStitcher {
  private static readonly MAX_TOTAL_HEIGHT: number = 10000;

  public static stitchVertical(
    pages: RgbaImage[],
    desiredWidth: number = 1080,
    gapPx: number = 16
  ): RgbaImage {
    const valid: RgbaImage[] = [];
    for (let i = 0; i < pages.length; i++) {
      const p: RgbaImage = pages[i];
      if (p.width > 0 && p.height > 0 && p.data.length >= p.width * p.height * 4) {
        valid.push(p);
      }
    }
    if (valid.length === 0) {
      return { data: new Uint8ClampedArray(0), width: 0, height: 0 };
    }

    const safeGap: number = Math.max(0, Math.round(Number.isFinite(gapPx) ? gapPx : 16));
    let outW: number = Math.max(120, Math.round(Number.isFinite(desiredWidth) ? desiredWidth : 1080));
    const totalGap: number = safeGap * Math.max(0, valid.length - 1);

    // 先估算总高度，超过上限则按比例缩窄宽度防止内存过高
    let estContentH: number = 0;
    for (let i = 0; i < valid.length; i++) {
      estContentH += Math.max(1, Math.round((valid[i].height * outW) / valid[i].width));
    }
    if (estContentH + totalGap > LongImageStitcher.MAX_TOTAL_HEIGHT) {
      const availH: number = Math.max(400, LongImageStitcher.MAX_TOTAL_HEIGHT - totalGap);
      outW = Math.max(240, Math.floor((outW * availH) / estContentH));
    }

    const scaledHeights: number[] = [];
    let totalH: number = totalGap;
    for (let i = 0; i < valid.length; i++) {
      const sh: number = Math.max(1, Math.round((valid[i].height * outW) / valid[i].width));
      scaledHeights.push(sh);
      totalH += sh;
    }

    const out: Uint8ClampedArray = new Uint8ClampedArray(outW * totalH * 4);
    // 填充浅灰分隔底色 #ECEFF4
    for (let i = 0; i < out.length; i += 4) {
      out[i] = 236;
      out[i + 1] = 239;
      out[i + 2] = 244;
      out[i + 3] = 255;
    }

    let cursorY: number = 0;
    for (let i = 0; i < valid.length; i++) {
      const src: RgbaImage = valid[i];
      const dstH: number = scaledHeights[i];
      LongImageStitcher.blitBilinear(src, out, outW, cursorY, dstH);
      cursorY += dstH + safeGap;
    }

    return { data: out, width: outW, height: totalH };
  }

  private static blitBilinear(
    src: RgbaImage,
    dst: Uint8ClampedArray,
    dstW: number,
    offsetY: number,
    dstH: number
  ): void {
    const sw: number = src.width;
    const sh: number = src.height;
    const s: Uint8ClampedArray = src.data;
    const scaleX: number = sw > 1 && dstW > 1 ? (sw - 1) / (dstW - 1) : 0;
    const scaleY: number = sh > 1 && dstH > 1 ? (sh - 1) / (dstH - 1) : 0;

    for (let y = 0; y < dstH; y++) {
      const sy: number = y * scaleY;
      const y0: number = Math.floor(sy);
      const y1: number = Math.min(sh - 1, y0 + 1);
      const fy: number = sy - y0;
      const dstRow: number = (offsetY + y) * dstW;

      for (let x = 0; x < dstW; x++) {
        const sx: number = x * scaleX;
        const x0: number = Math.floor(sx);
        const x1: number = Math.min(sw - 1, x0 + 1);
        const fx: number = sx - x0;

        const i00: number = (y0 * sw + x0) * 4;
        const i10: number = (y0 * sw + x1) * 4;
        const i01: number = (y1 * sw + x0) * 4;
        const i11: number = (y1 * sw + x1) * 4;

        const w00: number = (1 - fx) * (1 - fy);
        const w10: number = fx * (1 - fy);
        const w01: number = (1 - fx) * fy;
        const w11: number = fx * fy;

        const dIdx: number = (dstRow + x) * 4;
        dst[dIdx] = ImageProcessor.clampByte(s[i00] * w00 + s[i10] * w10 + s[i01] * w01 + s[i11] * w11);
        dst[dIdx + 1] = ImageProcessor.clampByte(s[i00 + 1] * w00 + s[i10 + 1] * w10 + s[i01 + 1] * w01 + s[i11 + 1] * w11);
        dst[dIdx + 2] = ImageProcessor.clampByte(s[i00 + 2] * w00 + s[i10 + 2] * w10 + s[i01 + 2] * w01 + s[i11 + 2] * w11);
        dst[dIdx + 3] = 255;
      }
    }
  }
}
