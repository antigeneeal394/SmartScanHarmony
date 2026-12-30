import { AppConstants } from '../common/Constants';
import { PdfPageSize } from '../model/ScanModels';

export interface PdfImageInput {
  jpegBytes: Uint8Array;
  width?: number;
  height?: number;
}

export interface PdfBuildOptions {
  title: string;
  pageSize: PdfPageSize;
  marginPt?: number;
  watermarkText?: string;
  includePageNumbers?: boolean;
  author?: string;
}

export interface JpegDimensions {
  width: number;
  height: number;
  components: number;
}

/**
 * Zero-dependency pure-ArkTS PDF 1.4 generator.
 * Embeds JPEG byte streams natively using /Filter /DCTDecode so generated PDFs work
 * offline across all HarmonyOS 5.0+ devices, tablets, emulators, and regions.
 */
export class PdfGenerator {
  /**
   * Parses JPEG SOF markers (SOF0..SOF3, SOF5..SOF7, SOF9..SOF11, SOF13..SOF15)
   * to obtain exact pixel dimensions and color component count.
   */
  public static parseJpegDimensions(data: Uint8Array): JpegDimensions | null {
    if (data.length < 4 || data[0] !== 0xFF || data[1] !== 0xD8) {
      return null;
    }

    let offset: number = 2;
    while (offset + 3 < data.length) {
      if (data[offset] !== 0xFF) {
        offset++;
        continue;
      }
      // Skip fill bytes (0xFF)
      while (offset < data.length && data[offset] === 0xFF) {
        offset++;
      }
      if (offset >= data.length) {
        break;
      }
      const marker: number = data[offset];
      offset++;

      // Standalone markers without length field
      if (marker === 0xD8 || marker === 0xD9 || (marker >= 0xD0 && marker <= 0xD7) || marker === 0x01) {
        continue;
      }
      if (offset + 1 >= data.length) {
        break;
      }
      const segLen: number = (data[offset] << 8) | data[offset + 1];
      if (segLen < 2 || offset + segLen > data.length) {
        break;
      }

      const isSof: boolean =
        (marker >= 0xC0 && marker <= 0xC3) ||
        (marker >= 0xC5 && marker <= 0xC7) ||
        (marker >= 0xC9 && marker <= 0xCB) ||
        (marker >= 0xCD && marker <= 0xCF);

      if (isSof && segLen >= 8) {
        const height: number = (data[offset + 3] << 8) | data[offset + 4];
        const width: number = (data[offset + 5] << 8) | data[offset + 6];
        const components: number = data[offset + 7];
        if (width > 0 && height > 0) {
          return { width, height, components };
        }
      }

      offset += segLen;
    }

    return null;
  }

