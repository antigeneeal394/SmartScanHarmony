import { common, ApplicationStateChangeCallback } from '@kit.AbilityKit';
import { harmonyShare, systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { Logger } from '../common/Logger';

const TAG: string = 'KnockShareService';
const HARMONY_SHARE_SYSCAP: string = 'SystemCapability.Collaboration.HarmonyShare';

/** 一次碰一碰分享要发送的文件。 */
export interface KnockSharePayload {
  /** 沙箱内文件绝对路径（PDF 或 JPEG）。 */
  filePath: string;
  isPdf: boolean;
  /** 预览图沙箱路径（推荐 3:4），为空时由系统使用默认图标。 */
  thumbnailPath: string;
}

/** 由页面提供：碰一碰触发时再准备数据（例如按需生成 PDF）；返回 null 表示当前无可分享内容。 */
export type KnockPayloadProvider = () => Promise<KnockSharePayload | null>;

/** 碰一碰事件处理结果回调，供页面刷新提示。 */
export type KnockResultListener = (success: boolean) => void;

/**
 * 碰一碰分享（Share Kit harmonyShare，起始版本 5.0.0(12)）。
 *
 * 设计要点（依据《Share Kit 碰一碰分享 · 手机与手机 · 内容分享》开发指南）：
 * - 仅在“可分享界面”可见时注册 knockShare，页面隐藏 / 应用退到后台时解除注册；
 * - 同一时刻只有一个页面持有监听（ownerId），后注册者覆盖先注册者，解除时校验 ownerId；
 * - 文件类分享只传 thumbnailUri，使用“纯图片布局”卡片模板；
 * - 文件全程本地传输（蓝牙 / Wi-Fi 直连），不经过任何服务器，应用无需网络权限；
 * - 设备不支持时（canIUse 为 false）所有方法静默降级，页面只展示系统分享入口。
 */
export class KnockShareService {
  private static instance: KnockShareService | null = null;

  private ownerId: string = '';
  private provider: KnockPayloadProvider | null = null;
  private resultListener: KnockResultListener | null = null;
  private listening: boolean = false;
  private inBackground: boolean = false;
  private appStateContext: common.ApplicationContext | null = null;
  private handling: boolean = false;

  private readonly knockCallback = (target: harmonyShare.SharableTarget): void => {
    this.handleKnock(target);
  };

  public static getInstance(): KnockShareService {
    if (KnockShareService.instance === null) {
      KnockShareService.instance = new KnockShareService();
    }
    return KnockShareService.instance;
  }

  /** 当前设备是否支持碰一碰分享（HarmonyOS NEXT Release 及以上手机）。 */
  public static isSupported(): boolean {
    try {
      return canIUse(HARMONY_SHARE_SYSCAP);
    } catch (err) {
      Logger.warn(TAG, `canIUse failed: ${JSON.stringify(err)}`);
      return false;
    }
  }

  /**
   * 页面可见时调用：注册碰一碰监听。
   * @param context  任意 UIAbilityContext，用于监听前后台切换
   * @param ownerId  页面唯一标识（如 `detail_<docId>`）
   * @param provider 碰一碰发生时准备分享文件
   * @param listener 可选，分享发起结果
   */
  public register(
    context: common.UIAbilityContext,
    ownerId: string,
    provider: KnockPayloadProvider,
    listener?: KnockResultListener
  ): boolean {
    if (!KnockShareService.isSupported()) {
      return false;
    }
    this.ensureAppStateObserver(context);
    this.ownerId = ownerId;
    this.provider = provider;
    this.resultListener = listener !== undefined ? listener : null;
    this.syncListening();
    return this.listening;
  }

  /** 页面隐藏 / 销毁时调用；只有当前持有者才能解除。 */
  public unregister(ownerId: string): void {
    if (this.ownerId !== ownerId) {
      return;
    }
    this.ownerId = '';
    this.provider = null;
    this.resultListener = null;
    this.syncListening();
  }

  /** 应用销毁时调用：释放碰一碰监听与前后台状态观察者，防止回调泄漏。 */
  public destroy(): void {
    this.ownerId = '';
    this.provider = null;
    this.resultListener = null;
    this.syncListening();
    if (this.appStateContext !== null) {
      try {
        this.appStateContext.off('applicationStateChange', appStateCallback);
      } catch (err) {
        Logger.warn(TAG, `off applicationStateChange failed: ${JSON.stringify(err)}`);
      }
      this.appStateContext = null;
    }
  }

  public isListening(): boolean {
    return this.listening;
  }

  /** 进程前后台切换：后台时解除监听，回到前台且仍有持有者时恢复。 */
  public onAppStateChanged(inBackground: boolean): void {
    this.inBackground = inBackground;
    this.syncListening();
  }

  /** 构造文件类分享数据：碰一碰与系统分享面板共用。 */
  public static buildFileSharedData(payload: KnockSharePayload, title?: string): systemShare.SharedData {
    let mainUri: string = payload.filePath;
    try {
      mainUri = fileUri.getUriFromPath(payload.filePath);
    } catch (err) {
      Logger.warn(TAG, `getUriFromPath main failed: ${JSON.stringify(err)}`);
    }
    const record: systemShare.SharedRecord = {
      utd: payload.isPdf ? utd.UniformDataType.PDF : utd.UniformDataType.JPEG,
      uri: mainUri
    };
    if (payload.thumbnailPath.length > 0 && KnockShareService.fileExists(payload.thumbnailPath)) {
      try {
        record.thumbnailUri = fileUri.getUriFromPath(payload.thumbnailPath);
      } catch (err) {
        Logger.warn(TAG, `getUriFromPath thumb failed: ${JSON.stringify(err)}`);
      }
    }
    if (title !== undefined && title.length > 0) {
      record.title = title;
    }
    return new systemShare.SharedData(record);
  }

  public static fileExists(path: string): boolean {
    try {
      return path.length > 0 && fileIo.accessSync(path);
    } catch (err) {
      Logger.warn(TAG, `access failed: ${JSON.stringify(err)}`);
      return false;
    }
  }

  private ensureAppStateObserver(context: common.UIAbilityContext): void {
    if (this.appStateContext !== null) {
      return;
    }
    try {
      const appContext: common.ApplicationContext = context.getApplicationContext();
      appContext.on('applicationStateChange', appStateCallback);
      this.appStateContext = appContext;
    } catch (err) {
      Logger.warn(TAG, `observe app state failed: ${JSON.stringify(err)}`);
    }
  }

  /** 根据“是否有持有者 + 是否在前台”决定注册或解除 knockShare。 */
  private syncListening(): void {
    const shouldListen: boolean = this.provider !== null && !this.inBackground;
    if (shouldListen === this.listening) {
      return;
    }
    try {
      if (shouldListen) {
        harmonyShare.on('knockShare', this.knockCallback);
        Logger.info(TAG, `knockShare registered by ${this.ownerId}`);
      } else {
        harmonyShare.off('knockShare', this.knockCallback);
        Logger.info(TAG, 'knockShare unregistered');
      }
      this.listening = shouldListen;
    } catch (err) {
      Logger.error(TAG, `toggle knockShare failed: ${JSON.stringify(err)}`);
      this.listening = false;
    }
  }

  private async handleKnock(target: harmonyShare.SharableTarget): Promise<void> {
    const provider: KnockPayloadProvider | null = this.provider;
    const listener: KnockResultListener | null = this.resultListener;
    if (provider === null || this.handling) {
      return;
    }
    this.handling = true;
    let success: boolean = false;
    try {
      const payload: KnockSharePayload | null = await provider();
      if (payload !== null && KnockShareService.fileExists(payload.filePath)) {
        await target.share(KnockShareService.buildFileSharedData(payload));
        success = true;
        Logger.info(TAG, `knock share sent, pdf=${payload.isPdf}`);
      } else {
        Logger.warn(TAG, 'knock share skipped: no payload');
      }
    } catch (err) {
      Logger.error(TAG, `knock share failed: ${JSON.stringify(err)}`);
    } finally {
      this.handling = false;
    }
    if (listener !== null) {
      listener(success);
    }
  }
}

/** 进程前后台监听（官方示例写法：对象字面量 + 方法简写，不引用 this）。 */
const appStateCallback: ApplicationStateChangeCallback = {
  onApplicationForeground() {
    KnockShareService.getInstance().onAppStateChanged(false);
  },
  onApplicationBackground() {
    KnockShareService.getInstance().onAppStateChanged(true);
  }
};
