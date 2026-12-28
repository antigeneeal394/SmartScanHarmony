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
const { PdfPageSize, ScanFilterType } = await import(path.join(OUT_DIR, 'dist/model/ScanModels.js'));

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

console.log(`\nALL ${passed} CORE ENGINE TESTS PASSED (strict TypeScript + runtime verified).`);
