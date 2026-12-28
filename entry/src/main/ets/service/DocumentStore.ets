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
    try {
      this.store = await relationalStore.getRdbStore(context, config);
      await this.store.executeSql(
        `CREATE TABLE IF NOT EXISTS ${DocumentStore.TABLE_DOCS} (` +
          'id TEXT PRIMARY KEY, folder_id TEXT, updated_at INTEGER, payload TEXT NOT NULL)'
      );
      await this.store.executeSql(
        `CREATE TABLE IF NOT EXISTS ${DocumentStore.TABLE_FOLDERS} (` +
          'id TEXT PRIMARY KEY, sort_index INTEGER, payload TEXT NOT NULL)'
      );
    } catch (err) {
      Logger.error(TAG, `open rdb failed: ${JSON.stringify(err)}`);
      throw new Error('初始化本地文档数据库失败');
    }
  }

  public isOpen(): boolean {
    return this.store !== null;
  }

  public async loadDocuments(): Promise<ScanDocument[]> {
    const list: ScanDocument[] = [];
    if (this.store === null) {
      return list;
    }
    let rs: relationalStore.ResultSet | null = null;
    try {
      rs = await this.store.querySql(`SELECT payload FROM ${DocumentStore.TABLE_DOCS} ORDER BY updated_at DESC`);
      const col: number = rs.getColumnIndex('payload');
      while (rs.goToNextRow()) {
        try {
          list.push(JSON.parse(rs.getString(col)) as ScanDocument);
        } catch (parseErr) {
          Logger.warn(TAG, `skip corrupted row: ${JSON.stringify(parseErr)}`);
        }
      }
    } catch (err) {
      Logger.error(TAG, `loadDocuments failed: ${JSON.stringify(err)}`);
    } finally {
      if (rs !== null) {
        try {
          rs.close();
        } catch (closeErr) {
          Logger.warn(TAG, `close docs rs failed: ${JSON.stringify(closeErr)}`);
        }
      }
    }
    return list;
  }

  public async loadFolders(): Promise<ScanFolder[]> {
    const list: ScanFolder[] = [];
    if (this.store === null) {
      return list;
    }
    let rs: relationalStore.ResultSet | null = null;
    try {
      rs = await this.store.querySql(`SELECT payload FROM ${DocumentStore.TABLE_FOLDERS} ORDER BY sort_index ASC`);
      const col: number = rs.getColumnIndex('payload');
      while (rs.goToNextRow()) {
        try {
          list.push(JSON.parse(rs.getString(col)) as ScanFolder);
        } catch (parseErr) {
          Logger.warn(TAG, `skip corrupted folder row: ${JSON.stringify(parseErr)}`);
        }
      }
    } catch (err) {
      Logger.error(TAG, `loadFolders failed: ${JSON.stringify(err)}`);
    } finally {
      if (rs !== null) {
        try {
          rs.close();
        } catch (closeErr) {
          Logger.warn(TAG, `close folders rs failed: ${JSON.stringify(closeErr)}`);
        }
      }
    }
    return list;
  }

  public async upsertDocument(doc: ScanDocument): Promise<void> {
    if (this.store === null) {
      return;
    }
    try {
      const values: relationalStore.ValuesBucket = {
        'id': doc.id,
        'folder_id': doc.folderId,
        'updated_at': doc.updatedAt,
        'payload': JSON.stringify(doc)
      };
      await this.store.insert(DocumentStore.TABLE_DOCS, values, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
    } catch (err) {
      Logger.error(TAG, `upsertDocument failed: ${JSON.stringify(err)}`);
    }
  }

  /** 批量写入（用于旧版 Preferences 数据迁移），在单个事务中完成。 */
  public async upsertDocuments(docs: ScanDocument[]): Promise<void> {
    if (this.store === null || docs.length === 0) {
      return;
    }
    try {
      this.store.beginTransaction();
      for (let i = 0; i < docs.length; i++) {
        await this.upsertDocument(docs[i]);
      }
      this.store.commit();
    } catch (err) {
      Logger.error(TAG, `upsertDocuments tx failed: ${JSON.stringify(err)}`);
      try {
        this.store.rollBack();
      } catch (rbErr) {
        Logger.warn(TAG, `rollBack docs failed: ${JSON.stringify(rbErr)}`);
      }
    }
  }

  public async deleteDocument(docId: string): Promise<void> {
    if (this.store === null) {
      return;
    }
    try {
      const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(DocumentStore.TABLE_DOCS);
      predicates.equalTo('id', docId);
      await this.store.delete(predicates);
    } catch (err) {
      Logger.error(TAG, `deleteDocument failed: ${JSON.stringify(err)}`);
    }
  }

  public async replaceFolders(folders: ScanFolder[]): Promise<void> {
    if (this.store === null) {
      return;
    }
    try {
      this.store.beginTransaction();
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
      Logger.error(TAG, `replaceFolders failed: ${JSON.stringify(err)}`);
      try {
        this.store.rollBack();
      } catch (rbErr) {
        Logger.warn(TAG, `rollBack folders failed: ${JSON.stringify(rbErr)}`);
      }
    }
  }

  /** 设置页"清除全部数据"使用，满足上架审核"用户可删除个人数据"要求。 */
  public async clearAll(): Promise<void> {
    if (this.store === null) {
      return;
    }
    try {
      await this.store.executeSql(`DELETE FROM ${DocumentStore.TABLE_DOCS}`);
    } catch (err) {
      Logger.error(TAG, `clearAll failed: ${JSON.stringify(err)}`);
    }
  }
}
