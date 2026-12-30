export interface OcrStats {
  charCount: number;
  lineCount: number;
  nonSpaceCharCount: number;
  cjkCount: number;
}

export interface ExtractedEntities {
  phones: string[];
  emails: string[];
  urls: string[];
  dates: string[];
  amounts: string[];
}

/**
 * Cleans and structures raw OCR text extracted by @kit.CoreVisionKit textRecognition.
 * Preserves structured key-value rows, legal clause headers, and table columns while
 * removing stray OCR spaces between Chinese characters and extracting actionable entities.
 */
export class OcrFormatter {
  public static cleanAndFormat(rawText: string): string {
    if (!rawText || rawText.trim().length === 0) {
      return '';
    }
    const normalized: string = rawText.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const rawLines: string[] = normalized.split('\n');
    const merged: string[] = [];
    let buffer: string = '';

    for (let i = 0; i < rawLines.length; i++) {
      const line: string = OcrFormatter.cleanOcrLine(rawLines[i]);
      if (line.length === 0) {
        if (buffer.length > 0) {
          merged.push(buffer);
          buffer = '';
        }
        continue;
      }

      if (buffer.length === 0) {
        buffer = line;
        continue;
      }

      // Preserve line breaks after sentence terminators, key-value fields, clause headings, bullets, or tables.
      const prevEndedSentence: boolean = /[。！？.!?;；:：]$/.test(buffer);
      const prevIsKeyValue: boolean = OcrFormatter.isStructuredKeyValueLine(buffer);
      const prevIsTableRow: boolean = /\t|\s{3,}/.test(buffer);
      const currIsBullet: boolean = /^([•\-*·▪■]|(\d+(?:\.\d+)*[.、)）])|(第[一二三四五六七八九十百千0-9]+[条章节款])|(（[一二三四五六七八九十0-9]+）))/.test(line);
      const currIsKeyValue: boolean = OcrFormatter.isStructuredKeyValueLine(line);
      const currIsTableRow: boolean = /\t|\s{3,}/.test(line);

      if (prevEndedSentence || prevIsKeyValue || prevIsTableRow || currIsBullet || currIsKeyValue || currIsTableRow) {
        merged.push(buffer);
        buffer = line;
      } else {
        const lastChar: string = buffer.charAt(buffer.length - 1);
        const firstChar: string = line.charAt(0);
        const joinNoSpace: boolean = OcrFormatter.isCjk(lastChar) || OcrFormatter.isCjk(firstChar);
        buffer = joinNoSpace ? `${buffer}${line}` : `${buffer} ${line}`;
      }
    }