  /**
   * Builds a complete, standards-compliant PDF 1.4 binary Uint8Array from one or more JPEGs.
   */
  public static buildPdf(images: PdfImageInput[], options: PdfBuildOptions): Uint8Array {
    if (images.length === 0) {
      throw new Error('Cannot generate PDF without at least one image');
    }

    const margin: number = options.marginPt !== undefined ? Math.max(0, options.marginPt) : 18;
    const includePageNumbers: boolean = options.includePageNumbers === true;
    const watermark: string = options.watermarkText ? options.watermarkText.trim() : '';
    const author: string = options.author && options.author.length > 0 ? options.author : 'SmartScan HarmonyOS';

    // Collect PDF objects in order (1-indexed object numbers).
    const objects: Uint8Array[] = [];
    const pushObj = (content: Uint8Array): number => {
      objects.push(content);
      return objects.length;
    };

    // Reserve placeholders for Catalog (1), Pages (2), Info (3), Helvetica Font (4)
    const catalogId: number = pushObj(new Uint8Array(0));
    const pagesId: number = pushObj(new Uint8Array(0));
    const infoId: number = pushObj(PdfGenerator.buildInfoObject(options.title, author));
    const fontId: number = pushObj(
      PdfGenerator.asciiBytes('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>')
    );

    const pageIds: number[] = [];
    const totalPages: number = images.length;

    for (let i = 0; i < totalPages; i++) {
      const item: PdfImageInput = images[i];
      if (!item.jpegBytes || item.jpegBytes.length === 0) {
        throw new Error(`Cannot embed empty JPEG stream at page ${i + 1}`);
      }
      const parsed: JpegDimensions | null = PdfGenerator.parseJpegDimensions(item.jpegBytes);
      const validW: boolean = item.width !== undefined && Number.isFinite(item.width) && item.width > 0;
      const validH: boolean = item.height !== undefined && Number.isFinite(item.height) && item.height > 0;
      const imgW: number = validW ? Math.round(item.width as number) : (parsed ? parsed.width : 1240);
      const imgH: number = validH ? Math.round(item.height as number) : (parsed ? parsed.height : 1754);
      const colorSpace: string = parsed && parsed.components === 1
        ? '/DeviceGray'
        : (parsed && parsed.components === 4 ? '/DeviceCMYK' : '/DeviceRGB');

      const imgHeader: Uint8Array = PdfGenerator.asciiBytes(
        `<< /Type /XObject /Subtype /Image /Width ${imgW} /Height ${imgH} ` +
        `/ColorSpace ${colorSpace} /BitsPerComponent 8 /Filter /DCTDecode ` +
        `/Length ${item.jpegBytes.length} >>\nstream\n`
      );
      const imgFooter: Uint8Array = PdfGenerator.asciiBytes('\nendstream');
      const imgObjId: number = pushObj(PdfGenerator.concatBytes([imgHeader, item.jpegBytes, imgFooter]));

      // Determine page size in PDF points (1 inch = 72 pt)
      let pageW: number = AppConstants.A4_WIDTH_PT;
      let pageH: number = AppConstants.A4_HEIGHT_PT;
      if (options.pageSize === PdfPageSize.LETTER) {
        if (imgW > imgH * 1.15) {
          pageW = AppConstants.LETTER_HEIGHT_PT;
          pageH = AppConstants.LETTER_WIDTH_PT;
        } else {
          pageW = AppConstants.LETTER_WIDTH_PT;
          pageH = AppConstants.LETTER_HEIGHT_PT;
        }
      } else if (options.pageSize === PdfPageSize.FIT_IMAGE) {
        const scaleFit: number = Math.min(AppConstants.A4_WIDTH_PT / imgW, 1.0);
        pageW = Math.max(144, imgW * scaleFit);
        pageH = Math.max(144, imgH * scaleFit);
      } else {
        // Auto-orient A4 for landscape images
        if (imgW > imgH * 1.15) {
          pageW = AppConstants.A4_HEIGHT_PT;
          pageH = AppConstants.A4_WIDTH_PT;
        }
      }

      const effectiveMargin: number = options.pageSize === PdfPageSize.FIT_IMAGE ? 0 : margin;
      const footerReserve: number = includePageNumbers && options.pageSize !== PdfPageSize.FIT_IMAGE ? 16 : 0;
      const availW: number = Math.max(36, pageW - effectiveMargin * 2);
      const availH: number = Math.max(36, pageH - effectiveMargin * 2 - footerReserve);
      const ratio: number = Math.min(availW / imgW, availH / imgH);
      const drawW: number = imgW * ratio;
      const drawH: number = imgH * ratio;
      const offsetX: number = (pageW - drawW) * 0.5;
      const offsetY: number = footerReserve + (pageH - footerReserve - drawH) * 0.5;

      const streamLines: string[] = [];
      streamLines.push('q');
      streamLines.push(`${drawW.toFixed(2)} 0 0 ${drawH.toFixed(2)} ${offsetX.toFixed(2)} ${offsetY.toFixed(2)} cm`);
      streamLines.push('/Im0 Do');
      streamLines.push('Q');

      if (includePageNumbers && options.pageSize !== PdfPageSize.FIT_IMAGE) {
        const label: string = `${i + 1} / ${totalPages}`;
        const approxW: number = label.length * 5.0;
        const tx: number = Math.max(12, (pageW - approxW) * 0.5);
        streamLines.push('q');
        streamLines.push('0.45 0.49 0.54 rg');
        streamLines.push('BT');
        streamLines.push('/F1 9 Tf');
        streamLines.push(`1 0 0 1 ${tx.toFixed(2)} 14.00 Tm`);
        streamLines.push(`(${PdfGenerator.escapePdfAscii(label)}) Tj`);
        streamLines.push('ET');
        streamLines.push('Q');
      }

      if (watermark.length > 0 && PdfGenerator.isAsciiPrintable(watermark)) {
        const wmEscaped: string = PdfGenerator.escapePdfAscii(watermark);
        const cx: number = pageW * 0.22;
        const cy: number = pageH * 0.36;
        // 30-degree rotated subtle watermark across page center.
        streamLines.push('q');
        streamLines.push('0.78 0.80 0.82 rg');
        streamLines.push('BT');
        streamLines.push('/F1 28 Tf');
        streamLines.push(`0.866 0.500 -0.500 0.866 ${cx.toFixed(2)} ${cy.toFixed(2)} Tm`);
        streamLines.push(`(${wmEscaped}) Tj`);
        streamLines.push('ET');
        streamLines.push('Q');
      }

      const contentBytes: Uint8Array = PdfGenerator.asciiBytes(streamLines.join('\n'));
      const contentObjId: number = pushObj(
        PdfGenerator.concatBytes([
          PdfGenerator.asciiBytes(`<< /Length ${contentBytes.length} >>\nstream\n`),
          contentBytes,
          PdfGenerator.asciiBytes('\nendstream')
        ])
      );

      const pageDict: string =
        `<< /Type /Page /Parent ${pagesId} 0 R ` +
        `/MediaBox [0 0 ${pageW.toFixed(2)} ${pageH.toFixed(2)}] ` +
        `/Resources << /XObject << /Im0 ${imgObjId} 0 R >> /Font << /F1 ${fontId} 0 R >> >> ` +
        `/Contents ${contentObjId} 0 R >>`;
      pageIds.push(pushObj(PdfGenerator.asciiBytes(pageDict)));
    }

    const kidsList: string = pageIds.map((id: number): string => `${id} 0 R`).join(' ');
    objects[catalogId - 1] = PdfGenerator.asciiBytes(`<< /Type /Catalog /Pages ${pagesId} 0 R >>`);
    objects[pagesId - 1] = PdfGenerator.asciiBytes(
      `<< /Type /Pages /Kids [${kidsList}] /Count ${pageIds.length} >>`
    );

    // Assemble file with binary header comment and exact xref byte offsets.
    const chunks: Uint8Array[] = [];
    const offsets: number[] = [];
    let cursor: number = 0;

    const append = (bytes: Uint8Array): void => {
      chunks.push(bytes);
      cursor += bytes.length;
    };

    const header: Uint8Array = new Uint8Array([
      0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34, 0x0A, // %PDF-1.4\n
      0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A                    // binary marker
    ]);
    append(header);

    for (let i = 0; i < objects.length; i++) {
      offsets.push(cursor);
      append(PdfGenerator.asciiBytes(`${i + 1} 0 obj\n`));
      append(objects[i]);
      append(PdfGenerator.asciiBytes('\nendobj\n'));
    }

    const xrefOffset: number = cursor;
    const xrefLines: string[] = [];
    xrefLines.push('xref');
    xrefLines.push(`0 ${objects.length + 1}`);
    xrefLines.push('0000000000 65535 f ');
    for (let i = 0; i < offsets.length; i++) {
      const padded: string = offsets[i].toString().padStart(10, '0');
      xrefLines.push(`${padded} 00000 n `);
    }
    xrefLines.push('trailer');
    xrefLines.push(`<< /Size ${objects.length + 1} /Root ${catalogId} 0 R /Info ${infoId} 0 R >>`);
    xrefLines.push('startxref');
    xrefLines.push(`${xrefOffset}`);
    xrefLines.push('%%EOF\n');

    append(PdfGenerator.asciiBytes(xrefLines.join('\n')));
    return PdfGenerator.concatBytes(chunks);
  }

