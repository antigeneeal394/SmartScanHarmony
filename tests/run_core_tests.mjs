import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const PROJECT_ROOT = path.resolve(__dirname, '..');
const ETS_ROOT = path.join(PROJECT_ROOT, 'entry', 'src', 'main', 'ets');
const OUT_DIR = path.join(__dirname, 'out');

fs.rmSync(OUT_DIR, { recursive: true, force: true });
fs.mkdirSync(OUT_DIR, { recursive: true });

// Copy pure-ArkTS modules into a temp TS folder rewriting .ets -> .ts and removing ArkTS extensionless import friction.
const filesToCompile = [
  'common/Constants.ets',
  'model/ScanModels.ets',
  'core/EdgeDetector.ets',
  'core/ImageProcessor.ets',
  'core/PdfGenerator.ets',
  'core/IdCardComposer.ets',
  'core/OcrFormatter.ets',
  'core/PageAnnotator.ets',
  'core/BookSplitter.ets',
  'core/LongImageStitcher.ets'
];

const tsSrcDir = path.join(OUT_DIR, 'src');
for (const rel of filesToCompile) {
  const srcPath = path.join(ETS_ROOT, rel);
  const dstPath = path.join(tsSrcDir, rel.replace(/\.ets$/, '.ts'));
  fs.mkdirSync(path.dirname(dstPath), { recursive: true });
  const content = fs.readFileSync(srcPath, 'utf8');
  fs.writeFileSync(dstPath, content, 'utf8');
}

// Compile with strict TypeScript using npm/npx tsc (or local node module if available)
const tsconfigPath = path.join(OUT_DIR, 'tsconfig.json');
fs.writeFileSync(
  tsconfigPath,
  JSON.stringify(
    {
      compilerOptions: {
        target: 'ES2022',
        module: 'CommonJS',
        strict: true,
        noImplicitAny: true,
        esModuleInterop: true,
        skipLibCheck: true,
        outDir: path.join(OUT_DIR, 'dist'),
        rootDir: tsSrcDir
      },
      include: ['src/**/*.ts']
    },
    null,
    2
  )
);

console.log('1) Strict TypeScript compilation check on pure-ArkTS core engines...');
execFileSync('npx', ['--yes', '-p', 'typescript@5.6.3', 'tsc', '-p', tsconfigPath], { stdio: 'inherit' });

const { EdgeDetector } = await import(path.join(OUT_DIR, 'dist/core/EdgeDetector.js'));
const { ImageProcessor } = await import(path.join(OUT_DIR, 'dist/core/ImageProcessor.js'));
const { PdfGenerator } = await import(path.join(OUT_DIR, 'dist/core/PdfGenerator.js'));
const { IdCardComposer } = await import(path.join(OUT_DIR, 'dist/core/IdCardComposer.js'));
const { OcrFormatter } = await import(path.join(OUT_DIR, 'dist/core/OcrFormatter.js'));
const { BrushToolType, PageAnnotator } = await import(path.join(OUT_DIR, 'dist/core/PageAnnotator.js'));
const { BookSplitter } = await import(path.join(OUT_DIR, 'dist/core/BookSplitter.js'));
const { LongImageStitcher } = await import(path.join(OUT_DIR, 'dist/core/LongImageStitcher.js'));
const { PdfPageSize, ScanFilterType, createDefaultTune } = await import(path.join(OUT_DIR, 'dist/model/ScanModels.js'));

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
  console.log(`   PASS: ${name}`);
}

console.log('2) Running unit tests on compiled ArkTS core engines...');

test('EdgeDetector detects bright tilted paper on dark background', () => {
  const w = 160;
  const h = 200;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      // Tilted paper quad around center
      const inside = x >= 26 + y * 0.04 && x <= 134 - (h - y) * 0.03 && y >= 24 && y <= 176;
      const v = inside ? 242 : 42;
      const i = (y * w + x) * 4;
      data[i] = v;
      data[i + 1] = v;
      data[i + 2] = v;
      data[i + 3] = 255;
    }
  }
  const q = EdgeDetector.detectCorners(data, w, h);
  assert.ok(q.topLeft.x > 0.1 && q.topLeft.x < 0.25, `TL.x=${q.topLeft.x}`);
  assert.ok(q.topRight.x > 0.72 && q.topRight.x < 0.9, `TR.x=${q.topRight.x}`);
  assert.ok(q.bottomRight.y > 0.8 && q.bottomRight.y < 0.95, `BR.y=${q.bottomRight.y}`);
  assert.ok(EdgeDetector.isReasonableQuad(q));
});

test('EdgeDetector sorts unordered corners clockwise starting from TL', () => {
  const sorted = EdgeDetector.sortAndClampCorners({
    topLeft: { x: 0.9, y: 0.9 },
    topRight: { x: 0.1, y: 0.85 },
    bottomRight: { x: 0.12, y: 0.08 },
    bottomLeft: { x: 0.88, y: 0.12 }
  });
  assert.ok(sorted.topLeft.x < 0.2 && sorted.topLeft.y < 0.2);
  assert.ok(sorted.topRight.x > 0.8 && sorted.topRight.y < 0.2);
  assert.ok(sorted.bottomRight.x > 0.8 && sorted.bottomRight.y > 0.8);
  assert.ok(sorted.bottomLeft.x < 0.2 && sorted.bottomLeft.y > 0.8);
});

test('ImageProcessor homography warp straightens trapezoid into flat rectangle', () => {
  const w = 120;
  const h = 120;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      // Distinct marker colors inside trapezoid
      const t = (x - 20) / 80;
      data[i] = t < 0.5 ? 20 : 230;
      data[i + 1] = y < 60 ? 180 : 40;
      data[i + 2] = 100;
      data[i + 3] = 255;
    }
  }
  const warped = ImageProcessor.warpPerspective(
    { data, width: w, height: h },
    {
      topLeft: { x: 0.25, y: 0.15 },
      topRight: { x: 0.75, y: 0.15 },
      bottomRight: { x: 0.9, y: 0.85 },
      bottomLeft: { x: 0.1, y: 0.85 }
    },
    100
  );
  assert.ok(warped.width > 50 && warped.height > 50);
  // Top-left corner pixel should be dark red, high green
  assert.ok(warped.data[0] < 60 && warped.data[1] > 140);
  // Bottom-right corner pixel should be high red, low green
  const br = ((warped.height - 1) * warped.width + (warped.width - 1)) * 4;
  assert.ok(warped.data[br] > 190 && warped.data[br + 1] < 80);
});

