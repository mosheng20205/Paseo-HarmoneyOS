import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN = 0x0000;
const TAG = 'PaseoNotify';

/**
 * 实况窗（Live View）扩展接口：
 * 鸿蒙 NEXT 的 @kit.LiveViewKit 需在华为 AGC 控制台单独申请实况窗场景权限及签名 Profile 后方可使用。
 * 默认先走全机型开箱即用的 NotificationKit 系统通知；拿到 AGC 实况窗资质后，在此实现 LiveViewAdapter 即可无缝接入。
 */
export interface AgentStatusLiveAdapter {
  updateAgentProgress(taskId: string, title: string, detail: string, progress: number): Promise<void>;
  stopAgentProgress(taskId: string): Promise<void>;
}

export class NotificationService {
  private static nextId: number = 2000;

  public static async ensurePermission(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      if (enabled) {
        return true;
      }
      await notificationManager.requestEnableNotification(context);
      return true;
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'Notification permission not granted: %{public}d %{public}s', err.code, err.message);
      return false;
    }
  }

  /**
   * 发布系统本地通知（用于 Agent 请求权限审批、长任务完成等场景）
   * 点击通知可直接拉起回到 Paseo 主界面
   */
  public static async publishAgentAlert(
    context: common.UIAbilityContext,
    title: string,
    body: string,
    tag: string = 'Paseo Agent'
  ): Promise<number> {
    const id = NotificationService.nextId++;
    try {
      const granted = await NotificationService.ensurePermission(context);
      if (!granted) {
        return -1;
      }

      const wantAgentInfo: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: context.abilityInfo.bundleName,
            abilityName: context.abilityInfo.name
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: id,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(wantAgentInfo);

      const request: notificationManager.NotificationRequest = {
        id: id,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        wantAgent: agent,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title && title.length > 0 ? title : 'Paseo 提醒',
            text: body && body.length > 0 ? body : 'Agent 有新的状态更新，点击查看',
            additionalText: tag
          }
        }
      };

      await notificationManager.publish(request);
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
