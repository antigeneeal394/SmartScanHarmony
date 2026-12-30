import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppConstants } from '../common/Constants';
import { Logger } from '../common/Logger';

/**
 * Manages sandbox directories and file operations using @kit.CoreFileKit fileIo.
 */
export class StorageService {
  private static filesDir: string = '';

  public static init(context: common.UIAbilityContext): void {
    StorageService.filesDir = context.filesDir;
    StorageService.ensureDir(StorageService.getScansDir());
    StorageService.ensureDir(StorageService.getExportsDir());
  }

  public static getScansDir(): string {
    return `${StorageService.filesDir}/${AppConstants.SCANS_DIR}`;
  }

  public static getExportsDir(): string {
    return `${StorageService.filesDir}/${AppConstants.EXPORTS_DIR}`;
  }

  public static ensureDir(dirPath: string): void {
    try {
      if (!fileIo.accessSync(dirPath)) {
        fileIo.mkdirSync(dirPath, true);
      }
    } catch (err) {
      Logger.warn('StorageService', `ensureDir failed for ${dirPath}: ${JSON.stringify(err)}`);
    }
  }

  public static buildScanFilePath(fileName: string): string {
    StorageService.ensureDir(StorageService.getScansDir());
    return `${StorageService.getScansDir()}/${fileName}`;
  }

  public static buildExportFilePath(fileName: string): string {
    StorageService.ensureDir(StorageService.getExportsDir());
    return `${StorageService.getExportsDir()}/${fileName}`;
  }