test('ImageProcessor rotates 90, 180, 270 degrees accurately', () => {
  const src = {
    width: 2,
    height: 3,
    data: new Uint8ClampedArray([
      1, 0, 0, 255, 2, 0, 0, 255,
      3, 0, 0, 255, 4, 0, 0, 255,
      5, 0, 0, 255, 6, 0, 0, 255
    ])
  };
  const r90 = ImageProcessor.rotateRgba(src, 90);
  assert.equal(r90.width, 3);
  assert.equal(r90.height, 2);
  assert.equal(r90.data[0], 5);
  assert.equal(r90.data[4], 3);
  assert.equal(r90.data[8], 1);

  const r360 = ImageProcessor.rotateRgba(ImageProcessor.rotateRgba(r90, 180), 90);
  assert.deepEqual(Array.from(r360.data), Array.from(src.data));
});

test('ImageProcessor runs all 6 scan filters with dark-ink preservation under shadow', () => {
  const w = 80;
  const h = 80;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      // Simulate left-to-right shadow gradient on white paper + dark ink stroke at x=20..22 & x=60..62
      const paper = 110 + Math.round((x / w) * 130);
      const isInk = (x >= 20 && x <= 22 && y >= 15 && y <= 65) || (x >= 60 && x <= 62 && y >= 15 && y <= 65);
      const v = isInk ? Math.max(10, paper - 95) : paper;
      const i = (y * w + x) * 4;
      data[i] = v;
      data[i + 1] = v;
      data[i + 2] = v;
      data[i + 3] = 255;
    }
  }
  const src = { data, width: w, height: h };
  for (const f of Object.values(ScanFilterType)) {
    const out = ImageProcessor.applyFilter(src, f);
    assert.equal(out.width, w);
    assert.equal(out.height, h);
    assert.equal(out.data.length, data.length);
  }
  // Adaptive B&W must detect dark ink both in the shadowed left side and bright right side
  const bw = ImageProcessor.applyFilter(src, ScanFilterType.BLACK_WHITE);
  const leftInk = bw.data[(40 * w + 21) * 4];
  const leftPaper = bw.data[(40 * w + 10) * 4];
  const rightInk = bw.data[(40 * w + 61) * 4];
  const rightPaper = bw.data[(40 * w + 70) * 4];
  assert.equal(leftInk, 18);
  assert.equal(leftPaper, 255);
  assert.equal(rightInk, 18);
  assert.equal(rightPaper, 255);

  // De-shadow must brighten left shadowed paper close to white
  const ds = ImageProcessor.applyFilter(src, ScanFilterType.DE_SHADOW);
  const dsLeftPaper = ds.data[(40 * w + 10) * 4];
  assert.ok(dsLeftPaper > 220, `expected brightened left paper > 220, got ${dsLeftPaper}`);
});

test('IdCardComposer produces accurate A4 aspect sheet with security hatch', () => {
  const card = {
    width: 100,
    height: 63,
    data: new Uint8ClampedArray(100 * 63 * 4).fill(200)
  };
  const sheet = IdCardComposer.composeA4(card, card, 420, true);
  assert.equal(sheet.width, 420);
  assert.equal(sheet.height, 594);
  // Corners of A4 sheet remain pure white
  assert.equal(sheet.data[0], 255);
  assert.equal(sheet.data[1], 255);
  assert.equal(sheet.data[2], 255);
});

test('PdfGenerator parses JPEG dimensions and emits valid multi-page PDF 1.4 with xref', () => {
  // Synthetic minimal JPEG with SOF0 marker specifying 800x1200 RGB (3 components)
  const makeFakeJpeg = (w, h, comps) => new Uint8Array([
    0xFF, 0xD8,
    0xFF, 0xC0, 0x00, 0x11, 0x08,
    (h >> 8) & 0xFF, h & 0xFF,
    (w >> 8) & 0xFF, w & 0xFF,
    comps,
    0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01,
    0xFF, 0xD9
  ]);

  const portrait = makeFakeJpeg(800, 1200, 3);
  const landscape = makeFakeJpeg(1600, 900, 1);

  const dim1 = PdfGenerator.parseJpegDimensions(portrait);
  assert.deepEqual(dim1, { width: 800, height: 1200, components: 3 });

  const dim2 = PdfGenerator.parseJpegDimensions(landscape);
  assert.deepEqual(dim2, { width: 1600, height: 900, components: 1 });

  const pdfBytes = PdfGenerator.buildPdf(
    [{ jpegBytes: portrait }, { jpegBytes: landscape }],
    {
      title: '合同扫描件',
      pageSize: PdfPageSize.A4,
      includePageNumbers: true,
      watermarkText: 'CONFIDENTIAL'
    }
  );
  const pdfText = Buffer.from(pdfBytes).toString('latin1');
  assert.ok(pdfText.startsWith('%PDF-1.4\n'));
  assert.ok(pdfText.includes('/Count 2'));
  assert.ok(pdfText.includes('/Width 800 /Height 1200 /ColorSpace /DeviceRGB'));
  assert.ok(pdfText.includes('/Width 1600 /Height 900 /ColorSpace /DeviceGray'));
  // Auto-orientation check: page 1 portrait (595.28 x 841.89), page 2 landscape (841.89 x 595.28)
  assert.ok(pdfText.includes('/MediaBox [0 0 595.28 841.89]'));
  assert.ok(pdfText.includes('/MediaBox [0 0 841.89 595.28]'));
  assert.ok(pdfText.includes('(CONFIDENTIAL) Tj'));
  assert.ok(pdfText.includes('(1 / 2) Tj'));
  assert.ok(pdfText.includes('(2 / 2) Tj'));
  assert.ok(pdfText.includes('%%EOF'));

  // Verify every single xref entry points accurately to "N 0 obj\n"
  const xrefIdx = pdfText.indexOf('xref\n');
  const startxrefMatch = pdfText.match(/startxref\n(\d+)\n%%EOF/);
  assert.ok(startxrefMatch, 'Missing startxref');
  assert.equal(Number(startxrefMatch[1]), xrefIdx, 'startxref offset mismatch');

  const xrefBlock = pdfText.slice(xrefIdx).split('\n');
  const count = Number(xrefBlock[1].split(' ')[1]);
  assert.equal(count, 11); // 0 free + 4 fixed + 2 pages * 3 objects each = 11
  for (let objNum = 1; objNum < count; objNum++) {
    const entryLine = xrefBlock[2 + objNum];
    const offset = Number(entryLine.slice(0, 10));
    const slice = pdfText.slice(offset, offset + 12);
    assert.ok(slice.startsWith(`${objNum} 0 obj\n`), `Object ${objNum} offset ${offset} pointed to ${JSON.stringify(slice)}`);
  }
});

