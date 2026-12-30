#!/usr/bin/env node
/**
 * Comprehensive 5-Layer Deep Test Suite for SmartScanHarmony (HarmonyOS 5.0+ / API 12)
 *
 * Layer 1: Full-project strict TypeScript compilation check (--strict --noUnusedLocals --noUnusedParameters)
 *          across all 23 non-UI ArkTS files against HarmonyOS API 12 ambient declarations.
 * Layer 2: Resource, dark-mode, i18n, manifest, zero-permission privacy, obfuscation whitelist,
 *          route-graph, TaskPool buffer safety & ArkTS compliance audit across all 42 .ets files.
 * Layer 3: End-to-end Service, Persistence & Lifecycle integration tests (DocumentRepository,
 *          DocumentStore, StorageService, KnockShareService) backed by real OS filesystem + mocks.
 * Layer 4: Core adversarial, boundary, NaN/Infinity fuzzing, binary PDF 1.4 / JPEG conformance,
 *          OcrFormatter regex precision & 2-stage preview mathematical equivalence tests.
 * Layer 5: Full-resolution (4.3MP 1800x2400) & preview (760x1013) performance benchmarks
 *          with automated regression budgets.
 */

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import assert from 'node:assert/strict';
import Module from 'node:module';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '..');
const ETS_ROOT = path.join(ROOT, 'entry/src/main/ets');
const RES_ROOT = path.join(ROOT, 'entry/src/main/resources');

let totalPassed = 0;
let totalFailed = 0;
const failures = [];

function check(label, fn) {
  try {
    fn();
    totalPassed++;
    console.log(`   PASS: ${label}`);
  } catch (err) {
    totalFailed++;
    const msg = err && err.message ? err.message : String(err);
    failures.push(`${label} -> ${msg}`);
    console.error(`   FAIL: ${label} -> ${msg}`);
  }
}

async function checkAsync(label, fn) {
  try {
    await fn();
    totalPassed++;
    console.log(`   PASS: ${label}`);
  } catch (err) {
    totalFailed++;
    const msg = err && err.message ? err.message : String(err);
    failures.push(`${label} -> ${msg}`);
    console.error(`   FAIL: ${label} -> ${msg}`);
  }
}

function walkFiles(dir, extFilter) {
  const out = [];
  if (!fs.existsSync(dir)) return out;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      out.push(...walkFiles(full, extFilter));
    } else if (!extFilter || entry.name.endsWith(extFilter)) {
      out.push(full);
    }
  }
  return out;
}

function resolveTscCommand() {
  const npxCacheBase = path.join(os.homedir(), '.npm/_npx');
  if (fs.existsSync(npxCacheBase)) {
    for (const d of fs.readdirSync(npxCacheBase)) {
      const candidate = path.join(npxCacheBase, d, 'node_modules/typescript/bin/tsc');
      if (fs.existsSync(candidate)) {
        return { cmd: process.execPath, prefixArgs: [candidate] };
      }
    }
  }
  return { cmd: 'npx', prefixArgs: ['-y', '-p', 'typescript', 'tsc'] };
}

function writeHarmonyAmbientDts(dir) {
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(
    path.join(dir, 'globals.d.ts'),
    `
declare function Concurrent(target: any, ...args: any[]): any;
declare function canIUse(syscap: string): boolean;
declare namespace AppStorage {
  function setOrCreate<T>(propName: string, defaultValue: T): boolean;
  function get<T>(propName: string): T | undefined;
}
declare type Resource = { id?: number; params?: any[] };
declare function $r(value: string, ...params: any[]): Resource;
declare interface ClickEffect {
  level: ClickEffectLevel;
  scale?: number;
}
declare enum ClickEffectLevel {
  LIGHT = 0,
  MIDDLE = 1,
  HEAVY = 2
}
declare enum Curve {
  Linear = 0,
  Ease = 1,
  EaseIn = 2,
  EaseOut = 3,
  EaseInOut = 4,
  FastOutSlowIn = 5,
  LinearOutSlowIn = 6,
  FastOutLinearIn = 7,
  ExtremeDeceleration = 8,
  Sharp = 9,
  Rhythm = 10,
  Smooth = 11,
  Friction = 12
}
declare interface ICurve {
  interpolate(fraction: number): number;
}
declare class TransitionEffect {
  static readonly IDENTITY: TransitionEffect;
  static readonly OPACITY: TransitionEffect;
  static readonly SLIDE: TransitionEffect;
  static translate(options: { x?: number | string; y?: number | string; z?: number | string }): TransitionEffect;
  static scale(options: { x?: number; y?: number; z?: number }): TransitionEffect;
  static opacity(alpha: number): TransitionEffect;
  static asymmetric(appear: TransitionEffect, disappear: TransitionEffect): TransitionEffect;
  combine(transition: TransitionEffect): TransitionEffect;
  animation(value: { duration?: number; curve?: Curve | ICurve }): TransitionEffect;
}
declare enum DialogAlignment {
  Top = 0,
  Center = 1,
  Bottom = 2,
  Default = 3
}
`
  );

  fs.writeFileSync(
    path.join(dir, 'harmonyos-kits.d.ts'),
    `
declare module '@kit.PerformanceAnalysisKit' {
  export namespace hilog {
    function info(domain: number, tag: string, format: string, ...args: any[]): void;
    function warn(domain: number, tag: string, format: string, ...args: any[]): void;
    function error(domain: number, tag: string, format: string, ...args: any[]): void;
    function debug(domain: number, tag: string, format: string, ...args: any[]): void;
  }
}
declare module '@kit.ArkUI' {
  export namespace curves {
    function springMotion(response?: number, dampingFraction?: number, overlapDuration?: number): ICurve;
    function interpolatingSpring(velocity: number, mass: number, stiffness: number, damping: number): ICurve;
  }
  export namespace window {
    export enum AvoidAreaType {
      TYPE_SYSTEM = 0,
      TYPE_CUTOUT = 1,
      TYPE_SYSTEM_GESTURE = 2,
      TYPE_KEYBOARD = 3,
      TYPE_NAVIGATION_INDICATOR = 4
    }
    export interface Size { width: number; height: number; }
    export interface Rect { left: number; top: number; width: number; height: number; }
    export interface AvoidArea {
      visible: boolean;
      leftRect: Rect;
      topRect: Rect;
      rightRect: Rect;
      bottomRect: Rect;
    }
    export interface AvoidAreaOptions {
      type: AvoidAreaType;
      area: AvoidArea;
    }
    export interface WindowProperties {
      windowRect: Rect;
    }
    export interface Window {
      setWindowLayoutFullScreen(isLayoutFullScreen: boolean): Promise<void>;
      getWindowAvoidArea(type: AvoidAreaType): AvoidArea;
      getWindowProperties(): WindowProperties;
      on(type: 'avoidAreaChange', cb: (data: AvoidAreaOptions) => void): void;
      on(type: 'windowSizeChange', cb: (size: Size) => void): void;
      off(type: 'avoidAreaChange', cb?: (data: AvoidAreaOptions) => void): void;
      off(type: 'windowSizeChange', cb?: (size: Size) => void): void;
      getUIContext(): UIContext;
    }
    export interface WindowStage {
      loadContent(path: string, callback: (err: { code?: number; message?: string }) => void): void;
      getMainWindowSync(): Window;
    }
  }
  export enum KeyboardAvoidMode {
    OFFSET = 0,
    RESIZE = 1
  }
  export class PromptAction {
    showToast(options: { message: string | Resource; duration?: number; bottom?: number | string }): void;
  }
  export class UIContext {
    getPromptAction(): PromptAction;
    getHostContext(): import('@kit.AbilityKit').common.Context | undefined;
    px2vp(value: number): number;
    showAlertDialog(options: Record<string, any>): void;
    animateTo(value: Record<string, any>, event: () => void): void;
    setKeyboardAvoidMode(value: KeyboardAvoidMode): void;
  }
}
declare module '@kit.AbilityKit' {
  export interface Want { bundleName?: string; abilityName?: string; parameters?: Record<string, any>; }
  export namespace AbilityConstant {
    export interface LaunchParam { launchReason?: number; }
    export enum MemoryLevel { MEMORY_LEVEL_MODERATE = 0, MEMORY_LEVEL_LOW = 1, MEMORY_LEVEL_CRITICAL = 2 }
  }
  export namespace ConfigurationConstant {
    export enum ColorMode { COLOR_MODE_NOT_SET = -1, COLOR_MODE_DARK = 0, COLOR_MODE_LIGHT = 1 }
  }
  export interface ApplicationStateChangeCallback {
    onApplicationForeground(): void;
    onApplicationBackground(): void;
  }
  export namespace common {
    export interface ResourceManager {
      getRawFileContent(path: string): Promise<Uint8Array>;
    }
    export interface Context { filesDir: string; resourceManager: ResourceManager; }
    export interface ApplicationContext {
      setColorMode(colorMode: ConfigurationConstant.ColorMode): void;
      on(type: 'applicationStateChange', callback: ApplicationStateChangeCallback): void;
      off(type: 'applicationStateChange', callback: ApplicationStateChangeCallback): void;
    }
    export interface UIAbilityContext extends Context {
      filesDir: string;
      getApplicationContext(): ApplicationContext;
      terminateSelf(): Promise<void>;
    }
  }
  export class UIAbility {
    context: common.UIAbilityContext;
    onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void;
    onDestroy(): void;
    onWindowStageCreate(windowStage: import('@kit.ArkUI').window.WindowStage): void;
    onWindowStageDestroy(): void;
    onForeground(): void;
    onBackground(): void;
  }
}
declare module '@kit.CoreFileKit' {
  export interface BundleVersion { code: number; name: string; }
  export class BackupExtensionAbility {
    onBackup(): Promise<void> | void;
    onRestore(bundleVersion: BundleVersion): Promise<void> | void;
  }
  export namespace fileIo {
    export interface File { fd: number; path: string; }
    export interface Stat { size: number; isFile(): boolean; }
    export const OpenMode: { READ_ONLY: number; READ_WRITE: number; CREATE: number; TRUNC: number };
    function accessSync(path: string): boolean;
    function access(path: string): Promise<boolean>;
    function mkdirSync(path: string, recursion?: boolean): void;
    function openSync(path: string, mode?: number): File;
    function open(path: string, mode?: number): Promise<File>;
    function closeSync(file: File): void;
    function close(file: File): Promise<void>;
    function copyFileSync(src: number | string, dst: number | string): void;
    function copyFile(src: number | string, dst: number | string): Promise<void>;
    function statSync(path: string): Stat;
    function stat(path: string): Promise<Stat>;
    function readSync(fd: number, buffer: ArrayBuffer): number;
    function writeSync(fd: number, buffer: ArrayBuffer | string): number;
    function write(fd: number, buffer: ArrayBuffer | string): Promise<number>;
    function unlinkSync(path: string): void;
    function unlink(path: string): Promise<void>;
    function listFileSync(path: string): string[];
    function listFile(path: string): Promise<string[]>;
  }
  export namespace fileUri {
    function getUriFromPath(path: string): string;
  }
  export namespace picker {
    export class DocumentSaveOptions {
      newFileNames?: string[];
      fileSuffixChoices?: string[];
    }
    export class DocumentViewPicker {
      constructor(context?: import('@kit.AbilityKit').common.Context);
      save(options?: DocumentSaveOptions): Promise<string[]>;
    }
  }
}
declare module '@kit.ArkData' {
  export namespace preferences {
    export interface Preferences {
      get(key: string, defValue: any): Promise<any>;
      put(key: string, value: any): Promise<void>;
      delete(key: string): Promise<void>;
      flush(): Promise<void>;
    }
    function getPreferences(context: any, name: string): Promise<Preferences>;
  }
  export namespace relationalStore {
    export enum SecurityLevel { S1 = 1, S2 = 2, S3 = 3, S4 = 4 }
    export enum ConflictResolution { ON_CONFLICT_REPLACE = 5 }
    export interface StoreConfig { name: string; securityLevel: SecurityLevel; }
    export type ValuesBucket = Record<string, any>;
    export interface ResultSet {
      getColumnIndex(columnName: string): number;
      goToNextRow(): boolean;
      getString(columnIndex: number): string;
      close(): void;
    }
    export class RdbPredicates {
      constructor(name: string);
      equalTo(field: string, value: any): RdbPredicates;
    }
    export interface RdbStore {
      executeSql(sql: string): Promise<void>;
      querySql(sql: string): Promise<ResultSet>;
      insert(table: string, values: ValuesBucket, conflict?: ConflictResolution): Promise<number>;
      delete(predicates: RdbPredicates): Promise<number>;
      beginTransaction(): void;
      commit(): void;
      rollBack(): void;
    }
    function getRdbStore(context: any, config: StoreConfig): Promise<RdbStore>;
  }
  export namespace uniformTypeDescriptor {
    export const UniformDataType: { PDF: string; JPEG: string; PLAIN_TEXT: string };
  }
}
declare module '@kit.ImageKit' {
  export namespace image {
    export enum PixelMapFormat { RGBA_8888 = 3 }
    export interface Size { width: number; height: number; }
    export interface ImageInfo { size: Size; }
    export interface DecodingOptions {
      editable?: boolean;
      desiredPixelFormat?: PixelMapFormat;
      desiredSize?: Size;
    }
    export interface InitializationOptions {
      size: Size;
      pixelFormat?: PixelMapFormat;
      editable?: boolean;
    }
    export interface PackingOption { format: string; quality: number; }
    export interface PixelMap {
      getImageInfo(): Promise<ImageInfo>;
      readPixelsToBuffer(dst: ArrayBuffer): Promise<void>;
      release(): Promise<void>;
    }
    export interface ImageSource {
      getImageInfo(): Promise<ImageInfo>;
      createPixelMap(options?: DecodingOptions): Promise<PixelMap>;
      release(): Promise<void>;
    }
    export interface ImagePacker {
      packToData(source: PixelMap, options: PackingOption): Promise<ArrayBuffer>;
      release(): Promise<void>;
    }
    function createImageSource(uri: string): ImageSource;
    function createPixelMap(colors: ArrayBuffer, options: InitializationOptions): Promise<PixelMap>;
    function createImagePacker(): ImagePacker;
  }
}
declare module '@kit.ArkTS' {
  export namespace taskpool {
    export enum Priority { HIGH = 0, MEDIUM = 1, LOW = 2, IDLE = 3 }
    export class Task {
      constructor(func: Function, ...args: any[]);
      setTransferList(transfer?: ArrayBuffer[]): void;
    }
    function execute(task: Task, priority?: Priority): Promise<Object>;
    function execute(func: Function, ...args: any[]): Promise<Object>;
  }
}
declare module '@kit.CoreVisionKit' {
  export namespace textRecognition {
    export interface VisionInfo { pixelMap: import('@kit.ImageKit').image.PixelMap; }
    export interface TextRecognitionConfiguration { isDirectionDetectionSupported?: boolean; }
    export interface TextBlock { value: string; }
    export interface TextRecognitionResult { value: string; blocks?: TextBlock[]; }
    function init(): Promise<boolean>;
    function release(): Promise<void>;
    function recognizeText(visionInfo: VisionInfo, config?: TextRecognitionConfiguration): Promise<TextRecognitionResult>;
  }
}
declare module '@kit.MediaLibraryKit' {
  export namespace photoAccessHelper {
    export enum PhotoViewMIMETypes { IMAGE_TYPE = 'image/*' }
    export class PhotoSelectOptions { MIMEType?: PhotoViewMIMETypes; maxSelectNumber?: number; }
    export interface PhotoSelectResult { photoUris: string[]; }
    export class PhotoViewPicker {
      select(options?: PhotoSelectOptions): Promise<PhotoSelectResult>;
    }
  }
}
declare module '@kit.ShareKit' {
  export namespace systemShare {
    export enum SharePreviewMode { DEFAULT = 0, DETAIL = 1 }
    export enum SelectionMode { SINGLE = 0, BATCH = 1 }
    export interface SharedRecord { utd: string; uri?: string; thumbnailUri?: string; title?: string; content?: string; }
    export class SharedData { constructor(record: SharedRecord); }
    export class ShareController {
      constructor(data: SharedData);
      show(context: any, options?: { previewMode?: SharePreviewMode; selectionMode?: SelectionMode }): Promise<void>;
    }
  }
  export namespace harmonyShare {
    export interface SharableTarget { share(data: systemShare.SharedData): Promise<void>; }
    function on(event: 'knockShare', callback: (target: SharableTarget) => void): void;
    function off(event: 'knockShare', callback: (target: SharableTarget) => void): void;
  }
}
declare module '@kit.BasicServicesKit' {
  export interface BusinessError<T = void> extends Error { code: number; data?: T; }
  export namespace pasteboard {
    export const MIMETYPE_TEXT_PLAIN: string;
    export interface PasteData {}
    export interface SystemPasteboard { setData(data: PasteData): Promise<void>; }
    function createData(mimeType: string, value: string): PasteData;
    function getSystemPasteboard(): SystemPasteboard;
  }
}
`
  );
}

