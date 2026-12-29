export enum ScanFilterType {
  ORIGINAL = 'original',
  ENHANCED = 'enhanced',
  BLACK_WHITE = 'black_white',
  GRAYSCALE = 'grayscale',
  DE_SHADOW = 'de_shadow',
  INK_SAVER = 'ink_saver',
  REMOVE_HANDWRITING = 'remove_handwriting',
  WHITEBOARD = 'whiteboard'
}

export enum PdfPageSize {
  A4 = 'A4',
  LETTER = 'Letter',
  FIT_IMAGE = 'FitImage'
}

export enum ScanLaunchMode {
  DOCUMENT = 'document',
  SHEET = 'sheet'
}

export enum SortMode {
  UPDATED_DESC = 'updated_desc',
  CREATED_DESC = 'created_desc',
  TITLE_ASC = 'title_asc',
  PAGE_COUNT_DESC = 'page_count_desc'
}

export enum ViewLayoutMode {
  GRID = 'grid',
  LIST = 'list'
}

/** PDF 导出体积/清晰度档位（对标 Adobe Scan / 扫描全能王压缩控制）。 */
export enum PdfCompressionLevel {
  HIGH = 'high',
  STANDARD = 'standard',
  COMPACT = 'compact'
}

export interface Point2D {
  x: number; // Normalized [0, 1] in image space
  y: number; // Normalized [0, 1] in image space
}

export interface QuadCorners {
  topLeft: Point2D;
  topRight: Point2D;
  bottomRight: Point2D;
  bottomLeft: Point2D;
}

/** 单条手写签名笔画（归一化 0..1 坐标）。 */
export interface SignatureStroke {
  points: Point2D[];
}

/** 本地保存的可复用手写签名（纯矢量笔画，体积小、任意缩放清晰）。 */
export interface SavedSignature {
  id: string;
  name: string;
  inkHex: string;
  aspectRatio: number;
  strokes: SignatureStroke[];
  createdAt: number;
}

/** 离线图像微调与 AI 矫正参数（亮度/对比度/色温/饱和度/锐度/倾角拉直）。 */
export interface ImageTuneParams {
  /** 亮度微调：-50 ~ +50 */
  brightness: number;
  /** 对比度微调：-50 ~ +50 */
  contrast: number;
  /** 色温微调：-50（冷白去黄） ~ +50（暖调护眼） */
  warmth: number;
  /** 饱和度微调：-50 ~ +50（增强红章/彩图或淡化彩噪） */
  saturation: number;
  /** 细节锐化：0 ~ 100 */
  sharpness: number;
  /** 水平倾角拉直：-15 ~ +15 度 */
  fineAngle: number;
}

export interface ScanPage {
  id: string;
  originalPath: string;
  processedPath: string;
  width: number;
  height: number;
  rotation: number; // 0, 90, 180, 270
  filter: ScanFilterType;
  corners: QuadCorners;
  ocrText: string;
  createdAt: number;
  /** 可选：兼容旧数据库记录，缺失时按全零默认参数处理。 */
  tune?: ImageTuneParams;
}

export interface ScanDocument {
  id: string;
  title: string;
  folderId: string;
  createdAt: number;
  updatedAt: number;
  pages: ScanPage[];
  isStarred: boolean;
  tags: string[];
  pdfPath: string;
}

export interface ScanFolder {
  id: string;
  name: string;
  colorHex: string;
}

export interface AppSettings {
  defaultFilter: ScanFilterType;
  pageSize: PdfPageSize;
  autoCrop: boolean;
  jpegQuality: number;
  watermarkText: string;
  includePageNumbers: boolean;
  autoSaveOcr: boolean;
  viewMode: ViewLayoutMode;
}

/** 列表卡片视图模型：仅包含基础类型，供 @Reusable DocumentCard 使用。 */
export interface DocumentCardItem {
  id: string;
  title: string;
  coverUri: string;
  pageCount: number;
  hasOcr: boolean;
  isStarred: boolean;
  updatedAt: number;
  folderName: string;
}