test('OcrFormatter merges wrapped lines, counts CJK, extracts entities, exports Markdown', () => {
  const raw = '第一行中文\n接着第二行中文。\n1. 联系手机 13800138000\n2. 邮箱 hi@smartscan.cn\n3. 日期 2026年12月28日\nhttps://developer.huawei.com/doc';
  const cleaned = OcrFormatter.cleanAndFormat(raw);
  assert.ok(cleaned.includes('第一行中文接着第二行中文。'));
  const stats = OcrFormatter.computeStats(cleaned);
  assert.ok(stats.cjkCount >= 10);
  const ent = OcrFormatter.extractEntities(cleaned);
  assert.deepEqual(ent.phones, ['13800138000']);
  assert.deepEqual(ent.emails, ['hi@smartscan.cn']);
  assert.deepEqual(ent.dates, ['2026年12月28日']);
  assert.deepEqual(ent.urls, ['https://developer.huawei.com/doc']);
  const md = OcrFormatter.toMarkdown('会议纪要', [cleaned, '']);
  assert.ok(md.includes('# 会议纪要'));
  assert.ok(md.includes('## 第 2 页'));
});

test('OcrFormatter.suggestTitle skips page numbers/dates and cleans illegal filename characters', () => {
  const raw = '第 1 页\n2026-12-28\n1. 房屋租赁合同（2026版）: 甲方/乙方？\n详细条款正文内容很长很长...';
  const title = OcrFormatter.suggestTitle(raw, 24);
  assert.equal(title, '房屋租赁合同（2026版） 甲方 乙方');
  assert.equal(OcrFormatter.suggestTitle('Page 2\n2026/01/02\n   '), '');
});

test('ImageProcessor.adjustBrightnessContrast is zero-copy at (0,0) and shifts luminance/contrast accurately', () => {
  const w = 10;
  const h = 10;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let i = 0; i < w * h; i++) {
    const v = i % 2 === 0 ? 90 : 170;
    data[i * 4] = v;
    data[i * 4 + 1] = v;
    data[i * 4 + 2] = v;
    data[i * 4 + 3] = 255;
  }
  const src = { data, width: w, height: h };
  assert.equal(ImageProcessor.adjustBrightnessContrast(src, 0, 0), src);

  const brighter = ImageProcessor.adjustBrightnessContrast(src, 25, 0);
  assert.ok(brighter.data[0] > 90 + 30 && brighter.data[4] > 170 + 30);

  const higherContrast = ImageProcessor.adjustBrightnessContrast(src, 0, 30);
  assert.ok(higherContrast.data[0] < 90, `dark pixel should darken: ${higherContrast.data[0]}`);
  assert.ok(higherContrast.data[4] > 170, `light pixel should brighten: ${higherContrast.data[4]}`);
});

