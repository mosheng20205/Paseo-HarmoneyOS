import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'PaseoKeepAlive';
const PREFS_NAME = 'paseo_keepalive_prefs_v1';
const KEY_KEEP_ALIVE_ENABLED = 'keep_alive_enabled';
const PROGRESS_HEARTBEAT_INTERVAL_MS = 240000; // 每 4 分钟刷新一次进度，避免系统因 10 分钟未更新取消 DATA_TRANSFER

export const APP_STORAGE_KEEP_ALIVE_ENABLED = 'paseo_keep_alive_enabled';

/**
 * 鸿蒙原生后台保活服务（双层机制）：
 * 1) 短时任务（requestSuspendDelay）：切后台瞬间同步申请，防止进程与 ArkWeb 渲染子进程立刻被冻结；切回前台立刻释放以节省每日配额。
 * 2) 长时任务（DATA_TRANSFER + 定期进度保活心跳）：用户开启「后台保活」（默认开启）时，在后台保持 WebSocket 长连接不断流；
 *    切回前台自动取消长时任务与通知，不在前台占用状态栏。
 */
export class BackgroundKeepAliveService {
  private static enabled: boolean = true;
  private static inBackground: boolean = false;
  private static transientRequestId: number = -1;
  private static continuousActive: boolean = false;
  private static continuousNotificationId: number = -1;
  private static continuousTaskId: number = -1;
  private static progressTimerId: number = -1;
  private static progressTick: number = 10;
  private static listenersRegistered: boolean = false;
  private static currentContext: common.UIAbilityContext | null = null;

  public static init(context: common.UIAbilityContext): void {
    BackgroundKeepAliveService.currentContext = context;
    AppStorage.setOrCreate<boolean>(APP_STORAGE_KEEP_ALIVE_ENABLED, BackgroundKeepAliveService.enabled);

    try {
      const pref = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      const stored = pref.getSync(KEY_KEEP_ALIVE_ENABLED, true);
      if (typeof stored === 'boolean') {
        BackgroundKeepAliveService.enabled = stored;
        AppStorage.setOrCreate<boolean>(APP_STORAGE_KEEP_ALIVE_ENABLED, stored);
      }
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'init preferences warning: %{public}s', err.message);
    }