export interface FilterPresetMeta {
  id: ScanFilterType;
  label: string;
  shortDesc: string;
}

export interface SmartScanRouteParam {
  mode: ScanLaunchMode;
  targetDocId: string;
}

export interface CropEnhanceRouteParam {
  imagePaths: string[];
  targetDocId: string;
  editingPageId: string;
  suggestedTitle: string;
  /** 可选：预选滤镜模式（如从工具箱一键进入「试卷去手写」或「白板/PPT」）。 */
  initialFilter?: ScanFilterType;
}

export interface DocumentDetailRouteParam {
  docId: string;
}

export interface OcrResultRouteParam {
  docId: string;
  pageId: string;
  imagePath: string;
}

export interface PdfPreviewRouteParam {
  docId: string;
  pdfPath: string;
  title: string;
  pageCount: number;
  fileSizeBytes: number;
}

export interface PageAnnotateRouteParam {
  docId: string;
  pageId: string;
  imagePath: string;
}

export interface BookSplitRouteParam {
  imagePaths: string[];
  targetDocId: string;
}

export function createDefaultCorners(): QuadCorners {
  return {
    topLeft: { x: 0.0, y: 0.0 },
    topRight: { x: 1.0, y: 0.0 },
    bottomRight: { x: 1.0, y: 1.0 },
    bottomLeft: { x: 0.0, y: 1.0 }
  };
}

export function createDefaultTune(): ImageTuneParams {
  return {
    brightness: 0,
    contrast: 0,
    warmth: 0,
    saturation: 0,
    sharpness: 0,
    fineAngle: 0
  };
}

export function cloneTune(src?: ImageTuneParams): ImageTuneParams {
  if (src === undefined) {
    return createDefaultTune();
  }
  return {
    brightness: src.brightness,
    contrast: src.contrast,
    warmth: src.warmth,
    saturation: src.saturation,
    sharpness: src.sharpness,
    fineAngle: src.fineAngle
  };
}

export function isDefaultTune(t: ImageTuneParams): boolean {
  return t.brightness === 0 &&
    t.contrast === 0 &&
    t.warmth === 0 &&
    t.saturation === 0 &&
    t.sharpness === 0 &&
    Math.abs(t.fineAngle) < 0.1;
}

export function cloneCorners(src: QuadCorners): QuadCorners {
  return {
    topLeft: { x: src.topLeft.x, y: src.topLeft.y },
    topRight: { x: src.topRight.x, y: src.topRight.y },
    bottomRight: { x: src.bottomRight.x, y: src.bottomRight.y },
    bottomLeft: { x: src.bottomLeft.x, y: src.bottomLeft.y }
  };
}

export function clonePage(src: ScanPage): ScanPage {
  return {
    id: src.id,
    originalPath: src.originalPath,
    processedPath: src.processedPath,
    width: src.width,
    height: src.height,
    rotation: src.rotation,
    filter: src.filter,
    corners: cloneCorners(src.corners),
    ocrText: src.ocrText,
    createdAt: src.createdAt,
    tune: cloneTune(src.tune)
  };
}

/**
 * 生成文档快照（深拷贝）。
 * 状态管理规范：V1 的 @State 对"同一引用"的重新赋值不会触发刷新，且 UI 层直接修改仓库内部对象
 * 会造成数据源与视图不一致。仓库对外一律返回快照，保证单向数据流。
 */
export function cloneDocument(src: ScanDocument): ScanDocument {
  const pages: ScanPage[] = [];
  for (let i = 0; i < src.pages.length; i++) {
    pages.push(clonePage(src.pages[i]));
  }
  return {
    id: src.id,
    title: src.title,
    folderId: src.folderId,
    createdAt: src.createdAt,
    updatedAt: src.updatedAt,
    pages: pages,
    isStarred: src.isStarred,
    tags: src.tags.slice(),
    pdfPath: src.pdfPath
  };
}