test('PageAnnotator renders cleanup erase (paper color), permanent mosaic, and handwritten signature', () => {
  const w = 120;
  const h = 120;
  const data = new Uint8ClampedArray(w * h * 4);
  // Warm cream paper (240, 232, 214) with a dark stain at top-left (20..36) and checkerboard text at bottom-left
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const idx = (y * w + x) * 4;
      if (x >= 22 && x <= 34 && y >= 22 && y <= 34) {
        data[idx] = 20;
        data[idx + 1] = 20;
        data[idx + 2] = 20;
      } else if (x >= 16 && x <= 48 && y >= 76 && y <= 104) {
        const dark = ((x + y) % 2) === 0;
        data[idx] = dark ? 10 : 250;
        data[idx + 1] = dark ? 10 : 250;
        data[idx + 2] = dark ? 10 : 250;
      } else {
        data[idx] = 240;
        data[idx + 1] = 232;
        data[idx + 2] = 214;
      }
      data[idx + 3] = 255;
    }
  }
  assert.deepEqual(PageAnnotator.parseHexColor('#1D4ED8'), [29, 78, 216]);
  assert.deepEqual(PageAnnotator.parseHexColor('bad'), [17, 24, 39]);

  const out = PageAnnotator.applyAnnotations(
    { data, width: w, height: h },
    [
      // Erase stain at (28/120, 28/120)
      { tool: BrushToolType.ERASE_CLEANUP, points: [{ x: 28 / 120, y: 28 / 120 }], radiusRatio: 0.08 },
      // Mosaic checkerboard at (32/120, 90/120)
      { tool: BrushToolType.MOSAIC, points: [{ x: 24 / 120, y: 90 / 120 }, { x: 40 / 120, y: 90 / 120 }], radiusRatio: 0.08 }
    ],
    [
      // Blue signature at right side (center 0.78, 0.50)
      {
        strokes: [{ points: [{ x: 0.05, y: 0.5 }, { x: 0.95, y: 0.5 }] }],
        centerX: 0.78,
        centerY: 0.5,
        widthRatio: 0.3,
        aspectRatio: 2.0,
        r: 29,
        g: 78,
        b: 216,
        strokeWidthRatio: 0.14
      }
    ]
  );

  // 1) Stain center should now match surrounding warm paper tone (~240, 232, 214), not dark 20
  const stainIdx = (28 * w + 28) * 4;
  assert.ok(out.data[stainIdx] > 220 && out.data[stainIdx + 2] > 195 && out.data[stainIdx] > out.data[stainIdx + 2],
    `erased pixel should match warm paper: rgb(${out.data[stainIdx]},${out.data[stainIdx + 1]},${out.data[stainIdx + 2]})`);

  // 2) Mosaic center checkerboard (10 vs 250) should collapse to uniform mid-gray (~130)
  const m1 = (90 * w + 32) * 4;
  const m2 = (90 * w + 33) * 4;
  assert.equal(out.data[m1], out.data[m2], 'adjacent pixels inside mosaic block must be identical');
  assert.ok(out.data[m1] > 90 && out.data[m1] < 170, `mosaic average unexpected: ${out.data[m1]}`);

  // 3) Signature center pixel should be strongly blue ink
  const sigIdx = (60 * w + 94) * 4;
  assert.ok(out.data[sigIdx + 2] > 180 && out.data[sigIdx] < 80,
    `signature ink expected blue, got rgb(${out.data[sigIdx]},${out.data[sigIdx + 1]},${out.data[sigIdx + 2]})`);

  // 4) Untouched corner (5, 5) remains exact warm paper
  const cornerIdx = (5 * w + 5) * 4;
  assert.equal(out.data[cornerIdx], 240);
  assert.equal(out.data[cornerIdx + 1], 232);
  assert.equal(out.data[cornerIdx + 2], 214);
});

test('BookSplitter detects off-center spine gutter and splits spread with spine shadow lifting', () => {
  const w = 200;
  const h = 120;
  const data = new Uint8ClampedArray(w * h * 4);
  const gutterX = 86; // 0.43 * 200
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const dist = Math.abs(x - gutterX);
      // Spine shadow valley around x = 86
      const lum = dist < 12 ? Math.round(110 + (dist / 12) * 125) : 235;
      const idx = (y * w + x) * 4;
      data[idx] = lum;
      data[idx + 1] = lum;
      data[idx + 2] = lum;
      data[idx + 3] = 255;
    }
  }
  const src = { data, width: w, height: h };
  const ratio = BookSplitter.detectGutterRatio(src);
  assert.ok(Math.abs(ratio - 0.43) < 0.03, `detected gutter ratio=${ratio}, expected ~0.43`);

  const halves = BookSplitter.splitSpread(src, ratio, ScanFilterType.ORIGINAL, true);
  assert.equal(halves.length, 2);
  assert.equal(halves[0].width + halves[1].width, w);
  assert.equal(halves[0].height, h);
  assert.equal(halves[1].height, h);

  // Spine edge on right half (x=0) should be visibly brighter than raw 110 after shadow lifting
  const liftedVal = halves[1].data[(60 * halves[1].width + 0) * 4];
  assert.ok(liftedVal > 145, `spine shadow should be lifted, got ${liftedVal}`);
});

test('LongImageStitcher stitches multi-aspect pages vertically and enforces OOM height guard', () => {
  const makeSolid = (w, h, r, g, b) => {
    const d = new Uint8ClampedArray(w * h * 4);
    for (let i = 0; i < w * h; i++) {
      d[i * 4] = r;
      d[i * 4 + 1] = g;
      d[i * 4 + 2] = b;
      d[i * 4 + 3] = 255;
    }
    return { data: d, width: w, height: h };
  };

  const p1 = makeSolid(100, 150, 220, 40, 40);
  const p2 = makeSolid(200, 100, 40, 200, 80);
  const stitched = LongImageStitcher.stitchVertical([p1, p2], 200, 10);
  // p1 scaled to width 200 -> height 300; p2 scaled to width 200 -> height 100; gap = 10 -> total 410
  assert.equal(stitched.width, 200);
  assert.equal(stitched.height, 410);
  // Top page red, gap gray (236,239,244), bottom page green
  assert.equal(stitched.data[(10 * 200 + 10) * 4], 220);
  assert.equal(stitched.data[(305 * 200 + 10) * 4], 236);
  assert.equal(stitched.data[(320 * 200 + 10) * 4 + 1], 200);

  // OOM guard test: 15 tall pages should stay <= 10000px total height
  const many = [];
  for (let i = 0; i < 15; i++) {
    many.push(makeSolid(100, 140, 200, 200, 200));
  }
  const guarded = LongImageStitcher.stitchVertical(many, 1080, 16);
  assert.ok(guarded.height <= 10000, `stitched height ${guarded.height} exceeded OOM guard`);
  assert.ok(guarded.width < 1080, `width should scale down under OOM guard, got ${guarded.width}`);
});

