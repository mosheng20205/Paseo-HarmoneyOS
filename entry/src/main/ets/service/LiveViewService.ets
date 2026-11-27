import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AgentStatusLiveAdapter, NotificationService } from './NotificationService';

const DOMAIN = 0x0000;
const TAG = 'PaseoLiveView';

class LiveTaskRecord {
  id: number = 0;
  sequence: number = 1;
  usingFallbackNotification: boolean = false;
  fallbackNotificationId: number = -1;

  constructor(id: number) {
    this.id = id;
  }
}

/**
 * 鸿蒙实况窗（Live View）适配器：
 * - 设备支持且 AGC 已开通实况窗权限时，通过 @kit.LiveViewKit 创建/更新/自动收起实况窗卡片与胶囊进度；
 * - 未开通 AGC 实况窗权限或模拟器不支持时，自动优雅降级为 NotificationKit 本地通知，不抛异常。
 */
export class LiveViewAdapter implements AgentStatusLiveAdapter {
  private context: common.UIAbilityContext;
  private tasks: Map<string, LiveTaskRecord> = new Map<string, LiveTaskRecord>();
  private nextLiveId: number = 5000;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  public async updateAgentProgress(
    taskId: string,
    title: string,
    detail: string,
    progress: number
  ): Promise<void> {
    const key = taskId && taskId.trim().length > 0 ? taskId.trim() : 'default_agent_task';
    const safeTitle = title && title.trim().length > 0 ? title.trim() : 'Paseo Agent 运行中';
    const safeDetail = detail && detail.trim().length > 0 ? detail.trim() : '正在处理任务...';
    const clampedProgress = Math.max(0, Math.min(100, Math.round(progress)));

    let record = this.tasks.get(key);
    const isNew = record === undefined;
    if (!record) {
      record = new LiveTaskRecord(this.nextLiveId++);
      this.tasks.set(key, record);
    } else {
      record.sequence += 1;
    }

    try {
      const enabled = await liveViewManager.isLiveViewEnabled();
      if (!enabled) {
        await this.fallbackNotify(record, safeTitle, `${safeDetail} (${clampedProgress}%)`, isNew);
        if (clampedProgress >= 100) {
          this.tasks.delete(key);
        }
        return;
      }

      const liveView = await this.buildLiveView(record, safeTitle, safeDetail, clampedProgress);
      if (clampedProgress >= 100) {
        if (isNew) {
          await liveViewManager.startLiveView(liveView);
        }
        record.sequence += 1;
        liveView.sequence = record.sequence;
        await liveViewManager.stopLiveView(liveView);
        this.tasks.delete(key);
        return;
      }

      if (isNew || record.usingFallbackNotification) {
        record.usingFallbackNotification = false;
        await liveViewManager.startLiveView(liveView);
      } else {
        await liveViewManager.updateLiveView(liveView);
      }
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(
        DOMAIN,
        TAG,
        'LiveView unavailable (code=%{public}d, msg=%{public}s), falling back to system notification',
        err.code,
        err.message
      );
      await this.fallbackNotify(record, safeTitle, `${safeDetail} (${clampedProgress}%)`, isNew);
      if (clampedProgress >= 100) {
        this.tasks.delete(key);
      }
    }
  }

  public async stopAgentProgress(taskId: string): Promise<void> {
    const key = taskId && taskId.trim().length > 0 ? taskId.trim() : 'default_agent_task';
    const record = this.tasks.get(key);
    if (!record) {
      return;
    }
    this.tasks.delete(key);

    if (record.usingFallbackNotification) {
      if (record.fallbackNotificationId >= 0) {
        await NotificationService.cancelAlert(record.fallbackNotificationId);
      }
      return;
    }

    try {
      record.sequence += 1;
      const liveView = await this.buildLiveView(record, 'Paseo Agent 已完成', '任务已结束', 100);
      await liveViewManager.stopLiveView(liveView);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'stopLiveView warning: %{public}d %{public}s', err.code, err.message);
    }
  }

  private async buildLiveView(
    record: LiveTaskRecord,
    title: string,
    detail: string,
    progress: number
  ): Promise<liveViewManager.LiveView> {
    const clickAction = await this.createClickWantAgent(record.id);
    const contentList: Array<liveViewManager.RichText> = [
      {
        text: detail,
        textColor: '#FFCBD5E1'
      }
    ];
    const progressLayout: liveViewManager.ProgressLayout = {
      layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_PROGRESS,
      progress: progress,
      color: '#FF2563EB',
      backgroundColor: '#FF1E293B'
    };
    const capsule: liveViewManager.ProgressCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_PROGRESS,
      status: 1,
      max: 100,
      progress: progress,
      backgroundColor: '#FF2563EB'
    };

    const liveView: liveViewManager.LiveView = {
      id: record.id,
      event: 'DELIVERY',
      sequence: record.sequence,
      liveViewData: {
        primary: {
          title: title,
          content: contentList,
          keepTime: 15,
          clickAction: clickAction,
          layoutData: progressLayout
        },
        capsule: capsule
      }
    };
    return liveView;
  }

  private async createClickWantAgent(requestCode: number): Promise<WantAgent> {
    const wantAgentInfo: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: this.context.abilityInfo.bundleName,
          abilityName: this.context.abilityInfo.name
        }
      ],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: requestCode,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(wantAgentInfo);
  }

  private async fallbackNotify(
    record: LiveTaskRecord,
    title: string,
    body: string,
    isNew: boolean
  ): Promise<void> {
    record.usingFallbackNotification = true;
    if (isNew || record.fallbackNotificationId < 0) {
      record.fallbackNotificationId = await NotificationService.publishAgentAlert(
        this.context,
        title,
        body,
        'Paseo Live'
      );
    }
  }
}