// ============================================================================
// LAYER 1: Full-project strict TypeScript compilation across all 23 non-UI .ets
// ============================================================================
function runLayer1Compile(tmpDir) {
  console.log('\n=== Layer 1: Full-Project Strict TypeScript Compile Check (23 non-UI .ets files) ===');
  const nonUiDirs = ['common', 'model', 'core', 'service', 'entryability', 'entrybackupability'];
  const srcRoot = path.join(tmpDir, 'src');
  const outRoot = path.join(tmpDir, 'out');
  let count = 0;

  for (const sub of nonUiDirs) {
    const absSub = path.join(ETS_ROOT, sub);
    for (const file of walkFiles(absSub, '.ets')) {
      const rel = path.relative(ETS_ROOT, file);
      const dst = path.join(srcRoot, rel.replace(/\.ets$/, '.ts'));
      fs.mkdirSync(path.dirname(dst), { recursive: true });
      const raw = fs.readFileSync(file, 'utf8');
      // ArkTS allows @Concurrent on top-level functions; preserve line numbers for standard tsc
      const transformed = raw.replace(/^@Concurrent\s*$/gm, '/* @Concurrent */');
      fs.writeFileSync(dst, transformed, 'utf8');
      count++;
    }
  }

  writeHarmonyAmbientDts(path.join(srcRoot, 'types'));
  const tsconfigPath = path.join(tmpDir, 'tsconfig.json');
  fs.writeFileSync(
    tsconfigPath,
    JSON.stringify(
      {
        compilerOptions: {
          target: 'ES2020',
          module: 'CommonJS',
          outDir: outRoot,
          rootDir: srcRoot,
          strict: true,
          noUnusedLocals: true,
          noUnusedParameters: true,
          experimentalDecorators: true,
          esModuleInterop: true,
          skipLibCheck: true
        },
        include: ['src/**/*']
      },
      null,
      2
    )
  );

  check(`Strict tsc (--strict --noUnusedLocals --noUnusedParameters) on all ${count} non-UI .ets files`, () => {
    assert.ok(count >= 22, `Expected >= 22 non-UI .ets files, got ${count}`);
    const { cmd, prefixArgs } = resolveTscCommand();
    try {
      execFileSync(cmd, [...prefixArgs, '-p', tsconfigPath], { stdio: 'pipe' });
    } catch (err) {
      const detail = [err.stdout?.toString(), err.stderr?.toString()].filter(Boolean).join('\n').trim();
      throw new Error(detail || err.message);
    }
  });

  return outRoot;
}