test('EdgeDetector isolates white paper on warm wood desk while ignoring bright corner lamp distractor', () => {
  const w = 180;
  const h = 220;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const inLamp = x >= 2 && x <= 20 && y >= 2 && y <= 20;
      const inPaper =
        y >= 36 &&
        y <= 186 &&
        x >= 34 + (y - 36) * 0.05 &&
        x <= 146 - (186 - y) * 0.04;
      if (inLamp) {
        data[i] = 252;
        data[i + 1] = 252;
        data[i + 2] = 250;
      } else if (inPaper) {
        data[i] = 245;
        data[i + 1] = 244;
        data[i + 2] = 240;
      } else {
        // Warm beige wood desk (bright luminance ~171, distinct hue from white paper)
        data[i] = 192;
        data[i + 1] = 168;
        data[i + 2] = 134;
      }
      data[i + 3] = 255;
    }
  }
  const q = EdgeDetector.detectCorners(data, w, h);
  assert.ok(q.topLeft.x > 0.14 && q.topLeft.x < 0.28, `TL.x=${q.topLeft.x} should ignore corner lamp`);
  assert.ok(q.topLeft.y > 0.10 && q.topLeft.y < 0.24, `TL.y=${q.topLeft.y} should ignore corner lamp`);
  assert.ok(q.topRight.x > 0.70 && q.topRight.x < 0.88, `TR.x=${q.topRight.x}`);
  assert.ok(q.bottomRight.y > 0.78 && q.bottomRight.y < 0.92, `BR.y=${q.bottomRight.y}`);
  assert.ok(EdgeDetector.isReasonableQuad(q));
});

test('ImageProcessor offline AI auto-deskew detects +7 deg text-line tilt and straightens with paper fill', () => {
  const w = 200;
  const h = 200;
  const data = new Uint8ClampedArray(w * h * 4);
  const tan7 = Math.tan((7 * Math.PI) / 180);
  const lineCenters = [36, 54, 72, 90, 108, 126, 144, 162];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      let isInk = false;
      if (x >= 26 && x <= 174) {
        for (const yc of lineCenters) {
          const lineY = yc + (x - 100) * tan7;
          if (Math.abs(y - lineY) <= 1.8 && ((x >> 2) % 3 !== 0)) {
            isInk = true;
            break;
          }
        }
      }
      if (isInk) {
        data[i] = 30;
        data[i + 1] = 30;
        data[i + 2] = 32;
      } else {
        data[i] = 244;
        data[i + 1] = 240;
        data[i + 2] = 232;
      }
      data[i + 3] = 255;
    }
  }
  const src = { data, width: w, height: h };
  const angle = ImageProcessor.detectSkewAngle(src);
  assert.ok(angle <= -5.5 && angle >= -8.5, `expected deskew angle near -7 deg, got ${angle}`);

  const straightened = ImageProcessor.rotateFineAngle(src, angle);
  assert.equal(straightened.width, w);
  assert.equal(straightened.height, h);
  const residual = ImageProcessor.detectSkewAngle(straightened);
  assert.ok(Math.abs(residual) <= 1.25, `residual skew after straighten should be <=1.25 deg, got ${residual}`);
  // Corners must be paper-filled, not black (0,0,0)
  assert.ok(
    straightened.data[0] > 220 && straightened.data[1] > 215 && straightened.data[2] > 205,
    `corner should be paper-colored, got rgb(${straightened.data[0]},${straightened.data[1]},${straightened.data[2]})`
  );
});

test('ImageProcessor 2-stage paper white-balance de-shadow neutralizes yellow cast and preserves red stamps', () => {
  const w = 120;
  const h = 120;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const shade = 0.58 + 0.42 * ((x + y) / (w + h));
      const inStamp = (x - 90) * (x - 90) + (y - 80) * (y - 80) <= 64;
      const inInk = x >= 20 && x <= 55 && y >= 48 && y <= 51;
      if (inStamp) {
        data[i] = Math.round(205 * shade);
        data[i + 1] = Math.round(42 * shade);
        data[i + 2] = Math.round(36 * shade);
      } else if (inInk) {
        data[i] = Math.round(38 * shade);
        data[i + 1] = Math.round(32 * shade);
        data[i + 2] = Math.round(26 * shade);
      } else {
        // Yellowed warm-lamp paper
        data[i] = Math.round(238 * shade);
        data[i + 1] = Math.round(204 * shade);
        data[i + 2] = Math.round(146 * shade);
      }
      data[i + 3] = 255;
    }
  }
  const out = ImageProcessor.applyFilter({ data, width: w, height: h }, ScanFilterType.DE_SHADOW);
  // Shadowed top-left paper lifted and white-balanced
  const tl = (12 * w + 12) * 4;
  assert.ok(out.data[tl] > 225 && out.data[tl + 1] > 225 && out.data[tl + 2] > 220,
    `shadowed paper expected bright neutral white, got rgb(${out.data[tl]},${out.data[tl + 1]},${out.data[tl + 2]})`);
  assert.ok(Math.abs(out.data[tl] - out.data[tl + 2]) < 18,
    `paper yellow cast should be neutralized, R-B=${out.data[tl] - out.data[tl + 2]}`);
  // Bright bottom-right paper also neutral white
  const br = (108 * w + 108) * 4;
  assert.ok(Math.abs(out.data[br] - out.data[br + 2]) < 18,
    `bright paper yellow cast should be neutralized, R-B=${out.data[br] - out.data[br + 2]}`);
  // Crimson red stamp remains distinctly red
  const st = (80 * w + 90) * 4;
  assert.ok(out.data[st] > out.data[st + 1] + 40 && out.data[st] > out.data[st + 2] + 40,
    `red stamp must stay red, got rgb(${out.data[st]},${out.data[st + 1]},${out.data[st + 2]})`);
});

