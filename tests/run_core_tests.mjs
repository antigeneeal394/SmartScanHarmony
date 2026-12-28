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
  'core/OcrFormatter.ets'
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

console.log(`\nALL ${passed} CORE ENGINE TESTS PASSED (strict TypeScript + runtime verified).`);