export function createDefaultSettings(): AppSettings {
  return {
    defaultFilter: ScanFilterType.ENHANCED,
    pageSize: PdfPageSize.A4,
    autoCrop: true,
    jpegQuality: 88,
    watermarkText: '',
    includePageNumbers: true,
    autoSaveOcr: true,
    viewMode: ViewLayoutMode.GRID
  };
}

export const FILTER_PRESETS: FilterPresetMeta[] = [
  { id: ScanFilterType.ENHANCED, label: '智能增强', shortDesc: '去黄提亮并锐化文字' },
  { id: ScanFilterType.DE_SHADOW, label: '去阴影', shortDesc: '消除折痕与复杂光影' },
  { id: ScanFilterType.REMOVE_HANDWRITING, label: '去手写', shortDesc: '擦蓝红笔迹还原试卷' },
  { id: ScanFilterType.WHITEBOARD, label: '白板/PPT', shortDesc: '去反光强白底艳彩' },
  { id: ScanFilterType.BLACK_WHITE, label: '高清黑白', shortDesc: 'Sauvola 自适应锐利黑白' },
  { id: ScanFilterType.GRAYSCALE, label: '灰度', shortDesc: '柔和灰阶层次保留' },
  { id: ScanFilterType.INK_SAVER, label: '省墨打印', shortDesc: '纯白背景降低墨耗' },
  { id: ScanFilterType.ORIGINAL, label: '原图', shortDesc: '保留拍摄原始色彩' }
];

export function getFilterLabel(filter: ScanFilterType): string {
  for (let i = 0; i < FILTER_PRESETS.length; i++) {
    if (FILTER_PRESETS[i].id === filter) {
      return FILTER_PRESETS[i].label;
    }
  }
  return '原图';
}

export function getCompressionLabel(level: PdfCompressionLevel): string {
  if (level === PdfCompressionLevel.COMPACT) {
    return '小体积';
  }
  if (level === PdfCompressionLevel.STANDARD) {
    return '标准';
  }
  return '高清';
}

export function cloneSignature(src: SavedSignature): SavedSignature {
  const strokes: SignatureStroke[] = [];
  for (let i = 0; i < src.strokes.length; i++) {
    const pts: Point2D[] = [];
    const srcPts: Point2D[] = src.strokes[i].points;
    for (let j = 0; j < srcPts.length; j++) {
      pts.push({ x: srcPts[j].x, y: srcPts[j].y });
    }
    strokes.push({ points: pts });
  }
  return {
    id: src.id,
    name: src.name,
    inkHex: src.inkHex,
    aspectRatio: src.aspectRatio,
    strokes: strokes,
    createdAt: src.createdAt
  };
}

export function generateId(prefix: string): string {
  const rand: number = Math.floor(Math.random() * 1000000);
  return `${prefix}_${Date.now()}_${rand}`;
}

export function formatFileSize(bytes: number): string {
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}

export function formatDateTime(ts: number): string {
  const d: Date = new Date(ts);
  const y: number = d.getFullYear();
  const m: string = (d.getMonth() + 1).toString().padStart(2, '0');
  const day: string = d.getDate().toString().padStart(2, '0');
  const hh: string = d.getHours().toString().padStart(2, '0');
  const mm: string = d.getMinutes().toString().padStart(2, '0');
  return `${y}-${m}-${day} ${hh}:${mm}`;
}

export function defaultScanTitle(prefix: string = '扫描文档'): string {
  const d: Date = new Date();
  const y: number = d.getFullYear();
  const m: string = (d.getMonth() + 1).toString().padStart(2, '0');
  const day: string = d.getDate().toString().padStart(2, '0');
  const hh: string = d.getHours().toString().padStart(2, '0');
  const mm: string = d.getMinutes().toString().padStart(2, '0');
  const ss: string = d.getSeconds().toString().padStart(2, '0');
  return `${prefix}_${y}${m}${day}_${hh}${mm}${ss}`;
}