test('ImageProcessor 5-axis color grading supports warmth, saturation, sharpness and zero-copy identity', () => {
  const w = 24;
  const h = 24;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      if (x < 12) {
        data[i] = 190;
        data[i + 1] = 130;
        data[i + 2] = 90;
      } else {
        data[i] = 220;
        data[i + 1] = 160;
        data[i + 2] = 120;
      }
      data[i + 3] = 255;
    }
  }
  const src = { data, width: w, height: h };
  assert.equal(ImageProcessor.applyColorTune(src, createDefaultTune()), src);

  const cool = createDefaultTune();
  cool.warmth = -30;
  const coolOut = ImageProcessor.applyColorTune(src, cool);
  const warm = createDefaultTune();
  warm.warmth = 30;
  const warmOut = ImageProcessor.applyColorTune(src, warm);
  const origDiff = data[0] - data[2]; // 100
  const coolDiff = coolOut.data[0] - coolOut.data[2];
  const warmDiff = warmOut.data[0] - warmOut.data[2];
  assert.ok(coolDiff < origDiff - 20, `cool warmth should lower R-B: ${coolDiff} vs ${origDiff}`);
  assert.ok(warmDiff > origDiff + 20, `warm warmth should raise R-B: ${warmDiff} vs ${origDiff}`);

  const desat = createDefaultTune();
  desat.saturation = -50;
  const desatOut = ImageProcessor.applyColorTune(src, desat);
  assert.ok(
    Math.abs(desatOut.data[0] - desatOut.data[1]) <= 1 && Math.abs(desatOut.data[1] - desatOut.data[2]) <= 1,
    `saturation -50 should yield gray, got rgb(${desatOut.data[0]},${desatOut.data[1]},${desatOut.data[2]})`
  );

  const vivid = createDefaultTune();
  vivid.saturation = 40;
  const vividOut = ImageProcessor.applyColorTune(src, vivid);
  assert.ok(vividOut.data[0] - vividOut.data[2] > origDiff + 30, 'positive saturation should boost chroma');

  const sharp = createDefaultTune();
  sharp.sharpness = 70;
  const sharpOut = ImageProcessor.applyColorTune(src, sharp);
  const origJump = data[(12 * w + 12) * 4] - data[(12 * w + 11) * 4]; // 30
  const sharpJump = sharpOut.data[(12 * w + 12) * 4] - sharpOut.data[(12 * w + 11) * 4];
  assert.ok(sharpJump > origJump + 5, `sharpness should boost edge jump: ${sharpJump} vs ${origJump}`);
});

test('ImageProcessor offline one-tap AI auto-enhance produces optimal multi-axis tune params', () => {
  const w = 180;
  const h = 180;
  const data = new Uint8ClampedArray(w * h * 4);
  const tan6 = Math.tan((6 * Math.PI) / 180);
  const lineCenters = [30, 48, 66, 84, 102, 120, 138, 156];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const inStamp = (x - 144) * (x - 144) + (y - 142) * (y - 142) <= 100;
      let isInk = false;
      if (x >= 22 && x <= 156) {
        for (const yc of lineCenters) {
          const lineY = yc + (x - 90) * tan6;
          if (Math.abs(y - lineY) <= 1.8 && ((x >> 2) % 3 !== 0)) {
            isInk = true;
            break;
          }
        }
      }
      if (inStamp) {
        data[i] = 178;
        data[i + 1] = 72;
        data[i + 2] = 66;
      } else if (isInk) {
        data[i] = 105;
        data[i + 1] = 92;
        data[i + 2] = 74;
      } else {
        // Dim, flat, yellowed paper (R-B = 67, lum ~162)
        data[i] = 185;
        data[i + 1] = 160;
        data[i + 2] = 118;
      }
      data[i + 3] = 255;
    }
  }
  const src = { data, width: w, height: h };
  const tune = ImageProcessor.analyzeAutoEnhance(src);
  assert.ok(tune.brightness > 10, `expected brightness > 10, got ${tune.brightness}`);
  assert.ok(tune.contrast > 10, `expected contrast > 10, got ${tune.contrast}`);
  assert.ok(tune.warmth < -10, `expected negative de-yellow warmth < -10, got ${tune.warmth}`);
  assert.ok(tune.saturation > 0, `expected chroma saturation boost > 0, got ${tune.saturation}`);
  assert.ok(tune.sharpness > 0, `expected sharpness > 0, got ${tune.sharpness}`);
  assert.ok(tune.fineAngle <= -4 && tune.fineAngle >= -8, `expected deskew near -6 deg, got ${tune.fineAngle}`);

  // Applying AI tune must make the paper markedly brighter & whiter
  const straightened = ImageProcessor.rotateFineAngle(src, tune.fineAngle);
  const enhanced = ImageProcessor.applyColorTune(straightened, tune);
  const p = (12 * w + 12) * 4;
  assert.ok(enhanced.data[p] > 215, `expected lifted paper R > 215, got ${enhanced.data[p]}`);
  assert.ok(Math.abs(enhanced.data[p] - enhanced.data[p + 2]) < 35,
    `expected reduced yellow cast vs raw 67, got R-B=${enhanced.data[p] - enhanced.data[p + 2]}`);
});

test('EdgeDetector 4-side line intersection recovers true sharp corner despite curled/occluded top-right corner', () => {
  const w = 180;
  const h = 220;
  const data = new Uint8ClampedArray(w * h * 4);
  // True sharp paper rectangle is x in [30..150] (0.167..0.833), y in [30..190] (0.136..0.864),
  // BUT the top-right corner (x > 130 && y < 50) is chamfered/occluded by a dark thumb!
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const inRect = x >= 30 && x <= 150 && y >= 30 && y <= 190;
      const inThumbCut = (x - 130) + (50 - y) > 12; // cuts off a 20px triangle from top-right corner
      const isPaper = inRect && !inThumbCut;
      const v = isPaper ? 245 : 40;
      data[i] = v;
      data[i + 1] = v;
      data[i + 2] = v;
      data[i + 3] = 255;
    }
  }
  const q = EdgeDetector.detectCorners(data, w, h);
  // Top-right corner must snap back to true intersection ~(150/180=0.833, 30/220=0.136), NOT the cut corner (~0.72, 0.22)!
  assert.ok(Math.abs(q.topRight.x - 150 / w) < 0.04, `TR.x=${q.topRight.x} expected ~${(150 / w).toFixed(3)}`);
  assert.ok(Math.abs(q.topRight.y - 30 / h) < 0.04, `TR.y=${q.topRight.y} expected ~${(30 / h).toFixed(3)}`);
  assert.ok(EdgeDetector.isConvexQuad(q));
});

