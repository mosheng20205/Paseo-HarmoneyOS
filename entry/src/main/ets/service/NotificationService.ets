import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN = 0x0000;
const TAG = 'PaseoNotify';

export type NotificationAlertKind = 'completed' | 'permission' | 'error' | 'info' | 'island';

export interface NotificationAlertTarget {
  agentId: string;
  title: string;
  alertKind: NotificationAlertKind;
  permissionId?: string;
}

export const WANT_PARAM_TARGET_AGENT_ID = 'paseo_target_agent_id';
export const WANT_PARAM_TARGET_TITLE = 'paseo_target_title';
export const WANT_PARAM_TARGET_KIND = 'paseo_target_kind';
export const WANT_PARAM_TARGET_PERMISSION_ID = 'paseo_target_permission_id';

/**
 * 实况窗（Live View）扩展接口
 */
export interface AgentStatusLiveAdapter {
  updateAgentProgress(taskId: string, title: string, detail: string, progress: number): Promise<void>;
  stopAgentProgress(taskId: string): Promise<void>;
}

export class NotificationService {
  private static nextId: number = 2000;

  public static async isPermissionEnabled(): Promise<boolean> {
    try {
      return await notificationManager.isNotificationEnabled();
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'isNotificationEnabled failed: %{public}d %{public}s', err.code, err.message);
      return false;
    }
  }

  public static async ensurePermission(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      if (enabled) {
        return true;
      }
      await notificationManager.requestEnableNotification(context);
      return await notificationManager.isNotificationEnabled();
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'Notification permission not granted: %{public}d %{public}s', err.code, err.message);
      return false;
    }
  }

  /**
   * 发布系统本地通知（用于 Agent 请求权限审批、任务完成、出错提醒）
   * 携带目标 agentId 与 alertKind 参数，点击通知后可直达指定会话或审批授权页面。
   */
  public static async publishAgentAlert(
    context: common.UIAbilityContext,
    title: string,
    body: string,
    tag: string = 'Paseo Agent',
    target?: NotificationAlertTarget
  ): Promise<number> {
    const id = NotificationService.nextId++;
    try {
      const granted = await NotificationService.ensurePermission(context);
      if (!granted) {
        return -1;
      }

      const params: Record<string, Object> = {};
      if (target && target.agentId.length > 0) {
        params[WANT_PARAM_TARGET_AGENT_ID] = target.agentId;
        params[WANT_PARAM_TARGET_TITLE] = target.title;
        params[WANT_PARAM_TARGET_KIND] = target.alertKind;
        if (target.permissionId && target.permissionId.length > 0) {
          params[WANT_PARAM_TARGET_PERMISSION_ID] = target.permissionId;
        }
      }

      const wantAgentInfo: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: context.abilityInfo.bundleName,
            abilityName: context.abilityInfo.name,
            parameters: params
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: id,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(wantAgentInfo);

      const resolvedTitle = title && title.length > 0 ? title : 'Paseo 提醒';
      const resolvedBody = body && body.length > 0 ? body : 'Agent 有新的状态更新，点击查看';
      const request: notificationManager.NotificationRequest = {
        id: id,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        wantAgent: agent,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: resolvedTitle,
            text: resolvedBody,
            additionalText: tag
          }
        }
      };

      await notificationManager.publish(request);
      hilog.info(DOMAIN, TAG, 'publishAgentAlert ok id=%{public}d title=%{public}s body=%{public}s',
        id, resolvedTitle, resolvedBody);
      return id;
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'publishAgentAlert failed: %{public}d %{public}s', err.code, err.message);
      return -1;
    }
  }

  public static async cancelAlert(id: number): Promise<void> {
    try {
      await notificationManager.cancel(id);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'cancelAlert failed: %{public}s', err.message);
    }
  }
}