    BackgroundKeepAliveService.registerTaskListeners();
  }

  public static isEnabled(): boolean {
    return BackgroundKeepAliveService.enabled;
  }

  public static setEnabled(context: common.UIAbilityContext, nextEnabled: boolean): void {
    BackgroundKeepAliveService.currentContext = context;
    BackgroundKeepAliveService.enabled = nextEnabled;
    AppStorage.setOrCreate<boolean>(APP_STORAGE_KEEP_ALIVE_ENABLED, nextEnabled);

    preferences.getPreferences(context, { name: PREFS_NAME })
      .then((pref: preferences.Preferences) => {
        return pref.put(KEY_KEEP_ALIVE_ENABLED, nextEnabled).then(() => pref.flush());
      })
      .catch((err: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'persist keepAlive setting warning: %{public}s', err.message);
      });

    if (!nextEnabled && BackgroundKeepAliveService.continuousActive) {
      void BackgroundKeepAliveService.stopContinuousKeepAlive(context);
    }
  }

  /**
   * UIAbility 进入后台时调用：
   * 先同步申请短时任务保底（保证异步长时任务申请期间不被冻结），若开启长时保活则启动 DATA_TRANSFER 长时任务。
   */
  public static onEnterBackground(context: common.UIAbilityContext): void {
    BackgroundKeepAliveService.currentContext = context;
    BackgroundKeepAliveService.inBackground = true;

    // 1. 同步申请短时延缓挂起，避免切后台瞬间冻结 ArkWeb 网络栈
    BackgroundKeepAliveService.requestTransientDelay();

    // 2. 若启用后台保活，启动长时任务保持 WebSocket 心跳与消息实时接收
    if (BackgroundKeepAliveService.enabled) {
      void BackgroundKeepAliveService.startContinuousKeepAlive(context);
    }
  }

  /**
   * UIAbility 返回前台时调用：
   * 立刻释放短时任务与长时任务，避免浪费配额与残留状态栏通知。
   */
  public static onEnterForeground(context: common.UIAbilityContext): void {
    BackgroundKeepAliveService.currentContext = context;
    BackgroundKeepAliveService.inBackground = false;
    BackgroundKeepAliveService.cancelTransientDelay();
    void BackgroundKeepAliveService.stopContinuousKeepAlive(context);
  }

  /**
   * UIAbility 销毁时清理所有后台任务与监听器
   */
  public static onDestroy(context: common.UIAbilityContext): void {
    BackgroundKeepAliveService.inBackground = false;
    BackgroundKeepAliveService.cancelTransientDelay();
    void BackgroundKeepAliveService.stopContinuousKeepAlive(context);
    BackgroundKeepAliveService.unregisterTaskListeners();
    BackgroundKeepAliveService.currentContext = null;
  }

  private static requestTransientDelay(): void {
    if (BackgroundKeepAliveService.transientRequestId >= 0) {
      return;
    }
    try {
      const info: backgroundTaskManager.DelaySuspendInfo = backgroundTaskManager.requestSuspendDelay(
        'Paseo WebSocket background keep-alive',
        () => {
          // 系统在超时前约 6 秒触发回调，及时取消避免计入超时惩罚
          hilog.info(DOMAIN, TAG, 'Transient suspend delay expiring, canceling cleanly');
          BackgroundKeepAliveService.cancelTransientDelay();
        }
      );
      BackgroundKeepAliveService.transientRequestId = info.requestId;
      hilog.info(
        DOMAIN,
        TAG,
        'Transient suspend delay granted: id=%{public}d, actualDelayMs=%{public}d',
        info.requestId,
        info.actualDelayTime
      );
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'requestSuspendDelay warning: code=%{public}d msg=%{public}s', err.code, err.message);
    }
  }

  private static cancelTransientDelay(): void {
    if (BackgroundKeepAliveService.transientRequestId < 0) {
      return;
    }
    const id = BackgroundKeepAliveService.transientRequestId;
    BackgroundKeepAliveService.transientRequestId = -1;
    try {
      backgroundTaskManager.cancelSuspendDelay(id);
      hilog.info(DOMAIN, TAG, 'Transient suspend delay canceled: id=%{public}d', id);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'cancelSuspendDelay warning: code=%{public}d msg=%{public}s', err.code, err.message);
    }
  }

  private static async startContinuousKeepAlive(context: common.UIAbilityContext): Promise<void> {
    if (BackgroundKeepAliveService.continuousActive || !BackgroundKeepAliveService.inBackground) {
      return;
    }
    try {
      const agent = await BackgroundKeepAliveService.createResumeWantAgent(context);
      const notifyInfo: backgroundTaskManager.ContinuousTaskNotification =
        await backgroundTaskManager.startBackgroundRunning(context, ['dataTransfer'], agent);

      // 若异步完成前用户已切回前台，则立刻停止
      if (!BackgroundKeepAliveService.inBackground) {
        await backgroundTaskManager.stopBackgroundRunning(context);
        return;
      }

      BackgroundKeepAliveService.continuousActive = true;
      BackgroundKeepAliveService.continuousNotificationId = notifyInfo.notificationId;
      BackgroundKeepAliveService.continuousTaskId = notifyInfo.continuousTaskId ?? -1;
      hilog.info(
        DOMAIN,
        TAG,
        'Continuous keep-alive started: notifyId=%{public}d taskId=%{public}d',
        BackgroundKeepAliveService.continuousNotificationId,
        BackgroundKeepAliveService.continuousTaskId
      );

      // 长时任务已生效，释放短时任务以节约每日配额
      BackgroundKeepAliveService.cancelTransientDelay();

      // 立即刷新一次下载模板进度，并启动 4 分钟周期心跳，防止系统因 10 分钟无进度更新自动取消
      BackgroundKeepAliveService.progressTick = 12;
      void BackgroundKeepAliveService.publishKeepAliveProgress(context, agent);
      BackgroundKeepAliveService.startProgressHeartbeat(context, agent);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(
        DOMAIN,
        TAG,
        'startBackgroundRunning(dataTransfer) unavailable (code=%{public}d, msg=%{public}s); keeping transient delay',
        err.code,
        err.message
      );
    }
  }

  private static async stopContinuousKeepAlive(context: common.UIAbilityContext): Promise<void> {
    BackgroundKeepAliveService.stopProgressHeartbeat();
    if (!BackgroundKeepAliveService.continuousActive) {
      return;
    }
    const notifyId = BackgroundKeepAliveService.continuousNotificationId;
    BackgroundKeepAliveService.continuousActive = false;
    BackgroundKeepAliveService.continuousNotificationId = -1;
    BackgroundKeepAliveService.continuousTaskId = -1;

    try {
      await backgroundTaskManager.stopBackgroundRunning(context);
      hilog.info(DOMAIN, TAG, 'Continuous keep-alive stopped');
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'stopBackgroundRunning warning: code=%{public}d msg=%{public}s', err.code, err.message);
    }

    if (notifyId >= 0) {
      try {
        await notificationManager.cancel(notifyId);
      } catch (_e) {
        // 忽略系统已回收的通知
      }
    }
  }

  private static startProgressHeartbeat(context: common.UIAbilityContext, agent: WantAgent): void {
    BackgroundKeepAliveService.stopProgressHeartbeat();
    BackgroundKeepAliveService.progressTimerId = setInterval(() => {
      if (!BackgroundKeepAliveService.continuousActive || !BackgroundKeepAliveService.inBackground) {
        BackgroundKeepAliveService.stopProgressHeartbeat();
        return;
      }
      BackgroundKeepAliveService.progressTick = BackgroundKeepAliveService.progressTick >= 92
        ? 12
        : BackgroundKeepAliveService.progressTick + 10;
      void BackgroundKeepAliveService.publishKeepAliveProgress(context, agent);
    }, PROGRESS_HEARTBEAT_INTERVAL_MS);
  }

  private static stopProgressHeartbeat(): void {
    if (BackgroundKeepAliveService.progressTimerId >= 0) {
      clearInterval(BackgroundKeepAliveService.progressTimerId);
      BackgroundKeepAliveService.progressTimerId = -1;
    }
  }

  private static async publishKeepAliveProgress(
    context: common.UIAbilityContext,
    agent: WantAgent
  ): Promise<void> {
    if (BackgroundKeepAliveService.continuousNotificationId < 0) {
      return;
    }
    try {
      const supported = await notificationManager.isSupportTemplate('downloadTemplate');
      if (!supported) {
        return;
      }
      const data: Record<string, Object> = {
        'title': 'Paseo 后台连接保活中',
        'fileName': '保持消息与会话实时同步，点击返回',
        'progressValue': BackgroundKeepAliveService.progressTick
      };
      const req: notificationManager.NotificationRequest = {
        id: BackgroundKeepAliveService.continuousNotificationId,
        notificationSlotType: notificationManager.SlotType.LIVE_VIEW,
        wantAgent: agent,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: 'Paseo 后台连接保活中',
            text: '保持消息与会话实时同步，点击返回'
          }
        },
        template: {
          name: 'downloadTemplate',
          data: data
        }
      };
      await notificationManager.publish(req);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'publishKeepAliveProgress warning: %{public}d %{public}s', err.code, err.message);
    }
  }

  private static async createResumeWantAgent(context: common.UIAbilityContext): Promise<WantAgent> {
    const info: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: context.abilityInfo.bundleName,
          abilityName: context.abilityInfo.name
        }
      ],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 7001,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }

  private static registerTaskListeners(): void {
    if (BackgroundKeepAliveService.listenersRegistered) {
      return;
    }
    try {
      backgroundTaskManager.on('continuousTaskCancel', (info: backgroundTaskManager.ContinuousTaskCancelInfo) => {
        hilog.warn(DOMAIN, TAG, 'Continuous task canceled by system: id=%{public}d reason=%{public}d', info.id, info.reason);
        BackgroundKeepAliveService.continuousActive = false;
        BackgroundKeepAliveService.continuousNotificationId = -1;
        BackgroundKeepAliveService.continuousTaskId = -1;
        BackgroundKeepAliveService.stopProgressHeartbeat();
        if (BackgroundKeepAliveService.inBackground) {
          BackgroundKeepAliveService.requestTransientDelay();
        }
      });
      backgroundTaskManager.on('continuousTaskSuspend', (info: backgroundTaskManager.ContinuousTaskSuspendInfo) => {
        hilog.warn(DOMAIN, TAG, 'Continuous task suspended: id=%{public}d reason=%{public}d', info.continuousTaskId, info.suspendReason);
      });
      BackgroundKeepAliveService.listenersRegistered = true;
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'registerTaskListeners warning: %{public}s', err.message);
    }
  }

  private static unregisterTaskListeners(): void {
    if (!BackgroundKeepAliveService.listenersRegistered) {
      return;
    }
    try {
      backgroundTaskManager.off('continuousTaskCancel');
      backgroundTaskManager.off('continuousTaskSuspend');
    } catch (_e) {
      // ignore
    }
    BackgroundKeepAliveService.listenersRegistered = false;
  }
}