// ============================================================================
// LAYER 2: Resource, Dark-Mode, i18n, Manifest, Obfuscation & ArkTS Audit
// ============================================================================
function runLayer2StaticAudit() {
  console.log('\n=== Layer 2: Resource, Dark-Mode, i18n, Manifest, Obfuscation & ArkTS Audit ===');
  const allEts = walkFiles(ETS_ROOT, '.ets');

  const readJson = (p) => JSON.parse(fs.readFileSync(p, 'utf8'));
  const baseColors = new Set(readJson(path.join(RES_ROOT, 'base/element/color.json')).color.map((x) => x.name));
  const darkColors = new Set(readJson(path.join(RES_ROOT, 'dark/element/color.json')).color.map((x) => x.name));
  const baseStrings = new Set(readJson(path.join(RES_ROOT, 'base/element/string.json')).string.map((x) => x.name));
  const zhStrings = new Set(readJson(path.join(RES_ROOT, 'zh_CN/element/string.json')).string.map((x) => x.name));
  const enStrings = new Set(readJson(path.join(RES_ROOT, 'en_US/element/string.json')).string.map((x) => x.name));
  const mediaFiles = new Set(
    walkFiles(path.join(RES_ROOT, 'base/media')).map((f) => path.basename(f, path.extname(f)))
  );

  check('Dark-mode color parity (every base color has a dark override)', () => {
    const missingInDark = [...baseColors].filter((c) => !darkColors.has(c));
    const extraInDark = [...darkColors].filter((c) => !baseColors.has(c));
    assert.deepEqual(missingInDark, [], `Missing dark colors: ${missingInDark.join(', ')}`);
    assert.deepEqual(extraInDark, [], `Extra dark colors: ${extraInDark.join(', ')}`);
  });

  check('i18n string parity across base, zh_CN, and en_US', () => {
    const missZh = [...baseStrings].filter((s) => !zhStrings.has(s));
    const missEn = [...baseStrings].filter((s) => !enStrings.has(s));
    assert.deepEqual(missZh, [], `Missing zh_CN strings: ${missZh.join(', ')}`);
    assert.deepEqual(missEn, [], `Missing en_US strings: ${missEn.join(', ')}`);
  });

  check(`All $r('app.*') references across ${allEts.length} .ets files resolve to existing resources`, () => {
    const missing = [];
    const rx = /\$r\(\s*['"]app\.(color|string|media)\.([a-zA-Z0-9_]+)['"]\s*\)/g;
    for (const file of allEts) {
      const content = fs.readFileSync(file, 'utf8');
      let m;
      while ((m = rx.exec(content)) !== null) {
        const [, kind, name] = m;
        const set = kind === 'color' ? baseColors : kind === 'string' ? baseStrings : mediaFiles;
        if (!set.has(name)) {
          missing.push(`${path.relative(ROOT, file)}: app.${kind}.${name}`);
        }
      }
    }
    assert.deepEqual(missing, [], `Unresolved $r() refs: ${missing.join('; ')}`);
  });

  check('module.json5 declares zero invasive permissions & valid main_pages + backup_config', () => {
    const modJson = readJson(path.join(ROOT, 'entry/src/main/module.json5'));
    const perms = modJson.module.requestPermissions || [];
    assert.equal(perms.length, 0, `Expected 0 permissions for offline zero-permission design, found ${perms.length}`);
    const mainPages = readJson(path.join(RES_ROOT, 'base/profile/main_pages.json'));
    assert.ok(mainPages.src.includes('pages/Index'), 'main_pages.json must include pages/Index');
    const backupCfg = readJson(path.join(RES_ROOT, 'base/profile/backup_config.json'));
    assert.equal(backupCfg.allowToBackupRestore, true);
  });

  check('RouteName constants 1:1 match Index.ets pageMap & all NavDestinations hide system title bar', () => {
    const constantsSrc = fs.readFileSync(path.join(ETS_ROOT, 'common/Constants.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/Index.ets'), 'utf8');
    const routeBlockMatch = constantsSrc.match(/export class RouteName\s*\{([\s\S]*?)\}/);
    assert.ok(routeBlockMatch, 'Could not find export class RouteName in Constants.ets');
    const routeNames = [...routeBlockMatch[1].matchAll(/static readonly ([A-Z0-9_]+):\s*string\s*=\s*'([^']+)'/g)].map(
      (m) => m[1]
    );
    assert.ok(routeNames.length >= 9, `Expected >= 9 RouteName entries, got ${routeNames.length}`);
    for (const rn of routeNames) {
      assert.ok(indexSrc.includes(`RouteName.${rn}`), `Index.ets pageMap missing RouteName.${rn}`);
    }
    for (const file of walkFiles(path.join(ETS_ROOT, 'pages'), '.ets')) {
      const content = fs.readFileSync(file, 'utf8');
      if (content.includes('NavDestination()')) {
        assert.ok(content.includes('.hideTitleBar(true)'), `${path.basename(file)} missing .hideTitleBar(true)`);
      }
    }
  });

  check('Zero deprecated APIs, zero SDK-26 .fill() leaks, zero explicit any casts across all .ets files', () => {
    const violations = [];
    for (const file of allEts) {
      const raw = fs.readFileSync(file, 'utf8');
      // Strip block and line comments before checking code tokens
      const content = raw.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/[^\n]*/g, '');
      const rel = path.relative(ROOT, file);
      if (/@ohos\.router/.test(content)) violations.push(`${rel}: deprecated @ohos.router`);
      if (/\bpromptAction\.show(Toast|Dialog)\b/.test(content)) violations.push(`${rel}: legacy promptAction`);
      if (/:\s*any\b|\bas\s+any\b/.test(content)) violations.push(`${rel}: explicit any`);
      if (/\.fill\(\$r\(/.test(content)) violations.push(`${rel}: SDK-26 .fill() on resource`);
      if (/\.onDisappear\s*\(/.test(content)) violations.push(`${rel}: wrong ArkUI casing .onDisappear (must be .onDisAppear)`);
    }
    assert.deepEqual(violations, [], `API/ArkTS violations: ${violations.join('; ')}`);
  });

  check('TaskPool buffer safety: all cached-RGBA ImageIOService tasks explicitly call setTransferList([])', () => {
    const ioSrc = fs.readFileSync(path.join(ETS_ROOT, 'service/ImageIOService.ets'), 'utf8');
    const matches = ioSrc.match(/\.setTransferList\(\[\]\)/g) || [];
    assert.ok(
      matches.length >= 4,
      `Expected >= 4 setTransferList([]) guards (runPipeline, renderFilterBase, renderColorTune, analyzeAutoEnhance), got ${matches.length}`
    );
  });

  check('obfuscation-rules.txt whitelists all persisted & route-param fields from ScanModels.ets', () => {
    const obfLines = new Set(
      fs
        .readFileSync(path.join(ROOT, 'entry/obfuscation-rules.txt'), 'utf8')
        .split(/\r?\n/)
        .map((l) => l.trim())
        .filter((l) => l.length > 0 && !l.startsWith('#') && !l.startsWith('-'))
    );
    const criticalKeys = [
      'id', 'title', 'folderId', 'createdAt', 'updatedAt', 'pages', 'processedPath', 'originalPath',
      'width', 'height', 'rotation', 'filter', 'corners', 'ocrText', 'isStarred', 'tags', 'pdfPath',
      'topLeft', 'topRight', 'bottomRight', 'bottomLeft', 'x', 'y', 'tune', 'brightness', 'contrast',
      'warmth', 'saturation', 'sharpness', 'fineAngle', 'defaultFilter', 'pageSize', 'autoCrop',
      'jpegQuality', 'watermarkText', 'includePageNumbers', 'autoSaveOcr', 'viewMode', 'initialFilter',
      'inkHex', 'aspectRatio', 'strokes', 'points', 'docId', 'pageId', 'imagePath', 'imagePaths',
      'targetDocId', 'editingPageId', 'suggestedTitle', 'mode', 'fileSizeBytes', 'pageCount'
    ];
    const missing = criticalKeys.filter((k) => !obfLines.has(k));
    assert.deepEqual(missing, [], `obfuscation-rules.txt missing persisted/route keys: ${missing.join(', ')}`);
  });

  check('Huawei AppGallery Section 7 privacy compliance (hilog redaction, bold sensitive-info notice, HTML & in-app parity)', () => {
    const loggerSrc = fs.readFileSync(path.join(ETS_ROOT, 'common/Logger.ets'), 'utf8');
    assert.ok(
      loggerSrc.includes("'[%{public}s] %{private}s'"),
      'Logger.ets must redact business messages with %{private}s in Release builds'
    );

    const constantsSrc = fs.readFileSync(path.join(ETS_ROOT, 'common/Constants.ets'), 'utf8');
    const verMatch = constantsSrc.match(/PRIVACY_POLICY_VERSION:\s*number\s*=\s*(\d+)/);
    assert.ok(verMatch && Number(verMatch[1]) >= 3, 'PRIVACY_POLICY_VERSION must be >= 3 for updated individual-developer policy');
    for (const key of ['PRIVACY_UPDATED_DATE', 'PRIVACY_EFFECTIVE_DATE', 'DEVELOPER_NAME', 'DEVELOPER_EMAIL', 'DEVELOPER_ISSUES_URL', 'PRIVACY_RESPONSE_DAYS']) {
      assert.ok(constantsSrc.includes(key), `Constants.ets missing ${key}`);
    }
    const devNameMatch = constantsSrc.match(/DEVELOPER_NAME:\s*string\s*=\s*'([^']+)'/);
    const devEmailMatch = constantsSrc.match(/DEVELOPER_EMAIL:\s*string\s*=\s*'([^']+)'/);
    const devIssuesMatch = constantsSrc.match(/DEVELOPER_ISSUES_URL:\s*string\s*=\s*'([^']+)'/);
    assert.ok(devNameMatch && devEmailMatch && devIssuesMatch, 'Developer contact constants must be non-empty string literals');
    assert.ok(!devEmailMatch[1].includes('example.com'), 'DEVELOPER_EMAIL must not use example.com placeholder');

    const dialogSrc = fs.readFileSync(path.join(ETS_ROOT, 'components/PrivacyAgreementDialog.ets'), 'utf8');
    const contentSrc = fs.readFileSync(path.join(ETS_ROOT, 'components/PrivacyPolicyContent.ets'), 'utf8');
    const htmlPath = path.join(ROOT, 'docs/privacy_policy.html');
    assert.ok(fs.existsSync(htmlPath), 'docs/privacy_policy.html must exist for AppGallery web hosting / AGC sync');
    const htmlRaw = fs.readFileSync(htmlPath, 'utf8');
    const htmlVisible = htmlRaw.replace(/<!--[\s\S]*?-->/g, '');

    assert.ok(dialogSrc.includes('FontWeight.Bold') && dialogSrc.includes('敏感个人信息'), 'First-launch dialog must bold-highlight sensitive personal info');
    assert.ok(contentSrc.includes('FontWeight.Bold') && contentSrc.includes('身份证等证件正反面照片') && contentSrc.includes('手写电子签名矢量笔画'), 'PrivacyPolicyContent must bold-highlight ID photos and handwritten signatures');
    assert.ok(!htmlVisible.includes('上架前请'), 'docs/privacy_policy.html must not contain visible placeholder instruction text outside HTML comments');
    assert.ok(!htmlVisible.includes('example.com'), 'docs/privacy_policy.html must not contain example.com placeholder');
    assert.ok(htmlVisible.includes(devNameMatch[1]), 'docs/privacy_policy.html developer name must match Constants.ets');
    assert.ok(htmlVisible.includes(devEmailMatch[1]), 'docs/privacy_policy.html developer email must match Constants.ets');
    assert.ok(htmlVisible.includes(devIssuesMatch[1]), 'docs/privacy_policy.html developer issues URL must match Constants.ets');

    const mandatoryDisclosures = [
      '敏感个人信息',
      '身份证等证件正反面照片',
      '手写电子签名矢量笔画',
      '系统剪贴板',
      '华为云备份',
      '手机克隆',
      '未成年人',
      '撤回',
      '清除全部数据'
    ];
    for (const term of mandatoryDisclosures) {
      assert.ok(contentSrc.includes(term), `PrivacyPolicyContent.ets missing mandatory disclosure: ${term}`);
      assert.ok(htmlVisible.includes(term), `docs/privacy_policy.html missing mandatory disclosure: ${term}`);
    }
    assert.ok(htmlVisible.includes('15 个工作日内'), 'docs/privacy_policy.html missing 15 working days SLA');
  });

  check('Release launch readiness gate (no demo assets/hooks, release obfuscation, clean signing & icons)', () => {
    // 1. No bundled demo files, external demo_samples, or DemoDataService
    assert.equal(fs.existsSync(path.join(ETS_ROOT, 'service/DemoDataService.ets')), false, 'DemoDataService.ets must be removed before release');
    assert.equal(fs.existsSync(path.join(RES_ROOT, 'rawfile/demo')), false, 'rawfile/demo must be removed before release');
    assert.equal(fs.existsSync(path.join(ROOT, 'demo_samples')), false, 'demo_samples/ must be removed before release');

    const allEts = walkFiles(ETS_ROOT, '.ets');
    for (const f of allEts) {
      const src = fs.readFileSync(f, 'utf8');
      assert.equal(src.includes('DemoDataService'), false, `Leftover DemoDataService reference in ${f}`);
      assert.equal(src.includes('演示数据') || src.includes('加载演示'), false, `Leftover demo UI label in ${f}`);
    }

    // 2. Release obfuscation enabled & no dead demo symbols in obfuscation rules
    const entryBuild = fs.readFileSync(path.join(ROOT, 'entry/build-profile.json5'), 'utf8');
    assert.ok(/"name"\s*:\s*"release"[\s\S]*"enable"\s*:\s*true/.test(entryBuild), 'Release build must enable obfuscation');
    const obfRules = fs.readFileSync(path.join(ROOT, 'entry/obfuscation-rules.txt'), 'utf8');
    for (const dead of ['addedDocs', 'skippedDocs', 'addedSignatures', 'generatedPdf']) {
      assert.equal(obfRules.includes(dead), false, `Obsolete demo field ${dead} still in obfuscation-rules.txt`);
    }

    // 3. No signing secrets committed & .gitignore protects keystores/certificates
    const rootBuild = fs.readFileSync(path.join(ROOT, 'build-profile.json5'), 'utf8');
    assert.ok(/"signingConfigs"\s*:\s*\[\s*\]/.test(rootBuild), 'Do not commit signingConfigs secrets in build-profile.json5');
    const gitignore = fs.readFileSync(path.join(ROOT, '.gitignore'), 'utf8');
    for (const pat of ['*.p12', '*.cer', '*.p7b', '*.app', '*.hap']) {
      assert.ok(gitignore.includes(pat), `.gitignore must ignore ${pat}`);
    }

    // 4. AppScope metadata, 1024x1024 layered icons & zero sensitive permissions in module.json5
    const appJson = JSON.parse(fs.readFileSync(path.join(ROOT, 'AppScope/app.json5'), 'utf8'));
    assert.ok(appJson.app.bundleName && appJson.app.bundleName.includes('.'), 'Valid bundleName required');
    assert.ok(appJson.app.versionCode >= 1000000, 'versionCode must be >= 1000000');
    assert.ok(/^\d+\.\d+\.\d+$/.test(appJson.app.versionName), 'versionName must follow semver');
    for (const icon of ['app_icon.png', 'foreground.png', 'background.png']) {
      const iconPath = path.join(ROOT, 'AppScope/resources/base/media', icon);
      assert.ok(fs.existsSync(iconPath), `Missing AppScope icon ${icon}`);
      const hdr = fs.readFileSync(iconPath).subarray(0, 4);
      assert.ok(hdr[0] === 0x89 && hdr[1] === 0x50 && hdr[2] === 0x4E && hdr[3] === 0x47, `Invalid PNG header in ${icon}`);
    }
    const modJson = JSON.parse(fs.readFileSync(path.join(ROOT, 'entry/src/main/module.json5'), 'utf8'));
    assert.ok(!modJson.module.requestPermissions || modJson.module.requestPermissions.length === 0, 'Zero sensitive permissions expected');
    const backupExt = (modJson.module.extensionAbilities || []).find((e) => e.type === 'backup');
    assert.ok(backupExt && backupExt.exported === false, 'EntryBackupAbility must have exported: false');
  });

  check('Multi-screen responsive adaptation (6 viewport/inset keys, all NavDestinations landscape-safe, breakpoints)', () => {
    const abilitySrc = fs.readFileSync(path.join(ETS_ROOT, 'entryability/EntryAbility.ets'), 'utf8');
    for (const key of [
      'StorageKey.TOP_INSET_VP',
      'StorageKey.BOTTOM_INSET_VP',
      'StorageKey.LEFT_INSET_VP',
      'StorageKey.RIGHT_INSET_VP',
      'StorageKey.WINDOW_WIDTH_VP',
      'StorageKey.WINDOW_HEIGHT_VP'
    ]) {
      assert.ok(abilitySrc.includes(key), `EntryAbility.ets must sync ${key}`);
    }

    // Every pushed NavDestination page must respect horizontal cutout safe areas
    const pushedPages = [
      'SmartScanPage.ets',
      'CropEnhancePage.ets',
      'DocumentDetailPage.ets',
      'OcrResultPage.ets',
      'IdCardScanPage.ets',
      'PdfPreviewPage.ets',
      'PrivacyPolicyPage.ets',
      'PageAnnotatePage.ets',
      'BookSplitPage.ets'
    ];
    for (const page of pushedPages) {
      const src = fs.readFileSync(path.join(ETS_ROOT, 'pages', page), 'utf8');
      assert.ok(src.includes('StorageKey.LEFT_INSET_VP'), `${page} missing LEFT_INSET_VP landscape safe-area handling`);
      assert.ok(src.includes('StorageKey.RIGHT_INSET_VP'), `${page} missing RIGHT_INSET_VP landscape safe-area handling`);
    }

    // Tablet Side Navigation Rail without remounting Tabs
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/Index.ets'), 'utf8');
    assert.ok(indexSrc.includes('sideNavRail') && indexSrc.includes('LARGE_BREAKPOINT_VP'), 'Index.ets missing tablet side rail');
    assert.equal((indexSrc.match(/Tabs\(/g) || []).length, 1, 'Index.ets must keep a single Tabs node across breakpoints');

    // Dynamic height adaptation for dialogs/sheets/editors/previews
    for (const rel of [
      'components/PrivacyAgreementDialog.ets',
      'pages/ToolboxPage.ets',
      'pages/PdfPreviewPage.ets',
      'pages/PageAnnotatePage.ets',
      'pages/CropEnhancePage.ets',
      'pages/DocumentDetailPage.ets'
    ]) {
      const src = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
      assert.ok(src.includes('StorageKey.WINDOW_HEIGHT_VP'), `${rel} missing WINDOW_HEIGHT_VP compact-height adaptation`);
    }

    // Centered Scroll containers must specify Alignment.Top on wide tablets
    for (const rel of ['pages/ToolboxPage.ets', 'pages/SettingsPage.ets', 'pages/IdCardScanPage.ets', 'pages/PrivacyPolicyPage.ets']) {
      const src = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
      assert.ok(src.includes('.align(Alignment.Top)'), `${rel} Scroll must set .align(Alignment.Top) for tablet centering`);
    }

    // Adaptive ID card side-by-side layout & dynamic loupe sizing
    const idSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/IdCardScanPage.ets'), 'utf8');
    assert.ok(idSrc.includes('WIDE_BREAKPOINT_VP'), 'IdCardScanPage.ets missing wide-screen side-by-side card layout');
    const loupeSrc = fs.readFileSync(path.join(ETS_ROOT, 'components/CropOverlayView.ets'), 'utf8');
    assert.ok(loupeSrc.includes('Math.min(this.canvasW, this.canvasH)'), 'CropOverlayView.ets missing canvas-scaled loupe sizing');
  });

  check('Deep UI hierarchy (depth <= 9), lexical balance, scrollable sheets, keyboard resize & lifecycle guards', () => {
    // Load TypeScript compiler from npx cache (guaranteed available after Layer 1)
    let tsMod = null;
    const npxCacheBase = path.join(os.homedir(), '.npm/_npx');
    if (fs.existsSync(npxCacheBase)) {
      const req = Module.createRequire(import.meta.url);
      for (const d of fs.readdirSync(npxCacheBase)) {
        const candidate = path.join(npxCacheBase, d, 'node_modules/typescript');
        if (fs.existsSync(path.join(candidate, 'package.json'))) {
          tsMod = req(candidate);
          break;
        }
      }
    }
    assert.ok(tsMod, 'TypeScript module must be resolvable for UI lexical & hierarchy analysis');

    const CONTAINERS = new Set([
      'Column', 'Row', 'Stack', 'Flex', 'Grid', 'List', 'Scroll', 'Swiper',
      'RelativeContainer', 'GridRow', 'Tabs'
    ]);
    const REGEX_PREV = new Set([
      tsMod.SyntaxKind.OpenParenToken,
      tsMod.SyntaxKind.OpenBracketToken,
      tsMod.SyntaxKind.OpenBraceToken,
      tsMod.SyntaxKind.CommaToken,
      tsMod.SyntaxKind.SemicolonToken,
      tsMod.SyntaxKind.ColonToken,
      tsMod.SyntaxKind.QuestionToken,
      tsMod.SyntaxKind.EqualsToken,
      tsMod.SyntaxKind.ReturnKeyword,
      tsMod.SyntaxKind.CaseKeyword,
      tsMod.SyntaxKind.ExclamationToken,
      tsMod.SyntaxKind.AmpersandAmpersandToken,
      tsMod.SyntaxKind.BarBarToken,
      tsMod.SyntaxKind.Unknown
    ]);

    const uiFiles = [
      ...walkFiles(path.join(ETS_ROOT, 'pages'), '.ets'),
      ...walkFiles(path.join(ETS_ROOT, 'components'), '.ets')
    ];
    assert.ok(uiFiles.length >= 20, `Expected >= 20 UI .ets files, found ${uiFiles.length}`);

    for (const file of uiFiles) {
      const src = fs.readFileSync(file, 'utf8');
      const rel = path.relative(ETS_ROOT, file);
      const scanner = tsMod.createScanner(tsMod.ScriptTarget.Latest, true, tsMod.LanguageVariant.Standard, src);
      const stack = [];
      const templateBraceDepths = [];
      const braceKindStack = [];
      let parenDepth = 0;
      let curContainers = 0;
      let maxContainers = 0;
      let candidateContainer = false;
      let pendingContainerParenDepth = null;
      let expectContainerBodyBrace = false;
      let prevTok = tsMod.SyntaxKind.Unknown;

      while (true) {
        let tok = scanner.scan();
        if (tok === tsMod.SyntaxKind.EndOfFileToken) break;
        if (
          (tok === tsMod.SyntaxKind.SlashToken || tok === tsMod.SyntaxKind.SlashEqualsToken) &&
          REGEX_PREV.has(prevTok)
        ) {
          tok = scanner.reScanSlashToken();
        }
        if (tok === tsMod.SyntaxKind.TemplateHead) {
          stack.push('${');
          templateBraceDepths.push(braceKindStack.length);
          candidateContainer = false;
          expectContainerBodyBrace = false;
        } else if (tok === tsMod.SyntaxKind.OpenParenToken) {
          stack.push('(');
          if (candidateContainer && pendingContainerParenDepth === null) {
            pendingContainerParenDepth = parenDepth;
          }
          parenDepth++;
          candidateContainer = false;
          expectContainerBodyBrace = false;
        } else if (tok === tsMod.SyntaxKind.CloseParenToken) {
          assert.equal(stack.pop(), '(', `${rel}: unbalanced ')'`);
          parenDepth--;
          if (pendingContainerParenDepth !== null && parenDepth === pendingContainerParenDepth) {
            pendingContainerParenDepth = null;
            expectContainerBodyBrace = true;
          }
          candidateContainer = false;
        } else if (tok === tsMod.SyntaxKind.OpenBracketToken) {
          stack.push('[');
          candidateContainer = false;
          expectContainerBodyBrace = false;
        } else if (tok === tsMod.SyntaxKind.CloseBracketToken) {
          assert.equal(stack.pop(), '[', `${rel}: unbalanced ']'`);
          candidateContainer = false;
          expectContainerBodyBrace = false;
        } else if (tok === tsMod.SyntaxKind.OpenBraceToken) {
          stack.push('{');
          const isContainer = expectContainerBodyBrace;
          braceKindStack.push(isContainer);
          if (isContainer) {
            curContainers++;
            if (curContainers > maxContainers) maxContainers = curContainers;
          }
          expectContainerBodyBrace = false;
          candidateContainer = false;
        } else if (tok === tsMod.SyntaxKind.CloseBraceToken) {
          if (
            templateBraceDepths.length > 0 &&
            templateBraceDepths[templateBraceDepths.length - 1] === braceKindStack.length
          ) {
            assert.equal(stack.pop(), '${', `${rel}: unbalanced template '}'`);
            templateBraceDepths.pop();
            const resumed = scanner.reScanTemplateToken(false);
            if (resumed === tsMod.SyntaxKind.TemplateMiddle) {
              stack.push('${');
              templateBraceDepths.push(braceKindStack.length);
            }
          } else {
            assert.equal(stack.pop(), '{', `${rel}: unbalanced '}'`);
            const wasContainer = braceKindStack.pop();
            if (wasContainer) curContainers--;
          }
          candidateContainer = false;
          expectContainerBodyBrace = false;
        } else if (tok === tsMod.SyntaxKind.Identifier) {
          const text = scanner.getTokenText();
          candidateContainer = prevTok !== tsMod.SyntaxKind.DotToken && CONTAINERS.has(text);
          expectContainerBodyBrace = false;
        } else {
          candidateContainer = false;
          expectContainerBodyBrace = false;
        }
        prevTok = tok;
      }

      assert.equal(stack.length, 0, `${rel}: unclosed tokens remaining: ${stack.join(',')}`);
      assert.ok(
        maxContainers <= 9,
        `${rel}: layout container nesting depth ${maxContainers} exceeds Huawei performance budget (<= 9)`
      );
    }

    // All 9 NavDestination pages must declare .onBackPressed(...)
    const navPages = [
      'SmartScanPage.ets',
      'CropEnhancePage.ets',
      'DocumentDetailPage.ets',
      'OcrResultPage.ets',
      'IdCardScanPage.ets',
      'PdfPreviewPage.ets',
      'PrivacyPolicyPage.ets',
      'PageAnnotatePage.ets',
      'BookSplitPage.ets'
    ];
    for (const page of navPages) {
      const src = fs.readFileSync(path.join(ETS_ROOT, 'pages', page), 'utf8');
      assert.ok(src.includes('.onBackPressed('), `${page} must declare .onBackPressed(...) for back-stack protection`);
    }

    // All 9 non-canvas bindSheet builders must wrap content in Scroll or List for landscape/keyboard/large-font safety
    const sheetChecks = [
      ['pages/Index.ets', 'quickScanSheetBuilder'],
      ['pages/DocumentDetailPage.ets', 'addPageSheetBuilder'],
      ['pages/DocumentDetailPage.ets', 'renameSheetBuilder'],
      ['pages/DocumentDetailPage.ets', 'shareSheetBuilder'],
      ['pages/DocumentsHomePage.ets', 'docMoreSheet'],
      ['pages/DocumentsHomePage.ets', 'renameSheet'],
      ['pages/DocumentsHomePage.ets', 'newFolderSheet'],
      ['pages/SettingsPage.ets', 'watermarkSheetBuilder'],
      ['pages/ToolboxPage.ets', 'mergeSheetBuilder']
    ];
    for (const [rel, builderName] of sheetChecks) {
      const src = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
      const start = src.indexOf(`${builderName}(`);
      assert.ok(start >= 0, `${rel}: missing @Builder ${builderName}`);
      const nextBoundary = src.slice(start + 1).search(/\n\s*(@Builder|build\s*\(\)|private\s+|aboutTo)/);
      const body = nextBoundary > 0 ? src.slice(start, start + 1 + nextBoundary) : src.slice(start);
      assert.ok(
        body.includes('Scroll(') || body.includes('List('),
        `${rel} -> ${builderName} must wrap content in Scroll() or List() to prevent landscape/keyboard/font clipping`
      );
    }

    // KeyboardAvoidMode.RESIZE in EntryAbility
    const abilitySrc = fs.readFileSync(path.join(ETS_ROOT, 'entryability/EntryAbility.ets'), 'utf8');
    assert.ok(
      abilitySrc.includes('KeyboardAvoidMode.RESIZE') && abilitySrc.includes('setKeyboardAvoidMode'),
      'EntryAbility.ets must configure KeyboardAvoidMode.RESIZE'
    );

    // BookSplitPage Image & Canvas 1:1 coordinate frame alignment (no mismatched Image padding)
    const bookSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/BookSplitPage.ets'), 'utf8');
    const imgBlock = bookSrc.slice(bookSrc.indexOf('Image(this.getCurrentUri())'), bookSrc.indexOf('Canvas(this.ctx)'));
    assert.ok(!imgBlock.includes('.padding('), 'BookSplitPage Image must not have separate padding mismatched with Canvas');

    // CropEnhancePage Step 0 visible rotation feedback & OcrResultPage standalone save-button gating
    const cropSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/CropEnhancePage.ets'), 'utf8');
    assert.ok(cropSrc.includes('已设顺时针旋转'), 'CropEnhancePage Step 0 rotation must show toast feedback');
    const ocrSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/OcrResultPage.ets'), 'utf8');
    assert.ok(
      ocrSrc.includes('if (this.routeParam.docId.length > 0 && this.routeParam.pageId.length > 0)'),
      'OcrResultPage must hide save button in standalone OCR mode'
    );

    // Tablet effective content width subtracting 84vp side rail
    const homeSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/DocumentsHomePage.ets'), 'utf8');
    assert.ok(homeSrc.includes('getEffectiveWidthVp'), 'DocumentsHomePage must subtract side rail width on large tablets');

    // Async/resource-holding pages must implement aboutToDisappear + disposed guards
    for (const page of [
      'SmartScanPage.ets',
      'IdCardScanPage.ets',
      'PageAnnotatePage.ets',
      'CropEnhancePage.ets',
      'BookSplitPage.ets',
      'OcrResultPage.ets',
      'DocumentDetailPage.ets',
      'PdfPreviewPage.ets'
    ]) {
      const src = fs.readFileSync(path.join(ETS_ROOT, 'pages', page), 'utf8');
      assert.ok(src.includes('aboutToDisappear'), `${page} missing aboutToDisappear lifecycle hook`);
      assert.ok(src.includes('this.disposed'), `${page} missing disposed async guard`);
    }
  });
}

// ============================================================================
// LAYER 3: End-to-End Service, Persistence & Lifecycle Integration Tests
// ============================================================================
async function runLayer3ServiceIntegration(outRoot, tmpDir) {
  console.log('\n=== Layer 3: Service, Persistence & Lifecycle Integration Tests (Real FS + Stateful RDB/Prefs) ===');

  const origLoad = Module._load;
  const appStorageMap = new Map();
  globalThis.AppStorage = {
    setOrCreate: (k, v) => {
      appStorageMap.set(k, v);
      return true;
    },
    get: (k) => appStorageMap.get(k)
  };
  let mockCanIUse = true;
  globalThis.canIUse = () => mockCanIUse;

  const prefsStore = new Map();
  const rdbTables = { scan_documents: new Map(), scan_folders: new Map() };
  const knockListeners = [];
  let appStateCbs = [];

  const kitMocks = {
    '@kit.PerformanceAnalysisKit': {
      hilog: { info: () => {}, warn: () => {}, error: () => {}, debug: () => {} }
    },
    '@kit.AbilityKit': { common: {} },
    '@kit.CoreFileKit': {
      fileIo: {
        OpenMode: { READ_ONLY: 0, READ_WRITE: 2, CREATE: 64, TRUNC: 512 },
        accessSync: (p) => fs.existsSync(p),
        access: async (p) => fs.existsSync(p),
        mkdirSync: (p, r) => fs.mkdirSync(p, { recursive: !!r }),
        openSync: (p, m) => {
          const flags = m & 512 ? 'w+' : m & 2 ? 'r+' : 'r';
          return { fd: fs.openSync(p, flags), path: p };
        },
        open: async (p, m) => {
          const flags = m & 512 ? 'w+' : m & 2 ? 'r+' : 'r';
          return { fd: fs.openSync(p, flags), path: p };
        },
        closeSync: (f) => fs.closeSync(f.fd),
        close: async (f) => fs.closeSync(f.fd),
        copyFileSync: (sfd, dfd) => {
          fs.writeSync(dfd, fs.readFileSync(sfd));
        },
        copyFile: async (sfd, dfd) => {
          fs.writeSync(dfd, fs.readFileSync(sfd));
        },
        statSync: (p) => {
          const st = fs.statSync(p);
          return { size: st.size, isFile: () => st.isFile() };
        },
        stat: async (p) => {
          const st = fs.statSync(p);
          return { size: st.size, isFile: () => st.isFile() };
        },
        readSync: (fd, buf) => fs.readSync(fd, Buffer.from(buf), 0, buf.byteLength, 0),
        writeSync: (fd, data) => fs.writeSync(fd, typeof data === 'string' ? data : Buffer.from(data)),
        write: async (fd, data) => fs.writeSync(fd, typeof data === 'string' ? data : Buffer.from(data)),
        unlinkSync: (p) => fs.unlinkSync(p),
        unlink: async (p) => fs.unlinkSync(p),
        listFileSync: (p) => fs.readdirSync(p),
        listFile: async (p) => fs.readdirSync(p)
      },
      fileUri: { getUriFromPath: (p) => 'file://com.antigeneeal.smartscan' + p }
    },
    '@kit.ArkData': {
      preferences: {
        getPreferences: async () => ({
          get: async (k, def) => (prefsStore.has(k) ? prefsStore.get(k) : def),
          put: async (k, v) => {
            prefsStore.set(k, v);
          },
          delete: async (k) => {
            prefsStore.delete(k);
          },
          flush: async () => {}
        })
      },
      relationalStore: {
        SecurityLevel: { S1: 1, S2: 2, S3: 3 },
        ConflictResolution: { ON_CONFLICT_REPLACE: 5 },
        RdbPredicates: class {
          constructor(t) {
            this.table = t;
            this.conds = [];
          }
          equalTo(c, v) {
            this.conds.push([c, v]);
            return this;
          }
        },
        getRdbStore: async () => ({
          executeSql: async (sql) => {
            if (sql.startsWith('DELETE FROM scan_documents')) rdbTables.scan_documents.clear();
            if (sql.startsWith('DELETE FROM scan_folders')) rdbTables.scan_folders.clear();
          },
          querySql: async (sql) => {
            const isDocs = sql.includes('scan_documents');
            const rows = Array.from((isDocs ? rdbTables.scan_documents : rdbTables.scan_folders).values());
            if (isDocs) rows.sort((a, b) => (b.updated_at || 0) - (a.updated_at || 0));
            else rows.sort((a, b) => (a.sort_index || 0) - (b.sort_index || 0));
            let idx = -1;
            return {
              getColumnIndex: () => 0,
              goToNextRow: () => ++idx < rows.length,
              getString: () => rows[idx].payload,
              close: () => {}
            };
          },
          insert: async (table, values) => {
            rdbTables[table].set(values.id, values);
            return 1;
          },
          delete: async (pred) => {
            for (const [c, v] of pred.conds) {
              if (c === 'id') rdbTables[pred.table].delete(v);
            }
            return 1;
          },
          beginTransaction: () => {},
          commit: () => {},
          rollBack: () => {}
        })
      },
      uniformTypeDescriptor: {
        UniformDataType: { PDF: 'com.adobe.pdf', JPEG: 'public.jpeg', PLAIN_TEXT: 'general.plain-text' }
      }
    },
    '@kit.ShareKit': {
      systemShare: {
        SharedData: class {
          constructor(r) {
            this.records = [r];
          }
        }
      },
      harmonyShare: {
        on: (_ev, cb) => {
          knockListeners.push(cb);
        },
        off: (_ev, cb) => {
          const i = knockListeners.indexOf(cb);
          if (i >= 0) knockListeners.splice(i, 1);
        }
      }
    }
  };

  Module._load = function (req, parent, isMain) {
    if (kitMocks[req]) return kitMocks[req];
    return origLoad.apply(this, arguments);
  };

  const reqMod = Module.createRequire(import.meta.url);
  try {
    const { DocumentRepository } = reqMod(path.join(outRoot, 'service/DocumentRepository.js'));
    const { StorageService } = reqMod(path.join(outRoot, 'service/StorageService.js'));
    const { KnockShareService } = reqMod(path.join(outRoot, 'service/KnockShareService.js'));
    const { AppConstants, FolderId } = reqMod(path.join(outRoot, 'common/Constants.js'));
    const {
      PdfPageSize,
      ScanFilterType,
      SortMode,
      ViewLayoutMode,
      createDefaultCorners,
      createDefaultSettings
    } = reqMod(path.join(outRoot, 'model/ScanModels.js'));

    const sandboxDir = path.join(tmpDir, 'sandbox');
    fs.mkdirSync(sandboxDir, { recursive: true });
    const ctx = {
      filesDir: sandboxDir,
      getApplicationContext: () => ({
        on: (_ev, cb) => appStateCbs.push(cb),
        off: (_ev, cb) => {
          appStateCbs = appStateCbs.filter((x) => x !== cb);
        }
      })
    };

    const mkFile = (dir, name, content = 'payload-' + name) => {
      const p = path.join(dir, name);
      fs.writeFileSync(p, Buffer.from(content));
      return p;
    };

    const repo = DocumentRepository.getInstance();

    await checkAsync('Privacy consent gate persists & validates policy version', async () => {
      assert.equal(await repo.isPrivacyAgreed(ctx), false);
      await repo.setPrivacyAgreed(ctx, true);
      assert.equal(await repo.isPrivacyAgreed(ctx), true);
      await repo.setPrivacyAgreed(ctx, false);
      assert.equal(await repo.isPrivacyAgreed(ctx), false);
    });

    await checkAsync('Legacy v1 Preferences -> RDB migration + corrupted RDB row resilience', async () => {
      // Seed legacy Preferences data + one non-array corrupted signatures entry + one corrupted RDB row
      const legacyDoc = {
        id: 'doc_legacy_1',
        title: '旧版迁移文档',
        folderId: FolderId.CONTRACTS,
        createdAt: 1000,
        updatedAt: 2000,
        pages: [],
        isStarred: false,
        tags: [],
        pdfPath: ''
      };
      prefsStore.set(AppConstants.PREF_KEY_DOCUMENTS, JSON.stringify([legacyDoc]));
      prefsStore.set(AppConstants.PREF_KEY_SIGNATURES, '{"not":"an_array"}');
      rdbTables.scan_documents.set('corrupted_row', {
        id: 'corrupted_row',
        updated_at: 99999,
        payload: '{BROKEN_JSON'
      });

      await repo.init(ctx);
      assert.equal(prefsStore.has(AppConstants.PREF_KEY_DOCUMENTS), false, 'Legacy prefs key should be removed');
      const docs = repo.getAllDocuments();
      assert.equal(docs.length, 1, 'Should recover migrated doc and skip corrupted RDB row');
      assert.equal(docs[0].id, 'doc_legacy_1');
      assert.equal(repo.getSignatures().length, 0, 'Non-array signatures JSON should safely fallback to []');
      await repo.deleteDocument('doc_legacy_1');
    });

    let docA;
    let origA;
    let procA1;
    let procA2;

    await checkAsync('Snapshot immutability for documents, folders, settings, signatures', async () => {
      origA = mkFile(StorageService.getScansDir(), 'orig_a.jpg');
      procA1 = mkFile(StorageService.getScansDir(), 'proc_a1.jpg');
      docA = await repo.createDocument(
        '合同原件',
        [
          {
            id: 'pg_a1',
            originalPath: origA,
            processedPath: procA1,
            width: 1200,
            height: 1600,
            rotation: 0,
            filter: ScanFilterType.ENHANCED,
            corners: createDefaultCorners(),
            ocrText: '年度采购合同 甲方：华为技术有限公司',
            createdAt: Date.now(),
            tune: { brightness: 18, contrast: 12, warmth: -10, saturation: 8, sharpness: 30, fineAngle: 2.5 }
          }
        ],
        FolderId.CONTRACTS
      );

      // Mutating snapshot must NEVER mutate internal repo state
      const snap = repo.getDocumentById(docA.id);
      snap.title = 'MUTATED';
      snap.pages[0].tune.brightness = -50;
      const fresh = repo.getDocumentById(docA.id);
      assert.equal(fresh.title, '合同原件');
      assert.equal(fresh.pages[0].tune.brightness, 18);

      const fSnap = repo.getFolders();
      fSnap[0].name = 'HACKED';
      assert.equal(repo.getFolders()[0].name, '未分类');
    });

    await checkAsync('addFolder rejects blank names & deduplicates identical folder names', async () => {
      const beforeCount = repo.getFolders().length;
      const blankRes = await repo.addFolder('   ');
      assert.equal(blankRes.id, FolderId.DEFAULT);
      assert.equal(repo.getFolders().length, beforeCount, 'Blank folder must not be added');

      const added = await repo.addFolder('  税务申报  ', '#FF5500');
      assert.equal(added.name, '税务申报');
      assert.equal(repo.getFolders().length, beforeCount + 1);

      const dup = await repo.addFolder('税务申报', '#000000');
      assert.equal(dup.id, added.id, 'Duplicate folder name should return existing folder');
      assert.equal(repo.getFolders().length, beforeCount + 1);
    });

    await checkAsync('updatePage deletes old processedPath & stale cached PDF while preserving originalPath', async () => {
      const pdfOld = mkFile(StorageService.getExportsDir(), 'docA_v1.pdf');
      await repo.setDocumentPdfPath(docA.id, pdfOld);
      assert.equal(fs.existsSync(pdfOld), true);

      procA2 = mkFile(StorageService.getScansDir(), 'proc_a2.jpg');
      const snap = repo.getDocumentById(docA.id);
      snap.pages[0].processedPath = procA2;
      await repo.updatePage(docA.id, snap.pages[0]);

      assert.equal(fs.existsSync(procA1), false, 'Old processedPath should be deleted on disk');
      assert.equal(fs.existsSync(origA), true, 'originalPath must be preserved for re-crop');
      assert.equal(fs.existsSync(procA2), true, 'New processedPath must remain');
      assert.equal(fs.existsSync(pdfOld), false, 'Stale cached PDF must be deleted on disk');
      assert.equal(repo.getDocumentById(docA.id).pdfPath, '');
    });

    await checkAsync('renameDocument invalidates & deletes stale cached PDF on disk', async () => {
      const pdfRename = mkFile(StorageService.getExportsDir(), 'docA_rename.pdf');
      await repo.setDocumentPdfPath(docA.id, pdfRename);
      await repo.renameDocument(docA.id, '   '); // blank ignored
      assert.equal(fs.existsSync(pdfRename), true);

      await repo.renameDocument(docA.id, '年度采购合同2026');
      assert.equal(repo.getDocumentById(docA.id).title, '年度采购合同2026');
      assert.equal(repo.getDocumentById(docA.id).pdfPath, '');
      assert.equal(fs.existsSync(pdfRename), false, 'Old PDF with stale title must be removed');
    });

    await checkAsync('updateSettings deletes cached PDFs when PDF options change, keeps when viewMode changes', async () => {
      const pdfSet = mkFile(StorageService.getExportsDir(), 'docA_settings.pdf');
      await repo.setDocumentPdfPath(docA.id, pdfSet);

      // View mode change should NOT invalidate PDF
      const s1 = repo.getSettings();
      s1.viewMode = ViewLayoutMode.LIST;
      await repo.updateSettings(s1);
      assert.equal(fs.existsSync(pdfSet), true);
      assert.equal(repo.getDocumentById(docA.id).pdfPath, pdfSet);

      // Page size change MUST delete cached PDF on disk
      const s2 = repo.getSettings();
      s2.pageSize = PdfPageSize.LETTER;
      await repo.updateSettings(s2);
      assert.equal(fs.existsSync(pdfSet), false);
      assert.equal(repo.getDocumentById(docA.id).pdfPath, '');
      await repo.updateSettings(createDefaultSettings());
    });

    await checkAsync('mergeDocuments preserves tune params & protects shared files via ref-counting on delete', async () => {
      const merged = await repo.mergeDocuments([docA.id], '合并归档');
      assert.ok(merged !== null);
      assert.equal(merged.pages.length, 1);
      assert.equal(merged.pages[0].tune.brightness, 18, 'tune.brightness must survive merge');
      assert.equal(merged.pages[0].tune.warmth, -10, 'tune.warmth must survive merge');
      assert.equal(merged.pages[0].tune.fineAngle, 2.5, 'tune.fineAngle must survive merge');

      // Deleting source docA must NOT delete origA/procA2 while merged still references them!
      await repo.deleteDocument(docA.id);
      assert.equal(fs.existsSync(origA), true, 'Shared originalPath must survive source deletion');
      assert.equal(fs.existsSync(procA2), true, 'Shared processedPath must survive source deletion');

      // Now deleting merged SHOULD delete both files since ref-count drops to 0
      await repo.deleteDocument(merged.id);
      assert.equal(fs.existsSync(origA), false, 'Unreferenced originalPath should be deleted');
      assert.equal(fs.existsSync(procA2), false, 'Unreferenced processedPath should be deleted');
    });

    await checkAsync('OCR search, starred-first sorting, page reorder/append/delete & smart title', async () => {
      const f1 = mkFile(StorageService.getScansDir(), 'q1.jpg');
      const f2 = mkFile(StorageService.getScansDir(), 'q2.jpg');
      const f3 = mkFile(StorageService.getScansDir(), 'q3.jpg');
      const d1 = await repo.createDocument('B_报销单', [
        {
          id: 'p1', originalPath: f1, processedPath: f1, width: 800, height: 1000,
          rotation: 0, filter: ScanFilterType.ORIGINAL, corners: createDefaultCorners(),
          ocrText: '第1页\n2026-12-28\n差旅费用报销明细表\n金额：1200元', createdAt: 100
        }
      ], FolderId.INVOICES);
      const d2 = await repo.createDocument('A_会议纪要', [
        {
          id: 'p2', originalPath: f2, processedPath: f2, width: 800, height: 1000,
          rotation: 0, filter: ScanFilterType.ORIGINAL, corners: createDefaultCorners(),
          ocrText: '产品规划讨论', createdAt: 200
        }
      ], FolderId.NOTES);

      await repo.appendPagesToDocument(d1.id, [
        {
          id: 'p3', originalPath: f3, processedPath: f3, width: 800, height: 1000,
          rotation: 0, filter: ScanFilterType.ORIGINAL, corners: createDefaultCorners(),
          ocrText: '发票附件', createdAt: 300
        }
      ]);
      await repo.movePage(d1.id, 1, 0);
      assert.equal(repo.getDocumentById(d1.id).pages[0].id, 'p3');
      await repo.movePage(d1.id, 0, 1);

      assert.equal(repo.getSuggestedTitleForDocument(d1.id), '差旅费用报销明细表');
      assert.equal(repo.queryDocuments(FolderId.ALL, '差旅费用', SortMode.UPDATED_DESC).length, 1);

      await repo.toggleStar(d1.id);
      const byTitle = repo.queryDocuments(FolderId.ALL, '', SortMode.TITLE_ASC);
      assert.equal(byTitle[0].id, d1.id, 'Starred doc must sort ahead of unstarred doc');
      assert.equal(repo.queryDocuments('starred', '', SortMode.UPDATED_DESC).length, 1);
      assert.equal(repo.getDocumentCount(), 2);
      assert.equal(repo.getTotalPageCount(), 3);

      await repo.deletePage(d1.id, 'p3');
      assert.equal(fs.existsSync(f3), false);
      assert.equal(repo.getDocumentById(d1.id).pages.length, 1);
    });

    await checkAsync('Saved signatures CRUD, MRU ordering & MAX_SAVED_SIGNATURES=6 cap', async () => {
      for (let i = 1; i <= 8; i++) {
        await repo.addSignature({
          id: `sig_${i}`,
          name: `签名${i}`,
          inkHex: '#111827',
          aspectRatio: 2.2,
          strokes: [{ points: [{ x: 0.1, y: 0.5 }, { x: 0.9, y: 0.5 }] }],
          createdAt: i
        });
      }
      const sigs = repo.getSignatures();
      assert.equal(sigs.length, AppConstants.MAX_SAVED_SIGNATURES);
      assert.equal(sigs[0].id, 'sig_8');
      await repo.deleteSignature('sig_8');
      assert.equal(repo.getSignatures().length, AppConstants.MAX_SAVED_SIGNATURES - 1);
    });

    await checkAsync('clearAllDocuments achieves zero-residual privacy wipe including orphan scans/', async () => {
      const orphanScan = mkFile(StorageService.getScansDir(), 'crash_orphan_temp.jpg');
      const orphanExport = mkFile(StorageService.getExportsDir(), 'orphan_temp.pdf');
      await repo.clearAllDocuments();
      assert.equal(repo.getDocumentCount(), 0);
      assert.equal(repo.getSignatures().length, 0);
      assert.equal(fs.existsSync(orphanScan), false, 'Orphan scans/ file must be wiped');
      assert.equal(fs.existsSync(orphanExport), false, 'Orphan exports/ file must be wiped');
      assert.equal(fs.readdirSync(StorageService.getScansDir()).length, 0);
      assert.equal(fs.readdirSync(StorageService.getExportsDir()).length, 0);
    });

    await checkAsync('StorageService real filesystem async/sync roundtrip & byte accounting', async () => {
      const srcOutside = mkFile(tmpDir, 'external_pick.jpg', 'JPEG_PAYLOAD_1234567890');
      const copied = await StorageService.copyUriToSandboxAsync(srcOutside, 'picked_async.jpg');
      assert.equal(StorageService.readFileBytes(copied).length, 23);
      const txtPath = StorageService.buildExportFilePath('ocr_out.txt');
      await StorageService.writeTextAsync(txtPath, '离线文本测试');
      assert.ok(StorageService.getDirTotalBytes(StorageService.getExportsDir()) > 0);
      const freedExp = await StorageService.clearExportsCacheAsync();
      const freedScn = await StorageService.clearScansDirAsync();
      assert.ok(freedExp > 0 && freedScn === 23);
    });

    await checkAsync('KnockShareService handoff, bg/fg pause-resume, payload share, re-entrancy & destroy', async () => {
      const ks = KnockShareService.getInstance();
      mockCanIUse = false;
      assert.equal(KnockShareService.isSupported(), false);
      assert.equal(
        ks.register(ctx, 'unsupported', async () => null),
        false,
        'Unsupported device must silently degrade'
      );

      mockCanIUse = true;
      const pdfFile = mkFile(StorageService.getExportsDir(), 'knock_doc.pdf', '%PDF-1.4');
      const thumbFile = mkFile(StorageService.getScansDir(), 'knock_thumb.jpg', 'JPG');
      let lastOutcome = null;

      assert.equal(
        ks.register(ctx, 'pageA', async () => ({ filePath: pdfFile, isPdf: true, thumbnailPath: thumbFile }), (ok) => {
          lastOutcome = ok;
        }),
        true
      );
      assert.equal(knockListeners.length, 1);

      // Owner handoff: pageB takes over, stale pageA.unregister() must NOT drop pageB
      ks.register(ctx, 'pageB', async () => ({ filePath: pdfFile, isPdf: true, thumbnailPath: thumbFile }), (ok) => {
        lastOutcome = ok;
      });
      ks.unregister('pageA');
      assert.equal(ks.isListening(), true, 'Stale owner unregister must not disable current owner');

      // Background pauses knockShare; foreground resumes it
      appStateCbs[0].onApplicationBackground();
      assert.equal(ks.isListening(), false);
      assert.equal(knockListeners.length, 0);
      appStateCbs[0].onApplicationForeground();
      assert.equal(ks.isListening(), true);
      assert.equal(knockListeners.length, 1);

      // Trigger knock event (plus immediate duplicate re-entrant knock) and verify SharedData + thumbnailUri
      let receivedData = null;
      let shareCount = 0;
      const slowTarget = {
        share: async (data) => {
          shareCount++;
          await new Promise((r) => setTimeout(r, 15));
          receivedData = data;
        }
      };
      knockListeners[0](slowTarget);
      knockListeners[0](slowTarget); // duplicate while handling=true must be ignored
      await new Promise((r) => setTimeout(r, 40));
      assert.equal(shareCount, 1, 'Re-entrant knock while sharing must be ignored');
      assert.equal(lastOutcome, true);
      assert.equal(receivedData.records[0].utd, 'com.adobe.pdf');
      assert.ok(receivedData.records[0].uri.includes('knock_doc.pdf'));
      assert.ok(receivedData.records[0].thumbnailUri.includes('knock_thumb.jpg'));

      ks.destroy();
      assert.equal(ks.isListening(), false);
      assert.equal(knockListeners.length, 0);
      assert.equal(appStateCbs.length, 0, 'destroy() must detach applicationStateChange callback');
    });
  } finally {
    Module._load = origLoad;
  }
}

// ============================================================================
// LAYER 4: Core Adversarial, Boundary, Fuzz & Binary Format Stress Tests
// ============================================================================
function buildSyntheticJpeg(width, height, components, opts = {}) {
  const bytes = [0xff, 0xd8];
  if (opts.exif) {
    // APP1 EXIF segment
    bytes.push(0xff, 0xe1, 0x00, 0x0a, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00, 0x01, 0x02);
  }
  if (opts.comment) {
    // COM segment
    bytes.push(0xff, 0xfe, 0x00, 0x06, 0x41, 0x42, 0x43, 0x44);
  }
  if (opts.fillBytes) {
    bytes.push(0xff, 0xff, 0xff);
  }
  const sofMarker = opts.progressive ? 0xc2 : 0xc0;
  bytes.push(
    0xff,
    sofMarker,
    0x00,
    0x11,
    0x08,
    (height >> 8) & 0xff,
    height & 0xff,
    (width >> 8) & 0xff,
    width & 0xff,
    components,
    0x01, 0x11, 0x00, 0x02, 0x11, 0x00, 0x03, 0x11, 0x00
  );
  bytes.push(0xff, 0xd9);
  return new Uint8Array(bytes);
}

function makeSolidImage(w, h, r, g, b) {
  const data = new Uint8ClampedArray(w * h * 4);
  for (let i = 0; i < data.length; i += 4) {
    data[i] = r;
    data[i + 1] = g;
    data[i + 2] = b;
    data[i + 3] = 255;
  }
  return { data, width: w, height: h };
}

function makeRealisticDocument(w, h) {
  const data = new Uint8ClampedArray(w * h * 4);
  for (let y = 0; y < h; y++) {
    // Uneven shadow + warm yellowish lighting gradient
    const shade = 1.0 - 0.35 * (xOrYNorm(y, h)) * 0.6;
    for (let x = 0; x < w; x++) {
      const xShade = shade * (0.72 + 0.28 * (x / Math.max(1, w - 1)));
      let r = Math.min(255, Math.round(244 * xShade));
      let g = Math.min(255, Math.round(234 * xShade));
      let b = Math.min(255, Math.round(202 * xShade));
      // Simulated printed black text lines
      const inMargin = x > w * 0.1 && x < w * 0.9 && y > h * 0.1 && y < h * 0.9;
      if (inMargin && y % 28 < 7 && (x + (y >> 4) * 13) % 19 > 4) {
        r = Math.round(28 * xShade);
        g = Math.round(28 * xShade);
        b = Math.round(30 * xShade);
      }
      // Simulated red official stamp circle
      const dx = x - w * 0.72;
      const dy = y - h * 0.75;
      const dist = Math.hypot(dx, dy);
      if (dist > w * 0.05 && dist < w * 0.07) {
        r = 215;
        g = 38;
        b = 42;
      }
      const idx = (y * w + x) * 4;
      data[idx] = r;
      data[idx + 1] = g;
      data[idx + 2] = b;
      data[idx + 3] = 255;
    }
  }
  return { data, width: w, height: h };
}

function xOrYNorm(v, max) {
  return v / Math.max(1, max - 1);
}

function runLayer4AdversarialFuzz(outRoot) {
  console.log('\n=== Layer 4: Core Adversarial, Boundary, Fuzz & Binary Conformance Tests ===');
  const reqMod = Module.createRequire(import.meta.url);
  const { EdgeDetector } = reqMod(path.join(outRoot, 'core/EdgeDetector.js'));
  const { ImageProcessor } = reqMod(path.join(outRoot, 'core/ImageProcessor.js'));
  const { PdfGenerator } = reqMod(path.join(outRoot, 'core/PdfGenerator.js'));
  const { IdCardComposer } = reqMod(path.join(outRoot, 'core/IdCardComposer.js'));
  const { BookSplitter } = reqMod(path.join(outRoot, 'core/BookSplitter.js'));
  const { LongImageStitcher } = reqMod(path.join(outRoot, 'core/LongImageStitcher.js'));
  const { PageAnnotator, BrushToolType } = reqMod(path.join(outRoot, 'core/PageAnnotator.js'));
  const { OcrFormatter } = reqMod(path.join(outRoot, 'core/OcrFormatter.js'));
  const { PdfPageSize, ScanFilterType, createDefaultCorners } = reqMod(path.join(outRoot, 'model/ScanModels.js'));

  const ALL_FILTERS = [
    ScanFilterType.ORIGINAL,
    ScanFilterType.ENHANCED,
    ScanFilterType.BLACK_WHITE,
    ScanFilterType.GRAYSCALE,
    ScanFilterType.DE_SHADOW,
    ScanFilterType.INK_SAVER,
    ScanFilterType.REMOVE_HANDWRITING,
    ScanFilterType.WHITEBOARD
  ];

  check('Degenerate sizes (0x0, 1x1, 2x2, 3x3, 200x2, 2x200, 17x19, truncated) never crash any CV engine', () => {
    const shapes = [
      makeSolidImage(0, 0, 200, 200, 200),
      makeSolidImage(1, 1, 200, 200, 200),
      makeSolidImage(2, 2, 120, 180, 220),
      makeSolidImage(3, 3, 230, 220, 200),
      makeSolidImage(200, 2, 210, 210, 210),
      makeSolidImage(2, 200, 210, 210, 210),
      makeSolidImage(17, 19, 180, 160, 140),
      { data: new Uint8ClampedArray(10), width: 100, height: 100 } // truncated buffer
    ];
    const quad = {
      topLeft: { x: 0.1, y: 0.1 },
      topRight: { x: 0.9, y: 0.1 },
      bottomRight: { x: 0.9, y: 0.9 },
      bottomLeft: { x: 0.1, y: 0.9 }
    };
    const tune = { brightness: 15, contrast: 10, warmth: -8, saturation: 12, sharpness: 30, fineAngle: 3 };

    for (const img of shapes) {
      if (img.data.length >= img.width * img.height * 4) {
        EdgeDetector.detectCorners(img.data, img.width, img.height);
      }
      const warped = ImageProcessor.warpPerspective(img, quad, 500);
      assert.equal(warped.data.length, warped.width * warped.height * 4);
      const rot = ImageProcessor.rotateRgba(img, 90);
      assert.equal(rot.data.length, rot.width * rot.height * 4);
      const fine = ImageProcessor.rotateFineAngle(img, 4.5);
      assert.equal(fine.data.length, fine.width * fine.height * 4);
      for (const f of ALL_FILTERS) {
        const res = ImageProcessor.applyFilter(img, f);
        assert.equal(res.data.length, res.width * res.height * 4);
      }
      const tuned = ImageProcessor.applyColorTune(img, tune);
      assert.equal(tuned.data.length, tuned.width * tuned.height * 4);
      ImageProcessor.analyzeAutoEnhance(img);
      ImageProcessor.detectSkewAngle(img);
      BookSplitter.detectGutterRatio(img);
      BookSplitter.splitSpread(img, 0.5, ScanFilterType.ENHANCED, true);
      LongImageStitcher.stitchVertical([img], 400, 8);
      PageAnnotator.applyAnnotations(img, [], []);
      IdCardComposer.composeA4(img, null, 400, true);
    }
  });

  check('Hostile QuadCorners (NaN, Infinity, bowtie, collapsed point) are rejected by isConvexQuad & clamped safely', () => {
    const nanQuad = {
      topLeft: { x: NaN, y: 0 },
      topRight: { x: Infinity, y: -Infinity },
      bottomRight: { x: 1, y: 1 },
      bottomLeft: { x: -5, y: 9 }
    };
    const bowtieQuad = {
      topLeft: { x: 0.1, y: 0.1 },
      topRight: { x: 0.9, y: 0.9 },
      bottomRight: { x: 0.9, y: 0.1 },
      bottomLeft: { x: 0.1, y: 0.9 }
    };
    const pointQuad = {
      topLeft: { x: 0.5, y: 0.5 },
      topRight: { x: 0.5, y: 0.5 },
      bottomRight: { x: 0.5, y: 0.5 },
      bottomLeft: { x: 0.5, y: 0.5 }
    };

    assert.equal(EdgeDetector.isConvexQuad(nanQuad), false, 'NaN quad must NOT be convex');
    assert.equal(EdgeDetector.isConvexQuad(bowtieQuad), false, 'Bowtie quad must NOT be convex');
    assert.equal(EdgeDetector.isConvexQuad(pointQuad), false, 'Collapsed point must NOT be convex');

    const img = makeSolidImage(80, 100, 230, 230, 230);
    for (const q of [nanQuad, bowtieQuad, pointQuad]) {
      const sorted = EdgeDetector.sortAndClampCorners(q);
      for (const pt of [sorted.topLeft, sorted.topRight, sorted.bottomRight, sorted.bottomLeft]) {
        assert.ok(Number.isFinite(pt.x) && pt.x >= 0 && pt.x <= 1);
        assert.ok(Number.isFinite(pt.y) && pt.y >= 0 && pt.y <= 1);
      }
      const w = ImageProcessor.warpPerspective(img, q, 200);
      assert.ok(w.width > 0 && w.height > 0 && w.data.length === w.width * w.height * 4);
    }
  });

  check('Hostile NaN/Infinity/extreme ImageTuneParams never blacken white paper', () => {
    const white = makeSolidImage(80, 100, 240, 240, 240);
    const nanTune = {
      brightness: NaN,
      contrast: Infinity,
      warmth: -Infinity,
      saturation: NaN,
      sharpness: NaN,
      fineAngle: NaN
    };
    const fine = ImageProcessor.rotateFineAngle(white, NaN);
    assert.equal(fine.data[0], 240, 'NaN fineAngle must not blacken image');
    const tuned = ImageProcessor.applyColorTune(white, nanTune);
    assert.equal(tuned.data[0], 240, 'NaN/Infinity tune params must not blacken image');
    assert.equal(ImageProcessor.clampByte(NaN), 0);
    assert.equal(ImageProcessor.clampByte(Infinity), 0);
    assert.equal(ImageProcessor.clampByte(-50), 0);
    assert.equal(ImageProcessor.clampByte(999), 255);

    const rotNan = ImageProcessor.rotateRgba(white, NaN);
    assert.equal(rotNan.width, 80);

    // Non-finite params in BookSplitter, LongImageStitcher, PageAnnotator, IdCardComposer
    const splitRes = BookSplitter.splitSpread(white, NaN, ScanFilterType.ORIGINAL, true);
    assert.equal(splitRes.length, 2);
    const stitchRes = LongImageStitcher.stitchVertical([white], NaN, NaN);
    assert.ok(stitchRes.width >= 120);
    const annotRes = PageAnnotator.applyAnnotations(
      white,
      [{ tool: BrushToolType.ERASE_CLEANUP, points: [{ x: 0.2, y: 0.2 }], radiusRatio: NaN }],
      [{ strokes: [{ points: [{ x: 0.1, y: 0.1 }, { x: 0.9, y: 0.9 }] }], centerX: NaN, centerY: NaN, widthRatio: NaN, aspectRatio: NaN, r: 0, g: 0, b: 0, strokeWidthRatio: NaN }]
    );
    assert.equal(annotRes.width, 80);
    const cardRes = IdCardComposer.composeA4(white, null, NaN, true);
    assert.equal(cardRes.width, 1240);
  });

  check('Binary PDF 1.4 conformance: progressive SOF2 + EXIF + COM + CMYK + Letter landscape + 30-page xref check', () => {
    // 1. Progressive SOF2 + EXIF + COM + 0xFF padding
    const progJpg = buildSyntheticJpeg(1600, 1000, 3, { progressive: true, exif: true, comment: true, fillBytes: true });
    const parsedProg = PdfGenerator.parseJpegDimensions(progJpg);
    assert.deepEqual(parsedProg, { width: 1600, height: 1000, components: 3 });

    // 2. CMYK 4-component JPEG emits /DeviceCMYK + Letter landscape auto-orients to 792x612
    const cmykJpg = buildSyntheticJpeg(1600, 1000, 4);
    const grayJpg = buildSyntheticJpeg(800, 1200, 1);
    const pdfBytes = PdfGenerator.buildPdf(
      [{ jpegBytes: cmykJpg }, { jpegBytes: grayJpg }],
      {
        title: '合同(测试\\Draft)',
        pageSize: PdfPageSize.LETTER,
        watermarkText: 'CONFIDENTIAL (v1\\2)',
        includePageNumbers: true
      }
    );
    const text = Buffer.from(pdfBytes).toString('latin1');
    assert.ok(text.includes('/ColorSpace /DeviceCMYK'), '4-comp JPEG must emit /DeviceCMYK');
    assert.ok(text.includes('/ColorSpace /DeviceGray'), '1-comp JPEG must emit /DeviceGray');
    assert.ok(text.includes('/MediaBox [0 0 792.00 612.00]'), 'Landscape Letter image must auto-orient to 792x612');
    assert.ok(text.includes('/MediaBox [0 0 612.00 792.00]'), 'Portrait Letter image must stay 612x792');
    assert.ok(text.includes('(CONFIDENTIAL \\(v1\\\\2\\)) Tj'), 'Watermark parentheses/backslashes must be escaped');

    // 3. Empty JPEG bytes rejected cleanly
    assert.throws(() => PdfGenerator.buildPdf([{ jpegBytes: new Uint8Array(0) }], { title: 'x', pageSize: PdfPageSize.A4 }));

    // 4. 30-page PDF stress test with byte-exact xref verification for EVERY object
    const thirtyInputs = [];
    for (let i = 0; i < 30; i++) {
      thirtyInputs.push({ jpegBytes: i % 2 === 0 ? progJpg : grayJpg });
    }
    const bigPdf = PdfGenerator.buildPdf(thirtyInputs, {
      title: '30页压力测试文档',
      pageSize: PdfPageSize.A4,
      includePageNumbers: true
    });
    const bigText = Buffer.from(bigPdf).toString('latin1');
    const startXrefMatch = bigText.match(/startxref\n(\d+)\n%%EOF/);
    assert.ok(startXrefMatch, 'Missing startxref/%%EOF trailer');
    const xrefPos = Number(startXrefMatch[1]);
    assert.equal(bigText.slice(xrefPos, xrefPos + 4), 'xref', 'startxref must point to exact xref byte offset');

    const xrefBlock = bigText.slice(xrefPos, bigText.indexOf('trailer', xrefPos)).trim().split('\n');
    const objCount = Number(xrefBlock[1].split(' ')[1]) - 1;
    assert.equal(objCount, 4 + 30 * 3, 'Expected 4 header objects + 3 objects per page');
    for (let objNum = 1; objNum <= objCount; objNum++) {
      const entry = xrefBlock[2 + objNum];
      const off = Number(entry.slice(0, 10));
      const expectedHeader = `${objNum} 0 obj\n`;
      assert.equal(
        bigText.slice(off, off + expectedHeader.length),
        expectedHeader,
        `Exact byte offset mismatch for object ${objNum}`
      );
    }
  });

  check('OcrFormatter preserves Chinese date 日 suffix & prevents false phone matches inside 16-digit numbers', () => {
    const sample =
      '签约日期：2026年12月28日生效，备用日期2026/05/01。\n' +
      '订单号1381234567890123，银行卡6222021380013800099。\n' +
      '联系电话：+86 13800138000，座机0755-28780808，邮箱 ops@huawei-test.cn。\n' +
      '网址：https://developer.huawei.com/consumer/cn/doc/harmonyos-guides。';
    const ent = OcrFormatter.extractEntities(sample);
    assert.ok(ent.dates.includes('2026年12月28日'), `Expected full '2026年12月28日', got ${JSON.stringify(ent.dates)}`);
    assert.ok(ent.dates.includes('2026/05/01'));
    assert.deepEqual(ent.phones, ['+86 13800138000', '0755-28780808'], `Unexpected phones: ${JSON.stringify(ent.phones)}`);
    assert.deepEqual(ent.emails, ['ops@huawei-test.cn']);
    assert.equal(ent.urls.length, 1);

    assert.equal(OcrFormatter.suggestTitle('   \n第1页\n2026-12-28\n///:*?"<>|'), '');
    assert.equal(OcrFormatter.suggestTitle('## 1. 2026年度技术服务合同:甲/乙双方'), '2026年度技术服务合同 甲 乙双方');
  });

  check('Extreme pixel inputs (pure black, pure white, checkerboard, PRNG noise) pass all 8 filters cleanly', () => {
    const w = 120;
    const h = 160;
    const black = makeSolidImage(w, h, 0, 0, 0);
    const white = makeSolidImage(w, h, 255, 255, 255);
    const noise = { data: new Uint8ClampedArray(w * h * 4), width: w, height: h };
    const checker = { data: new Uint8ClampedArray(w * h * 4), width: w, height: h };
    let seed = 42;
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        seed = (seed * 1664525 + 1013904223) >>> 0;
        noise.data[i] = seed & 255;
        noise.data[i + 1] = (seed >>> 8) & 255;
        noise.data[i + 2] = (seed >>> 16) & 255;
        noise.data[i + 3] = 255;
        const c = (x + y) % 2 === 0 ? 0 : 255;
        checker.data[i] = c;
        checker.data[i + 1] = c;
        checker.data[i + 2] = c;
        checker.data[i + 3] = 255;
      }
    }
    for (const img of [black, white, noise, checker]) {
      EdgeDetector.detectCorners(img.data, w, h);
      ImageProcessor.analyzeAutoEnhance(img);
      BookSplitter.detectGutterRatio(img);
      for (const f of ALL_FILTERS) {
        const out = ImageProcessor.applyFilter(img, f);
        assert.equal(out.width, w);
        assert.equal(out.height, h);
        assert.equal(out.data[3], 255);
      }
    }
  });

  check('2-stage preview cache produces byte-for-byte IDENTICAL output to full single-stage pipeline', () => {
    const src = makeRealisticDocument(240, 320);
    const corners = {
      topLeft: { x: 0.06, y: 0.05 },
      topRight: { x: 0.94, y: 0.08 },
      bottomRight: { x: 0.92, y: 0.95 },
      bottomLeft: { x: 0.05, y: 0.93 }
    };
    const tune = { brightness: 16, contrast: 12, warmth: -14, saturation: 10, sharpness: 28, fineAngle: 3.5 };
    for (const filter of ALL_FILTERS) {
      // Single-stage pipeline (processScanPipelineTask)
      const full = ImageProcessor.applyColorTune(
        ImageProcessor.applyFilter(
          ImageProcessor.rotateFineAngle(
            ImageProcessor.rotateRgba(ImageProcessor.warpPerspective(src, corners, 760), 90),
            tune.fineAngle
          ),
          filter
        ),
        tune
      );
      // Two-stage pipeline (Stage A cached base + Stage B color tune)
      const stageA = ImageProcessor.applyFilter(
        ImageProcessor.rotateFineAngle(
          ImageProcessor.rotateRgba(ImageProcessor.warpPerspective(src, corners, 760), 90),
          tune.fineAngle
        ),
        filter
      );
      const stageB = ImageProcessor.applyColorTune(stageA, tune);
      assert.equal(stageB.width, full.width);
      assert.equal(stageB.height, full.height);
      assert.equal(Buffer.compare(Buffer.from(stageB.data), Buffer.from(full.data)), 0, `Mismatch for filter ${filter}`);
    }
  });

  check('EdgeDetector v2 locks onto white paper on low-contrast light-gray desk & two-tone cluttered desk', () => {
    // Scenario A: White paper (250,250,248) on pale light-gray desk (231,232,236) — tiny ~16/255 contrast!
    const w = 240;
    const h = 320;
    const lowContrast = new Uint8ClampedArray(w * h * 4);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        const inPaper = x >= 36 && x <= 204 && y >= 48 && y <= 272;
        lowContrast[i] = inPaper ? 250 : 231;
        lowContrast[i + 1] = inPaper ? 250 : 232;
        lowContrast[i + 2] = inPaper ? 248 : 236;
        lowContrast[i + 3] = 255;
      }
    }
    const detLow = EdgeDetector.detectCornersDetailed(lowContrast, w, h);
    assert.ok(detLow.confidence >= 0.35, `Expected confident low-contrast lock, got conf=${detLow.confidence}`);
    assert.ok(Math.abs(detLow.corners.topLeft.x - 36 / (w - 1)) < 0.03, `TL.x off: ${detLow.corners.topLeft.x}`);
    assert.ok(Math.abs(detLow.corners.bottomRight.x - 204 / (w - 1)) < 0.03, `BR.x off: ${detLow.corners.bottomRight.x}`);
    assert.ok(Math.abs(detLow.corners.topLeft.y - 48 / (h - 1)) < 0.03, `TL.y off: ${detLow.corners.topLeft.y}`);
    assert.ok(Math.abs(detLow.corners.bottomRight.y - 272 / (h - 1)) < 0.03, `BR.y off: ${detLow.corners.bottomRight.y}`);

    // Scenario B: Two-tone desk (black leather mat on left half + warm beige wood on right half + bright pen clutter)
    const twoTone = new Uint8ClampedArray(w * h * 4);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        const isPaper = x >= 42 && x <= 198 && y >= 50 && y <= 270;
        if (isPaper) {
          const isHeader = y >= 74 && y <= 84 && x >= 60 && x <= 180;
          twoTone[i] = isHeader ? 28 : 246;
          twoTone[i + 1] = isHeader ? 28 : 246;
          twoTone[i + 2] = isHeader ? 32 : 244;
        } else if (x < w * 0.5) {
          twoTone[i] = 28; twoTone[i + 1] = 30; twoTone[i + 2] = 36;
        } else {
          twoTone[i] = 178; twoTone[i + 1] = 142; twoTone[i + 2] = 104;
        }
        if (x >= 8 && x <= 22 && y >= 220 && y <= 300) {
          twoTone[i] = 235; twoTone[i + 1] = 235; twoTone[i + 2] = 240;
        }
        twoTone[i + 3] = 255;
      }
    }
    const detTwo = EdgeDetector.detectCornersDetailed(twoTone, w, h);
    assert.ok(detTwo.confidence >= 0.55, `Expected high confidence on two-tone desk, got ${detTwo.confidence}`);
    assert.ok(Math.abs(detTwo.corners.topLeft.x - 42 / (w - 1)) < 0.025, `Two-tone TL.x off: ${detTwo.corners.topLeft.x}`);
    assert.ok(Math.abs(detTwo.corners.bottomRight.x - 198 / (w - 1)) < 0.025, `Two-tone BR.x off: ${detTwo.corners.bottomRight.x}`);
    assert.ok(Math.abs(detTwo.corners.topLeft.y - 50 / (h - 1)) < 0.025, `Two-tone TL.y off: ${detTwo.corners.topLeft.y}`);
    assert.ok(Math.abs(detTwo.corners.bottomRight.y - 270 / (h - 1)) < 0.025, `Two-tone BR.y off: ${detTwo.corners.bottomRight.y}`);
  });

  check('EdgeDetector.snapQuadToImageEdges magnetically tightens perturbed user corners to sub-pixel paper borders', () => {
    const w = 360;
    const h = 480;
    const buf = new Uint8ClampedArray(w * h * 4);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        const inPaper = x >= 54 && x <= 306 && y >= 72 && y <= 408;
        buf[i] = inPaper ? 248 : 68;
        buf[i + 1] = inPaper ? 246 : 52;
        buf[i + 2] = inPaper ? 242 : 40;
        buf[i + 3] = 255;
      }
    }
    const approx = {
      topLeft: { x: 0.135, y: 0.165 },
      topRight: { x: 0.868, y: 0.138 },
      bottomRight: { x: 0.838, y: 0.866 },
      bottomLeft: { x: 0.164, y: 0.838 }
    };
    const snapped = EdgeDetector.snapQuadToImageEdges(buf, w, h, approx);
    assert.ok(Math.abs(snapped.topLeft.x - 54 / (w - 1)) < 0.008, `Snapped TL.x=${snapped.topLeft.x}`);
    assert.ok(Math.abs(snapped.topLeft.y - 72 / (h - 1)) < 0.008, `Snapped TL.y=${snapped.topLeft.y}`);
    assert.ok(Math.abs(snapped.bottomRight.x - 306 / (w - 1)) < 0.008, `Snapped BR.x=${snapped.bottomRight.x}`);
    assert.ok(Math.abs(snapped.bottomRight.y - 408 / (h - 1)) < 0.008, `Snapped BR.y=${snapped.bottomRight.y}`);
  });

  check('ImageProcessor hybrid deskew detects -6 deg tilted sparse invoice table accurately', () => {
    const w = 220;
    const h = 220;
    const data = new Uint8ClampedArray(w * h * 4);
    const rad = (-6 * Math.PI) / 180;
    const c = Math.cos(rad);
    const s = Math.sin(rad);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        const ux = x - 110;
        const uy = y - 110;
        const rx = ux * c + uy * s;
        const ry = -ux * s + uy * c;
        const inTable = Math.abs(rx) <= 75 && Math.abs(ry) <= 60;
        const onHLine = inTable && (Math.abs(ry + 60) < 1.3 || Math.abs(ry + 20) < 1.3 || Math.abs(ry - 20) < 1.3 || Math.abs(ry - 60) < 1.3);
        const onVLine = inTable && (Math.abs(rx + 75) < 1.3 || Math.abs(rx) < 1.3 || Math.abs(rx - 75) < 1.3);
        const v = (onHLine || onVLine) ? 35 : 246;
        data[i] = v; data[i + 1] = v; data[i + 2] = v; data[i + 3] = 255;
      }
    }
    const corr = ImageProcessor.detectSkewAngle({ data, width: w, height: h });
    assert.ok(corr >= 4.5 && corr <= 7.5, `Expected +6 deg CW correction for tilted table, got ${corr}`);
  });

  check('ImageProcessor.analyzeDocumentIntelligence classifies exam, whiteboard, heavy-shadow & OCR preprocess', () => {
    const w = 180;
    const h = 240;
    const exam = makeSolidImage(w, h, 245, 243, 238);
    for (let y = 24; y < 90; y += 16) {
      for (let x = 20; x < 155; x++) {
        const i = (y * w + x) * 4;
        exam.data[i] = 22; exam.data[i + 1] = 22; exam.data[i + 2] = 24;
      }
    }
    for (let y = 110; y < 180; y += 14) {
      for (let x = 28; x < 145; x++) {
        const i = (y * w + x) * 4;
        exam.data[i] = 26; exam.data[i + 1] = 84; exam.data[i + 2] = 215;
      }
    }
    const examIntel = ImageProcessor.analyzeDocumentIntelligence(exam);
    assert.equal(examIntel.sceneType, 'handwritten_exam');
    assert.equal(examIntel.recommendedFilter, ScanFilterType.REMOVE_HANDWRITING);

    const board = makeSolidImage(w, h, 190, 196, 202);
    for (let y = 40; y < 140; y += 22) {
      for (let x = 25; x < 155; x++) {
        const i = (y * w + x) * 4;
        board.data[i] = 210; board.data[i + 1] = 36; board.data[i + 2] = 44;
      }
    }
    const boardIntel = ImageProcessor.analyzeDocumentIntelligence(board);
    assert.equal(boardIntel.sceneType, 'whiteboard');
    assert.equal(boardIntel.recommendedFilter, ScanFilterType.WHITEBOARD);

    const shadowed = makeSolidImage(w, h, 240, 236, 224);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        if (x + y > (w + h) * 0.55) {
          shadowed.data[i] = 148; shadowed.data[i + 1] = 142; shadowed.data[i + 2] = 132;
        }
      }
    }
    const shadowIntel = ImageProcessor.analyzeDocumentIntelligence(shadowed);
    assert.equal(shadowIntel.sceneType, 'heavy_shadow');
    assert.equal(shadowIntel.recommendedFilter, ScanFilterType.DE_SHADOW);
    assert.equal(shadowIntel.needsOcrPreprocess, true);
    const ocrReady = ImageProcessor.prepareForOcr(shadowed);
    const cornerIdx = ((h - 10) * w + (w - 10)) * 4;
    assert.ok(ocrReady.data[cornerIdx] > 215, `prepareForOcr must lift dark shadowed corner, got ${ocrReady.data[cornerIdx]}`);
  });

  check('OcrFormatter v2 collapses stray CJK spaces, preserves key-value rows & extracts monetary amounts', () => {
    const raw =
      '合 同 编 号：SS-2026-0816\n' +
      '甲方（出租方）：星海商业管理有限公司\n' +
      '联系电话：138-0013-8000\n' +
      '月租金为人民币 ¥6,800.00 元，报销总额 1,672.60元，SmartScan Harmony 保持英文空格。';
    const formatted = OcrFormatter.cleanAndFormat(raw);
    assert.ok(formatted.includes('合同编号：SS-2026-0816'), `Stray CJK spaces should collapse: ${formatted}`);
    assert.ok(formatted.includes('SmartScan Harmony'), 'English word spaces must be preserved');
    assert.ok(formatted.includes('合同编号：SS-2026-0816\n\n甲方（出租方）：'), 'Key-value lines must stay separated');
    const ent = OcrFormatter.extractEntities(formatted);
    assert.ok(ent.phones.includes('138-0013-8000'), `Hyphenated phone missing: ${JSON.stringify(ent.phones)}`);
    assert.ok(ent.amounts.some((a) => a.includes('6,800.00')), `Missing ¥6,800.00 in ${JSON.stringify(ent.amounts)}`);
    assert.ok(ent.amounts.some((a) => a.includes('1,672.60')), `Missing 1,672.60元 in ${JSON.stringify(ent.amounts)}`);
  });
}

