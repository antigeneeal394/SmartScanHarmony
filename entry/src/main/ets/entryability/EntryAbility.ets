import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { Logger } from '../common/Logger';
import { StorageKey } from '../common/Constants';

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      Logger.error('EntryAbility', `setColorMode failed: ${JSON.stringify(err)}`);
    }
    Logger.info('EntryAbility', 'Ability onCreate');
  }

  onDestroy(): void {
    Logger.info('EntryAbility', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    Logger.info('EntryAbility', 'Ability onWindowStageCreate');
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        Logger.error('EntryAbility', `loadContent failed: code=${err.code}, msg=${err.message}`);
        return;
      }
      this.configureImmersiveWindow(windowStage);
    });
  }

  private configureImmersiveWindow(windowStage: window.WindowStage): void {
    try {
      const mainWindow: window.Window = windowStage.getMainWindowSync();
      this.mainWindow = mainWindow;
      mainWindow.setWindowLayoutFullScreen(true).catch((err: Error) => {
        Logger.warn('EntryAbility', `setWindowLayoutFullScreen failed: ${err.message}`);
      });

      const sysArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      AppStorage.setOrCreate(StorageKey.TOP_INSET_VP, px2vp(sysArea.topRect.height));
      AppStorage.setOrCreate(StorageKey.BOTTOM_INSET_VP, px2vp(navArea.bottomRect.height));

      mainWindow.on('avoidAreaChange', (data: window.AvoidAreaOptions) => {
        if (data.type === window.AvoidAreaType.TYPE_SYSTEM) {
          AppStorage.setOrCreate(StorageKey.TOP_INSET_VP, px2vp(data.area.topRect.height));
        } else if (data.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
          AppStorage.setOrCreate(StorageKey.BOTTOM_INSET_VP, px2vp(data.area.bottomRect.height));
        }
      });

      const props: window.WindowProperties = mainWindow.getWindowProperties();
      AppStorage.setOrCreate(StorageKey.WINDOW_WIDTH_VP, px2vp(props.windowRect.width));
      mainWindow.on('windowSizeChange', (size: window.Size) => {
        AppStorage.setOrCreate(StorageKey.WINDOW_WIDTH_VP, px2vp(size.width));
      });
    } catch (err) {
      Logger.warn('EntryAbility', `configureImmersiveWindow failed: ${JSON.stringify(err)}`);
    }
  }

  onWindowStageDestroy(): void {
    // 及时注销窗口事件监听，避免监听泄漏（资源释放规范）
    if (this.mainWindow !== null) {
      try {
        this.mainWindow.off('avoidAreaChange');
        this.mainWindow.off('windowSizeChange');
      } catch (err) {
        Logger.warn('EntryAbility', `unregister window listeners failed: ${JSON.stringify(err)}`);
      }
      this.mainWindow = null;
    }
    Logger.info('EntryAbility', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    Logger.info('EntryAbility', 'Ability onForeground');
  }

  onBackground(): void {
    Logger.info('EntryAbility', 'Ability onBackground');
  }
}