  /**
   * Copies a user-picked URI (gallery/DocumentScanner output) into the app sandbox.
   */
  public static copyUriToSandbox(sourceUri: string, targetFileName: string): string {
    const targetPath: string = StorageService.buildScanFilePath(targetFileName);
    let srcFile: fileIo.File | null = null;
    let dstFile: fileIo.File | null = null;
    try {
      srcFile = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      dstFile = fileIo.openSync(
        targetPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      fileIo.copyFileSync(srcFile.fd, dstFile.fd);
      return targetPath;
    } catch (err) {
      Logger.error('StorageService', `copyUriToSandbox failed: ${JSON.stringify(err)}`);
      throw new Error(`无法导入文件: ${sourceUri}`);
    } finally {
      if (srcFile !== null) {
        try {
          fileIo.closeSync(srcFile);
        } catch (e) {
          Logger.warn('StorageService', `close src failed: ${JSON.stringify(e)}`);
        }
      }
      if (dstFile !== null) {
        try {
          fileIo.closeSync(dstFile);
        } catch (e) {
          Logger.warn('StorageService', `close dst failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  /**
   * 异步拷贝用户选取的文件 URI 到沙箱（避免批量导入多张大图时阻塞 UI 主线程导致掉帧）。
   */
  public static async copyUriToSandboxAsync(sourceUri: string, targetFileName: string): Promise<string> {
    const targetPath: string = StorageService.buildScanFilePath(targetFileName);
    let srcFile: fileIo.File | null = null;
    let dstFile: fileIo.File | null = null;
    try {
      srcFile = await fileIo.open(sourceUri, fileIo.OpenMode.READ_ONLY);
      dstFile = await fileIo.open(
        targetPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      await fileIo.copyFile(srcFile.fd, dstFile.fd);
      return targetPath;
    } catch (err) {
      Logger.error('StorageService', `copyUriToSandboxAsync failed: ${JSON.stringify(err)}`);
      throw new Error(`无法导入文件: ${sourceUri}`);
    } finally {
      if (srcFile !== null) {
        try {
          await fileIo.close(srcFile);
        } catch (e) {
          Logger.warn('StorageService', `close async src failed: ${JSON.stringify(e)}`);
        }
      }
      if (dstFile !== null) {
        try {
          await fileIo.close(dstFile);
        } catch (e) {
          Logger.warn('StorageService', `close async dst failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  public static readFileBytes(filePath: string): Uint8Array {
    let file: fileIo.File | null = null;
    try {
      const stat: fileIo.Stat = fileIo.statSync(filePath);
      const buffer: ArrayBuffer = new ArrayBuffer(stat.size);
      file = fileIo.openSync(filePath, fileIo.OpenMode.READ_ONLY);
      fileIo.readSync(file.fd, buffer);
      return new Uint8Array(buffer);
    } catch (err) {
      Logger.error('StorageService', `readFileBytes failed: ${JSON.stringify(err)}`);
      throw new Error(`读取文件失败: ${filePath}`);
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          Logger.warn('StorageService', `close readFileBytes failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  public static writeBytes(filePath: string, data: Uint8Array): void {
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(
        filePath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const copyBuf: ArrayBuffer = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength);
      fileIo.writeSync(file.fd, copyBuf);
    } catch (err) {
      Logger.error('StorageService', `writeBytes failed: ${JSON.stringify(err)}`);
      throw new Error(`写入文件失败: ${filePath}`);
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          Logger.warn('StorageService', `close writeBytes failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  /** 异步写入二进制数据到沙箱文件，避免加载演示数据或导出大文件时阻塞 UI 线程。 */
  public static async writeBytesAsync(filePath: string, data: Uint8Array): Promise<void> {
    let file: fileIo.File | null = null;
    try {
      file = await fileIo.open(
        filePath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const copyBuf: ArrayBuffer = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength);
      await fileIo.write(file.fd, copyBuf);
    } catch (err) {
      Logger.error('StorageService', `writeBytesAsync failed: ${JSON.stringify(err)}`);
      throw new Error(`写入文件失败: ${filePath}`);
    } finally {
      if (file !== null) {
        try {
          await fileIo.close(file);
        } catch (e) {
          Logger.warn('StorageService', `close writeBytesAsync failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  public static async writeTextAsync(filePath: string, content: string): Promise<void> {
    let file: fileIo.File | null = null;
    try {
      file = await fileIo.open(
        filePath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      await fileIo.write(file.fd, content);
    } catch (err) {
      Logger.error('StorageService', `writeTextAsync failed: ${JSON.stringify(err)}`);
      throw new Error(`写入文本失败: ${filePath}`);
    } finally {
      if (file !== null) {
        try {
          await fileIo.close(file);
        } catch (e) {
          Logger.warn('StorageService', `close writeTextAsync failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  public static getFileSize(filePath: string): number {
    try {
      if (filePath.length > 0 && fileIo.accessSync(filePath)) {
        return fileIo.statSync(filePath).size;
      }
    } catch (err) {
      Logger.warn('StorageService', `getFileSize failed: ${JSON.stringify(err)}`);
    }
    return 0;
  }

  public static deleteFileSafe(filePath: string): void {
    try {
      if (filePath.length > 0 && fileIo.accessSync(filePath)) {
        fileIo.unlinkSync(filePath);
      }
    } catch (err) {
      Logger.warn('StorageService', `deleteFileSafe failed: ${JSON.stringify(err)}`);
    }
  }

  public static getDirTotalBytes(dirPath: string): number {
    let total: number = 0;
    try {
      if (!fileIo.accessSync(dirPath)) {
        return 0;
      }
      const names: string[] = fileIo.listFileSync(dirPath);
      for (let i = 0; i < names.length; i++) {
        const full: string = `${dirPath}/${names[i]}`;
        try {
          const stat: fileIo.Stat = fileIo.statSync(full);
          if (stat.isFile()) {
            total += stat.size;
          }
        } catch (e) {
          Logger.warn('StorageService', `stat entry failed: ${JSON.stringify(e)}`);
        }
      }
    } catch (err) {
      Logger.warn('StorageService', `getDirTotalBytes failed: ${JSON.stringify(err)}`);
    }
    return total;
  }

  public static clearExportsCache(): number {
    let freed: number = 0;
    const dirPath: string = StorageService.getExportsDir();
    try {
      if (!fileIo.accessSync(dirPath)) {
        return 0;
      }
      const names: string[] = fileIo.listFileSync(dirPath);
      for (let i = 0; i < names.length; i++) {
        const full: string = `${dirPath}/${names[i]}`;
        freed += StorageService.getFileSize(full);
        StorageService.deleteFileSafe(full);
      }
    } catch (err) {
      Logger.warn('StorageService', `clearExportsCache failed: ${JSON.stringify(err)}`);
    }
    return freed;
  }

  /** 异步清理导出临时目录，避免文件较多时在 UI 主线程同步遍历与删除。 */
  public static async clearExportsCacheAsync(): Promise<number> {
    return await StorageService.clearDirAsync(StorageService.getExportsDir());
  }

  /** 异步清理扫描原图/增强图目录（用于设置页“清除全部数据”彻底清除孤立临时图片）。 */
  public static async clearScansDirAsync(): Promise<number> {
    return await StorageService.clearDirAsync(StorageService.getScansDir());
  }

  private static async clearDirAsync(dirPath: string): Promise<number> {
    let freed: number = 0;
    try {
      const exists: boolean = await fileIo.access(dirPath);
      if (!exists) {
        return 0;
      }
      const names: string[] = await fileIo.listFile(dirPath);
      for (let i = 0; i < names.length; i++) {
        const full: string = `${dirPath}/${names[i]}`;
        try {
          const stat: fileIo.Stat = await fileIo.stat(full);
          if (stat.isFile()) {
            freed += stat.size;
            await fileIo.unlink(full);
          }
        } catch (e) {
          Logger.warn('StorageService', `async unlink failed: ${JSON.stringify(e)}`);
        }
      }
    } catch (err) {
      Logger.warn('StorageService', `clearDirAsync(${dirPath}) failed: ${JSON.stringify(err)}`);
    }
    return freed;
  }
}