test('ImageProcessor Zhang 3D aspect recovery restores true A4 ratio on 35-deg oblique shot + bicubic sharpness', () => {
  // Exact 3D projection of A4 (210x297, aspect=0.7071) tilted 35 deg around X-axis at Z0=500, f=1000 on 1000x1000 frame
  const corners = {
    topLeft: { x: (500 - 179.43) / 1000, y: (500 - 207.87) / 1000 },
    topRight: { x: (500 + 179.43) / 1000, y: (500 - 207.87) / 1000 },
    bottomRight: { x: (500 + 253.12) / 1000, y: (500 + 293.24) / 1000 },
    bottomLeft: { x: (500 - 253.12) / 1000, y: (500 + 293.24) / 1000 }
  };
  const ratio = ImageProcessor.estimatePerspectiveAspectRatio(1000, 1000, corners);
  // Naive edge ratio is ~1.000 (41% wrong!), whereas Zhang recovery must be within 3% of 210/297 = 0.7071
  assert.ok(Math.abs(ratio - 210 / 297) < 0.025, `expected A4 ratio ~0.707, got ${ratio}`);
  const [outW, outH] = ImageProcessor.estimateOutputSize(1000, 1000, corners, 1000);
  assert.ok(Math.abs(outW / outH - 210 / 297) < 0.03, `output dims ${outW}x${outH} ratio off A4`);
});

test('ImageProcessor 2D morphological RGB de-shadow removes uneven warm/cool casts with zero bold-header halo', () => {
  const w = 140;
  const h = 140;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      // Left half: cool blue window shadow (140, 155, 178); Right half: warm yellow tungsten (235, 200, 140)
      const t = x / (w - 1);
      const bgR = Math.round(140 * (1 - t) + 235 * t);
      const bgG = Math.round(155 * (1 - t) + 200 * t);
      const bgB = Math.round(178 * (1 - t) + 140 * t);
      // Solid bold black header/logo block (14x14) at center
      const inBoldLogo = x >= 63 && x <= 76 && y >= 63 && y <= 76;
      if (inBoldLogo) {
        data[i] = 20;
        data[i + 1] = 20;
        data[i + 2] = 22;
      } else {
        data[i] = bgR;
        data[i + 1] = bgG;
        data[i + 2] = bgB;
      }
      data[i + 3] = 255;
    }
  }
  const out = ImageProcessor.applyFilter({ data, width: w, height: h }, ScanFilterType.DE_SHADOW);
  // Both cool-shadow left paper and warm-yellow right paper normalize to neutral bright white
  const leftP = (70 * w + 16) * 4;
  const rightP = (70 * w + 124) * 4;
  assert.ok(out.data[leftP] > 235 && Math.abs(out.data[leftP] - out.data[leftP + 2]) < 12,
    `left cool shadow should neutralize: rgb(${out.data[leftP]},${out.data[leftP + 1]},${out.data[leftP + 2]})`);
  assert.ok(out.data[rightP] > 235 && Math.abs(out.data[rightP] - out.data[rightP + 2]) < 12,
    `right warm cast should neutralize: rgb(${out.data[rightP]},${out.data[rightP + 1]},${out.data[rightP + 2]})`);
  // Paper right next to bold logo (x=60, y=70) vs far paper (x=30, y=70) must show zero halo drop/glow
  const nearLogo = (70 * w + 60) * 4;
  assert.ok(out.data[nearLogo] > 240, `paper beside bold logo should stay bright white, got ${out.data[nearLogo]}`);
  // Bold logo center must remain solid dark black (no hollowing)
  const logoCenter = (70 * w + 70) * 4;
  assert.ok(out.data[logoCenter] < 70, `bold logo center must stay dark, got ${out.data[logoCenter]}`);
});

test('ImageProcessor Sauvola B&W keeps giant bold block solid while eliminating isolated pepper speckles', () => {
  const w = 120;
  const h = 120;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const inBoldTitle = x >= 20 && x <= 56 && y >= 20 && y <= 56;
      const isPepperDot = (x === 90 && y === 90) || (x === 100 && y === 40);
      const v = inBoldTitle ? 25 : (isPepperDot ? 40 : 238);
      data[i] = v;
      data[i + 1] = v;
      data[i + 2] = v;
      data[i + 3] = 255;
    }
  }
  const bw = ImageProcessor.applyFilter({ data, width: w, height: h }, ScanFilterType.BLACK_WHITE);
  // Center of 37x37 solid bold block MUST stay solid dark ink (18), NOT hollowed white
  assert.equal(bw.data[(38 * w + 38) * 4], 18, 'bold block center must not hollow out');
  // Isolated 1px pepper speckles MUST be suppressed to white (255)
  assert.equal(bw.data[(90 * w + 90) * 4], 255, 'isolated 1px speckle must be despeckled');
  assert.equal(bw.data[(40 * w + 100) * 4], 255, 'isolated 1px speckle must be despeckled');
});

test('ImageProcessor REMOVE_HANDWRITING erases blue/red pen & faint pencil while preserving black printed text', () => {
  const w = 120;
  const h = 120;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const inPrintedText = x >= 16 && x <= 104 && y >= 24 && y <= 28;
      const inBluePen = x >= 16 && x <= 104 && y >= 50 && y <= 54;
      const inRedPen = x >= 16 && x <= 104 && y >= 74 && y <= 78;
      const inFaintPencil = x >= 16 && x <= 104 && y >= 96 && y <= 99;
      if (inPrintedText) {
        data[i] = 26;
        data[i + 1] = 28;
        data[i + 2] = 30;
      } else if (inBluePen) {
        data[i] = 35;
        data[i + 1] = 88;
        data[i + 2] = 205;
      } else if (inRedPen) {
        data[i] = 215;
        data[i + 1] = 44;
        data[i + 2] = 40;
      } else if (inFaintPencil) {
        data[i] = 175;
        data[i + 1] = 174;
        data[i + 2] = 172;
      } else {
        // Slightly warm exam paper
        data[i] = 236;
        data[i + 1] = 230;
        data[i + 2] = 216;
      }
      data[i + 3] = 255;
    }
  }
  const clean = ImageProcessor.applyFilter({ data, width: w, height: h }, ScanFilterType.REMOVE_HANDWRITING);
  const printedPx = clean.data[(26 * w + 60) * 4];
  const bluePx = clean.data[(52 * w + 60) * 4];
  const redPx = clean.data[(76 * w + 60) * 4];
  const pencilPx = clean.data[(97 * w + 60) * 4];
  assert.ok(printedPx < 55, `black printed text must stay dark & crisp, got ${printedPx}`);
  assert.ok(bluePx > 245, `blue pen handwriting must be erased to white, got ${bluePx}`);
  assert.ok(redPx > 245, `red grading pen must be erased to white, got ${redPx}`);
  assert.ok(pencilPx > 245, `faint gray pencil mark must be erased to white, got ${pencilPx}`);
});

