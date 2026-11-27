import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeyboardAvoidMode, window } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { BusinessError } from '@kit.BasicServicesKit';
import { NotificationService } from '../service/NotificationService';

const DOMAIN = 0x0000;
const TAG = 'PaseoEntryAbility';

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
    // 提前预热 ArkWeb 内核，减少首次打开 Paseo 页面的冷启动耗时
    try {
      webview.WebviewController.initializeWebEngine();
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'initializeWebEngine warning: %{public}s', err.message);
    }
    AppStorage.setOrCreate<number>('paseo_safe_top', 36);
    AppStorage.setOrCreate<number>('paseo_safe_bottom', 28);
    AppStorage.setOrCreate<number>('paseo_keyboard_height', 0);
    AppStorage.setOrCreate<string>('paseo_breakpoint', 'sm');
    AppStorage.setOrCreate<number>('paseo_window_width', 360);
    AppStorage.setOrCreate<number>('paseo_window_height', 780);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err: BusinessError) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load content. Code: %{public}d, msg: %{public}s', err.code, err.message);
        return;
      }
      this.setupWindowImmersionAndKeyboard(windowStage);
      // 提前请求本地通知权限（用户首次可授权，用于 Agent 审批提醒）
      NotificationService.ensurePermission(this.context);
    });
  }

  private setupWindowImmersionAndKeyboard(windowStage: window.WindowStage): void {
    try {
      const win: window.Window = windowStage.getMainWindowSync();
      this.mainWindow = win;

      // 1. 开启全屏沉浸式布局
      win.setWindowLayoutFullScreen(true).then(() => {
        hilog.info(DOMAIN, TAG, 'Window full screen enabled.');
      }).catch((err: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'setWindowLayoutFullScreen failed: %{public}s', err.message);
      });

      // 2. 启用 RESIZE 软键盘避让模式（防止顶部导航栏被顶出屏幕）
      const uiContext = win.getUIContext();
      uiContext.setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);

      // 3. 初始化安全区高度与响应式窗口断点（单位：vp）
      this.syncAvoidAreas(win);
      const rect = win.getWindowProperties().windowRect;
      this.syncWindowBreakpoint(win, rect.width, rect.height);

      // 4. 监听安全区与窗口尺寸变化（适配折叠屏展开/折叠、横竖屏旋转、平板分屏）
      win.on('avoidAreaChange', () => {
        this.syncAvoidAreas(win);
      });

      win.on('windowSizeChange', (size: window.Size) => {
        this.syncWindowBreakpoint(win, size.width, size.height);
        this.syncAvoidAreas(win);
      });

      // 5. 监听软键盘高度变化，供 Web 侧做精细滚动调整
      win.on('keyboardHeightChange', (heightPx: number) => {
        const heightVp = uiContext.px2vp(heightPx);
        AppStorage.setOrCreate<number>('paseo_keyboard_height', Math.round(heightVp));
      });
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'setupWindowImmersionAndKeyboard error: %{public}s', err.message);
    }
  }

  private syncAvoidAreas(win: window.Window): void {
    try {
      const uiContext = win.getUIContext();
      const sysArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);

      const topVp = Math.round(uiContext.px2vp(sysArea.topRect.height));
      const bottomVp = Math.round(uiContext.px2vp(navArea.bottomRect.height));

      AppStorage.setOrCreate<number>('paseo_safe_top', topVp);
      AppStorage.setOrCreate<number>('paseo_safe_bottom', bottomVp);
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'syncAvoidAreas error: %{public}s', err.message);
    }
  }

  private syncWindowBreakpoint(win: window.Window, widthPx: number, heightPx: number): void {
    try {
      const uiContext = win.getUIContext();
      const widthVp = Math.round(uiContext.px2vp(widthPx));
      const heightVp = Math.round(uiContext.px2vp(heightPx));
      let bp = 'sm';
      if (widthVp >= 840) {
        bp = 'lg';
      } else if (widthVp >= 600) {
        bp = 'md';
      }
      AppStorage.setOrCreate<number>('paseo_window_width', widthVp);
      if (heightVp > 0) {
        AppStorage.setOrCreate<number>('paseo_window_height', heightVp);
      }
      AppStorage.setOrCreate<string>('paseo_breakpoint', bp);
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'syncWindowBreakpoint error: %{public}s', err.message);
    }
  }

  onWindowStageDestroy(): void {
    if (this.mainWindow) {
      try {
        this.mainWindow.off('avoidAreaChange');
        this.mainWindow.off('windowSizeChange');
        this.mainWindow.off('keyboardHeightChange');
      } catch (e) {
        const err = e as BusinessError;
        hilog.warn(DOMAIN, TAG, 'window listener cleanup warning: %{public}s', err.message);
      }
      this.mainWindow = null;
    }
  }
}
