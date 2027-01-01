import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  AgentStatusLiveAdapter,
  NotificationService,
  WANT_PARAM_TARGET_AGENT_ID,
  WANT_PARAM_TARGET_KIND,
  WANT_PARAM_TARGET_TITLE
} from './NotificationService';
import { APP_STORAGE_DYNAMIC_ISLAND_ENABLED, SessionStateBucket } from '../model/PaseoModels';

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

export interface IslandLiveSessionItem {
  agentId: string;
  title: string;
  subtitle: string;
  bucket: SessionStateBucket;
  provider: string;
  pendingPermissionsCount: number;
}

const ISLAND_LIVE_VIEW_ID = 5100;

/**
 * 鸿蒙系统级实况窗（灵动岛胶囊）联动管理器：
 * - 仅同步「进行中」会话（running / waiting / needs_input），已完成会话绝不显示在系统灵动岛；
 * - 所有进行中会话均结束时，立即调用 stopLiveView(keepTime=0) 收起系统实况窗；
 * - 点击系统实况窗卡片将拉起 App 并携带 kind='island'，直接展开应用内灵动岛会话列表面板；
 * - 若设备未开通 AGC 实况窗权限，静默降级不重复发通知（应用内灵动岛与任务完成通知照常工作）。
 */
export class DynamicIslandLiveSync {
  private static context: common.UIAbilityContext | null = null;
  private static isActive: boolean = false;
  private static sequence: number = 1;
  private static lastSignature: string = '';
  private static systemUnavailable: boolean = false;
  private static syncInFlight: boolean = false;
  private static queuedItems: Array<IslandLiveSessionItem> | null = null;

  public static attachContext(ctx: common.UIAbilityContext): void {
    DynamicIslandLiveSync.context = ctx;
  }

  public static syncActiveSessions(
    context: common.UIAbilityContext | null,
    activeItems: Array<IslandLiveSessionItem>
  ): void {
    if (context) {
      DynamicIslandLiveSync.context = context;
    }
    // 开发测试签名未开通 AGC Live View Kit 权益（1003500005），暂注释系统实况窗调用，
    // 后续切换已开通实况窗权益的企业签名后取消下方注释即可恢复系统实况窗联动。
    // const enabled = AppStorage.get<boolean>(APP_STORAGE_DYNAMIC_ISLAND_ENABLED) ?? true;
    // const effectiveItems: Array<IslandLiveSessionItem> = enabled ? activeItems : [];
    // if (DynamicIslandLiveSync.syncInFlight) {
    //   DynamicIslandLiveSync.queuedItems = effectiveItems.slice();
    //   return;
    // }
    // void DynamicIslandLiveSync.runSync(effectiveItems);
    void activeItems;
  }

  public static async stopSystemLiveView(): Promise<void> {
    DynamicIslandLiveSync.queuedItems = null;
    DynamicIslandLiveSync.isActive = false;
    DynamicIslandLiveSync.lastSignature = '';
    // 开发测试签名暂注释系统实况窗停止调用：
    // if (!DynamicIslandLiveSync.isActive || !DynamicIslandLiveSync.context) {
    //   return;
    // }
    // const ctx = DynamicIslandLiveSync.context;
    // try {
    //   DynamicIslandLiveSync.sequence += 1;
    //   const liveView = await DynamicIslandLiveSync.buildStopLiveView(ctx, DynamicIslandLiveSync.sequence);
    //   await liveViewManager.stopLiveView(liveView);
    // } catch (e) {
    //   const err = e as BusinessError;
    //   hilog.warn(DOMAIN, TAG, 'stopSystemLiveView warning: %{public}d %{public}s', err.code, err.message);
    // }
  }

  private static computeSignature(items: Array<IslandLiveSessionItem>): string {
    if (items.length === 0) {
      return '';
    }
    const parts: Array<string> = [];
    const maxLen = Math.min(items.length, 4);
    for (let i = 0; i < maxLen; i++) {
      const it = items[i];
      parts.push(`${it.agentId}:${it.bucket}:${it.title}:${it.pendingPermissionsCount}`);
    }
    return `${items.length}|${parts.join('|')}`;
  }

  private static async runSync(items: Array<IslandLiveSessionItem>): Promise<void> {
    DynamicIslandLiveSync.syncInFlight = true;
    try {
      const ctx = DynamicIslandLiveSync.context;
      if (!ctx) {
        return;
      }
      if (items.length === 0) {
        if (DynamicIslandLiveSync.isActive) {
          await DynamicIslandLiveSync.stopSystemLiveView();
        }
        return;
      }
      if (DynamicIslandLiveSync.systemUnavailable) {
        return;
      }

      const sig = DynamicIslandLiveSync.computeSignature(items);
      if (DynamicIslandLiveSync.isActive && sig === DynamicIslandLiveSync.lastSignature) {
        return;
      }

      const enabled = await liveViewManager.isLiveViewEnabled();
      if (!enabled) {
        return;
      }

      DynamicIslandLiveSync.sequence += 1;
      const liveView = await DynamicIslandLiveSync.buildActiveLiveView(ctx, items, DynamicIslandLiveSync.sequence);
      if (!DynamicIslandLiveSync.isActive) {
        await liveViewManager.startLiveView(liveView);
        DynamicIslandLiveSync.isActive = true;
      } else {
        await liveViewManager.updateLiveView(liveView);
      }
      DynamicIslandLiveSync.lastSignature = sig;
    } catch (e) {
      const err = e as BusinessError;
      if (err.code === 1003500005 || err.code === 1003500004 || err.code === 401) {
        // 未开通 AGC 实况窗权限、系统开关关闭或模板参数不兼容时，停止重复探测，应用内灵动岛继续提供完整交互
        DynamicIslandLiveSync.systemUnavailable = true;
      } else if (err.code === 1003500009 || err.code === 1003500010) {
        // 实况窗已被系统回收，下次重新 start
        DynamicIslandLiveSync.isActive = false;
        DynamicIslandLiveSync.lastSignature = '';
      }
      hilog.warn(DOMAIN, TAG, 'DynamicIslandLiveSync warning: code=%{public}d msg=%{public}s', err.code, err.message);
    } finally {
      DynamicIslandLiveSync.syncInFlight = false;
      const nextQueued = DynamicIslandLiveSync.queuedItems;
      if (nextQueued !== null) {
        DynamicIslandLiveSync.queuedItems = null;
        void DynamicIslandLiveSync.runSync(nextQueued);
      }
    }
  }