test('ImageProcessor WHITEBOARD removes glossy gray board cast and boosts dry-erase marker colors', () => {
  const w = 120;
  const h = 120;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const inBlueMarker = x >= 20 && x <= 90 && y >= 48 && y <= 53;
      const inRedMarker = x >= 20 && x <= 90 && y >= 78 && y <= 83;
      if (inBlueMarker) {
        data[i] = 95;
        data[i + 1] = 125;
        data[i + 2] = 195;
      } else if (inRedMarker) {
        data[i] = 195;
        data[i + 1] = 95;
        data[i + 2] = 92;
      } else {
        // Uneven glossy whiteboard gray (175..215)
        const v = Math.round(175 + (x / w) * 40);
        data[i] = v;
        data[i + 1] = v;
        data[i + 2] = v + 4;
      }
      data[i + 3] = 255;
    }
  }
  const wb = ImageProcessor.applyFilter({ data, width: w, height: h }, ScanFilterType.WHITEBOARD);
  // Whiteboard background snaps to pure white
  const bgIdx = (20 * w + 20) * 4;
  assert.equal(wb.data[bgIdx], 255);
  assert.equal(wb.data[bgIdx + 1], 255);
  assert.equal(wb.data[bgIdx + 2], 255);
  // Blue marker becomes deeply saturated blue, red marker becomes vivid red
  const blueIdx = (50 * w + 55) * 4;
  assert.ok(wb.data[blueIdx + 2] > wb.data[blueIdx] + 80,
    `blue marker must be vivid blue, got rgb(${wb.data[blueIdx]},${wb.data[blueIdx + 1]},${wb.data[blueIdx + 2]})`);
  const redIdx = (80 * w + 55) * 4;
  assert.ok(wb.data[redIdx] > wb.data[redIdx + 1] + 80,
    `red marker must be vivid red, got rgb(${wb.data[redIdx]},${wb.data[redIdx + 1]},${wb.data[redIdx + 2]})`);
});

test('BookSplitter RGB spine normalization neutralizes brownish spine cast and cylindrical dewarp widens inner margin', () => {
  const w = 160;
  const h = 80;
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const idx = (y * w + x) * 4;
      // Right-hand page with brownish shadow near left spine (x < 22) and a 10px inner word block at x=4..13
      const inBar = x >= 4 && x <= 13 && y >= 25 && y <= 55;
      if (inBar) {
        data[idx] = 30;
        data[idx + 1] = 30;
        data[idx + 2] = 30;
      } else if (x < 22) {
        const f = x / 22;
        data[idx] = Math.round(145 + f * 95);
        data[idx + 1] = Math.round(125 + f * 115);
        data[idx + 2] = Math.round(98 + f * 142);
      } else {
        data[idx] = 240;
        data[idx + 1] = 240;
        data[idx + 2] = 240;
      }
      data[idx + 3] = 255;
    }
  }
  const page = { data, width: w, height: h };
  // Cylindrical dewarp widens the compressed inner word block (originally 10px wide) near x=0
  const dewarped = BookSplitter.dewarpSpineCurvature(page, false, 0.28);
  let origBarW = 0;
  let newBarW = 0;
  for (let x = 0; x < 36; x++) {
    if (page.data[(40 * w + x) * 4] < 80) origBarW++;
    if (dewarped.data[(40 * w + x) * 4] < 80) newBarW++;
  }
  assert.ok(newBarW > origBarW, `expected cylindrical dewarp to widen inner bar from ${origBarW}px, got ${newBarW}px`);

  // Full splitSpread neutralizes brownish spine tint on right page
  const spreadW = 320;
  const spreadData = new Uint8ClampedArray(spreadW * h * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < spreadW; x++) {
      const idx = (y * spreadW + x) * 4;
      const d = Math.abs(x - 160);
      if (d < 22) {
        const f = d / 22;
        spreadData[idx] = Math.round(145 + f * 95);
        spreadData[idx + 1] = Math.round(125 + f * 115);
        spreadData[idx + 2] = Math.round(98 + f * 142);
      } else {
        spreadData[idx] = 240;
        spreadData[idx + 1] = 240;
        spreadData[idx + 2] = 240;
      }
      spreadData[idx + 3] = 255;
    }
  }
  const [, rightOut] = BookSplitter.splitSpread({ data: spreadData, width: spreadW, height: h }, 0.5, ScanFilterType.ORIGINAL, true);
  const spIdx = (40 * rightOut.width + 2) * 4;
  assert.ok(rightOut.data[spIdx] > 210 && rightOut.data[spIdx + 2] > 195,
    `brownish spine should brighten cleanly per-channel, got rgb(${rightOut.data[spIdx]},${rightOut.data[spIdx + 1]},${rightOut.data[spIdx + 2]})`);
  assert.ok(Math.abs(rightOut.data[spIdx] - rightOut.data[spIdx + 2]) < 24,
    `brownish R-B cast (was 47) should neutralize, got R-B=${rightOut.data[spIdx] - rightOut.data[spIdx + 2]}`);
});

console.log(`\nALL ${passed} CORE ENGINE TESTS PASSED (strict TypeScript + runtime verified).`);