    if (buffer.length > 0) {
      merged.push(buffer);
    }
    return merged.join('\n\n');
  }

  /** Collapses stray OCR single-spaces between adjacent CJK characters while keeping English word spaces and multi-space table columns. */
  private static cleanOcrLine(rawLine: string): string {
    const trimmed: string = rawLine.trim();
    if (trimmed.length === 0) {
      return '';
    }
    let out: string = '';
    for (let i = 0; i < trimmed.length; i++) {
      const ch: string = trimmed.charAt(i);
      if (ch === ' ' && i > 0 && i + 1 < trimmed.length) {
        const prev: string = trimmed.charAt(i - 1);
        const next: string = trimmed.charAt(i + 1);
        // Only remove a single stray space strictly between two CJK ideographs (preserve 2+ spaces for column separation).
        if (OcrFormatter.isCjkIdeograph(prev) && OcrFormatter.isCjkIdeograph(next)) {
          continue;
        }
      }
      out += ch;
    }
    return out;
  }

  private static isStructuredKeyValueLine(line: string): boolean {
    // Matches forms/contracts/invoices such as "甲方（出租方）：xxx", "发票号码：xxx", "日期: 2026-12-20"
    return /^[^\s:：]{2,14}[（(]?[^\s:：]{0,8}[）)]?[:：]\s*\S+/.test(line);
  }

  public static computeStats(text: string): OcrStats {
    if (!text) {
      return { charCount: 0, lineCount: 0, nonSpaceCharCount: 0, cjkCount: 0 };
    }
    const lines: string[] = text.split('\n').filter((line: string): boolean => line.trim().length > 0);
    let nonSpace: number = 0;
    let cjk: number = 0;
    for (let i = 0; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (!/\s/.test(ch)) {
        nonSpace++;
      }
      if (OcrFormatter.isCjk(ch)) {
        cjk++;
      }
    }
    return {
      charCount: text.length,
      lineCount: lines.length,
      nonSpaceCharCount: nonSpace,
      cjkCount: cjk
    };
  }

  public static extractEntities(text: string): ExtractedEntities {
    const phones: string[] = OcrFormatter.uniqueMatches(
      text,
      /(?:(?:\+86|\b86)[\-\s]?|\b)1[3-9]\d(?:[\-\s]?\d{4}){2}(?!\d)|\b\d{3,4}-\d{7,8}(?!\d)/g
    );
    const emails: string[] = OcrFormatter.uniqueMatches(
      text,
      /[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}/g
    );
    const urls: string[] = OcrFormatter.uniqueMatches(
      text,
      /https?:\/\/[^\s，。；、）)]+/g
    );
    const dates: string[] = OcrFormatter.uniqueMatches(
      text,
      /\b\d{4}(?:年\d{1,2}月\d{1,2}日?|[.\-/]\d{1,2}[.\-/]\d{1,2})(?!\d)/g
    );
    const amounts: string[] = OcrFormatter.uniqueMatches(
      text,
      /(?:[¥￥$]\s*\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?|(?:[¥￥$]\s*\d+(?:\.\d{1,2})?)|(?:\b\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?\s*(?:万元|元|美元|RMB|CNY)))/g
    );
    return { phones, emails, urls, dates, amounts };
  }

  public static toMarkdown(title: string, pagesOcr: string[]): string {
    const parts: string[] = [`# ${title}`, ''];
    for (let i = 0; i < pagesOcr.length; i++) {
      parts.push(`## 第 ${i + 1} 页`);
      parts.push('');
      const body: string = pagesOcr[i].trim();
      parts.push(body.length > 0 ? body : '（本页暂无识别文本）');
      parts.push('');
    }
    return parts.join('\n');
  }

  /**
   * 从 OCR 识别文本中自动提取适合作为文档标题的简洁短句（对标 Adobe Scan / Filex AI 智能命名）。
   * 过滤页码、纯日期/纯数字与符号噪点，清理文件非法字符。
   */
  public static suggestTitle(text: string, maxLen: number = 24): string {
    if (!text || text.trim().length === 0) {
      return '';
    }
    const normalized: string = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const lines: string[] = normalized.split('\n');
    const candidates: string[] = [];

    for (let i = 0; i < lines.length && candidates.length < 6; i++) {
      let line: string = lines[i].trim();
      if (line.length === 0) {
        continue;
      }
      // 去掉常见前缀序号 / 项目符号（如 "## 1. 标题"）
      line = line.replace(/^[#•·*\-—_=\s]+/, '').replace(/^\d+[.、)）]\s*/, '').trim();
      // 去掉文件名非法字符与多余空格
      line = line.replace(/[\\/:*?"<>|]/g, ' ').replace(/\s+/g, ' ').trim();
      // 去掉首尾标点
      line = line.replace(/^[，。；：、？！,!?;:.\-—]+|[，。；：、？！,!?;:.\-—]+$/g, '').trim();
      if (line.length < 2) {
        continue;
      }
      // 跳过纯页码（第1页 / Page 1 / 1/3 / - 2 -）
      if (/^(第\s*\d+\s*页|page\s*\d+|\d+\s*[/\-]\s*\d+)$/i.test(line)) {
        continue;
      }
      // 跳过纯数字、纯日期或纯符号行
      if (/^[\d\s\-/.:年月日]+$/.test(line)) {
        continue;
      }
      candidates.push(line);
    }

    if (candidates.length === 0) {
      return '';
    }

    // 优先选取前 4 条中长度适中（<= 30 字）的标题行，否则回退首条有效文本
    let chosen: string = candidates[0];
    const limitCheck: number = Math.min(4, candidates.length);
    for (let i = 0; i < limitCheck; i++) {
      const c: string = candidates[i];
      if (c.length >= 3 && c.length <= 30) {
        chosen = c;
        break;
      }
    }

    if (chosen.length > maxLen) {
      chosen = chosen.substring(0, maxLen).trim();
    }
    return chosen;
  }

  private static uniqueMatches(text: string, regex: RegExp): string[] {
    const seen: Set<string> = new Set<string>();
    const results: string[] = [];
    const matches: RegExpMatchArray | null = text.match(regex);
    if (!matches) {
      return results;
    }
    for (let i = 0; i < matches.length; i++) {
      const val: string = matches[i].trim();
      if (val.length > 0 && !seen.has(val)) {
        seen.add(val);
        results.push(val);
      }
    }
    return results;
  }

  private static isCjkIdeograph(ch: string): boolean {
    if (ch.length === 0) {
      return false;
    }
    const code: number = ch.charCodeAt(0);
    return code >= 0x4E00 && code <= 0x9FFF;
  }

  private static isCjk(ch: string): boolean {
    if (ch.length === 0) {
      return false;
    }
    const code: number = ch.charCodeAt(0);
    return (
      (code >= 0x4E00 && code <= 0x9FFF) ||
      (code >= 0x3000 && code <= 0x303F) ||
      (code >= 0xFF00 && code <= 0xFFEF) ||
      (code >= 0x3040 && code <= 0x30FF)
    );
  }
}
