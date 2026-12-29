import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { AppConstants, FolderId, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import {
  AppSettings,
  SavedSignature,
  ScanDocument,
  ScanFolder,
  ScanPage,
  SortMode,
  cloneCorners,
  cloneDocument,
  clonePage,
  cloneSignature,
  cloneTune,
  createDefaultSettings,
  defaultScanTitle,
  generateId
} from '../model/ScanModels';
import { OcrFormatter } from '../core/OcrFormatter';
import { StorageService } from './StorageService';
import { DocumentStore } from './DocumentStore';

/**
 * Singleton local repository.
 * - 文档/文件夹：@kit.ArkData relationalStore（见 DocumentStore），按行增量写入；
 * - 设置/隐私同意状态/复用签名：@kit.ArkData preferences（轻量配置，符合 Preferences 适用场景）；
 * - 对外读取接口一律返回快照（cloneDocument），UI 不得直接持有/修改仓库内部对象；
 * - 通过 AppStorage 版本号通知 ArkUI 视图刷新。
 */
export class DocumentRepository {
  private static instance: DocumentRepository | null = null;
  private prefs: preferences.Preferences | null = null;
  private readonly store: DocumentStore = new DocumentStore();
  private documents: ScanDocument[] = [];
  private folders: ScanFolder[] = [];
  private signatures: SavedSignature[] = [];
  private settings: AppSettings = createDefaultSettings();
  private docsVersion: number = 0;
  private settingsVersion: number = 0;

  private constructor() {
    this.folders = this.buildDefaultFolders();
  }

  public static getInstance(): DocumentRepository {
    if (DocumentRepository.instance === null) {
      DocumentRepository.instance = new DocumentRepository();
    }
    return DocumentRepository.instance;
  }

  public async init(context: common.UIAbilityContext): Promise<void> {
    StorageService.init(context);
    try {
      this.prefs = await preferences.getPreferences(context, AppConstants.PREFS_NAME);
      const settingsRaw: string = (await this.prefs.get(AppConstants.PREF_KEY_SETTINGS, '')) as string;
      if (settingsRaw.length > 0) {
        // 与默认值合并，兼容旧版本缺失的新字段
        const loaded: AppSettings = JSON.parse(settingsRaw) as AppSettings;
        const merged: AppSettings = createDefaultSettings();
        merged.defaultFilter = loaded.defaultFilter ?? merged.defaultFilter;
        merged.pageSize = loaded.pageSize ?? merged.pageSize;
        merged.autoCrop = loaded.autoCrop ?? merged.autoCrop;
        merged.jpegQuality = loaded.jpegQuality ?? merged.jpegQuality;
        merged.watermarkText = loaded.watermarkText ?? merged.watermarkText;
        merged.includePageNumbers = loaded.includePageNumbers ?? merged.includePageNumbers;
        merged.autoSaveOcr = loaded.autoSaveOcr ?? merged.autoSaveOcr;
        merged.viewMode = loaded.viewMode ?? merged.viewMode;
        this.settings = merged;
      }
      const sigRaw: string = (await this.prefs.get(AppConstants.PREF_KEY_SIGNATURES, '')) as string;
      if (sigRaw.length > 2) {
        const parsedSigs: SavedSignature[] = JSON.parse(sigRaw) as SavedSignature[];
        if (Array.isArray(parsedSigs)) {
          this.signatures = parsedSigs.slice(0, AppConstants.MAX_SAVED_SIGNATURES);
        }
      }
    } catch (err) {
      Logger.warn('DocumentRepository', `load settings fallback defaults: ${JSON.stringify(err)}`);
      this.settings = createDefaultSettings();
      this.signatures = [];
    }

    try {
      await this.store.open(context);
      await this.migrateFromPreferencesIfNeeded();
      this.documents = await this.store.loadDocuments();
      const loadedFolders: ScanFolder[] = await this.store.loadFolders();
      if (loadedFolders.length > 0) {
        this.folders = loadedFolders;
      } else {
        await this.store.replaceFolders(this.folders);
      }
    } catch (err) {
      Logger.error('DocumentRepository', `open rdb failed: ${JSON.stringify(err)}`);
      this.documents = [];
      this.folders = this.buildDefaultFolders();
    }
    this.bumpDocsVersion();
    this.bumpSettingsVersion();
  }

  /**
   * v1 版本把全部文档序列化后存在一个 Preferences Key 中；升级后一次性迁移到 RDB 并删除旧 Key。
   */
  private async migrateFromPreferencesIfNeeded(): Promise<void> {
    if (this.prefs === null) {
      return;
    }
    try {
      const legacyDocs: string = (await this.prefs.get(AppConstants.PREF_KEY_DOCUMENTS, '')) as string;
      const legacyFolders: string = (await this.prefs.get(AppConstants.PREF_KEY_FOLDERS, '')) as string;
      if (legacyDocs.length === 0 && legacyFolders.length === 0) {
        return;
      }
      if (legacyDocs.length > 2) {
        const docs: ScanDocument[] = JSON.parse(legacyDocs) as ScanDocument[];
        if (Array.isArray(docs) && docs.length > 0) {
          await this.store.upsertDocuments(docs);
        }
      }
      if (legacyFolders.length > 2) {
        const folders: ScanFolder[] = JSON.parse(legacyFolders) as ScanFolder[];
        if (Array.isArray(folders) && folders.length > 0) {
          await this.store.replaceFolders(folders);
        }
      }
      await this.prefs.delete(AppConstants.PREF_KEY_DOCUMENTS);
      await this.prefs.delete(AppConstants.PREF_KEY_FOLDERS);
      await this.prefs.flush();
      Logger.info('DocumentRepository', 'legacy preferences data migrated to RDB');
    } catch (err) {
      Logger.warn('DocumentRepository', `migrate legacy prefs failed: ${JSON.stringify(err)}`);
    }
  }

  /** 隐私政策是否已同意（版本号匹配才算同意，政策更新后需重新弹窗）。 */
  public async isPrivacyAgreed(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const prefs: preferences.Preferences = await this.ensurePrefs(context);
      const agreed: number = (await prefs.get(AppConstants.PREF_KEY_PRIVACY_VERSION, 0)) as number;
      return agreed >= AppConstants.PRIVACY_POLICY_VERSION;
    } catch (err) {
      Logger.warn('DocumentRepository', `isPrivacyAgreed failed: ${JSON.stringify(err)}`);
      return false;
    }
  }

  public async setPrivacyAgreed(context: common.UIAbilityContext, agreed: boolean): Promise<void> {
    try {
      const prefs: preferences.Preferences = await this.ensurePrefs(context);
      await prefs.put(AppConstants.PREF_KEY_PRIVACY_VERSION, agreed ? AppConstants.PRIVACY_POLICY_VERSION : 0);
      await prefs.flush();
    } catch (err) {
      Logger.warn('DocumentRepository', `setPrivacyAgreed failed: ${JSON.stringify(err)}`);
    }
  }

  private async ensurePrefs(context: common.UIAbilityContext): Promise<preferences.Preferences> {
    if (this.prefs === null) {
      try {
        this.prefs = await preferences.getPreferences(context, AppConstants.PREFS_NAME);
      } catch (err) {
        Logger.error('DocumentRepository', `getPreferences failed: ${JSON.stringify(err)}`);
        throw new Error('无法读取本地配置');
      }
    }
    return this.prefs;
  }

  private buildDefaultFolders(): ScanFolder[] {
    return [
      { id: FolderId.DEFAULT, name: '未分类', colorHex: '#0A9E7D' },
      { id: FolderId.CONTRACTS, name: '合同协议', colorHex: '#1F6FEB' },
      { id: FolderId.INVOICES, name: '票据发票', colorHex: '#E37400' },
      { id: FolderId.ID_CARDS, name: '证件资料', colorHex: '#8250DF' },
      { id: FolderId.NOTES, name: '笔记书籍', colorHex: '#0969DA' }
    ];
  }

  public getFolders(): ScanFolder[] {
    const copy: ScanFolder[] = [];
    for (let i = 0; i < this.folders.length; i++) {
      const f: ScanFolder = this.folders[i];
      copy.push({ id: f.id, name: f.name, colorHex: f.colorHex });
    }
    return copy;
  }

  public getFolderName(folderId: string): string {
    for (let i = 0; i < this.folders.length; i++) {
      if (this.folders[i].id === folderId) {
        return this.folders[i].name;
      }
    }
    return '未分类';
  }

  public async addFolder(name: string, colorHex: string = '#0A9E7D'): Promise<ScanFolder> {
    const trimmed: string = name.trim();
    if (trimmed.length === 0) {
      const fallback: ScanFolder = this.folders[0];
      return { id: fallback.id, name: fallback.name, colorHex: fallback.colorHex };
    }
    for (let i = 0; i < this.folders.length; i++) {
      if (this.folders[i].name === trimmed) {
        const existing: ScanFolder = this.folders[i];
        return { id: existing.id, name: existing.name, colorHex: existing.colorHex };
      }
    }
    const folder: ScanFolder = {
      id: generateId('fld'),
      name: trimmed,
      colorHex: colorHex
    };
    this.folders.push(folder);
    await this.store.replaceFolders(this.folders);
    this.bumpDocsVersion();
    return { id: folder.id, name: folder.name, colorHex: folder.colorHex };
  }

  public getSettings(): AppSettings {
    return {
      defaultFilter: this.settings.defaultFilter,
      pageSize: this.settings.pageSize,
      autoCrop: this.settings.autoCrop,
      jpegQuality: this.settings.jpegQuality,
      watermarkText: this.settings.watermarkText,
      includePageNumbers: this.settings.includePageNumbers,
      autoSaveOcr: this.settings.autoSaveOcr,
      viewMode: this.settings.viewMode
    };
  }

  public async updateSettings(next: AppSettings): Promise<void> {
    const prev: AppSettings = this.settings;
    const pdfAffected: boolean = prev.pageSize !== next.pageSize ||
      prev.watermarkText !== next.watermarkText ||
      prev.includePageNumbers !== next.includePageNumbers;
    this.settings = next;
    if (this.prefs !== null) {
      try {
        await this.prefs.put(AppConstants.PREF_KEY_SETTINGS, JSON.stringify(this.settings));
        await this.prefs.flush();
      } catch (err) {
        Logger.warn('DocumentRepository', `persist settings failed: ${JSON.stringify(err)}`);
      }
    }
    if (pdfAffected) {
      await this.invalidateCachedPdfs();
    }
    this.bumpSettingsVersion();
  }

  /** PDF 相关设置（纸张 / 水印 / 页码）变化后，删除并清空各文档缓存的 PDF，分享时会按新设置重新生成。 */
  private async invalidateCachedPdfs(): Promise<void> {
    const changed: ScanDocument[] = [];
    for (let i = 0; i < this.documents.length; i++) {
      const doc: ScanDocument = this.documents[i];
      if (this.clearDocPdfCache(doc)) {
        changed.push(doc);
      }
    }
    if (changed.length > 0) {
      await this.store.upsertDocuments(changed);
      this.bumpDocsVersion();
    }
  }

  public queryDocuments(folderId: string, keyword: string, sortMode: SortMode): ScanDocument[] {
    const kw: string = keyword.trim().toLowerCase();
    const list: ScanDocument[] = [];
    for (let i = 0; i < this.documents.length; i++) {
      const doc: ScanDocument = this.documents[i];
      if (folderId === 'starred' && !doc.isStarred) {
        continue;
      }
      if (folderId !== FolderId.ALL && folderId !== 'starred' && doc.folderId !== folderId) {
        continue;
      }
      if (kw.length > 0) {
        const titleHit: boolean = doc.title.toLowerCase().includes(kw);
        let ocrHit: boolean = false;
        for (let p = 0; p < doc.pages.length; p++) {
          if (doc.pages[p].ocrText.toLowerCase().includes(kw)) {
            ocrHit = true;
            break;
          }
        }
        if (!titleHit && !ocrHit) {
          continue;
        }
      }
      list.push(cloneDocument(doc));
    }

    list.sort((a: ScanDocument, b: ScanDocument): number => {
      if (a.isStarred !== b.isStarred) {
        return a.isStarred ? -1 : 1;
      }
      if (sortMode === SortMode.CREATED_DESC) {
        return b.createdAt - a.createdAt;
      }
      if (sortMode === SortMode.TITLE_ASC) {
        return a.title.localeCompare(b.title);
      }
      if (sortMode === SortMode.PAGE_COUNT_DESC) {
        return b.pages.length - a.pages.length;
      }
      return b.updatedAt - a.updatedAt;
    });
    return list;
  }

  public getAllDocuments(): ScanDocument[] {
    const list: ScanDocument[] = [];
    for (let i = 0; i < this.documents.length; i++) {
      list.push(cloneDocument(this.documents[i]));
    }
    return list;
  }

  /** 返回文档快照；修改请调用仓库的写接口。 */
  public getDocumentById(docId: string): ScanDocument | null {
    const doc: ScanDocument | null = this.findDocument(docId);
    return doc !== null ? cloneDocument(doc) : null;
  }

  /** 仅供仓库内部使用：返回内部引用。 */
  private findDocument(docId: string): ScanDocument | null {
    for (let i = 0; i < this.documents.length; i++) {
      if (this.documents[i].id === docId) {
        return this.documents[i];
      }
    }
    return null;
  }

  public getDocumentCount(): number {
    return this.documents.length;
  }

  public getTotalPageCount(): number {
    let total: number = 0;
    for (let i = 0; i < this.documents.length; i++) {
      total += this.documents[i].pages.length;
    }
    return total;
  }

  public async createDocument(
    title: string,
    pages: ScanPage[],
    folderId: string = FolderId.DEFAULT
  ): Promise<ScanDocument> {
    const now: number = Date.now();
    const doc: ScanDocument = {
      id: generateId('doc'),
      title: title.trim().length > 0 ? title.trim() : defaultScanTitle(),
      folderId: folderId,
      createdAt: now,
      updatedAt: now,
      pages: pages.map((p: ScanPage): ScanPage => clonePage(p)),
      isStarred: false,
      tags: [],
      pdfPath: ''
    };
    this.documents.unshift(doc);
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
    return cloneDocument(doc);
  }

  public async appendPagesToDocument(docId: string, newPages: ScanPage[]): Promise<ScanDocument | null> {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return null;
    }
    for (let i = 0; i < newPages.length; i++) {
      doc.pages.push(clonePage(newPages[i]));
    }
    doc.updatedAt = Date.now();
    this.clearDocPdfCache(doc);
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
    return cloneDocument(doc);
  }

  public async updatePage(docId: string, updatedPage: ScanPage): Promise<void> {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return;
    }
    for (let i = 0; i < doc.pages.length; i++) {
      if (doc.pages[i].id === updatedPage.id) {
        const oldProcessedPath: string = doc.pages[i].processedPath;
        const oldOriginalPath: string = doc.pages[i].originalPath;
        doc.pages[i] = clonePage(updatedPage);
        // 清理被替换的旧增强图（保留原图供随时重裁剪，且跳过仍被其他文档/页面引用的共享路径）
        if (
          oldProcessedPath.length > 0 &&
          oldProcessedPath !== oldOriginalPath &&
          oldProcessedPath !== updatedPage.originalPath &&
          oldProcessedPath !== updatedPage.processedPath &&
          !this.isPathReferencedElsewhere(oldProcessedPath, docId, updatedPage.id)
        ) {
          StorageService.deleteFileSafe(oldProcessedPath);
        }
        break;
      }
    }
    doc.updatedAt = Date.now();
    this.clearDocPdfCache(doc);
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
  }

  public async updatePageOcr(docId: string, pageId: string, ocrText: string): Promise<void> {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return;
    }
    for (let i = 0; i < doc.pages.length; i++) {
      if (doc.pages[i].id === pageId) {
        doc.pages[i].ocrText = ocrText;
        break;
      }
    }
    doc.updatedAt = Date.now();
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
  }

  public async movePage(docId: string, fromIndex: number, toIndex: number): Promise<void> {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return;
    }
    if (fromIndex < 0 || fromIndex >= doc.pages.length || toIndex < 0 || toIndex >= doc.pages.length) {
      return;
    }
    const moved: ScanPage = doc.pages.splice(fromIndex, 1)[0];
    doc.pages.splice(toIndex, 0, moved);
    doc.updatedAt = Date.now();
    this.clearDocPdfCache(doc);
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
  }

  public async updatePageProcessedImage(
    docId: string,
    pageId: string,
    processedPath: string,
    width: number,
    height: number
  ): Promise<void> {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return;
    }
    for (let i = 0; i < doc.pages.length; i++) {
      if (doc.pages[i].id === pageId) {
        const oldPath: string = doc.pages[i].processedPath;
        doc.pages[i].processedPath = processedPath;
        if (width > 0 && height > 0) {
          doc.pages[i].width = width;
          doc.pages[i].height = height;
        }
        // 保留 originalPath 供随时重裁剪；仅当旧 processedPath 与原图不同且未被其他文档引用时清理
        if (oldPath.length > 0 && oldPath !== doc.pages[i].originalPath && oldPath !== processedPath) {
          if (!this.isPathReferencedElsewhere(oldPath, docId, pageId)) {
            StorageService.deleteFileSafe(oldPath);
          }
        }
        break;
      }
    }
    doc.updatedAt = Date.now();
    this.clearDocPdfCache(doc);
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
  }

  public getSuggestedTitleForDocument(docId: string): string {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return '';
    }
    for (let i = 0; i < doc.pages.length; i++) {
      if (doc.pages[i].ocrText.trim().length > 0) {
        const suggested: string = OcrFormatter.suggestTitle(doc.pages[i].ocrText);
        if (suggested.length > 0) {
          return suggested;
        }
      }
    }
    return '';
  }

  public getSignatures(): SavedSignature[] {
    const copy: SavedSignature[] = [];
    for (let i = 0; i < this.signatures.length; i++) {
      copy.push(cloneSignature(this.signatures[i]));
    }
    return copy;
  }

  public async addSignature(sig: SavedSignature): Promise<void> {
    const cloned: SavedSignature = cloneSignature(sig);
    const next: SavedSignature[] = [cloned];
    for (let i = 0; i < this.signatures.length && next.length < AppConstants.MAX_SAVED_SIGNATURES; i++) {
      if (this.signatures[i].id !== cloned.id) {
        next.push(this.signatures[i]);
      }
    }
    this.signatures = next;
    await this.persistSignatures();
  }

  public async deleteSignature(sigId: string): Promise<void> {
    const next: SavedSignature[] = [];
    for (let i = 0; i < this.signatures.length; i++) {
      if (this.signatures[i].id !== sigId) {
        next.push(this.signatures[i]);
      }
    }
    this.signatures = next;
    await this.persistSignatures();
  }

  private async persistSignatures(): Promise<void> {
    if (this.prefs !== null) {
      try {
        await this.prefs.put(AppConstants.PREF_KEY_SIGNATURES, JSON.stringify(this.signatures));
        await this.prefs.flush();
      } catch (err) {
        Logger.warn('DocumentRepository', `persistSignatures failed: ${JSON.stringify(err)}`);
      }
    }
    this.bumpSettingsVersion();
  }

  /** 安全删除文档已缓存的导出 PDF 并清空路径字段，避免 exports/ 目录残留孤立 PDF。 */
  private clearDocPdfCache(doc: ScanDocument): boolean {
    const oldPdf: string = doc.pdfPath;
    if (oldPdf.length === 0) {
      return false;
    }
    doc.pdfPath = '';
    if (!this.isPdfReferencedElsewhere(oldPdf, doc.id)) {
      StorageService.deleteFileSafe(oldPdf);
    }
    return true;
  }

  private isPdfReferencedElsewhere(pdfPath: string, excludeDocId: string): boolean {
    if (pdfPath.length === 0) {
      return false;
    }
    for (let i = 0; i < this.documents.length; i++) {
      const d: ScanDocument = this.documents[i];
      if (d.id !== excludeDocId && d.pdfPath === pdfPath) {
        return true;
      }
    }
    return false;
  }

  /** 检查路径是否仍被其他页面/文档引用（避免多文档合并后删除源文档导致新文档丢图）。 */
  private isPathReferencedElsewhere(filePath: string, excludeDocId: string, excludePageId: string): boolean {
    if (filePath.length === 0) {
      return false;
    }
    for (let i = 0; i < this.documents.length; i++) {
      const d: ScanDocument = this.documents[i];
      if (d.id === excludeDocId && excludePageId.length === 0) {
        continue;
      }
      for (let p = 0; p < d.pages.length; p++) {
        const pg: ScanPage = d.pages[p];
        if (d.id === excludeDocId && pg.id === excludePageId) {
          continue;
        }
        if (pg.processedPath === filePath || pg.originalPath === filePath) {
          return true;
        }
      }
    }
    return false;
  }

  public async deletePage(docId: string, pageId: string): Promise<void> {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return;
    }
    const remaining: ScanPage[] = [];
    for (let i = 0; i < doc.pages.length; i++) {
      if (doc.pages[i].id === pageId) {
        if (!this.isPathReferencedElsewhere(doc.pages[i].processedPath, docId, pageId)) {
          StorageService.deleteFileSafe(doc.pages[i].processedPath);
        }
        if (!this.isPathReferencedElsewhere(doc.pages[i].originalPath, docId, pageId)) {
          StorageService.deleteFileSafe(doc.pages[i].originalPath);
        }
      } else {
        remaining.push(doc.pages[i]);
      }
    }
    doc.pages = remaining;
    doc.updatedAt = Date.now();
    this.clearDocPdfCache(doc);
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
  }

  public async renameDocument(docId: string, newTitle: string): Promise<void> {
    const doc: ScanDocument | null = this.findDocument(docId);
    const trimmed: string = newTitle.trim();
    if (doc === null || trimmed.length === 0 || doc.title === trimmed) {
      return;
    }
    doc.title = trimmed;
    doc.updatedAt = Date.now();
    // 标题变更后清理旧 PDF 缓存，确保下次导出/分享的文件名与 PDF 元数据标题保持一致
    this.clearDocPdfCache(doc);
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
  }

  public async moveDocumentToFolder(docId: string, folderId: string): Promise<void> {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return;
    }
    doc.folderId = folderId;
    doc.updatedAt = Date.now();
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
  }

  public async toggleStar(docId: string): Promise<void> {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return;
    }
    doc.isStarred = !doc.isStarred;
    doc.updatedAt = Date.now();
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
  }

  public async setDocumentPdfPath(docId: string, pdfPath: string): Promise<void> {
    const doc: ScanDocument | null = this.findDocument(docId);
    if (doc === null) {
      return;
    }
    const oldPdf: string = doc.pdfPath;
    doc.pdfPath = pdfPath;
    if (oldPdf.length > 0 && oldPdf !== pdfPath && !this.isPdfReferencedElsewhere(oldPdf, doc.id)) {
      StorageService.deleteFileSafe(oldPdf);
    }
    await this.store.upsertDocument(doc);
    this.bumpDocsVersion();
  }

  public async deleteDocument(docId: string): Promise<void> {
    const next: ScanDocument[] = [];
    for (let i = 0; i < this.documents.length; i++) {
      const doc: ScanDocument = this.documents[i];
      if (doc.id === docId) {
        for (let p = 0; p < doc.pages.length; p++) {
          if (!this.isPathReferencedElsewhere(doc.pages[p].processedPath, docId, '')) {
            StorageService.deleteFileSafe(doc.pages[p].processedPath);
          }
          if (!this.isPathReferencedElsewhere(doc.pages[p].originalPath, docId, '')) {
            StorageService.deleteFileSafe(doc.pages[p].originalPath);
          }
        }
        this.clearDocPdfCache(doc);
      } else {
        next.push(doc);
      }
    }
    this.documents = next;
    await this.store.deleteDocument(docId);
    this.bumpDocsVersion();
  }

  /**
   * Merges pages from multiple documents into a brand new combined document.
   */
  public async mergeDocuments(docIds: string[], title: string): Promise<ScanDocument | null> {
    const mergedPages: ScanPage[] = [];
    for (let i = 0; i < docIds.length; i++) {
      const doc: ScanDocument | null = this.findDocument(docIds[i]);
      if (doc === null) {
        continue;
      }
      for (let p = 0; p < doc.pages.length; p++) {
        const src: ScanPage = doc.pages[p];
        mergedPages.push({
          id: generateId('pg'),
          originalPath: src.originalPath,
          processedPath: src.processedPath,
          width: src.width,
          height: src.height,
          rotation: src.rotation,
          filter: src.filter,
          corners: cloneCorners(src.corners),
          ocrText: src.ocrText,
          createdAt: Date.now(),
          tune: cloneTune(src.tune)
        });
      }
    }
    if (mergedPages.length === 0) {
      return null;
    }
    return await this.createDocument(title, mergedPages, FolderId.DEFAULT);
  }

  /**
   * 清除全部本地文档数据（扫描图片、导出文件、保存的签名与数据库记录）。
   * 满足《应用审核指南》中"用户可删除个人数据"的要求。
   */
  public async clearAllDocuments(): Promise<void> {
    for (let i = 0; i < this.documents.length; i++) {
      const doc: ScanDocument = this.documents[i];
      for (let p = 0; p < doc.pages.length; p++) {
        StorageService.deleteFileSafe(doc.pages[p].processedPath);
        StorageService.deleteFileSafe(doc.pages[p].originalPath);
      }
      StorageService.deleteFileSafe(doc.pdfPath);
    }
    this.documents = [];
    this.signatures = [];
    if (this.prefs !== null) {
      try {
        await this.prefs.delete(AppConstants.PREF_KEY_SIGNATURES);
        await this.prefs.flush();
      } catch (err) {
        Logger.warn('DocumentRepository', `clearAllDocuments prefs cleanup failed: ${JSON.stringify(err)}`);
      }
    }
    await this.store.clearAll();
    await StorageService.clearExportsCacheAsync();
    await StorageService.clearScansDirAsync();
    this.bumpDocsVersion();
    this.bumpSettingsVersion();
  }

  private bumpDocsVersion(): void {
    this.docsVersion++;
    AppStorage.setOrCreate(StorageKey.DOCS_VERSION, this.docsVersion);
  }

  private bumpSettingsVersion(): void {
    this.settingsVersion++;
    AppStorage.setOrCreate(StorageKey.SETTINGS_VERSION, this.settingsVersion);
  }
}