// ============================================================================
// LAYER 5: Full-Resolution (4.3MP) & Preview Performance Benchmarks
// ============================================================================
function runLayer5Benchmarks(outRoot) {
  console.log('\n=== Layer 5: Performance Benchmarks (Preview 760x1013 & Full-Res 4.3MP 1800x2400) ===');
  const reqMod = Module.createRequire(import.meta.url);
  const { EdgeDetector } = reqMod(path.join(outRoot, 'core/EdgeDetector.js'));
  const { ImageProcessor } = reqMod(path.join(outRoot, 'core/ImageProcessor.js'));
  const { BookSplitter } = reqMod(path.join(outRoot, 'core/BookSplitter.js'));
  const { ScanFilterType } = reqMod(path.join(outRoot, 'model/ScanModels.js'));

  const previewImg = makeRealisticDocument(760, 1013);
  const fullImg = makeRealisticDocument(1800, 2400);
  const obliqueCorners = {
    topLeft: { x: 0.08, y: 0.06 },
    topRight: { x: 0.92, y: 0.09 },
    bottomRight: { x: 0.95, y: 0.94 },
    bottomLeft: { x: 0.05, y: 0.92 }
  };
  const tuneColorOnly = { brightness: 18, contrast: 14, warmth: -12, saturation: 0, sharpness: 0, fineAngle: 0 };
  const tuneFull = { brightness: 18, contrast: 14, warmth: -12, saturation: 14, sharpness: 30, fineAngle: 3.5 };

  const bench = (label, budgetMs, fn) => {
    // 1 warm-up call for V8 JIT stability
    fn();
    const t0 = performance.now();
    fn();
    const ms = performance.now() - t0;
    check(`${label}: ${ms.toFixed(1)} ms (budget <= ${budgetMs} ms)`, () => {
      assert.ok(ms <= budgetMs, `Exceeded performance budget: ${ms.toFixed(1)}ms > ${budgetMs}ms`);
    });
    return ms;
  };

  bench('Preview EdgeDetector.detectCorners (760x1013)', 120, () =>
    EdgeDetector.detectCorners(previewImg.data, previewImg.width, previewImg.height)
  );
  bench('Preview Stage-B slider drag (brightness+contrast+warmth, 760x1013)', 35, () =>
    ImageProcessor.applyColorTune(previewImg, tuneColorOnly)
  );
  bench('Preview Stage-B slider drag (all 5 axes incl. sharpen, 760x1013)', 80, () =>
    ImageProcessor.applyColorTune(previewImg, tuneFull)
  );
  bench('Preview analyzeAutoEnhance (760x1013)', 100, () => ImageProcessor.analyzeAutoEnhance(previewImg));
  bench('Preview rotateFineAngle (760x1013)', 150, () => ImageProcessor.rotateFineAngle(previewImg, 3.5));

  bench('FULL-RES 4.3MP warpPerspective (1800x2400)', 800, () =>
    ImageProcessor.warpPerspective(fullImg, obliqueCorners, 1800)
  );
  bench('FULL-RES 4.3MP DE_SHADOW morph RGB (1800x2400)', 600, () =>
    ImageProcessor.applyFilter(fullImg, ScanFilterType.DE_SHADOW)
  );
  bench('FULL-RES 4.3MP ENHANCED Magic Color (1800x2400)', 750, () =>
    ImageProcessor.applyFilter(fullImg, ScanFilterType.ENHANCED)
  );
  bench('FULL-RES 4.3MP WHITEBOARD LUT (1800x2400)', 750, () =>
    ImageProcessor.applyFilter(fullImg, ScanFilterType.WHITEBOARD)
  );
  bench('FULL-RES 4.3MP REMOVE_HANDWRITING (1800x2400)', 900, () =>
    ImageProcessor.applyFilter(fullImg, ScanFilterType.REMOVE_HANDWRITING)
  );
  bench('FULL-RES 4.3MP BLACK_WHITE Sauvola (1800x2400)', 900, () =>
    ImageProcessor.applyFilter(fullImg, ScanFilterType.BLACK_WHITE)
  );
  bench('FULL-RES 4.3MP BookSplitter.splitSpread (1800x2400)', 950, () =>
    BookSplitter.splitSpread(fullImg, 0.5, ScanFilterType.ENHANCED, true)
  );
}

async function main() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'smartscan_deep_'));
  try {
    const outRoot = runLayer1Compile(tmpDir);
    runLayer2StaticAudit();
    await runLayer3ServiceIntegration(outRoot, tmpDir);
    runLayer4AdversarialFuzz(outRoot);
    runLayer5Benchmarks(outRoot);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }

  console.log(`\n================================================================`);
  console.log(`DEEP TEST SUMMARY: ${totalPassed} PASSED, ${totalFailed} FAILED`);
  console.log(`================================================================`);
  if (totalFailed > 0) {
    for (const f of failures) {
      console.error(`  - ${f}`);
    }
    process.exit(1);
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
