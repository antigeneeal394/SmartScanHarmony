import { common } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { UIContext } from '@kit.ArkUI';
import { Logger } from './Logger';

const TAG: string = 'UiFeedback';

/**
 * 统一 UIContext 上下文反馈与安全工具（严格遵循 HarmonyOS 5.0+ / API 12 开发手册）：
 * - 使用 uiContext.getPromptAction().showToast 替代已废弃的全局 promptAction.showToast；
 * - 使用 uiContext.showAlertDialog 替代全局 AlertDialog.show，避免多窗/子窗上下文不明确；
 * - 使用 uiContext.getHostContext()（API 12+）替代已废弃的全局 getContext(this)；
 * - 所有可抛异常接口（showToast / fileUri.getUriFromPath）均内部 try/catch，杜绝未处理异常告警。
 */
export class UiFeedback {
  public static showToast(uiContext: UIContext, message: string | Resource, duration: number = 2000): void {
    try {
      uiContext.getPromptAction().showToast({
        message: message,
        duration: duration
      });
    } catch (err) {
      Logger.warn(TAG, `showToast failed: ${JSON.stringify(err)}`);
    }
  }

  public static showConfirmDialog(
    uiContext: UIContext,
    title: string,
    message: string,
    cancelText: string,
    confirmText: string,
    isDanger: boolean,
    onConfirm: () => void,
    onCancel?: () => void,
    autoCancel: boolean = true
  ): void {
    try {
      uiContext.showAlertDialog({
        title: title,
        message: message,
        autoCancel: autoCancel,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: cancelText,
          action: () => {
            if (onCancel !== undefined) {
              onCancel();
            }
          }
        },
        secondaryButton: {
          value: confirmText,
          fontColor: isDanger ? $r('app.color.danger') : $r('app.color.brand_primary'),
          action: () => {
            onConfirm();
          }
        }
      });
    } catch (err) {
      Logger.warn(TAG, `showAlertDialog failed: ${JSON.stringify(err)}`);
    }
  }

  public static getHostAbilityContext(uiContext: UIContext): common.UIAbilityContext | null {
    try {
      const ctx: common.Context | undefined = uiContext.getHostContext();
      if (ctx !== undefined) {
        return ctx as common.UIAbilityContext;
      }
    } catch (err) {
      Logger.warn(TAG, `getHostContext failed: ${JSON.stringify(err)}`);
    }
    return null;
  }

  public static toSafeFileUri(path: string): string {
    if (path.length === 0) {
      return '';
    }
    if (path.startsWith('file://')) {
      return path;
    }
    try {
      return fileUri.getUriFromPath(path);
    } catch (err) {
      Logger.warn(TAG, `getUriFromPath failed: ${JSON.stringify(err)}`);
      return '';
    }
  }
}
