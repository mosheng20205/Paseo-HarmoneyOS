import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeyboardAvoidMode, window } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { NotificationService } from '../service/NotificationService';
import { BackgroundKeepAliveService } from '../service/BackgroundKeepAliveService';
import { SystemBarService } from '../service/SystemBarService';

const DOMAIN = 0x0000;
const TAG = 'PaseoEntryAbility';
const NET_CHANGE_IGNORE_BOOT_MS = 2000;
const NET_CHANGE_DEBOUNCE_MS = 800;

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;
  private netConn: connection.NetConnection | null = null;
  private bootTimestamp: number = 0;
  private backgroundEnteredAt: number = 0;
  private hasEnteredBackgroundOnce: boolean = false;
  private lastNetworkNotifyAt: number = 0;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
    this.bootTimestamp = Date.now();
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
    AppStorage.setOrCreate<boolean>('paseo_in_foreground', true);
    AppStorage.setOrCreate<number>('paseo_foreground_seq', 0);
    AppStorage.setOrCreate<number>('paseo_last_bg_duration_ms', 0);
    AppStorage.setOrCreate<number>('paseo_network_change_seq', 0);

    BackgroundKeepAliveService.init(this.context);
    this.registerNetworkObserver();
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onForeground');
    const bgDurationMs = this.backgroundEnteredAt > 0
      ? Math.max(0, Date.now() - this.backgroundEnteredAt)
      : 0;
    this.backgroundEnteredAt = 0;

    BackgroundKeepAliveService.onEnterForeground(this.context);
    SystemBarService.reapply();
    AppStorage.setOrCreate<boolean>('paseo_in_foreground', true);
    AppStorage.setOrCreate<number>('paseo_last_bg_duration_ms', bgDurationMs);

    if (this.hasEnteredBackgroundOnce) {
      const prevSeq = AppStorage.get<number>('paseo_foreground_seq') ?? 0;
      AppStorage.setOrCreate<number>('paseo_foreground_seq', prevSeq + 1);
    }
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onBackground');
    this.hasEnteredBackgroundOnce = true;
    this.backgroundEnteredAt = Date.now();
    AppStorage.setOrCreate<boolean>('paseo_in_foreground', false);
    BackgroundKeepAliveService.onEnterBackground(this.context);
  }

  onConfigurationUpdate(_newConfig: Configuration): void {
    SystemBarService.reapply();
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onDestroy');
    BackgroundKeepAliveService.onDestroy(this.context);
    this.unregisterNetworkObserver();
  }

  private registerNetworkObserver(): void {
    try {
      const netConn = connection.createNetConnection();
      this.netConn = netConn;

      const triggerNetworkRefresh = () => {
        const now = Date.now();
        if (now - this.bootTimestamp < NET_CHANGE_IGNORE_BOOT_MS) {
          return;
        }
        if (now - this.lastNetworkNotifyAt < NET_CHANGE_DEBOUNCE_MS) {
          return;
        }
        this.lastNetworkNotifyAt = now;
        const prevSeq = AppStorage.get<number>('paseo_network_change_seq') ?? 0;
        AppStorage.setOrCreate<number>('paseo_network_change_seq', prevSeq + 1);
      };

      netConn.on('netAvailable', () => {
        hilog.info(DOMAIN, TAG, 'Network available event received');
        triggerNetworkRefresh();
      });

      netConn.on('netCapabilitiesChange', () => {
        hilog.info(DOMAIN, TAG, 'Network capabilities changed');
        triggerNetworkRefresh();
      });

      netConn.register((err: BusinessError) => {
        if (err) {
          hilog.warn(DOMAIN, TAG, 'netConn.register warning: %{public}d %{public}s', err.code, err.message);
        }
      });
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'registerNetworkObserver warning: %{public}s', err.message);
    }
  }

  private unregisterNetworkObserver(): void {
    if (!this.netConn) {
      return;
    }
    try {
      this.netConn.unregister((_err: BusinessError) => {});
    } catch (_e) {
      // ignore
    }
    this.netConn = null;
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

      // 1. 开启全屏沉浸式布局并设置状态栏/导航栏前景色，防止浅色系统模式下状态栏文字变黑与深色背景重叠
      win.setWindowLayoutFullScreen(true).then(() => {
        hilog.info(DOMAIN, TAG, 'Window full screen enabled.');
        SystemBarService.attachWindow(win);
      }).catch((err: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'setWindowLayoutFullScreen failed: %{public}s', err.message);
      });
      try {
        win.setWindowBackgroundColor('#000000');
      } catch (bgErr) {
        const err = bgErr as BusinessError;
        hilog.warn(DOMAIN, TAG, 'setWindowBackgroundColor warning: %{public}s', err.message);
      }
      SystemBarService.attachWindow(win);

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
      SystemBarService.detachWindow();
      this.mainWindow = null;
    }
  }
}
