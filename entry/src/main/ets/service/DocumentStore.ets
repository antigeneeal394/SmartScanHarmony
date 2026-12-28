import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { Logger } from '../common/Logger';
import { ScanDocument, ScanFolder } from '../model/ScanModels';

const TAG: string = 'DocumentStore';

/**
 * 基于 @kit.ArkData relationalStore（RDB）的结构化持久层。
 *
 * 选型依据《应用数据持久化概述》：
 * - Preferences 适合轻量配置（会整体加载进内存，XML 模式每次 flush 全量写文件），
 *   文档列表 + OCR 全文会持续增长，不适合整串 JSON 存在一个 Key 中；
 * - RDB 支持按行增删改，单条文档修改只写一行，规模增长时内存与 I/O 开销可控。
 *
 * 为了兼顾开发效率与 schema 演进，文档以 JSON payload 列存储，同时冗余 updated_at/folder_id
 * 列便于未来按 SQL 排序/筛选（例如超大列表分页查询）。
 */
export class DocumentStore {
  private static readonly DB_NAME: string = 'smartscan.db';
  private static readonly TABLE_DOCS: string = 'scan_documents';
  private static readonly TABLE_FOLDERS: string = 'scan_folders';
  private store: relationalStore.RdbStore | null = null;

  public async open(context: common.UIAbilityContext): Promise<void> {
    const config: relationalStore.StoreConfig = {
      name: DocumentStore.DB_NAME,
      securityLevel: relationalStore.SecurityLevel.S3
    };
    this.store = await relationalStore.getRdbStore(context, config);
    await this.store.executeSql(
      `CREATE TABLE IF NOT EXISTS ${DocumentStore.TABLE_DOCS} (` +
        'id TEXT PRIMARY KEY, folder_id TEXT, updated_at INTEGER, payload TEXT NOT NULL)'
    );
    await this.store.executeSql(
      `CREATE TABLE IF NOT EXISTS ${DocumentStore.TABLE_FOLDERS} (` +
        'id TEXT PRIMARY KEY, sort_index INTEGER, payload TEXT NOT NULL)'
    );
  }

  public isOpen(): boolean {
    return this.store !== null;
  }

  public async loadDocuments(): Promise<ScanDocument[]> {
    const list: ScanDocument[] = [];
    if (this.store === null) {
      return list;
    }
    const rs: relationalStore.ResultSet =
      await this.store.querySql(`SELECT payload FROM ${DocumentStore.TABLE_DOCS} ORDER BY updated_at DESC`);
    try {
      const col: number = rs.getColumnIndex('payload');
      while (rs.goToNextRow()) {
        try {
          list.push(JSON.parse(rs.getString(col)) as ScanDocument);
        } catch (parseErr) {
          Logger.warn(TAG, `skip corrupted row: ${JSON.stringify(parseErr)}`);
        }
      }
    } finally {
      rs.close();
    }
    return list;
  }

  public async loadFolders(): Promise<ScanFolder[]> {
    const list: ScanFolder[] = [];
    if (this.store === null) {
      return list;
    }
    const rs: relationalStore.ResultSet =
      await this.store.querySql(`SELECT payload FROM ${DocumentStore.TABLE_FOLDERS} ORDER BY sort_index ASC`);
    try {
      const col: number = rs.getColumnIndex('payload');
      while (rs.goToNextRow()) {
        list.push(JSON.parse(rs.getString(col)) as ScanFolder);
      }
    } finally {
      rs.close();
    }
    return list;
  }

  public async upsertDocument(doc: ScanDocument): Promise<void> {
    if (this.store === null) {
      return;
    }
    const values: relationalStore.ValuesBucket = {
      'id': doc.id,
      'folder_id': doc.folderId,
      'updated_at': doc.updatedAt,
      'payload': JSON.stringify(doc)
    };
    await this.store.insert(DocumentStore.TABLE_DOCS, values, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
  }

  /** 批量写入（用于旧版 Preferences 数据迁移），在单个事务中完成。 */
  public async upsertDocuments(docs: ScanDocument[]): Promise<void> {
    if (this.store === null || docs.length === 0) {
      return;
    }
    this.store.beginTransaction();
    try {
      for (let i = 0; i < docs.length; i++) {
        await this.upsertDocument(docs[i]);
      }
      this.store.commit();
    } catch (err) {
      this.store.rollBack();
      throw err as Error;
    }
  }

  public async deleteDocument(docId: string): Promise<void> {
    if (this.store === null) {
      return;
    }
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(DocumentStore.TABLE_DOCS);
    predicates.equalTo('id', docId);
    await this.store.delete(predicates);
  }

  public async replaceFolders(folders: ScanFolder[]): Promise<void> {
    if (this.store === null) {
      return;
    }
    this.store.beginTransaction();
    try {
      await this.store.executeSql(`DELETE FROM ${DocumentStore.TABLE_FOLDERS}`);
      for (let i = 0; i < folders.length; i++) {
        const values: relationalStore.ValuesBucket = {
          'id': folders[i].id,
          'sort_index': i,
          'payload': JSON.stringify(folders[i])
        };
        await this.store.insert(DocumentStore.TABLE_FOLDERS, values,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
      }
      this.store.commit();
    } catch (err) {
      this.store.rollBack();
      throw err as Error;
    }
  }

  /** 设置页"清除全部数据"使用，满足上架审核"用户可删除个人数据"要求。 */
  public async clearAll(): Promise<void> {
    if (this.store === null) {
      return;
    }
    await this.store.executeSql(`DELETE FROM ${DocumentStore.TABLE_DOCS}`);
  }
}
