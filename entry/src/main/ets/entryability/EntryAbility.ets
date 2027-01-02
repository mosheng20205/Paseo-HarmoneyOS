import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeyboardAvoidMode, window } from '@kit.ArkUI';
import { connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  NotificationService,
  WANT_PARAM_TARGET_AGENT_ID,
  WANT_PARAM_TARGET_KIND,
  WANT_PARAM_TARGET_TITLE
} from '../service/NotificationService';
import {
  APP_STORAGE_CURRENT_VIEWING_AGENT_ID,
  APP_STORAGE_DYNAMIC_ISLAND_ENABLED,
  APP_STORAGE_FLOATING_ORB_ENABLED,
  APP_STORAGE_FLOATING_ORB_POS_JSON,
  APP_STORAGE_FLOATING_ORB_RESET_SEQ,
  APP_STORAGE_ISLAND_INSET_TOP,
  APP_STORAGE_OPEN_ISLAND_SEQ,
  FloatingOrbPosition
} from '../model/PaseoModels';
import { DynamicIslandLiveSync } from '../service/LiveViewService';
import { BackgroundKeepAliveService } from '../service/BackgroundKeepAliveService';
import { SystemBarService } from '../service/SystemBarService';
import { PaseoNativeClient } from '../service/PaseoNativeClient';
import { detectNetworkRoute } from '../service/NetworkRouteHelper';

const DOMAIN = 0x0000;
const TAG = 'PaseoEntryAbility';
const NET_CHANGE_IGNORE_BOOT_MS = 800;
const NET_CHANGE_DEBOUNCE_MS = 250;

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;
  private netConn: connection.NetConnection | null = null;
  private bootTimestamp: number = 0;
  private backgroundEnteredAt: number = 0;
  private hasEnteredBackgroundOnce: boolean = false;
  private lastNetworkNotifyAt: number = 0;
  private lastNetSignature: string = '';

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
    this.bootTimestamp = Date.now();
    // 路线 3：冷启动直进纯原生 ArkUI 客户端，不再预热 ArkWeb 内核，按需打开 Web 完整版时再延迟初始化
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
    AppStorage.setOrCreate<string>('paseo_nav_target_agent_id', '');
    AppStorage.setOrCreate<string>('paseo_nav_target_title', '');
    AppStorage.setOrCreate<string>('paseo_nav_target_kind', '');
    AppStorage.setOrCreate<number>('paseo_nav_target_seq', 0);
    AppStorage.setOrCreate<boolean>(APP_STORAGE_DYNAMIC_ISLAND_ENABLED, true);
    AppStorage.setOrCreate<boolean>(APP_STORAGE_FLOATING_ORB_ENABLED, true);
    AppStorage.setOrCreate<string>(APP_STORAGE_FLOATING_ORB_POS_JSON, new FloatingOrbPosition().toJson());
    AppStorage.setOrCreate<number>(APP_STORAGE_FLOATING_ORB_RESET_SEQ, 0);
    AppStorage.setOrCreate<number>(APP_STORAGE_ISLAND_INSET_TOP, 0);
    AppStorage.setOrCreate<number>(APP_STORAGE_OPEN_ISLAND_SEQ, 0);
    AppStorage.setOrCreate<string>(APP_STORAGE_CURRENT_VIEWING_AGENT_ID, '');

    this.handleNotificationWant(want);
    BackgroundKeepAliveService.init(this.context);
    this.lastNetSignature = detectNetworkRoute().signature;
    // 冷启动阶段立即预连接，与 ArkUI 窗口及首帧加载并行执行，实现打开 App 秒连
    PaseoNativeClient.getInstance().preconnectFromAbility(this.context);
    this.registerNetworkObserver();
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onNewWant');
    this.handleNotificationWant(want);
  }

  private handleNotificationWant(want: Want): void {
    try {
      if (!want || !want.parameters) {
        return;
      }
      const rawKind = want.parameters[WANT_PARAM_TARGET_KIND];
      const kind = typeof rawKind === 'string' ? rawKind.trim() : 'completed';
      if (kind === 'island') {
        hilog.info(DOMAIN, TAG, 'LiveView deep-link target: open Dynamic Island panel');
        const prevIslandSeq = AppStorage.get<number>(APP_STORAGE_OPEN_ISLAND_SEQ) ?? 0;
        AppStorage.setOrCreate<number>(APP_STORAGE_OPEN_ISLAND_SEQ, prevIslandSeq + 1);
        return;
      }

      const rawAgentId = want.parameters[WANT_PARAM_TARGET_AGENT_ID];
      const agentId = typeof rawAgentId === 'string' ? rawAgentId.trim() : '';
      if (agentId.length === 0) {
        return;
      }
      const rawTitle = want.parameters[WANT_PARAM_TARGET_TITLE];
      const title = typeof rawTitle === 'string' ? rawTitle.trim() : '';

      hilog.info(DOMAIN, TAG, 'Notification deep-link target: agentId=%{public}s kind=%{public}s', agentId, kind);
      AppStorage.setOrCreate<string>('paseo_nav_target_agent_id', agentId);
      AppStorage.setOrCreate<string>('paseo_nav_target_title', title);
      AppStorage.setOrCreate<string>('paseo_nav_target_kind', kind);
      const prevSeq = AppStorage.get<number>('paseo_nav_target_seq') ?? 0;
      AppStorage.setOrCreate<number>('paseo_nav_target_seq', prevSeq + 1);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'handleNotificationWant warning: %{public}s', err.message);
    }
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
      PaseoNativeClient.getInstance().handleForegroundResume(bgDurationMs);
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
    // 开发测试签名暂注释系统实况窗停止调用：
    // void DynamicIslandLiveSync.stopSystemLiveView();
    BackgroundKeepAliveService.onDestroy(this.context);
    this.unregisterNetworkObserver();
  }

  private registerNetworkObserver(): void {
    try {
      const netConn = connection.createNetConnection();
      this.netConn = netConn;

      const triggerNetworkRefresh = (forceCheck: boolean) => {
        const now = Date.now();
        if (now - this.bootTimestamp < NET_CHANGE_IGNORE_BOOT_MS) {
          return;
        }
        const nextSnap = detectNetworkRoute();
        if (!forceCheck && nextSnap.signature === this.lastNetSignature) {
          return;
        }
        if (nextSnap.signature === this.lastNetSignature && (now - this.lastNetworkNotifyAt) < NET_CHANGE_DEBOUNCE_MS) {
          return;
        }
        this.lastNetSignature = nextSnap.signature;
        this.lastNetworkNotifyAt = now;
        PaseoNativeClient.getInstance().handleNetworkChanged(nextSnap);
        const prevSeq = AppStorage.get<number>('paseo_network_change_seq') ?? 0;
        AppStorage.setOrCreate<number>('paseo_network_change_seq', prevSeq + 1);
      };

      netConn.on('netAvailable', () => {
        hilog.info(DOMAIN, TAG, 'Network available event received');
        triggerNetworkRefresh(false);
      });

      netConn.on('netCapabilitiesChange', () => {
        hilog.info(DOMAIN, TAG, 'Network capabilities changed');
        triggerNetworkRefresh(false);
      });

      netConn.on('netLost', () => {
        hilog.info(DOMAIN, TAG, 'Network lost event received');
        triggerNetworkRefresh(true);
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
