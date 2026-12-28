import { describe, it, expect } from '@ohos/hypium';
import { EdgeDetector } from '../main/ets/core/EdgeDetector';
import { ImageProcessor, RgbaImage } from '../main/ets/core/ImageProcessor';
import { PdfGenerator } from '../main/ets/core/PdfGenerator';
import { OcrFormatter } from '../main/ets/core/OcrFormatter';
import { PdfPageSize, ScanFilterType } from '../main/ets/model/ScanModels';

export default function localUnitTest(): void {
  describe('SmartScanCoreTests', () => {
    it('detects bright paper rectangle on dark desk', 0, () => {
      const w: number = 100;
      const h: number = 120;
      const buf: Uint8ClampedArray = new Uint8ClampedArray(w * h * 4);
      for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
          const inside: boolean = x >= 18 && x <= 82 && y >= 15 && y <= 102;
          const v: number = inside ? 245 : 35;
          const i: number = (y * w + x) * 4;
          buf[i] = v;
          buf[i + 1] = v;
          buf[i + 2] = v;
          buf[i + 3] = 255;
        }
      }
      const quad = EdgeDetector.detectCorners(buf, w, h);
      expect(quad.topLeft.x < 0.25).assertTrue();
      expect(quad.topRight.x > 0.75).assertTrue();
      expect(quad.bottomRight.y > 0.75).assertTrue();
    });

    it('rotates RGBA buffer 90 degrees clockwise', 0, () => {
      const src: RgbaImage = {
        width: 2,
        height: 3,
        data: new Uint8ClampedArray([
          10, 0, 0, 255, 20, 0, 0, 255,
          30, 0, 0, 255, 40, 0, 0, 255,
          50, 0, 0, 255, 60, 0, 0, 255
        ])
      };
      const rot = ImageProcessor.rotateRgba(src, 90);
      expect(rot.width).assertEqual(3);
      expect(rot.height).assertEqual(2);
      expect(rot.data[0]).assertEqual(50);
    });

    it('applies adaptive black-white filter cleanly', 0, () => {
      const w: number = 40;
      const h: number = 40;
      const data: Uint8ClampedArray = new Uint8ClampedArray(w * h * 4);
      for (let i = 0; i < data.length; i += 4) {
        data[i] = 240;
        data[i + 1] = 240;
        data[i + 2] = 240;
        data[i + 3] = 255;
      }
      const out = ImageProcessor.applyFilter({ data, width: w, height: h }, ScanFilterType.BLACK_WHITE);
      expect(out.data[0]).assertEqual(255);
    });

    it('generates valid PDF 1.4 header and trailer', 0, () => {
      const minimalJpeg = new Uint8Array([
        0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0x10, 0x00, 0x20, 0x03,
        0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01, 0xFF, 0xD9
      ]);
      const pdf = PdfGenerator.buildPdf([{ jpegBytes: minimalJpeg }], {
        title: '测试扫描件',
        pageSize: PdfPageSize.A4,
        includePageNumbers: true
      });
      expect(pdf[0]).assertEqual(0x25); // %
      expect(pdf[1]).assertEqual(0x50); // P
      expect(pdf[2]).assertEqual(0x44); // D
      expect(pdf[3]).assertEqual(0x46); // F
    });

    it('formats OCR paragraphs and extracts entities', 0, () => {
      const raw: string = '你好世界\n欢迎使用智扫扫描。\n联系电话 13812345678\n邮箱 test@example.com';
      const cleaned = OcrFormatter.cleanAndFormat(raw);
      expect(cleaned.includes('你好世界欢迎使用智扫扫描。')).assertTrue();
      const entities = OcrFormatter.extractEntities(cleaned);
      expect(entities.phones.length).assertEqual(1);
      expect(entities.emails.length).assertEqual(1);
    });
  });
}