  private static async createIslandWantAgent(
    ctx: common.UIAbilityContext,
    leadAgentId: string,
    leadTitle: string
  ): Promise<WantAgent> {
    const params: Record<string, Object> = {};
    params[WANT_PARAM_TARGET_KIND] = 'island';
    if (leadAgentId.length > 0) {
      params[WANT_PARAM_TARGET_AGENT_ID] = leadAgentId;
      params[WANT_PARAM_TARGET_TITLE] = leadTitle;
    }
    const wantAgentInfo: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: ctx.abilityInfo.bundleName,
          abilityName: ctx.abilityInfo.name,
          parameters: params
        }
      ],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: ISLAND_LIVE_VIEW_ID,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(wantAgentInfo);
  }

  private static async buildActiveLiveView(
    ctx: common.UIAbilityContext,
    items: Array<IslandLiveSessionItem>,
    seq: number
  ): Promise<liveViewManager.LiveView> {
    let needApprovalCount = 0;
    let runningCount = 0;
    for (let i = 0; i < items.length; i++) {
      if (items[i].bucket === 'needs_input') {
        needApprovalCount += 1;
      } else {
        runningCount += 1;
      }
    }

    const lead = items[0];
    const title = items.length === 1
      ? lead.title
      : (needApprovalCount > 0
        ? `${needApprovalCount} 个待审批 · 共 ${items.length} 个进行中`
        : `Paseo · ${items.length} 个会话进行中`);

    const detailParts: Array<string> = [];
    if (items.length === 1) {
      detailParts.push(
        lead.bucket === 'needs_input'
          ? '等待权限审批 · 点击查看会话列表'
          : (lead.bucket === 'waiting' ? '等待子任务响应 · 点击查看' : '正在生成回复 · 点击查看会话列表')
      );
    } else {
      const names: Array<string> = [];
      for (let i = 0; i < Math.min(items.length, 3); i++) {
        names.push(items[i].title);
      }
      detailParts.push(names.join('、') + (items.length > 3 ? ` 等 ${items.length} 个` : ''));
    }

    const capsuleTitle = needApprovalCount > 0
      ? `待审批 ${needApprovalCount}`
      : (runningCount > 1 ? `${items.length} 进行中` : '进行中');
    const capsuleBg = needApprovalCount > 0 ? '#FFD97706' : '#FF2563EB';
    const clickAction = await DynamicIslandLiveSync.createIslandWantAgent(ctx, lead.agentId, lead.title);

    const contentList: Array<liveViewManager.RichText> = [
      {
        text: detailParts.join(' '),
        textColor: '#FFCBD5E1'
      }
    ];
    const pickupLayout: liveViewManager.PickupLayout = {
      layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_PICKUP,
      title: needApprovalCount > 0 ? `待审批 ${needApprovalCount} 个` : `进行中 ${items.length} 个`,
      content: lead.title,
      descPic: 'live_paseo.png'
    };
    const capsule: liveViewManager.TextCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
      status: 1,
      icon: 'live_paseo.png',
      title: capsuleTitle,
      backgroundColor: capsuleBg
    };

    const liveView: liveViewManager.LiveView = {
      id: ISLAND_LIVE_VIEW_ID,
      event: 'PICK_UP',
      sequence: seq,
      isMute: true,
      liveViewData: {
        primary: {
          title: title,
          content: contentList,
          keepTime: 0,
          clickAction: clickAction,
          layoutData: pickupLayout
        },
        capsule: capsule
      }
    };
    return liveView;
  }

  private static async buildStopLiveView(
    ctx: common.UIAbilityContext,
    seq: number
  ): Promise<liveViewManager.LiveView> {
    const clickAction = await DynamicIslandLiveSync.createIslandWantAgent(ctx, '', '');
    const pickupLayout: liveViewManager.PickupLayout = {
      layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_PICKUP,
      title: '已完成',
      content: '所有进行中会话已结束',
      descPic: 'live_paseo.png'
    };
    const capsule: liveViewManager.TextCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
      status: -1,
      icon: 'live_paseo.png',
      title: '已完成',
      backgroundColor: '#FF1E293B'
    };
    const liveView: liveViewManager.LiveView = {
      id: ISLAND_LIVE_VIEW_ID,
      event: 'PICK_UP',
      sequence: seq,
      isMute: true,
      liveViewData: {
        primary: {
          title: 'Paseo 会话已完成',
          content: [
            {
              text: '所有进行中会话已结束',
              textColor: '#FF94A3B8'
            }
          ],
          keepTime: 0,
          clickAction: clickAction,
          layoutData: pickupLayout
        },
        capsule: capsule
      }
    };
    return liveView;
  }
}
