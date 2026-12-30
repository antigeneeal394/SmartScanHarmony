import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * 统一日志封装（遵循《HarmonyOS 日志打印与隐私安全规范》）：
 * - 使用 hilog 而非 console，便于 DevEco/hdc 按 domain/tag 过滤；
 * - 模块 tag 使用 %{public}s 便于故障定位，业务消息统一使用 %{private}s（正式版自动脱敏为 <private>）；
 * - 严禁将 OCR 文本、证件照片、手写签名等用户数据写入日志。
 */
export class Logger {
  private static readonly DOMAIN: number = 0x5C4A;
  private static readonly PREFIX: string = 'SmartScan';
  private static readonly FORMAT: string = '[%{public}s] %{private}s';

  public static debug(tag: string, message: string): void {
    hilog.debug(Logger.DOMAIN, Logger.PREFIX, Logger.FORMAT, tag, message);
  }

  public static info(tag: string, message: string): void {
    hilog.info(Logger.DOMAIN, Logger.PREFIX, Logger.FORMAT, tag, message);
  }

  public static warn(tag: string, message: string): void {
    hilog.warn(Logger.DOMAIN, Logger.PREFIX, Logger.FORMAT, tag, message);
  }

  public static error(tag: string, message: string): void {
    hilog.error(Logger.DOMAIN, Logger.PREFIX, Logger.FORMAT, tag, message);
  }

  public static getDomain(): number {
    return Logger.DOMAIN;
  }
}