  private static buildInfoObject(title: string, author: string): Uint8Array {
    const titleHex: string = PdfGenerator.toUtf16BeHex(title);
    const authorHex: string = PdfGenerator.toUtf16BeHex(author);
    const creatorHex: string = PdfGenerator.toUtf16BeHex('智能扫描王 SmartScan');
    const now: Date = new Date();
    const dateStr: string =
      `D:${now.getUTCFullYear()}` +
      `${(now.getUTCMonth() + 1).toString().padStart(2, '0')}` +
      `${now.getUTCDate().toString().padStart(2, '0')}` +
      `${now.getUTCHours().toString().padStart(2, '0')}` +
      `${now.getUTCMinutes().toString().padStart(2, '0')}` +
      `${now.getUTCSeconds().toString().padStart(2, '0')}Z`;
    return PdfGenerator.asciiBytes(
      `<< /Title <${titleHex}> /Author <${authorHex}> /Creator <${creatorHex}> ` +
      `/Producer <${creatorHex}> /CreationDate (${dateStr}) >>`
    );
  }

  private static toUtf16BeHex(text: string): string {
    let hex: string = 'FEFF';
    for (let i = 0; i < text.length; i++) {
      const code: number = text.charCodeAt(i);
      hex += code.toString(16).toUpperCase().padStart(4, '0');
    }
    return hex;
  }

  private static isAsciiPrintable(text: string): boolean {
    for (let i = 0; i < text.length; i++) {
      const code: number = text.charCodeAt(i);
      if (code < 0x20 || code > 0x7E) {
        return false;
      }
    }
    return true;
  }

  private static escapePdfAscii(text: string): string {
    return text.replace(/\\/g, '\\\\').replace(/\(/g, '\\(').replace(/\)/g, '\\)');
  }

  private static asciiBytes(text: string): Uint8Array {
    const out: Uint8Array = new Uint8Array(text.length);
    for (let i = 0; i < text.length; i++) {
      out[i] = text.charCodeAt(i) & 0x7F;
    }
    return out;
  }

  private static concatBytes(parts: Uint8Array[]): Uint8Array {
    let total: number = 0;
    for (let i = 0; i < parts.length; i++) {
      total += parts[i].length;
    }
    const merged: Uint8Array = new Uint8Array(total);
    let offset: number = 0;
    for (let i = 0; i < parts.length; i++) {
      merged.set(parts[i], offset);
      offset += parts[i].length;
    }
    return merged;
  }
}
