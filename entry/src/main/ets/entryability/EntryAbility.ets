import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { KeyboardAvoidMode, UIContext, window } from '@kit.ArkUI';
import { Logger } from '../common/Logger';
import { StorageKey } from '../common/Constants';
import { OcrService } from '../service/OcrService';
import { KnockShareService } from '../service/KnockShareService';

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;
  private sysTopPx: number = 0;
  private cutoutTopPx: number = 0;
  private sysLeftPx: number = 0;
  private cutoutLeftPx: number = 0;
  private sysRightPx: number = 0;
  private cutoutRightPx: number = 0;

  onCreate(_want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      Logger.error('EntryAbility', `setColorMode failed: ${JSON.stringify(err)}`);
    }
    Logger.info('EntryAbility', 'Ability onCreate');
  }

  onDestroy(): void {
    OcrService.releaseEngine();
    KnockShareService.getInstance().destroy();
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

  private toVp(uiContext: UIContext, px: number): number {
    try {
      return uiContext.px2vp(px);
    } catch (err) {
      Logger.warn('EntryAbility', `px2vp failed: ${JSON.stringify(err)}`);
      return 0;
    }
  }

  private syncInsets(uiContext: UIContext): void {
    AppStorage.setOrCreate(StorageKey.TOP_INSET_VP, this.toVp(uiContext, Math.max(this.sysTopPx, this.cutoutTopPx)));
    AppStorage.setOrCreate(StorageKey.LEFT_INSET_VP, this.toVp(uiContext, Math.max(this.sysLeftPx, this.cutoutLeftPx)));
    AppStorage.setOrCreate(StorageKey.RIGHT_INSET_VP, this.toVp(uiContext, Math.max(this.sysRightPx, this.cutoutRightPx)));
  }

  private configureImmersiveWindow(windowStage: window.WindowStage): void {
    try {
      const mainWindow: window.Window = windowStage.getMainWindowSync();
      this.mainWindow = mainWindow;
      const uiContext: UIContext = mainWindow.getUIContext();
      try {
        uiContext.setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      } catch (kbErr) {
        Logger.warn('EntryAbility', `setKeyboardAvoidMode failed: ${JSON.stringify(kbErr)}`);
      }

      mainWindow.setWindowLayoutFullScreen(true).catch((err: Error) => {
        Logger.warn('EntryAbility', `setWindowLayoutFullScreen failed: ${err.message}`);
      });

      const sysArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const cutoutArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);

      this.sysTopPx = sysArea.topRect.height;
      this.cutoutTopPx = cutoutArea.topRect.height;
      this.sysLeftPx = sysArea.leftRect.width;
      this.cutoutLeftPx = cutoutArea.leftRect.width;
      this.sysRightPx = sysArea.rightRect.width;
      this.cutoutRightPx = cutoutArea.rightRect.width;
      this.syncInsets(uiContext);
      AppStorage.setOrCreate(StorageKey.BOTTOM_INSET_VP, this.toVp(uiContext, navArea.bottomRect.height));

      mainWindow.on('avoidAreaChange', (data: window.AvoidAreaOptions) => {
        if (data.type === window.AvoidAreaType.TYPE_SYSTEM) {
          this.sysTopPx = data.area.topRect.height;
          this.sysLeftPx = data.area.leftRect.width;
          this.sysRightPx = data.area.rightRect.width;
          this.syncInsets(uiContext);
        } else if (data.type === window.AvoidAreaType.TYPE_CUTOUT) {
          this.cutoutTopPx = data.area.topRect.height;
          this.cutoutLeftPx = data.area.leftRect.width;
          this.cutoutRightPx = data.area.rightRect.width;
          this.syncInsets(uiContext);
        } else if (data.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
          AppStorage.setOrCreate(StorageKey.BOTTOM_INSET_VP, this.toVp(uiContext, data.area.bottomRect.height));
        }
      });

      const props: window.WindowProperties = mainWindow.getWindowProperties();
      AppStorage.setOrCreate(StorageKey.WINDOW_WIDTH_VP, this.toVp(uiContext, props.windowRect.width));
      AppStorage.setOrCreate(StorageKey.WINDOW_HEIGHT_VP, this.toVp(uiContext, props.windowRect.height));
      mainWindow.on('windowSizeChange', (size: window.Size) => {
        AppStorage.setOrCreate(StorageKey.WINDOW_WIDTH_VP, this.toVp(uiContext, size.width));
        AppStorage.setOrCreate(StorageKey.WINDOW_HEIGHT_VP, this.toVp(uiContext, size.height));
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
