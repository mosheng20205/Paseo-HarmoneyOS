import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AgentMetricItem,
  AgentModeItem,
  AgentOptionChoiceItem,
  AgentOptionControlItem,
  AgentSlashCommandItem,
  AgentSummary,
  AgentUsageSnapshot,
  APP_STORAGE_ALWAYS_EXPAND_REASONING,
  APP_STORAGE_CURRENT_VIEWING_AGENT_ID,
  APP_STORAGE_ISLAND_INSET_TOP,
  APP_STORAGE_QUICK_BOOKMARKS_JSON,
  BotDelegationTarget,
  BotSummary,
  DefaultAgentPrefs,
  deriveCompletedTurnDurations,
  DraftOptionEntry,
  formatRelativeTime,
  formatThinkingOptionIdLabel,
  formatTurnCompletedTimestamp,
  formatTurnWorkedLabel,
  matchThinkingOptionForModel,
  NativeProfileStore,
  PendingComposerAttachment,
  PermissionActionOption,
  PermissionRequestItem,
  PlanStepItem,
  ProviderModelInfo,
  ProviderSnapshotItem,
  QuickBookmarkItem,
  ResolvedAgentSelection,
  resolveDefaultAgentSelection,
  SessionIsolationMode,
  SessionStateBucket,
  ThinkingOptionItem,
  TimelineImageItem,
  TimelineMessageItem,
  TurnDurationInfo,
  WorkspaceFileSuggestion,
  WorkspaceSummary
} from '../model/PaseoModels';
import { SessionStatusIndicator, TimelineItemStatusIndicator } from '../components/SessionStatusIndicator';
import { FilePickerService } from '../service/FilePickerService';
import {
  ExtractedImageRef,
  extractImageRefsFromText,
  extractToolCardImageRefs,
  NativeImageCacheService
} from '../service/NativeImageCacheService';
import { NativeMarkdownView } from '../components/NativeMarkdownView';
import { NativeImageView } from '../components/NativeImageView';
import {
  AgentObservatoryRate,
  CreationTaskSnapshot,
  ForkContextResult,
  NativeConnectionState,
  PaseoClientListener,
  PaseoNativeClient,
  TimelineStreamUpdate
} from '../service/PaseoNativeClient';
import {
  buildTimelineDisplayEntries,
  getCompactWorkRowLabel,
  getCompactWorkRowPreview,
  resolveCanonicalToolType,
  TimelineDisplayEntry
} from '../service/TimelineWorkGroupHelper';
import {
  formatTurnSpeedRate,
  meterUsageModeForProvider,
  MeterUsageInput,
  TurnSpeedMeter
} from '../service/TurnSpeedMeter';
import { PaseoColors, PaseoRadius, PaseoType } from '../theme/DesignTokens';

const DOMAIN = 0x0000;
const TAG = 'NativeChatPage';

export class NativeChatNavParam {
  agentId: string = '';
  initialTitle: string = '';
  focusPermission: boolean = false;
  pendingTaskId: string = '';

  constructor(
    agentId: string,
    initialTitle: string = '',
    focusPermission: boolean = false,
    pendingTaskId: string = ''
  ) {
    this.agentId = agentId;
    this.initialTitle = initialTitle;
    this.focusPermission = focusPermission;
    this.pendingTaskId = pendingTaskId;
  }
}

@Component
export struct NativeChatPage {
  @Prop navParam: NativeChatNavParam = new NativeChatNavParam('');
  pathStack: NavPathStack = new NavPathStack();
  onOpenWebFallback: (agentId: string) => void = (_agentId: string) => {};
  onPinnedAgentsChanged: () => void = () => {};

  @StorageProp('paseo_safe_top') safeTop: number = 36;
  @StorageProp(APP_STORAGE_ISLAND_INSET_TOP) islandInsetTop: number = 0;
  @StorageProp('paseo_safe_bottom') safeBottom: number = 28;
  @StorageProp('paseo_keyboard_height') keyboardHeight: number = 0;
  @StorageProp('paseo_breakpoint') breakpoint: string = 'sm';
  @StorageProp('paseo_nav_target_seq') @Watch('onNotificationDeepLinkInChat') navTargetSeq: number = 0;
  @StorageProp(APP_STORAGE_ALWAYS_EXPAND_REASONING) @Watch('onAlwaysExpandReasoningChanged') alwaysExpandReasoning: boolean = false;
  @StorageProp(APP_STORAGE_QUICK_BOOKMARKS_JSON) @Watch('onQuickBookmarksJsonChanged') quickBookmarksJson: string = '[]';

  @State currentAgentId: string = '';
  @State quickBookmarks: Array<QuickBookmarkItem> = [];
  @State @Watch('onTurnTimingSourceChanged') agent: AgentSummary | null = null;
  @State @Watch('onTurnTimingSourceChanged') linkedBot: BotSummary | null = null;
  @State @Watch('onTurnTimingSourceChanged') streamTurnRunning: boolean = false;
  @State currentWorkspace: WorkspaceSummary | null = null;
  @State siblingAgents: Array<AgentSummary> = [];
  @State providers: Array<ProviderSnapshotItem> = [];
  @State @Watch('onTurnTimingSourceChanged') timeline: Array<TimelineMessageItem> = [];
  @State displayEntries: Array<TimelineDisplayEntry> = [];
  @State turnDurationVersion: number = 0;
  @State revealedTimestampItemKey: string = '';
  private turnDurations: Map<string, TurnDurationInfo> = new Map<string, TurnDurationInfo>();
  private turnDurationsSig: string = '';
  private revealedTimestampTimer: number = -1;
  @State pendingPermissions: Array<PermissionRequestItem> = [];
  @State pendingAttachments: Array<PendingComposerAttachment> = [];
  @State isPinnedAgent: boolean = false;

  // @files / /commands / /skills / 计划 / 速率浮层状态
  @State availableCommands: Array<AgentSlashCommandItem> = [];
  @State isLoadingCommands: boolean = false;
  @State fileSuggestions: Array<WorkspaceFileSuggestion> = [];
  @State isSearchingFiles: boolean = false;
  @State botDelegationTargets: Array<BotDelegationTarget> = [];
  @State isSearchingBots: boolean = false;
  @State botSearchQuery: string = '';
  @State botSearchError: string = '';
  @State composerPopupMode: string = ''; // '' | 'files' | 'bots' | 'slash_all' | 'commands' | 'skills' | 'plan' | 'metrics' | 'bookmarks'
  @State composerQuery: string = '';
  @State activeTokenStart: number = -1;
  private fileSearchTimer: number = -1;
  private fileSearchSeq: number = 0;
  private botSearchTimer: number = -1;
  private botSearchSeq: number = 0;
  private shouldOpenPermissionSheet: boolean = false;

  // 计划清单（Plan / Todo）与 Tokens 实时速率状态
  @State latestPlanSteps: Array<PlanStepItem> = [];
  @State tokenSpeedValue: number = 0;
  @State tokenSpeedExact: boolean = false;
  @State tokenSpeedSource: string = ''; // 'turn_speed_live' | 'turn_speed_decode' | 'observatory' | 'metric' | 'history'
  @State tokenSpeedArrival: boolean = false;
  @State currentUsage: AgentUsageSnapshot | null = null;
  @State currentMetrics: Array<AgentMetricItem> = [];
  private speedMeter: TurnSpeedMeter = new TurnSpeedMeter();
  private lastMeterUsageSig: string = '';
  private historySeedTried: boolean = false;
  private tokenSpeedUpdatedAt: number = 0;
  private speedRefreshTimer: number = -1;

  @State isLoading: boolean = true;
  @State isLoadingOlder: boolean = false;
  @State hasOlder: boolean = false;
  @State isSending: boolean = false;
  @State isSwitchingMode: boolean = false;
  @State isSwitchingProvider: boolean = false;
  @State isSwitchingThinking: boolean = false;
  @State updatingOptionKey: string = '';
  @State activeOptionSelectKey: string = '';
  @State inputText: string = '';
  @State isComposerFocused: boolean = false;
  @State errorText: string = '';
  @State expandedKeys: Array<string> = [];
  @State toggledReasoningKeys: Array<string> = [];
  @State expandedWorkGroupKeys: Array<string> = [];
  @State connStatus: string = 'connected';
  @State showChatControls: boolean = false;
  @State isAtBottom: boolean = true;

  // 提示词建议（Prompt Suggestions 插件）状态
  @State promptSuggestionText: string = '';
  @State promptSuggestionRowId: string = '';
  @State promptSuggestionAt: number = 0;
  @State promptSuggestionCopied: boolean = false;
  private promptSuggestionCopyTimer: number = -1;

  // 新建会话/标签即时乐观进入与阶段状态
  @State pendingCreationTaskId: string = '';
  @State creationPhase: string = '';
  @State creationStatusLabel: string = '';
  @State creationErrorText: string = '';
  @State pendingCreationTitle: string = '';
  @State pendingCreationSubtitle: string = '';
  private queuedPromptText: string = '';
  private queuedAttachments: Array<PendingComposerAttachment> = [];
  private queuedOptimisticKeys: Array<string> = [];

  // 统一单 bindSheet 控制器：'mode' | 'thinking' | 'option_select' | 'provider' | 'switcher' | 'new_tab' | 'new_session' | 'permissions' | 'chat_more'
  @State showActiveSheet: boolean = false;
  @State activeSheetType: string = '';
  @State showAttachMenu: boolean = false;
  @State selectedProviderId: string = '';

  // 会话/标签重命名与关闭状态
  @State renameWorkspaceDraft: string = '';
  @State renameAgentDraft: string = '';
  @State isRenamingWorkspace: boolean = false;
  @State isRenamingAgent: boolean = false;
  @State closingAgentId: string = '';
  @State closedTabUndoAgentId: string = '';
  @State closedTabUndoTitle: string = '';
  private isUndoingCloseTab: boolean = false;
  private closedTabUndoTimer: number = -1;

  // 会话内新建标签 / 新建独立会话表单状态
  @State createProviderId: string = 'claude';
  @State createModelId: string = '';
  @State createModeId: string = '';
  @State createThinkingOptionId: string = '';
  @State createDraftControls: Array<AgentOptionControlItem> = [];
  @State createDraftOptionEdits: Array<DraftOptionEntry> = [];
  @State isLoadingCreateDraftControls: boolean = false;
  private createDraftControlsSeq: number = 0;
  @State createTitleText: string = '';
  @State createPromptText: string = '';
  @State createIsolation: SessionIsolationMode = 'directory';
  @State isCreatingItem: boolean = false;
  private pendingCreateDefaultPrefs: DefaultAgentPrefs | null = null;

  // 会话分叉（Fork 到新标签页 / 新工作区）状态
  @State forkingItemKey: string = '';
  @State pendingForkWorkspaceAttachment: PendingComposerAttachment | null = null;
  private currentTimelineEpoch: string = '';

  // 全屏图片预览 Lightbox 状态
  @State previewImageUri: string = '';
  @State previewImageSource: string = '';
  @State previewImageAlt: string = '';
  @State previewLoading: boolean = false;
  @State previewErrorText: string = '';
  @State isSavingPreviewImage: boolean = false;
  @State previewScale: number = 1;
  @State previewLastScale: number = 1;
  @State previewOffsetX: number = 0;
  @State previewOffsetY: number = 0;
  @State previewLastOffsetX: number = 0;
  @State previewLastOffsetY: number = 0;
  private previewLoadSeq: number = 0;

  private olderEpoch: string = '';
  private olderSeq: number = -1;
  private scroller: Scroller = new Scroller();
  private client: PaseoNativeClient = PaseoNativeClient.getInstance();
  private listener: PaseoClientListener | null = null;
  private abilityContext: common.UIAbilityContext | null = null;

  aboutToAppear(): void {
    this.abilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.currentAgentId = this.navParam.agentId;
    AppStorage.setOrCreate<string>(APP_STORAGE_CURRENT_VIEWING_AGENT_ID, this.currentAgentId);
    this.shouldOpenPermissionSheet = this.navParam.focusPermission;
    this.providers = this.client.getCachedProviders();
    this.connStatus = this.client.getConnectionState().status;
    this.refreshPinState();
    this.quickBookmarks = this.abilityContext
      ? NativeProfileStore.loadQuickBookmarks(this.abilityContext)
      : NativeProfileStore.parseQuickBookmarksJson(this.quickBookmarksJson);
    this.syncCurrentAgentFromCache();

    this.listener = {
      onConnectionStateChanged: (state: NativeConnectionState) => {
        this.connStatus = state.status;
        if (state.status === 'connected' && this.timeline.length === 0) {
          this.loadInitialTimeline();
        }
      },
      onAgentsChanged: (agents: Array<AgentSummary>) => {
        for (let i = 0; i < agents.length; i++) {
          if (agents[i].id === this.currentAgentId) {
            const wasRunning = this.agent !== null && (this.agent.status === 'running' || this.agent.status === 'initializing');
            const nextStatus = agents[i].status;
            this.agent = agents[i].clone();
            if (nextStatus === 'running' || nextStatus === 'initializing') {
              this.streamTurnRunning = true;
            } else if (nextStatus === 'idle' || nextStatus === 'error' || nextStatus === 'closed') {
              this.streamTurnRunning = false;
            }
            this.pendingPermissions = this.clonePermissions(agents[i].pendingPermissions);
            this.syncUsageAndMetricsFromAgent(agents[i]);
            if (wasRunning && nextStatus !== 'running' && nextStatus !== 'initializing') {
              this.refreshObservatoryLiveRate();
            }
            if (nextStatus !== 'idle') {
              this.clearPromptSuggestion();
            }
            const inForeground = AppStorage.get<boolean>('paseo_in_foreground') ?? true;
            if (inForeground) {
              this.clearCurrentAgentAttentionIfNeeded(agents[i]);
            }
            this.maybeAutoOpenPermissionSheet();
            break;
          }
        }
        this.syncLinkedBot();
        this.refreshWorkspaceAndSiblings();
      },
      onBotsChanged: () => {
        this.syncLinkedBot();
      },
      onWorkspacesChanged: () => {
        this.refreshWorkspaceAndSiblings();
      },
      onProvidersChanged: (list: Array<ProviderSnapshotItem>) => {
        this.providers = list;
        if (this.pendingCreateDefaultPrefs !== null) {
          this.applyPendingCreateDefaultPrefs();
        } else {
          this.syncCreateProviderDefaults();
        }
      },
      onTimelineStream: (update: TimelineStreamUpdate) => {
        if (update.agentId !== this.currentAgentId) {
          return;
        }
        this.applyStreamUpdate(update);
      },
      onPermissionRequested: (agentId: string, req: PermissionRequestItem) => {
        if (agentId !== this.currentAgentId) {
          return;
        }
        this.upsertPermission(req);
        this.maybeAutoOpenPermissionSheet();
      },
      onPermissionResolved: (agentId: string, requestId: string) => {
        if (agentId !== this.currentAgentId) {
          return;
        }
        this.removePermission(requestId);
      },
      onCreationTaskUpdated: (task: CreationTaskSnapshot) => {
        if (task.taskId !== this.pendingCreationTaskId) {
          return;
        }
        this.handlePendingCreationTaskUpdate(task);
      }
    };
    this.client.addListener(this.listener);
    if (this.providers.length === 0 && this.connStatus === 'connected') {
      this.client.fetchProvidersSnapshot().catch(() => {});
    }
    this.maybeAutoOpenPermissionSheet();
    if (this.navParam.pendingTaskId.length > 0 && this.currentAgentId.length === 0) {
      this.attachPendingCreationTask(this.navParam.pendingTaskId);
    } else {
      this.clearCurrentAgentAttentionIfNeeded();
      this.loadInitialTimeline();
    }
  }

  aboutToDisappear(): void {
    if (this.fileSearchTimer !== -1) {
      clearTimeout(this.fileSearchTimer);
      this.fileSearchTimer = -1;
    }
    if (this.botSearchTimer !== -1) {
      clearTimeout(this.botSearchTimer);
      this.botSearchTimer = -1;
    }
    if (this.promptSuggestionCopyTimer !== -1) {
      clearTimeout(this.promptSuggestionCopyTimer);
      this.promptSuggestionCopyTimer = -1;
    }
    this.clearClosedTabUndoTimer();
    this.clearRevealedTimestamp();
    this.stopSpeedRefreshLoop();
    if (AppStorage.get<string>(APP_STORAGE_CURRENT_VIEWING_AGENT_ID) === this.currentAgentId) {
      AppStorage.setOrCreate<string>(APP_STORAGE_CURRENT_VIEWING_AGENT_ID, '');
    }
    if (this.listener) {
      this.client.removeListener(this.listener);
      this.listener = null;
    }
    this.client.setTimelineSubscription([]).catch(() => {});
  }

  private onNotificationDeepLinkInChat(): void {
    const targetAgentId = AppStorage.get<string>('paseo_nav_target_agent_id') ?? '';
    if (targetAgentId.length === 0) {
      return;
    }
    const targetKind = AppStorage.get<string>('paseo_nav_target_kind') ?? '';
    AppStorage.setOrCreate<string>('paseo_nav_target_agent_id', '');
    AppStorage.setOrCreate<string>('paseo_nav_target_title', '');
    AppStorage.setOrCreate<string>('paseo_nav_target_kind', '');

    const wantsPermission = targetKind === 'permission';
    if (targetAgentId === this.currentAgentId) {
      if (wantsPermission) {
        this.shouldOpenPermissionSheet = true;
        if (this.pendingPermissions.length > 0) {
          this.maybeAutoOpenPermissionSheet();
        } else {
          this.loadInitialTimeline();
        }
      }
      return;
    }
    this.closeBottomSheet();
    this.shouldOpenPermissionSheet = wantsPermission;
    this.switchToAgentId(targetAgentId);
  }

  private maybeAutoOpenPermissionSheet(): void {
    if (this.shouldOpenPermissionSheet && this.pendingPermissions.length > 0) {
      this.shouldOpenPermissionSheet = false;
      this.openBottomSheet('permissions');
    }
  }

  private clearCurrentAgentAttentionIfNeeded(targetAgent?: AgentSummary | null): void {
    const ag = targetAgent ? targetAgent : this.agent;
    const agentId = ag && ag.id.length > 0 ? ag.id : this.currentAgentId;
    if (agentId.length === 0) {
      return;
    }
    this.client.markBotViewedForAgent(agentId);
    if (ag && (!ag.requiresAttention || ag.pendingPermissions.length > 0 || ag.attentionReason === 'permission')) {
      return;
    }
    this.client.clearAgentAttentionIfNeeded(agentId);
  }

  private syncLinkedBot(): void {
    const matched = this.client.findBotForAgent(this.agent) ?? this.client.findBotByAgentId(this.currentAgentId);
    this.linkedBot = matched ? matched.clone() : null;
  }

  private syncCurrentAgentFromCache(): void {
    const cached = this.client.getCachedAgentById(this.currentAgentId);
    if (cached) {
      this.agent = cached.clone();
      if (cached.status === 'running' || cached.status === 'initializing') {
        this.streamTurnRunning = true;
      } else if (cached.status === 'idle' || cached.status === 'error' || cached.status === 'closed') {
        this.streamTurnRunning = false;
      }
      this.pendingPermissions = this.clonePermissions(cached.pendingPermissions);
      this.selectedProviderId = cached.provider;
      this.syncUsageAndMetricsFromAgent(cached);
    }
    this.syncLinkedBot();
    const cachedRate = this.client.getCachedTokenRate(this.currentAgentId);
    if (cachedRate && cachedRate.tokensPerSecond > 0 && this.tokenSpeedValue <= 0) {
      this.tokenSpeedValue = cachedRate.tokensPerSecond;
      this.tokenSpeedExact = cachedRate.exact;
      this.tokenSpeedSource = cachedRate.exact ? 'observatory' : 'stream';
      this.tokenSpeedUpdatedAt = cachedRate.updatedAt;
    }
    this.refreshWorkspaceAndSiblings();
  }

  private syncUsageAndMetricsFromAgent(ag: AgentSummary): void {
    this.speedMeter.setCounterMode(meterUsageModeForProvider(ag.provider));
    if (ag.lastUsage && ag.lastUsage.hasData()) {
      this.currentUsage = ag.lastUsage.clone();
      this.observeMeterUsage(ag.lastUsage);
    }
    // 与 turn-speed reconcileSnapshot 对齐：snapshot 是「当前是否还在运行」的兜底真源
    if (ag.status === 'running' && !this.speedMeter.isRunning()) {
      this.speedMeter.startTurn(Date.now(), '');
    } else if (ag.status !== 'running' && ag.status !== '' && this.speedMeter.isRunning()) {
      this.speedMeter.endTurn(Date.now(), 'completed', null, true);
    }
    if (ag.sessionMetrics.length > 0) {
      const next: Array<AgentMetricItem> = [];
      for (let i = 0; i < ag.sessionMetrics.length; i++) {
        next.push(ag.sessionMetrics[i]);
      }
      this.currentMetrics = next;
    }
    this.syncSpeedFromTurnMeter();
  }

  private toMeterUsage(u: AgentUsageSnapshot): MeterUsageInput {
    return {
      inputTokens: u.inputTokens,
      cachedInputTokens: u.cachedInputTokens,
      outputTokens: u.outputTokens,
      contextWindowMaxTokens: u.contextWindowMaxTokens,
      contextWindowUsedTokens: u.contextWindowUsedTokens
    } as MeterUsageInput;
  }

  private observeMeterUsage(u: AgentUsageSnapshot | null, at: number = Date.now()): void {
    if (!u || !u.hasData()) {
      return;
    }
    const sig = `${u.outputTokens}|${u.inputTokens}|${u.cachedInputTokens}|${u.contextWindowUsedTokens}|${u.contextWindowMaxTokens}`;
    if (sig === this.lastMeterUsageSig) {
      return;
    }
    this.lastMeterUsageSig = sig;
    this.speedMeter.onUsage(at, this.toMeterUsage(u), this.speedMeter.isActiveForUsage());
  }

  private meterEventTime(ts: string, arrival: number): number {
    if (ts.length === 0) {
      return arrival;
    }
    const parsed = Date.parse(ts);
    if (isNaN(parsed) || parsed - arrival > 5000) {
      return arrival;
    }
    return Math.min(parsed, arrival);
  }

  /**
   * 将 agent_stream 事件喂给 TurnSpeedMeter（与电脑端 turn-speed 插件 onStreamEvent 完全同口径）：
   * - 只有 assistant_message / reasoning 计入文本字符增长
   * - tool_call 只用于切分 step 边界，不计入字符数
   * - usage 只来自 snapshot lastUsage（去重）与 turn_completed.usage，忽略 usage_updated
   */
  private feedTurnSpeedFromStream(update: TimelineStreamUpdate): void {
    const arrival = Date.now();
    const at = this.meterEventTime(update.timestamp, arrival);
    if (update.eventType === 'turn_started') {
      this.speedMeter.startTurn(at, '');
      return;
    }
    if (update.eventType === 'usage_updated' && update.usage) {
      // 轮次中途的精确 outputTokens 增量用于即时结算步骤 decodeMs（meter 内部对重复值有去重）
      this.observeMeterUsage(update.usage, arrival);
      return;
    }
    if (update.eventType === 'turn_completed') {
      const mu = update.usage ? this.toMeterUsage(update.usage) : null;
      this.speedMeter.endTurn(at, 'completed', mu, false);
      return;
    }
    if (update.eventType === 'turn_canceled') {
      this.speedMeter.endTurn(at, 'canceled', null, false);
      return;
    }
    if (update.eventType === 'turn_failed') {
      this.speedMeter.endTurn(at, 'failed', null, false);
      return;
    }
    if (update.eventType === 'permission_requested' || update.eventType === 'permission_resolved') {
      this.speedMeter.setWaiting(this.pendingPermissions.length > 0);
      return;
    }
    if (update.eventType !== 'timeline' || !update.item) {
      return;
    }
    const item = update.item;
    if (item.kind === 'assistant') {
      const key = item.messageId.length > 0 ? item.messageId : `seq_${item.seqStart}`;
      const mid = item.messageId.length > 0 ? item.messageId : null;
      this.speedMeter.onText(at, key, item.text, mid);
    } else if (item.kind === 'reasoning') {
      const key = `reasoning_${this.speedMeter.getTurnId() || 'current'}`;
      this.speedMeter.onText(at, key, item.text, null);
    } else if (item.kind === 'tool' && item.callId.length > 0) {
      if (item.status === 'running') {
        this.speedMeter.onToolStarted(at, item.callId);
      } else {
        this.speedMeter.onToolEnded(at, item.callId);
      }
    }
  }

  private syncSpeedFromTurnMeter(): void {
    const s = this.speedMeter.getSummary();
    if (s.phase === 'running') {
      if (s.liveTokPerSec !== null && s.liveTokPerSec > 0) {
        this.applyTokenSpeed(s.liveTokPerSec, false, 'turn_speed_live', false, true);
      } else if (s.tokPerSecDecode !== null && s.tokPerSecDecode > 0) {
        this.applyTokenSpeed(s.tokPerSecDecode, true, 'turn_speed_decode', false, true);
      }
      return;
    }
    if (s.tokPerSecDecode !== null && s.tokPerSecDecode > 0) {
      // 与电脑端 turn-speed pill 一致：非实时流阶段展示 sum(outTokens)/sum(decodeMs)
      this.applyTokenSpeed(s.tokPerSecDecode, true, 'turn_speed_decode', false, true);
      return;
    }
    // decode 暂不可得时先清掉上一轮残留的 turn_speed_live，避免高优先级挡住兜底指标
    if (this.tokenSpeedSource === 'turn_speed_live' || this.tokenSpeedSource === 'turn_speed_decode') {
      this.tokenSpeedValue = 0;
      this.tokenSpeedSource = '';
      this.tokenSpeedUpdatedAt = 0;
    }
    if (this.currentMetrics.length > 0) {
      this.tryExtractSpeedFromMetrics(this.currentMetrics, false);
    }
    if (this.tokenSpeedValue <= 0 && !this.historySeedTried && this.timeline.length > 0) {
      this.historySeedTried = true;
      this.seedEstimatedSpeedFromTimeline(this.timeline);
    }
  }

  private tryExtractSpeedFromMetrics(metrics: Array<AgentMetricItem>, force: boolean): void {
    for (let i = 0; i < metrics.length; i++) {
      const label = metrics[i].label.toLowerCase();
      const raw = `${label} ${metrics[i].value}`.toLowerCase();
      const isSpeedMetric = label.indexOf('speed') >= 0 || label.indexOf('速度') >= 0 ||
        raw.indexOf('tok/s') >= 0 || raw.indexOf('tps') >= 0;
      if (isSpeedMetric) {
        const match = metrics[i].value.match(/([0-9]+(?:\.[0-9]+)?)/);
        if (match && match.length > 1) {
          const parsed = Number(match[1]);
          if (parsed > 0 && isFinite(parsed)) {
            const exact = metrics[i].value.indexOf('≈') < 0 && metrics[i].value.indexOf('~') < 0;
            this.applyTokenSpeed(parsed, exact, 'metric', false, force);
            return;
          }
        }
      }
    }
  }

  private resetRateTrackingForAgentSwitch(): void {
    this.latestPlanSteps = [];
    this.tokenSpeedValue = 0;
    this.tokenSpeedExact = false;
    this.tokenSpeedSource = '';
    this.tokenSpeedArrival = false;
    this.tokenSpeedUpdatedAt = 0;
    this.currentUsage = null;
    this.currentMetrics = [];
    this.historySeedTried = false;
    this.lastMeterUsageSig = '';
    this.speedMeter.resetAll();
    this.stopSpeedRefreshLoop();
  }

  private getTokenSpeedPriority(source: string): number {
    if (source === 'turn_speed_live') {
      return 70;
    }
    if (source === 'turn_speed_decode') {
      return 65;
    }
    if (source === 'metric') {
      return 50;
    }
    if (source === 'observatory') {
      return 45;
    }
    if (source === 'history') {
      return 10;
    }
    return 0;
  }

  /**
   * 按数据源优先级合并速率；TurnSpeedMeter 的 live/decode 为最高优先级（与电脑端 turn-speed pill 同源）。
   */
  private applyTokenSpeed(
    value: number,
    exact: boolean,
    source: string,
    arrival: boolean = false,
    force: boolean = false
  ): void {
    if (value <= 0 || !isFinite(value) || this.currentAgentId.length === 0) {
      return;
    }
    const now = Date.now();
    const ageMs = this.tokenSpeedUpdatedAt > 0 ? (now - this.tokenSpeedUpdatedAt) : Number.MAX_VALUE;
    const curPrio = this.getTokenSpeedPriority(this.tokenSpeedSource);
    const newPrio = this.getTokenSpeedPriority(source);
    const allow = force || this.tokenSpeedValue <= 0 || newPrio >= curPrio || ageMs > 8000;
    if (!allow) {
      return;
    }
    this.tokenSpeedValue = value;
    this.tokenSpeedExact = exact;
    this.tokenSpeedSource = source;
    this.tokenSpeedArrival = arrival;
    this.tokenSpeedUpdatedAt = now;
    this.client.setCachedTokenRate(this.currentAgentId, value, exact);
  }

  private startSpeedRefreshLoop(): void {
    this.stopSpeedRefreshLoop();
    this.syncSpeedFromTurnMeter();
    if (this.tokenSpeedValue <= 0) {
      this.refreshObservatoryLiveRate();
    }
    // 与电脑端 turn-speed PILL_REFRESH_MS = 500 一致
    this.speedRefreshTimer = setInterval(() => {
      this.syncSpeedFromTurnMeter();
    }, 500);
  }

  private stopSpeedRefreshLoop(): void {
    if (this.speedRefreshTimer !== -1) {
      clearInterval(this.speedRefreshTimer);
      this.speedRefreshTimer = -1;
    }
  }

  private refreshObservatoryLiveRate(): void {
    if (this.currentAgentId.length === 0 || this.connStatus !== 'connected') {
      return;
    }
    const targetId = this.currentAgentId;
    this.client.fetchAgentObservatoryLiveRate(targetId)
      .then((res: AgentObservatoryRate | null) => {
        if (targetId !== this.currentAgentId || !res || res.rate <= 0) {
          return;
        }
        // 仅在没有 Turn Speed 实测数据时作为补充兜底
        const source = this.tokenSpeedSource;
        if (source === 'turn_speed_live' || source === 'turn_speed_decode') {
          return;
        }
        this.applyTokenSpeed(res.rate, true, 'observatory', res.arrival, false);
      })
      .catch(() => {});
  }

  private estimateTokensForText(text: string): number {
    if (text.length === 0) {
      return 0;
    }
    let cjk = 0;
    let other = 0;
    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      if (
        (code >= 0x4e00 && code <= 0x9fff) ||
        (code >= 0x3400 && code <= 0x4dbf) ||
        (code >= 0x3000 && code <= 0x30ff) ||
        (code >= 0xff00 && code <= 0xffef)
      ) {
        cjk += 1;
      } else {
        other += 1;
      }
    }
    return cjk * 0.65 + other * 0.27;
  }

  private syncLatestPlanFromTimeline(entries: Array<TimelineMessageItem>): void {
    for (let i = entries.length - 1; i >= 0; i--) {
      if (entries[i].kind === 'todo' && entries[i].todoItems.length > 0) {
        const next: Array<PlanStepItem> = [];
        for (let k = 0; k < entries[i].todoItems.length; k++) {
          next.push(entries[i].todoItems[k]);
        }
        this.latestPlanSteps = next;
        return;
      }
    }
    this.latestPlanSteps = [];
  }

  /**
   * 当首次打开历史会话或刚切入会话尚未收到新流式增量时，
   * 基于最近一轮回复的文本量与时间戳跨度估算近似输出速度（≈XX.X tok/s）。
   */
  private seedEstimatedSpeedFromTimeline(entries: Array<TimelineMessageItem>): void {
    if (this.tokenSpeedValue > 0 || entries.length === 0) {
      return;
    }
    // 已有供应商上一轮精确 Speed 指标时不做文本估算（避免估算值比真实值偏低）
    for (let i = 0; i < this.currentMetrics.length; i++) {
      if (this.currentMetrics[i].value.toLowerCase().indexOf('tok/s') >= 0) {
        return;
      }
    }
    let lastUserIdx = -1;
    for (let i = entries.length - 1; i >= 0; i--) {
      if (entries[i].kind === 'user') {
        lastUserIdx = i;
        break;
      }
    }
    const startIdx = lastUserIdx >= 0 ? lastUserIdx + 1 : Math.max(0, entries.length - 12);
    let estTokens = 0;
    let firstTs = 0;
    let lastTs = 0;
    for (let i = startIdx; i < entries.length; i++) {
      const it = entries[i];
      // 只统计模型输出（正文 + 思考），不把工具调用 stdout/JSON 当成模型生成 token
      if (it.kind !== 'assistant' && it.kind !== 'reasoning') {
        continue;
      }
      estTokens += this.estimateTokensForText(it.text);
      const ts = it.timestamp.length > 0 ? Date.parse(it.timestamp) : 0;
      if (ts > 0 && isFinite(ts)) {
        if (firstTs === 0 || ts < firstTs) {
          firstTs = ts;
        }
        if (ts > lastTs) {
          lastTs = ts;
        }
      }
    }
    // 若仅有单条输出或跨度极短，尝试以前一条用户消息时间作为起点
    if (lastUserIdx >= 0 && (lastTs - firstTs) < 800) {
      const uTs = entries[lastUserIdx].timestamp.length > 0 ? Date.parse(entries[lastUserIdx].timestamp) : 0;
      if (uTs > 0 && lastTs > uTs && (lastTs - uTs) <= 180000) {
        firstTs = uTs;
      }
    }
    const spanMs = lastTs - firstTs;
    if (estTokens >= 12 && spanMs >= 500 && spanMs <= 300000) {
      const rate = Math.min(2000, Math.max(0.5, (estTokens / spanMs) * 1000));
      this.applyTokenSpeed(rate, false, 'history', false, false);
    }
  }

  private getPlanCompletedCount(steps: Array<PlanStepItem>): number {
    let done = 0;
    for (let i = 0; i < steps.length; i++) {
      if (steps[i].isCompleted()) {
        done += 1;
      }
    }
    return done;
  }

  private getPlanProgressPercent(steps: Array<PlanStepItem>): number {
    if (steps.length === 0) {
      return 0;
    }
    return Math.min(100, Math.round((this.getPlanCompletedCount(steps) / steps.length) * 100));
  }

  private formatTokenSpeedLabel(): string {
    if (this.tokenSpeedValue <= 0) {
      return this.isAgentRunning() ? '测速中…' : '';
    }
    const prefix = this.tokenSpeedExact ? '' : '≈';
    const numStr = formatTurnSpeedRate(this.tokenSpeedValue);
    return `${prefix}${numStr} tok/s`;
  }

  private formatCompactTokens(n: number): string {
    if (n <= 0) {
      return '0';
    }
    if (n >= 1000000) {
      return `${(n / 1000000).toFixed(2)}M`;
    }
    if (n >= 1000) {
      return `${(n / 1000).toFixed(1)}k`;
    }
    return `${n}`;
  }

  private togglePlanPopup(): void {
    this.showAttachMenu = false;
    if (this.composerPopupMode === 'plan') {
      this.closeComposerPopup();
      return;
    }
    this.composerPopupMode = 'plan';
    this.composerQuery = '';
    this.activeTokenStart = -1;
  }

  private toggleMetricsPopup(): void {
    this.showAttachMenu = false;
    if (this.composerPopupMode === 'metrics') {
      this.closeComposerPopup();
      return;
    }
    this.composerPopupMode = 'metrics';
    this.composerQuery = '';
    this.activeTokenStart = -1;
    this.refreshObservatoryLiveRate();
  }

  private onQuickBookmarksJsonChanged(): void {
    this.quickBookmarks = NativeProfileStore.parseQuickBookmarksJson(this.quickBookmarksJson);
  }

  private toggleBookmarksPopup(): void {
    this.showAttachMenu = false;
    if (this.composerPopupMode === 'bookmarks') {
      this.closeComposerPopup();
      return;
    }
    if (this.abilityContext) {
      this.quickBookmarks = NativeProfileStore.loadQuickBookmarks(this.abilityContext);
    } else {
      this.quickBookmarks = NativeProfileStore.parseQuickBookmarksJson(this.quickBookmarksJson);
    }
    this.composerPopupMode = 'bookmarks';
    this.composerQuery = '';
    this.activeTokenStart = -1;
  }

  private appendQuickBookmarkToInput(bookmark: QuickBookmarkItem): void {
    this.inputText = `${this.inputText}${bookmark.text}`;
    this.closeComposerPopup();
  }

  private refreshWorkspaceAndSiblings(): void {
    if (this.agent && this.agent.workspaceId.length > 0) {
      this.currentWorkspace = this.client.getCachedWorkspaceById(this.agent.workspaceId);
      this.siblingAgents = this.client.getAgentsForWorkspace(this.agent.workspaceId);
    } else {
      this.currentWorkspace = null;
      this.siblingAgents = this.agent ? [this.agent] : [];
    }
  }

  private refreshPinState(): void {
    if (!this.abilityContext) {
      return;
    }
    const pinned = NativeProfileStore.loadPinnedAgentIds(this.abilityContext);
    this.isPinnedAgent = pinned.indexOf(this.currentAgentId) >= 0;
  }

  private togglePinCurrentAgent(): void {
    if (!this.abilityContext || this.currentAgentId.length === 0) {
      return;
    }
    const pinned = NativeProfileStore.loadPinnedAgentIds(this.abilityContext);
    const idx = pinned.indexOf(this.currentAgentId);
    const next: Array<string> = [];
    for (let i = 0; i < pinned.length; i++) {
      if (i !== idx) {
        next.push(pinned[i]);
      }
    }
    if (idx < 0) {
      next.unshift(this.currentAgentId);
      this.isPinnedAgent = true;
      this.showToast('已置顶当前标签');
    } else {
      this.isPinnedAgent = false;
      this.showToast('已取消置顶');
    }
    NativeProfileStore.savePinnedAgentIds(this.abilityContext, next);
    this.onPinnedAgentsChanged();
  }

  private openBottomSheet(sheetType: string): void {
    this.activeSheetType = sheetType;
    this.showActiveSheet = true;
  }

  private closeBottomSheet(): void {
    this.showActiveSheet = false;
  }

  private attachPendingCreationTask(taskId: string): void {
    const task = this.client.getCreationTask(taskId);
    this.pendingCreationTaskId = taskId;
    this.isLoading = false;
    this.errorText = '';
    this.hasOlder = false;
    this.timeline = [];
    this.pendingPermissions = [];
    this.availableCommands = [];
    this.fileSuggestions = [];
    this.composerPopupMode = '';
    this.composerQuery = '';
    this.activeTokenStart = -1;
    this.expandedKeys = [];
    this.toggledReasoningKeys = [];
    this.expandedWorkGroupKeys = [];
    this.olderEpoch = '';
    this.olderSeq = -1;
    this.currentTimelineEpoch = '';
    this.queuedPromptText = '';
    this.queuedAttachments = [];
    this.queuedOptimisticKeys = [];
    this.clearPromptSuggestion();
    this.resetRateTrackingForAgentSwitch();

    if (!task) {
      this.creationPhase = 'failed';
      this.creationStatusLabel = '创建任务已失效';
      this.creationErrorText = '未找到对应的创建任务，请返回重试。';
      return;
    }

    this.pendingCreationTitle = task.workspaceName.length > 0
      ? task.workspaceName
      : (this.navParam.initialTitle.length > 0 ? this.navParam.initialTitle : '新会话');
    const subParts: Array<string> = [];
    if (task.provider.length > 0) {
      subParts.push(task.provider);
    }
    if (task.modelId.length > 0) {
      subParts.push(task.modelId);
    }
    this.pendingCreationSubtitle = subParts.join(' · ');

    if (task.initialPrompt.length > 0) {
      this.timeline = [
        new TimelineMessageItem(
          `opt_u_init_${Date.now()}`,
          0,
          0,
          'user',
          task.initialPrompt,
          '你',
          '',
          '',
          '',
          '',
          new Date().toISOString()
        )
      ];
    }
    this.handlePendingCreationTaskUpdate(task);
  }

  private handlePendingCreationTaskUpdate(task: CreationTaskSnapshot): void {
    if (task.workspaceName.length > 0) {
      this.pendingCreationTitle = task.workspaceName;
    }
    this.creationPhase = task.phase;
    this.creationStatusLabel = task.statusLabel;
    this.creationErrorText = task.errorMessage;

    if (task.phase === 'failed') {
      this.isCreatingItem = false;
      return;
    }

    if (task.isAgentReady()) {
      this.bindResolvedCreationTask(task);
    }
  }

  private removeOptimisticTimelineItems(keys: Array<string>): void {
    if (keys.length === 0 || this.timeline.length === 0) {
      return;
    }
    const next: Array<TimelineMessageItem> = [];
    let removed = false;
    for (let i = 0; i < this.timeline.length; i++) {
      if (keys.indexOf(this.timeline[i].key) >= 0) {
        removed = true;
        continue;
      }
      next.push(this.timeline[i]);
    }
    if (removed) {
      this.timeline = next;
    }
  }

  private bindResolvedCreationTask(task: CreationTaskSnapshot): void {
    const resolvedAgentId = task.agentId;
    if (resolvedAgentId.length === 0) {
      return;
    }
    const hadInitialPrompt = task.initialPrompt.length > 0;
    this.pendingCreationTaskId = '';
    this.creationPhase = '';
    this.creationStatusLabel = '';
    this.creationErrorText = '';
    this.isCreatingItem = false;
    this.currentAgentId = resolvedAgentId;
    AppStorage.setOrCreate<string>(APP_STORAGE_CURRENT_VIEWING_AGENT_ID, resolvedAgentId);
    this.isLoading = false;
    this.errorText = '';
    this.refreshPinState();
    this.quickBookmarks = this.abilityContext
      ? NativeProfileStore.loadQuickBookmarks(this.abilityContext)
      : NativeProfileStore.parseQuickBookmarksJson(this.quickBookmarksJson);
    this.syncCurrentAgentFromCache();
    this.maybeAutoOpenPermissionSheet();

    // 立即订阅实时流与拉取命令，避免新会话出现整屏“正在加载对话记录...”白屏闪烁
    this.client.setTimelineSubscription([resolvedAgentId]).catch((err: Error) => {
      hilog.warn(DOMAIN, TAG, 'subscribe new agent timeline warning: %{public}s', err.message);
    });
    this.loadAgentCommands(true);
    this.startSpeedRefreshLoop();

    // 若携带首条初始指令，静默后台同步一次时间线以对齐服务端 seq；空白会话直接跳过冗余拉取
    if (hadInitialPrompt) {
      this.client.fetchAgentTimeline(resolvedAgentId, 30)
        .then((res) => {
          if (resolvedAgentId !== this.currentAgentId) {
            return;
          }
          if (res.agent) {
            this.agent = res.agent;
            this.pendingPermissions = this.clonePermissions(res.agent.pendingPermissions);
            this.selectedProviderId = res.agent.provider;
            this.syncUsageAndMetricsFromAgent(res.agent);
            this.refreshWorkspaceAndSiblings();
          }
          if (res.entries.length > 0) {
            this.timeline = res.entries;
            this.syncLatestPlanFromTimeline(res.entries);
            this.hasOlder = res.hasOlder;
            this.olderEpoch = res.startCursorEpoch;
            this.olderSeq = res.startCursorSeq;
            if (res.epoch.length > 0) {
              this.currentTimelineEpoch = res.epoch;
            }
            this.scrollToBottom(true);
          }
        })
        .catch(() => {});
    }

    // 若用户在初始化期间已提前发送了一条消息，自动无缝发出
    if (this.queuedPromptText.length > 0 || this.queuedAttachments.length > 0) {
      const promptToSend = this.queuedPromptText;
      const filesToSend = this.queuedAttachments;
      const optimisticKeysToClean = this.queuedOptimisticKeys;
      this.queuedPromptText = '';
      this.queuedAttachments = [];
      this.queuedOptimisticKeys = [];
      this.isSending = true;
      this.client.sendAgentMessage(resolvedAgentId, promptToSend, filesToSend)
        .then(() => {
          this.isSending = false;
        })
        .catch((err: Error) => {
          this.isSending = false;
          this.removeOptimisticTimelineItems(optimisticKeysToClean);
          this.inputText = promptToSend;
          this.pendingAttachments = filesToSend;
          this.showToast(`发送失败：${err.message}`);
        });
    }
  }

  private retryPendingCreation(): void {
    if (this.pendingCreationTaskId.length === 0) {
      return;
    }
    const retried = this.client.retryCreationTask(this.pendingCreationTaskId);
    if (retried) {
      this.handlePendingCreationTaskUpdate(retried);
    }
  }

  private switchToAgentId(agentId: string): void {
    if (agentId.length === 0 || agentId === this.currentAgentId) {
      return;
    }
    this.pendingCreationTaskId = '';
    this.creationPhase = '';
    this.creationStatusLabel = '';
    this.creationErrorText = '';
    this.queuedPromptText = '';
    this.queuedAttachments = [];
    this.queuedOptimisticKeys = [];
    this.streamTurnRunning = false;
    this.clearRevealedTimestamp();
    this.linkedBot = null;
    this.currentAgentId = agentId;
    AppStorage.setOrCreate<string>(APP_STORAGE_CURRENT_VIEWING_AGENT_ID, agentId);
    this.timeline = [];
    this.pendingPermissions = [];
    this.availableCommands = [];
    this.fileSuggestions = [];
    this.composerPopupMode = '';
    this.composerQuery = '';
    this.activeTokenStart = -1;
    this.expandedKeys = [];
    this.toggledReasoningKeys = [];
    this.expandedWorkGroupKeys = [];
    this.olderEpoch = '';
    this.olderSeq = -1;
    this.currentTimelineEpoch = '';
    this.forkingItemKey = '';
    this.clearPromptSuggestion();
    this.resetRateTrackingForAgentSwitch();
    this.refreshPinState();
    this.quickBookmarks = this.abilityContext
      ? NativeProfileStore.loadQuickBookmarks(this.abilityContext)
      : NativeProfileStore.parseQuickBookmarksJson(this.quickBookmarksJson);
    this.syncCurrentAgentFromCache();
    this.clearCurrentAgentAttentionIfNeeded();
    this.maybeAutoOpenPermissionSheet();
    this.loadInitialTimeline();
  }

  private switchToSiblingAgent(target: AgentSummary): void {
    this.closeBottomSheet();
    this.switchToAgentId(target.id);
  }

  private syncCreateProviderDefaults(): void {
    if (this.providers.length === 0) {
      return;
    }
    let matched: ProviderSnapshotItem | null = null;
    for (let i = 0; i < this.providers.length; i++) {
      if (this.providers[i].provider === this.createProviderId) {
        matched = this.providers[i];
        break;
      }
    }
    if (!matched && this.agent && this.agent.provider.length > 0) {
      for (let i = 0; i < this.providers.length; i++) {
        if (this.providers[i].provider === this.agent.provider) {
          matched = this.providers[i];
          break;
        }
      }
    }
    if (!matched) {
      matched = this.providers[0];
    }
    this.createProviderId = matched.provider;
    let modelValid = this.createModelId.length > 0 && matched.models.length === 0;
    for (let i = 0; i < matched.models.length; i++) {
      if (matched.models[i].id === this.createModelId) {
        modelValid = true;
        break;
      }
    }
    let modeValid = this.createModeId.length > 0 && matched.modes.length === 0;
    for (let i = 0; i < matched.modes.length; i++) {
      if (matched.modes[i].id === this.createModeId) {
        modeValid = true;
        break;
      }
    }
    const keepModel = modelValid ? this.createModelId : '';
    const keepMode = modeValid ? this.createModeId : '';
    const keepThinking = this.createThinkingOptionId;
    this.pickCreateModelAndModeFor(matched);
    if (keepModel.length > 0) {
      this.createModelId = keepModel;
    }
    if (keepMode.length > 0) {
      this.createModeId = keepMode;
    }
    this.syncCreateThinkingForModel(matched, keepThinking);
    this.refreshCreateDraftControls();
  }

  private applyPendingCreateDefaultPrefs(): void {
    const prefs = this.pendingCreateDefaultPrefs;
    if (!prefs || this.providers.length === 0) {
      return;
    }
    const resolved: ResolvedAgentSelection = resolveDefaultAgentSelection(prefs, this.providers, '');
    this.createProviderId = resolved.provider;
    this.createModelId = resolved.model;
    this.createModeId = resolved.mode;
    this.createThinkingOptionId = resolved.thinkingOptionId;
    this.createDraftOptionEdits = resolved.autoAccept
      ? [new DraftOptionEntry('auto_accept', 'boolean', true, '')]
      : [];
    this.pendingCreateDefaultPrefs = null;
    this.refreshCreateDraftControls();
  }

  /**
   * 打开新建标签 / 新建独立会话弹窗时应用设置页中的默认 Agent 配置。
   * 未配置默认供应商时保持原有逻辑（沿用当前会话供应商及默认模型/权限）。
   */
  private prepareCreateDefaultsForOpen(): void {
    const prefs = this.abilityContext
      ? NativeProfileStore.loadDefaultAgentPrefs(this.abilityContext)
      : new DefaultAgentPrefs();
    this.createDraftControls = [];
    this.createDraftOptionEdits = [];
    if (prefs.isSet()) {
      this.pendingCreateDefaultPrefs = prefs;
      this.createProviderId = prefs.provider;
      if (this.providers.length > 0) {
        this.applyPendingCreateDefaultPrefs();
      } else {
        this.createModelId = prefs.model;
        this.createModeId = prefs.mode;
        this.createThinkingOptionId = prefs.thinkingOptionId;
        this.createDraftOptionEdits = prefs.autoAccept
          ? [new DraftOptionEntry('auto_accept', 'boolean', true, '')]
          : [];
        this.client.fetchProvidersSnapshot()
          .then(() => {
            this.applyPendingCreateDefaultPrefs();
          })
          .catch(() => {});
        this.refreshCreateDraftControls();
      }
    } else {
      this.pendingCreateDefaultPrefs = null;
      this.createProviderId = (this.agent && this.agent.provider.length > 0) ? this.agent.provider : 'claude';
      this.createThinkingOptionId = prefs.thinkingOptionId;
      if (prefs.autoAccept) {
        this.createDraftOptionEdits = [new DraftOptionEntry('auto_accept', 'boolean', true, '')];
      }
      if (this.providers.length === 0) {
        this.client.fetchProvidersSnapshot().catch(() => {});
      } else {
        this.syncCreateProviderDefaults();
      }
    }
  }

  private pickCreateModelAndModeFor(prov: ProviderSnapshotItem): void {
    let defaultModel = '';
    for (let i = 0; i < prov.models.length; i++) {
      if (prov.models[i].isDefault) {
        defaultModel = prov.models[i].id;
        break;
      }
    }
    if (defaultModel.length === 0 && prov.models.length > 0) {
      defaultModel = prov.models[0].id;
    }
    this.createModelId = defaultModel;

    if (prov.defaultModeId.length > 0) {
      this.createModeId = prov.defaultModeId;
    } else if (prov.modes.length > 0) {
      this.createModeId = prov.modes[0].id;
    } else {
      this.createModeId = '';
    }
    this.syncCreateThinkingForModel(prov, '');
  }

  private syncCreateThinkingForModel(prov: ProviderSnapshotItem | null, preferredId: string): void {
    if (!prov) {
      this.createThinkingOptionId = preferredId;
      return;
    }
    const modelObj = prov.findModel(this.createModelId);
    if (!modelObj || modelObj.thinkingOptions.length === 0) {
      this.createThinkingOptionId = '';
      return;
    }
    const fallbackPref = this.abilityContext
      ? NativeProfileStore.loadDefaultAgentPrefs(this.abilityContext).thinkingOptionId
      : '';
    const want = preferredId.length > 0 ? preferredId : fallbackPref;
    this.createThinkingOptionId = matchThinkingOptionForModel(modelObj, want);
  }

  private getCreateThinkingOptions(): Array<ThinkingOptionItem> {
    const prov = this.getCreateProviderObj();
    if (!prov) {
      return [];
    }
    const modelObj = prov.findModel(this.createModelId);
    return modelObj ? modelObj.thinkingOptions : [];
  }

  private getEffectiveCreateDraftOptions(): Array<DraftOptionEntry> {
    const out: Array<DraftOptionEntry> = [];
    const seenKeys: Set<string> = new Set<string>();
    for (let i = 0; i < this.createDraftOptionEdits.length; i++) {
      const edit = this.createDraftOptionEdits[i];
      if (this.createDraftControls.length > 0) {
        let ctrlExists = false;
        for (let j = 0; j < this.createDraftControls.length; j++) {
          if (this.createDraftControls[j].key === edit.key) {
            ctrlExists = true;
            break;
          }
        }
        if (!ctrlExists) {
          continue;
        }
      }
      out.push(edit.clone());
      seenKeys.add(edit.key);
    }
    for (let i = 0; i < this.createDraftControls.length; i++) {
      const ctrl = this.createDraftControls[i];
      if (seenKeys.has(ctrl.key) || !ctrl.hasExplicitValue) {
        continue;
      }
      if (ctrl.isToggle()) {
        out.push(new DraftOptionEntry(ctrl.key, 'boolean', ctrl.boolValue, ''));
      } else if (ctrl.strValue.length > 0) {
        out.push(new DraftOptionEntry(ctrl.key, 'string', false, ctrl.strValue));
      }
    }
    return out;
  }

  private setCreateDraftToggleOption(key: string, value: boolean): void {
    const next: Array<DraftOptionEntry> = [];
    let replaced = false;
    for (let i = 0; i < this.createDraftOptionEdits.length; i++) {
      if (this.createDraftOptionEdits[i].key === key) {
        next.push(new DraftOptionEntry(key, 'boolean', value, ''));
        replaced = true;
      } else {
        next.push(this.createDraftOptionEdits[i].clone());
      }
    }
    if (!replaced) {
      next.push(new DraftOptionEntry(key, 'boolean', value, ''));
    }
    this.createDraftOptionEdits = next;
    const nextCtrls: Array<AgentOptionControlItem> = [];
    for (let i = 0; i < this.createDraftControls.length; i++) {
      const cloned = this.createDraftControls[i].clone();
      if (cloned.key === key) {
        cloned.boolValue = value;
        cloned.hasExplicitValue = true;
      }
      nextCtrls.push(cloned);
    }
    this.createDraftControls = nextCtrls;
  }

  private setCreateDraftSelectOption(key: string, value: string): void {
    const next: Array<DraftOptionEntry> = [];
    let replaced = false;
    for (let i = 0; i < this.createDraftOptionEdits.length; i++) {
      if (this.createDraftOptionEdits[i].key === key) {
        next.push(new DraftOptionEntry(key, 'string', false, value));
        replaced = true;
      } else {
        next.push(this.createDraftOptionEdits[i].clone());
      }
    }
    if (!replaced) {
      next.push(new DraftOptionEntry(key, 'string', false, value));
    }
    this.createDraftOptionEdits = next;
    const nextCtrls: Array<AgentOptionControlItem> = [];
    for (let i = 0; i < this.createDraftControls.length; i++) {
      const cloned = this.createDraftControls[i].clone();
      if (cloned.key === key) {
        cloned.strValue = value;
        cloned.hasExplicitValue = true;
      }
      nextCtrls.push(cloned);
    }
    this.createDraftControls = nextCtrls;
  }

  private refreshCreateDraftControls(): void {
    if (this.connStatus !== 'connected' || this.createProviderId.trim().length === 0) {
      return;
    }
    const ws = this.buildWorkspaceFallback();
    const cwd = this.activeSheetType === 'new_session' && this.createIsolation === 'managed_directory'
      ? ''
      : (ws.projectRootPath.length > 0 ? ws.projectRootPath : ws.workspaceDirectory);
    this.createDraftControlsSeq += 1;
    const seq = this.createDraftControlsSeq;
    this.isLoadingCreateDraftControls = true;
    this.client.fetchDraftControls(
      this.createProviderId,
      cwd,
      this.createModeId,
      this.createModelId,
      this.createThinkingOptionId,
      this.createDraftOptionEdits
    )
      .then((ctrls: Array<AgentOptionControlItem>) => {
        if (seq !== this.createDraftControlsSeq) {
          return;
        }
        this.isLoadingCreateDraftControls = false;
        this.createDraftControls = ctrls;
      })
      .catch(() => {
        if (seq !== this.createDraftControlsSeq) {
          return;
        }
        this.isLoadingCreateDraftControls = false;
        this.createDraftControls = [];
      });
  }

  private getCreateProviderObj(): ProviderSnapshotItem | null {
    for (let i = 0; i < this.providers.length; i++) {
      if (this.providers[i].provider === this.createProviderId) {
        return this.providers[i];
      }
    }
    return null;
  }

  private buildWorkspaceFallback(): WorkspaceSummary {
    if (this.currentWorkspace) {
      return this.currentWorkspace;
    }
    const ws = new WorkspaceSummary();
    ws.id = this.agent ? this.agent.workspaceId : '';
    ws.name = this.getSessionDisplayName();
    ws.projectDisplayName = this.agent ? this.agent.projectName : '';
    ws.workspaceDirectory = this.agent ? this.agent.cwd : '';
    ws.projectRootPath = ws.workspaceDirectory;
    return ws;
  }

  /**
   * 在当前会话（Workspace）中新建标签（Agent Tab）
   */
  private openNewTabSheet(): void {
    if (this.connStatus !== 'connected') {
      this.showToast('当前未连接主机');
      return;
    }
    this.createTitleText = '';
    this.createPromptText = '';
    this.prepareCreateDefaultsForOpen();
    this.openBottomSheet('new_tab');
  }

  /**
   * 新建独立会话（创建全新 Workspace，与原会话隔离）
   */
  private openNewSessionSheet(): void {
    if (this.connStatus !== 'connected') {
      this.showToast('当前未连接主机');
      return;
    }
    this.pendingForkWorkspaceAttachment = null;
    this.createTitleText = '';
    this.createPromptText = '';
    const ws = this.buildWorkspaceFallback();
    this.createIsolation = ws.projectRootPath.length > 0 ? 'directory' : 'managed_directory';
    this.prepareCreateDefaultsForOpen();
    this.openBottomSheet('new_session');
  }

  private hasPendingForkAttachment(): boolean {
    for (let i = 0; i < this.pendingAttachments.length; i++) {
      if (this.pendingAttachments[i].isForkContext()) {
        return true;
      }
    }
    return false;
  }

  /**
   * 从指定助手消息（或整段对话截至当前）分叉到新标签页 / 新工作区
   * item 为 null 时不传 boundary，抓取截至当前最新输出（含流式进行中的轮次）
   */
  private executeForkFromTurn(item: TimelineMessageItem | null, target: 'tab' | 'workspace'): void {
    if (this.connStatus !== 'connected') {
      this.showToast('当前未连接主机');
      return;
    }
    if (this.currentAgentId.length === 0) {
      this.showToast('会话尚未就绪，暂无法分叉');
      return;
    }
    if (this.forkingItemKey.length > 0) {
      return;
    }
    const lockKey = item ? item.key : '__latest__';
    this.forkingItemKey = lockKey;

    const boundaryEpoch = item ? (item.epoch.length > 0 ? item.epoch : this.currentTimelineEpoch) : '';
    const boundarySeq = item && item.seqEnd > 0 ? item.seqEnd : -1;
    const boundaryMsgId = item ? item.messageId : '';

    const sourceAgent = this.agent;
    const sourceWorkspace = this.buildWorkspaceFallback();
    const inheritedProvider = sourceAgent && sourceAgent.provider.length > 0 ? sourceAgent.provider : 'claude';
    const inheritedModel = sourceAgent ? sourceAgent.model : '';
    const inheritedMode = sourceAgent ? sourceAgent.currentModeId : '';
    const inheritedThinking = sourceAgent ? this.getResolvedThinkingOptionIdForCurrentAgent() : '';
    const inheritedOptions: Array<DraftOptionEntry> = [];
    if (sourceAgent) {
      for (let i = 0; i < sourceAgent.controls.length; i++) {
        const ctrl = sourceAgent.controls[i];
        if (!ctrl.hasExplicitValue) {
          continue;
        }
        if (ctrl.isToggle()) {
          inheritedOptions.push(new DraftOptionEntry(ctrl.key, 'boolean', ctrl.boolValue, ''));
        } else if (ctrl.strValue.length > 0) {
          inheritedOptions.push(new DraftOptionEntry(ctrl.key, 'string', false, ctrl.strValue));
        }
      }
    }

    this.client.buildAgentForkContext(this.currentAgentId, boundaryEpoch, boundarySeq, boundaryMsgId)
      .then((res: ForkContextResult) => {
        this.forkingItemKey = '';
        const baseTitle = res.attachmentTitle.length > 0
          ? res.attachmentTitle
          : `分叉自 · ${this.getSessionDisplayName()}`;
        const forkAtt = PendingComposerAttachment.createForkContext(
          `fork_${Date.now()}`,
          baseTitle,
          res.attachmentText,
          res.itemCount
        );

        if (target === 'tab') {
          if (sourceWorkspace.id.length === 0) {
            this.showToast('当前会话缺少工作区信息，请改用「分叉到新工作区」');
            return;
          }
          const task = this.client.startAgentTabCreation(
            sourceWorkspace,
            inheritedProvider,
            inheritedModel,
            inheritedMode,
            '',
            '',
            [],
            inheritedThinking,
            inheritedOptions
          );
          this.closeBottomSheet();
          this.currentAgentId = '';
          this.agent = null;
          this.attachPendingCreationTask(task.taskId);
          this.pendingAttachments = [forkAtt];
          this.showToast(res.itemCount > 0 ? `已分叉到新标签页（携带 ${res.itemCount} 条上下文）` : '已分叉到新标签页');
          return;
        }

        // 分叉到新工作区：打开配置面板并预填当前项目/模型/模式与分叉上下文
        this.pendingForkWorkspaceAttachment = forkAtt;
        this.pendingCreateDefaultPrefs = null;
        this.createTitleText = '';
        this.createPromptText = '';
        this.createProviderId = inheritedProvider;
        this.createModelId = inheritedModel;
        this.createModeId = inheritedMode;
        this.createThinkingOptionId = inheritedThinking;
        this.createDraftOptionEdits = inheritedOptions;
        this.createIsolation = sourceWorkspace.projectRootPath.length > 0 ? 'directory' : 'managed_directory';
        if (this.providers.length === 0) {
          this.client.fetchProvidersSnapshot().catch(() => {});
        }
        this.openBottomSheet('new_session');
        this.refreshCreateDraftControls();
      })
      .catch((err: Error) => {
        this.forkingItemKey = '';
        this.showToast(`分叉失败：${err.message}`);
      });
  }

  private submitCreateTabInCurrentSession(): void {
    if (this.isCreatingItem) {
      return;
    }
    const ws = this.buildWorkspaceFallback();
    const providerId = this.createProviderId.length > 0
      ? this.createProviderId
      : (this.agent && this.agent.provider.length > 0 ? this.agent.provider : 'claude');
    const task = this.client.startAgentTabCreation(
      ws,
      providerId,
      this.createModelId,
      this.createModeId,
      this.createPromptText,
      this.createTitleText,
      [],
      this.createThinkingOptionId,
      this.getEffectiveCreateDraftOptions()
    );
    this.closeBottomSheet();
    this.currentAgentId = '';
    this.agent = null;
    this.attachPendingCreationTask(task.taskId);
  }

  private submitCreateNewSessionFromChat(): void {
    if (this.isCreatingItem) {
      return;
    }
    const ws = this.buildWorkspaceFallback();
    const projectRoot = ws.projectRootPath.length > 0 ? ws.projectRootPath : ws.workspaceDirectory;
    const providerId = this.createProviderId.length > 0
      ? this.createProviderId
      : (this.agent && this.agent.provider.length > 0 ? this.agent.provider : 'claude');
    const forkAtt = this.pendingForkWorkspaceAttachment;
    const trimmedPrompt = this.createPromptText.trim();
    const initAtts: Array<PendingComposerAttachment> = (forkAtt && trimmedPrompt.length > 0) ? [forkAtt] : [];
    const task = this.client.startWorkspaceSessionCreation(
      ws.projectId,
      projectRoot,
      this.createIsolation,
      this.createTitleText,
      providerId,
      this.createModelId,
      this.createModeId,
      this.createPromptText,
      initAtts,
      this.createThinkingOptionId,
      this.getEffectiveCreateDraftOptions()
    );
    this.pendingForkWorkspaceAttachment = null;
    this.closeBottomSheet();
    this.currentAgentId = '';
    this.agent = null;
    this.currentWorkspace = null;
    this.siblingAgents = [];
    this.attachPendingCreationTask(task.taskId);
    if (forkAtt && trimmedPrompt.length === 0) {
      this.pendingAttachments = [forkAtt];
      this.showToast('已创建分叉工作区，输入新指令即可继续');
    } else if (forkAtt) {
      this.showToast('已分叉到新工作区并发送首条指令');
    }
  }

  private clonePermissions(list: Array<PermissionRequestItem>): Array<PermissionRequestItem> {
    const out: Array<PermissionRequestItem> = [];
    for (let i = 0; i < list.length; i++) {
      out.push(list[i]);
    }
    return out;
  }

  private upsertPermission(req: PermissionRequestItem): void {
    const next = this.clonePermissions(this.pendingPermissions);
    let found = false;
    for (let i = 0; i < next.length; i++) {
      if (next[i].id === req.id) {
        next[i] = req;
        found = true;
        break;
      }
    }
    if (!found) {
      next.push(req);
    }
    this.pendingPermissions = next;
  }

  private removePermission(requestId: string): void {
    const next: Array<PermissionRequestItem> = [];
    for (let i = 0; i < this.pendingPermissions.length; i++) {
      if (this.pendingPermissions[i].id !== requestId) {
        next.push(this.pendingPermissions[i]);
      }
    }
    this.pendingPermissions = next;
    if (next.length === 0 && this.showActiveSheet && this.activeSheetType === 'permissions') {
      this.closeBottomSheet();
    }
  }

  private loadInitialTimeline(): void {
    if (this.currentAgentId.length === 0) {
      this.isLoading = false;
      this.errorText = '无效的标签 ID';
      return;
    }
    this.isLoading = true;
    this.errorText = '';
    this.client.fetchAgentTimeline(this.currentAgentId, 45)
      .then((res) => {
        if (res.agent) {
          this.agent = res.agent.clone();
          this.streamTurnRunning = res.agent.status === 'running' || res.agent.status === 'initializing';
          this.pendingPermissions = this.clonePermissions(res.agent.pendingPermissions);
          this.selectedProviderId = res.agent.provider;
          this.syncUsageAndMetricsFromAgent(res.agent);
          this.syncLinkedBot();
          this.refreshWorkspaceAndSiblings();
          this.clearCurrentAgentAttentionIfNeeded(res.agent);
          this.maybeAutoOpenPermissionSheet();
        } else {
          this.syncLinkedBot();
        }
        const effectiveStatus = res.agent
          ? res.agent.status
          : (this.agent ? this.agent.status : 'idle');
        const visibleEntries = this.extractVisibleTimelineAndSuggestion(res.entries, effectiveStatus);
        this.timeline = visibleEntries;
        this.syncLatestPlanFromTimeline(visibleEntries);
        this.seedEstimatedSpeedFromTimeline(visibleEntries);
        this.hasOlder = res.hasOlder;
        this.olderEpoch = res.startCursorEpoch;
        this.olderSeq = res.startCursorSeq;
        if (res.epoch.length > 0) {
          this.currentTimelineEpoch = res.epoch;
        }
        this.isLoading = false;
        this.scrollToBottom(true);
        this.client.setTimelineSubscription([this.currentAgentId]).catch((err: Error) => {
          hilog.warn(DOMAIN, TAG, 'subscribe timeline warning: %{public}s', err.message);
        });
        this.loadAgentCommands();
        this.startSpeedRefreshLoop();
      })
      .catch((err: Error) => {
        this.isLoading = false;
        this.errorText = err.message;
      });
  }

  private loadOlderTimeline(): void {
    if (this.isLoadingOlder || !this.hasOlder || this.olderSeq < 0) {
      return;
    }
    this.isLoadingOlder = true;
    this.client.fetchAgentTimeline(this.currentAgentId, 35, this.olderEpoch, this.olderSeq)
      .then((res) => {
        const merged: Array<TimelineMessageItem> = [];
        for (let i = 0; i < res.entries.length; i++) {
          if (res.entries[i].kind !== 'prompt_suggestion') {
            merged.push(res.entries[i]);
          }
        }
        for (let i = 0; i < this.timeline.length; i++) {
          merged.push(this.timeline[i]);
        }
        this.timeline = merged;
        if (this.latestPlanSteps.length === 0) {
          this.syncLatestPlanFromTimeline(merged);
        }
        this.hasOlder = res.hasOlder;
        this.olderEpoch = res.startCursorEpoch;
        this.olderSeq = res.startCursorSeq;
        this.isLoadingOlder = false;
      })
      .catch((err: Error) => {
        this.isLoadingOlder = false;
        this.showToast(`加载历史失败：${err.message}`);
      });
  }

  private applyStreamUpdate(update: TimelineStreamUpdate): void {
    this.feedTurnSpeedFromStream(update);
    if (update.eventType === 'turn_started') {
      this.streamTurnRunning = true;
      if (this.agent && this.agent.status !== 'running') {
        const nextAg = this.agent.clone();
        nextAg.status = 'running';
        this.agent = nextAg;
      }
      this.clearPromptSuggestion();
      this.syncSpeedFromTurnMeter();
      return;
    }
    if (update.eventType === 'usage_updated' && update.usage) {
      this.currentUsage = update.usage.clone();
      this.syncSpeedFromTurnMeter();
      return;
    }
    if (update.eventType === 'turn_completed') {
      this.streamTurnRunning = false;
      if (this.agent && (this.agent.status === 'running' || this.agent.status === 'initializing')) {
        const nextAg = this.agent.clone();
        nextAg.status = 'idle';
        this.agent = nextAg;
      }
      if (update.usage) {
        this.currentUsage = update.usage.clone();
      }
      if (update.metrics.length > 0) {
        this.currentMetrics = update.metrics;
      }
      this.syncSpeedFromTurnMeter();
      this.refreshObservatoryLiveRate();
      return;
    }
    if (update.eventType === 'turn_canceled') {
      this.streamTurnRunning = false;
      if (this.agent && (this.agent.status === 'running' || this.agent.status === 'initializing')) {
        const nextAg = this.agent.clone();
        nextAg.status = 'idle';
        this.agent = nextAg;
      }
      this.clearPromptSuggestion();
      this.syncSpeedFromTurnMeter();
      return;
    }
    if (update.eventType === 'mode_changed' && this.agent) {
      if (update.newModeId.length > 0) {
        this.agent.currentModeId = update.newModeId;
      }
      if (update.newModes.length > 0) {
        this.agent.availableModes = update.newModes;
      }
      this.syncCurrentAgentFromCache();
      return;
    }
    if (update.eventType === 'model_changed' && this.agent) {
      if (update.newModelId.length > 0) {
        this.agent.model = update.newModelId;
        this.agent.runtimeModelId = update.newModelId;
      }
      if (update.hasNewThinkingOption) {
        this.agent.runtimeThinkingOptionId = update.newThinkingOptionId;
        this.agent.effectiveThinkingOptionId = update.newThinkingOptionId;
      }
      this.syncCurrentAgentFromCache();
      return;
    }
    if (update.eventType === 'thinking_option_changed' && this.agent) {
      this.agent.thinkingOptionId = update.newThinkingOptionId;
      this.agent.effectiveThinkingOptionId = update.newThinkingOptionId;
      this.agent.runtimeThinkingOptionId = update.newThinkingOptionId;
      this.syncCurrentAgentFromCache();
      return;
    }
    if (update.eventType === 'permission_requested' && update.permissionRequest) {
      this.upsertPermission(update.permissionRequest);
      this.speedMeter.setWaiting(this.pendingPermissions.length > 0);
      return;
    }
    if (update.eventType === 'permission_resolved' && update.resolvedPermissionId.length > 0) {
      this.removePermission(update.resolvedPermissionId);
      this.speedMeter.setWaiting(this.pendingPermissions.length > 0);
      return;
    }
    if (update.eventType === 'turn_failed' && update.errorMessage.length > 0) {
      this.streamTurnRunning = false;
      if (this.agent && (this.agent.status === 'running' || this.agent.status === 'initializing')) {
        const nextAg = this.agent.clone();
        nextAg.status = 'error';
        this.agent = nextAg;
      }
      this.clearPromptSuggestion();
      this.syncSpeedFromTurnMeter();
      const next = this.copyTimeline();
      next.push(new TimelineMessageItem(
        `err_${Date.now()}`,
        update.seq,
        update.seq,
        'error',
        update.errorMessage,
        '执行失败',
        '',
        '',
        'failed',
        '',
        update.timestamp,
        [],
        [],
        '',
        update.epoch,
        '',
        update.turnId,
        false
      ));
      this.timeline = next;
      this.scrollToBottom();
      return;
    }
    if (update.eventType !== 'timeline' || !update.item) {
      return;
    }
    if (update.epoch.length > 0) {
      this.currentTimelineEpoch = update.epoch;
    }
    if (update.metrics.length > 0) {
      this.currentMetrics = update.metrics;
      if (!this.isAgentRunning()) {
        this.tryExtractSpeedFromMetrics(update.metrics, false);
      }
    }

    const incoming = update.item;
    if (
      ((incoming.kind === 'tool' && incoming.status === 'running') || incoming.kind === 'reasoning') &&
      !this.streamTurnRunning
    ) {
      this.streamTurnRunning = true;
      if (this.agent && this.agent.status !== 'running') {
        const nextAg = this.agent.clone();
        nextAg.status = 'running';
        this.agent = nextAg;
      }
    }
    if (incoming.kind === 'prompt_suggestion') {
      this.handleIncomingPromptSuggestion(incoming);
      return;
    }
    if (incoming.kind === 'user') {
      this.clearPromptSuggestion();
    }
    const next = this.copyTimeline();
    let updatedExisting = false;

    if (incoming.kind === 'tool' && incoming.callId.length > 0) {
      for (let i = next.length - 1; i >= 0; i--) {
        if (next[i].kind === 'tool' && next[i].callId === incoming.callId) {
          const curTool = next[i];
          if (curTool.isTurnTrigger && curTool.timestamp.length > 0) {
            incoming.timestamp = curTool.timestamp;
            incoming.isTurnTrigger = true;
          }
          if (incoming.turnId.length === 0 && curTool.turnId.length > 0) {
            incoming.turnId = curTool.turnId;
          }
          if (incoming.toolType.length === 0 && curTool.toolType.length > 0) {
            incoming.toolType = curTool.toolType;
          }
          if (incoming.toolTarget.length === 0 && curTool.toolTarget.length > 0) {
            incoming.toolTarget = curTool.toolTarget;
          }
          next[i] = incoming;
          updatedExisting = true;
          break;
        }
      }
    }

    if (!updatedExisting && (incoming.kind === 'assistant' || incoming.kind === 'reasoning')) {
      for (let i = next.length - 1; i >= 0; i--) {
        const cur = next[i];
        if (cur.kind === incoming.kind && cur.seqStart === incoming.seqStart && incoming.seqStart > 0) {
          const mergedText = incoming.text.startsWith(cur.text)
            ? incoming.text
            : `${cur.text}${incoming.text}`;
          next[i] = new TimelineMessageItem(
            cur.key,
            cur.seqStart,
            incoming.seqEnd,
            cur.kind,
            mergedText,
            cur.title,
            cur.kind === 'reasoning' ? `${mergedText.length} 字` : cur.subtitle,
            cur.kind === 'reasoning' ? mergedText : cur.detailText,
            cur.status,
            cur.callId,
            incoming.timestamp.length > 0 ? incoming.timestamp : cur.timestamp,
            cur.images,
            cur.todoItems,
            incoming.messageId.length > 0 ? incoming.messageId : cur.messageId,
            incoming.epoch.length > 0 ? incoming.epoch : (cur.epoch.length > 0 ? cur.epoch : this.currentTimelineEpoch),
            cur.actionAgentId,
            incoming.turnId.length > 0 ? incoming.turnId : cur.turnId,
            cur.isTurnTrigger || incoming.isTurnTrigger
          );
          updatedExisting = true;
          break;
        }
      }
    }

    if (!updatedExisting && incoming.seqStart > 0) {
      for (let i = next.length - 1; i >= 0; i--) {
        if (next[i].seqStart === incoming.seqStart && next[i].kind === incoming.kind) {
          next[i] = incoming;
          updatedExisting = true;
          break;
        }
      }
    }

    if (!updatedExisting && incoming.kind === 'user' && next.length > 0) {
      const last = next[next.length - 1];
      if (last.key.startsWith('opt_u_')) {
        if (last.images.length > 0) {
          if (incoming.images.length === 0) {
            incoming.images = last.images;
          } else {
            for (let imgIdx = 0; imgIdx < incoming.images.length && imgIdx < last.images.length; imgIdx++) {
              if (incoming.images[imgIdx].localUri.length === 0 && last.images[imgIdx].localUri.length > 0) {
                incoming.images[imgIdx].localUri = last.images[imgIdx].localUri;
              }
            }
          }
        }
        next[next.length - 1] = incoming;
        updatedExisting = true;
      }
    }

    if (!updatedExisting) {
      next.push(incoming);
    }

    this.timeline = next;
    this.syncSpeedFromTurnMeter();
    if (incoming.kind === 'todo' && incoming.todoItems.length > 0) {
      this.syncLatestPlanFromTimeline(next);
    }
    this.scrollToBottom();
  }

  private copyTimeline(): Array<TimelineMessageItem> {
    const out: Array<TimelineMessageItem> = [];
    for (let i = 0; i < this.timeline.length; i++) {
      out.push(this.timeline[i]);
    }
    return out;
  }

  private onTurnTimingSourceChanged(): void {
    this.recomputeTurnDurations();
    this.rebuildDisplayTimeline();
  }

  private rebuildDisplayTimeline(): void {
    this.displayEntries = buildTimelineDisplayEntries(
      this.timeline,
      this.alwaysExpandReasoning,
      this.isAgentRunning()
    );
  }

  private recomputeTurnDurations(): void {
    const nextMap = deriveCompletedTurnDurations(this.timeline, this.isAgentRunning());
    let sig = '';
    nextMap.forEach((info: TurnDurationInfo, key: string) => {
      sig += `${key}:${Math.floor(info.durationMs / 1000)}:${info.completedAtMs}|`;
    });
    if (sig !== this.turnDurationsSig) {
      this.turnDurations = nextMap;
      this.turnDurationsSig = sig;
      this.turnDurationVersion += 1;
    }
  }

  private clearRevealedTimestamp(): void {
    if (this.revealedTimestampTimer !== -1) {
      clearTimeout(this.revealedTimestampTimer);
      this.revealedTimestampTimer = -1;
    }
    if (this.revealedTimestampItemKey.length > 0) {
      this.revealedTimestampItemKey = '';
    }
  }

  private toggleTurnTimestampReveal(itemKey: string): void {
    const info = this.turnDurations.get(itemKey);
    if (!info || info.durationMs < 0 || info.completedAtMs <= 0) {
      return;
    }
    if (this.revealedTimestampTimer !== -1) {
      clearTimeout(this.revealedTimestampTimer);
      this.revealedTimestampTimer = -1;
    }
    if (this.revealedTimestampItemKey === itemKey) {
      this.revealedTimestampItemKey = '';
      return;
    }
    this.revealedTimestampItemKey = itemKey;
    this.revealedTimestampTimer = setTimeout(() => {
      this.revealedTimestampItemKey = '';
      this.revealedTimestampTimer = -1;
    }, 3000);
  }

  private getTurnFooterLabel(itemKey: string): string {
    if (this.turnDurationVersion < 0) {
      return '';
    }
    const info = this.turnDurations.get(itemKey);
    if (!info || info.durationMs < 0) {
      return '';
    }
    if (this.revealedTimestampItemKey === itemKey && info.completedAtMs > 0) {
      const tsLabel = formatTurnCompletedTimestamp(info.completedAtMs);
      if (tsLabel.length > 0) {
        return tsLabel;
      }
    }
    return formatTurnWorkedLabel(info.durationMs);
  }

  private getTurnFooterAccessibilityLabel(itemKey: string): string {
    const info = this.turnDurations.get(itemKey);
    if (!info || info.durationMs < 0) {
      return '';
    }
    const durLabel = formatTurnWorkedLabel(info.durationMs);
    const tsLabel = info.completedAtMs > 0 ? formatTurnCompletedTimestamp(info.completedAtMs) : '';
    return tsLabel.length > 0 ? `${durLabel}，完成于 ${tsLabel}` : durLabel;
  }

  private getTurnDurationKeyTag(itemKey: string): string {
    const ver = this.turnDurationVersion;
    if (ver < 0) {
      return 'dn';
    }
    const info = this.turnDurations.get(itemKey);
    if (!info || info.durationMs < 0) {
      return 'dn';
    }
    const mode = this.revealedTimestampItemKey === itemKey ? 't' : 'd';
    return `d${Math.floor(info.durationMs / 1000)}_${mode}`;
  }

  private parseSuggestionTimestampMs(ts: string): number {
    if (ts.length === 0) {
      return 0;
    }
    const parsed = Date.parse(ts);
    return isFinite(parsed) && parsed > 0 ? parsed : 0;
  }

  private clearPromptSuggestion(): void {
    if (this.promptSuggestionCopyTimer !== -1) {
      clearTimeout(this.promptSuggestionCopyTimer);
      this.promptSuggestionCopyTimer = -1;
    }
    this.promptSuggestionText = '';
    this.promptSuggestionRowId = '';
    this.promptSuggestionAt = 0;
    this.promptSuggestionCopied = false;
  }

  private extractVisibleTimelineAndSuggestion(
    entries: Array<TimelineMessageItem>,
    agentStatus: string
  ): Array<TimelineMessageItem> {
    const visible: Array<TimelineMessageItem> = [];
    let bestText = '';
    let bestRowId = '';
    let bestAt = 0;
    for (let i = 0; i < entries.length; i++) {
      const item = entries[i];
      if (item.kind === 'prompt_suggestion') {
        const at = this.parseSuggestionTimestampMs(item.timestamp);
        const orderKey = at > 0 ? at : item.seqStart;
        if (item.status === 'ready' && item.text.length > 0) {
          if (orderKey >= bestAt) {
            bestText = item.text;
            bestRowId = item.messageId;
            bestAt = orderKey;
          }
        } else if (item.status === 'dismissed') {
          if (item.messageId === bestRowId || orderKey >= bestAt) {
            bestText = '';
            bestRowId = '';
            bestAt = orderKey;
          }
        }
        continue;
      }
      if (item.kind === 'user') {
        bestText = '';
        bestRowId = '';
      }
      visible.push(item);
    }

    const canShow = bestText.length > 0 && (agentStatus === 'idle' || agentStatus.length === 0);
    if (canShow) {
      this.promptSuggestionText = bestText;
      this.promptSuggestionRowId = bestRowId;
      this.promptSuggestionAt = bestAt;
      this.promptSuggestionCopied = false;
    } else {
      this.clearPromptSuggestion();
    }
    return visible;
  }

  private handleIncomingPromptSuggestion(item: TimelineMessageItem): void {
    const parsedTs = this.parseSuggestionTimestampMs(item.timestamp);
    const at = parsedTs > 0 ? parsedTs : Date.now();
    if (item.status === 'dismissed') {
      if (
        this.promptSuggestionRowId === item.messageId ||
        (this.promptSuggestionAt > 0 && at >= this.promptSuggestionAt)
      ) {
        this.clearPromptSuggestion();
      }
      return;
    }
    if (item.status === 'ready' && item.text.length > 0) {
      if (this.isAgentRunning() || (this.agent !== null && this.agent.status !== 'idle')) {
        return;
      }
      if (this.promptSuggestionAt > 0 && at < this.promptSuggestionAt) {
        return;
      }
      this.promptSuggestionText = item.text;
      this.promptSuggestionRowId = item.messageId;
      this.promptSuggestionAt = at;
      this.promptSuggestionCopied = false;
      this.scrollToBottom();
    }
  }

  private fillPromptSuggestion(): void {
    const text = this.promptSuggestionText.trim();
    if (text.length === 0) {
      return;
    }
    this.clearPromptSuggestion();
    this.handleInputChanged(text);
    this.showToast('已填入输入框');
  }

  private sendPromptSuggestion(): void {
    const text = this.promptSuggestionText.trim();
    if (text.length === 0 || this.isSending) {
      return;
    }
    this.clearPromptSuggestion();
    this.inputText = text;
    this.sendCurrentPrompt();
  }

  private copyPromptSuggestion(): void {
    const text = this.promptSuggestionText.trim();
    if (text.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.promptSuggestionCopied = true;
        if (this.promptSuggestionCopyTimer !== -1) {
          clearTimeout(this.promptSuggestionCopyTimer);
        }
        this.promptSuggestionCopyTimer = setTimeout(() => {
          this.promptSuggestionCopied = false;
          this.promptSuggestionCopyTimer = -1;
        }, 1500);
        this.showToast('已复制到剪贴板');
      });
    } catch (_e) {
      this.showToast('复制失败');
    }
  }

  private updateAtBottomState(): void {
    try {
      const atEnd = this.scroller.isAtEnd();
      if (atEnd !== this.isAtBottom) {
        this.isAtBottom = atEnd;
      }
    } catch (_e) {
      // ignore
    }
  }

  private scrollToBottom(force: boolean = false): void {
    if (!force && !this.isAtBottom) {
      return;
    }
    if (force) {
      this.isAtBottom = true;
    }
    setTimeout(() => {
      try {
        this.scroller.scrollEdge(Edge.Bottom);
      } catch (_e) {
        // ignore
      }
    }, 60);
  }

  private onAlwaysExpandReasoningChanged(): void {
    // 全局切换「始终展开推理过程」时清除单条与分组手动覆盖，立即生效于全部轮次过程
    this.toggledReasoningKeys = [];
    this.expandedWorkGroupKeys = [];
    this.rebuildDisplayTimeline();
  }

  private isWorkGroupExpanded(groupKey: string): boolean {
    return this.expandedWorkGroupKeys.indexOf(groupKey) >= 0;
  }

  private toggleWorkGroupExpanded(groupKey: string): void {
    this.getUIContext().animateTo({ duration: 220, curve: Curve.FastOutSlowIn }, () => {
      const idx = this.expandedWorkGroupKeys.indexOf(groupKey);
      const next: Array<string> = [];
      for (let i = 0; i < this.expandedWorkGroupKeys.length; i++) {
        if (i !== idx) {
          next.push(this.expandedWorkGroupKeys[i]);
        }
      }
      if (idx < 0) {
        next.push(groupKey);
      }
      this.expandedWorkGroupKeys = next;
    });
  }

  private isWorkGroupChildExpanded(item: TimelineMessageItem): boolean {
    if (item.kind === 'reasoning') {
      return this.isReasoningExpanded(item.key);
    }
    return this.isExpanded(item.key);
  }

  private toggleWorkGroupChildExpanded(item: TimelineMessageItem): void {
    this.getUIContext().animateTo({ duration: 180, curve: Curve.FastOutSlowIn }, () => {
      if (item.kind === 'reasoning') {
        this.toggleReasoningExpanded(item.key);
      } else {
        this.toggleExpanded(item.key);
      }
    });
  }

  private getWorkGroupChildrenStateTag(entry: TimelineDisplayEntry): string {
    if (!this.isWorkGroupExpanded(entry.key)) {
      return entry.isRunning ? 'cr' : 'c';
    }
    const parts: Array<string> = [entry.isRunning ? 'or' : 'o'];
    for (let i = 0; i < entry.items.length; i++) {
      const child = entry.items[i];
      const idx = i < entry.timelineIndices.length ? entry.timelineIndices[i] : -1;
      parts.push(`${child.key}:${this.isWorkGroupChildExpanded(child) ? 1 : 0}:${this.getTimelineItemVisualStatus(child, idx)}:${child.text.length}`);
    }
    return parts.join('|');
  }

  private getCompactWorkRowIcon(item: TimelineMessageItem): Resource {
    const canonical = resolveCanonicalToolType(item);
    if (canonical === 'thinking') {
      return $r('sys.symbol.wand_and_stars');
    }
    if (canonical === 'shell') {
      return $r('sys.symbol.bolt');
    }
    if (canonical === 'read') {
      return $r('sys.symbol.doc_text');
    }
    if (canonical === 'edit' || canonical === 'write') {
      return $r('sys.symbol.square_and_pencil');
    }
    if (canonical === 'search') {
      return $r('sys.symbol.magnifyingglass');
    }
    if (canonical === 'fetch') {
      return $r('sys.symbol.discover');
    }
    return $r('sys.symbol.wrench_and_screwdriver');
  }

  private isWorkItemFailed(item: TimelineMessageItem): boolean {
    const st = item.status.trim().toLowerCase();
    return st === 'failed' || st === 'error' || st === 'canceled';
  }

  private getCompactWorkRowIconColor(item: TimelineMessageItem): string {
    if (this.isWorkItemFailed(item)) {
      return PaseoColors.DANGER_TEXT;
    }
    const canonical = resolveCanonicalToolType(item);
    if (canonical === 'thinking') {
      return PaseoColors.INDIGO_TEXT;
    }
    if (canonical === 'edit' || canonical === 'write') {
      return PaseoColors.ACCENT_TEXT;
    }
    if (canonical === 'fetch') {
      return PaseoColors.TEAL_TEXT;
    }
    return PaseoColors.TEXT_MUTED;
  }

  private isReasoningExpanded(key: string): boolean {
    const toggled = this.toggledReasoningKeys.indexOf(key) >= 0;
    return this.alwaysExpandReasoning ? !toggled : toggled;
  }

  private toggleReasoningExpanded(key: string): void {
    const idx = this.toggledReasoningKeys.indexOf(key);
    const next: Array<string> = [];
    for (let i = 0; i < this.toggledReasoningKeys.length; i++) {
      if (i !== idx) {
        next.push(this.toggledReasoningKeys[i]);
      }
    }
    if (idx < 0) {
      next.push(key);
    }
    this.toggledReasoningKeys = next;
  }

  private getReasoningPreview(text: string): string {
    const single = text.replace(/\s+/g, ' ').trim();
    return single.length > 90 ? `${single.substring(0, 90)}…` : single;
  }

  private openChatMoreSheet(): void {
    this.renameWorkspaceDraft = (this.currentWorkspace && (this.currentWorkspace.hasExplicitTitle() || this.currentWorkspace.getDisplayName() !== '新会话'))
      ? this.currentWorkspace.getDisplayName()
      : '';
    this.renameAgentDraft = this.agent ? this.agent.title.trim() : '';
    this.isRenamingWorkspace = false;
    this.isRenamingAgent = false;
    this.openBottomSheet('chat_more');
  }

  private submitRenameCurrentWorkspace(clearTitle: boolean = false): void {
    if (!this.currentWorkspace || this.isRenamingWorkspace) {
      return;
    }
    const nextTitle = clearTitle ? '' : this.renameWorkspaceDraft.trim();
    if (!clearTitle && nextTitle.length === 0) {
      this.showToast('请输入会话名称');
      return;
    }
    this.isRenamingWorkspace = true;
    this.client.renameWorkspace(this.currentWorkspace.id, nextTitle)
      .then(() => {
        this.isRenamingWorkspace = false;
        this.refreshWorkspaceAndSiblings();
        this.renameWorkspaceDraft = (this.currentWorkspace && (this.currentWorkspace.hasExplicitTitle() || this.currentWorkspace.getDisplayName() !== '新会话'))
          ? this.currentWorkspace.getDisplayName()
          : '';
        this.showToast(clearTitle ? '已恢复自动命名' : '会话已重命名');
      })
      .catch((err: Error) => {
        this.isRenamingWorkspace = false;
        this.showToast(`重命名会话失败：${err.message}`);
      });
  }

  private submitRenameCurrentAgent(): void {
    if (!this.agent || this.isRenamingAgent) {
      return;
    }
    const nextName = this.renameAgentDraft.trim();
    if (nextName.length === 0) {
      this.showToast('请输入名称');
      return;
    }
    this.isRenamingAgent = true;
    this.client.renameAgent(this.agent.id, nextName)
      .then(() => {
        this.isRenamingAgent = false;
        const latestAgent = this.client.getCachedAgentById(this.currentAgentId);
        if (latestAgent) {
          this.agent = latestAgent;
        }
        this.refreshWorkspaceAndSiblings();
        this.showToast(this.currentWorkspace ? '当前标签已重命名' : '会话已重命名');
      })
      .catch((err: Error) => {
        this.isRenamingAgent = false;
        this.showToast(`重命名失败：${err.message}`);
      });
  }

  private clearClosedTabUndoTimer(): void {
    if (this.closedTabUndoTimer !== -1) {
      clearTimeout(this.closedTabUndoTimer);
      this.closedTabUndoTimer = -1;
    }
  }

  private dismissClosedTabUndo(): void {
    this.clearClosedTabUndoTimer();
    this.closedTabUndoAgentId = '';
    this.closedTabUndoTitle = '';
  }

  private showClosedTabUndoBar(agentId: string, title: string): void {
    this.clearClosedTabUndoTimer();
    this.closedTabUndoAgentId = agentId;
    this.closedTabUndoTitle = title;
    this.closedTabUndoTimer = setTimeout(() => {
      this.dismissClosedTabUndo();
    }, 7000);
  }

  private getAgentCloseLabel(target: AgentSummary): string {
    const t = target.title.trim();
    if (t.length > 0) {
      return t;
    }
    let idx = -1;
    for (let i = 0; i < this.siblingAgents.length; i++) {
      if (this.siblingAgents[i].id === target.id) {
        idx = i;
        break;
      }
    }
    if (idx >= 0) {
      return this.getTabLabel(target, idx);
    }
    if (target.provider.length > 0) {
      return target.provider;
    }
    return '未命名标签';
  }

  private requestCloseTab(target: AgentSummary | null): void {
    if (!target || target.id.length === 0) {
      return;
    }
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.closingAgentId.length > 0) {
      return;
    }
    const isRunning = target.status === 'running' ||
      target.status === 'initializing' ||
      (target.id === this.currentAgentId && this.isAgentRunning());
    if (isRunning) {
      const label = this.getAgentCloseLabel(target);
      try {
        this.getUIContext().showAlertDialog({
          title: '关闭运行中的标签？',
          message: `「${label}」正在运行中，关闭将归档该标签并停止当前任务。`,
          autoCancel: true,
          primaryButton: {
            value: '取消',
            fontColor: PaseoColors.TEXT_SECONDARY,
            action: () => {}
          },
          secondaryButton: {
            value: '关闭标签',
            fontColor: PaseoColors.DANGER,
            action: () => {
              this.performCloseTab(target);
            }
          }
        });
      } catch (_e) {
        this.performCloseTab(target);
      }
      return;
    }
    this.performCloseTab(target);
  }

  private performCloseTab(target: AgentSummary): void {
    const targetId = target.id;
    if (targetId.length === 0 || this.closingAgentId.length > 0) {
      return;
    }
    const targetLabel = this.getAgentCloseLabel(target);
    const wasActive = targetId === this.currentAgentId;
    let nextTabId = '';
    if (wasActive) {
      let currentIdx = -1;
      const remaining: Array<AgentSummary> = [];
      for (let i = 0; i < this.siblingAgents.length; i++) {
        if (this.siblingAgents[i].id === targetId) {
          currentIdx = i;
        } else {
          remaining.push(this.siblingAgents[i]);
        }
      }
      if (remaining.length > 0) {
        const pickIdx = currentIdx >= 0 ? Math.min(currentIdx, remaining.length - 1) : 0;
        nextTabId = remaining[pickIdx].id;
      }
    }

    this.closingAgentId = targetId;
    this.client.archiveAgent(targetId)
      .then(() => {
        this.closingAgentId = '';
        this.refreshWorkspaceAndSiblings();
        if (wasActive) {
          if (nextTabId.length > 0) {
            this.switchToAgentId(nextTabId);
            if (this.client.isUnarchiveAgentSupported()) {
              this.showClosedTabUndoBar(targetId, targetLabel);
            } else {
              this.showToast(`已关闭标签「${targetLabel}」`);
            }
          } else {
            this.closeBottomSheet();
            this.showToast(`已关闭标签「${targetLabel}」`);
            this.pathStack.pop();
          }
        } else {
          if (this.client.isUnarchiveAgentSupported()) {
            this.showClosedTabUndoBar(targetId, targetLabel);
          } else {
            this.showToast(`已关闭标签「${targetLabel}」`);
          }
        }
      })
      .catch((err: Error) => {
        this.closingAgentId = '';
        this.showToast(`关闭标签失败：${err.message}`);
      });
  }

  private undoLastClosedTab(): void {
    const agentId = this.closedTabUndoAgentId;
    if (agentId.length === 0 || this.isUndoingCloseTab) {
      return;
    }
    this.dismissClosedTabUndo();
    this.isUndoingCloseTab = true;
    this.client.unarchiveAgent(agentId)
      .then(() => {
        this.isUndoingCloseTab = false;
        this.refreshWorkspaceAndSiblings();
        this.switchToAgentId(agentId);
        this.showToast('已恢复关闭的标签');
      })
      .catch((err: Error) => {
        this.isUndoingCloseTab = false;
        this.showToast(`恢复标签失败：${err.message}`);
      });
  }

  private isExpanded(key: string): boolean {
    return this.expandedKeys.indexOf(key) >= 0;
  }

  private toggleExpanded(key: string): void {
    const idx = this.expandedKeys.indexOf(key);
    const next: Array<string> = [];
    for (let i = 0; i < this.expandedKeys.length; i++) {
      if (i !== idx) {
        next.push(this.expandedKeys[i]);
      }
    }
    if (idx < 0) {
      next.push(key);
    }
    this.expandedKeys = next;
  }

  private getEffectiveWorkspaceCwd(): string {
    if (this.agent && this.agent.cwd.trim().length > 0) {
      return this.agent.cwd.trim();
    }
    if (this.currentWorkspace && this.currentWorkspace.workspaceDirectory.trim().length > 0) {
      return this.currentWorkspace.workspaceDirectory.trim();
    }
    return '';
  }

  private loadAgentCommands(force: boolean = false): void {
    if (this.currentAgentId.length === 0 || this.connStatus !== 'connected') {
      return;
    }
    if (this.isLoadingCommands || (!force && this.availableCommands.length > 0)) {
      return;
    }
    this.isLoadingCommands = true;
    const provider = this.agent ? this.agent.provider : '';
    const cwd = this.getEffectiveWorkspaceCwd();
    const model = this.agent ? this.agent.model : '';
    const modeId = this.agent ? this.agent.currentModeId : '';
    const targetId = this.currentAgentId;

    this.client.fetchAgentCommands(targetId, provider, cwd, model, modeId)
      .then((list: Array<AgentSlashCommandItem>) => {
        if (targetId !== this.currentAgentId) {
          return;
        }
        this.availableCommands = list;
        this.isLoadingCommands = false;
      })
      .catch((err: Error) => {
        if (targetId === this.currentAgentId) {
          this.isLoadingCommands = false;
        }
        hilog.warn(DOMAIN, TAG, 'loadAgentCommands warning: %{public}s', err.message);
      });
  }

  private closeComposerPopup(): void {
    this.composerPopupMode = '';
    this.composerQuery = '';
    this.botSearchQuery = '';
    this.botSearchError = '';
    this.activeTokenStart = -1;
    if (this.fileSearchTimer !== -1) {
      clearTimeout(this.fileSearchTimer);
      this.fileSearchTimer = -1;
    }
    if (this.botSearchTimer !== -1) {
      clearTimeout(this.botSearchTimer);
      this.botSearchTimer = -1;
    }
  }

  private isComposerWhitespace(ch: string): boolean {
    return ch === ' ' || ch === '\n' || ch === '\t' || ch === '\r' || ch === '\u3000';
  }

  private isSlashChar(ch: string): boolean {
    return ch === '/' || ch === '／';
  }

  private isAsciiPathPrefixChar(ch: string): boolean {
    const code = ch.charCodeAt(0);
    const isDigit = code >= 48 && code <= 57;
    const isUpper = code >= 65 && code <= 90;
    const isLower = code >= 97 && code <= 122;
    return isDigit || isUpper || isLower ||
      ch === '.' || ch === '_' || ch === ':' || ch === '/' || ch === '\\' || ch === '~' || ch === '-';
  }

  private resolveSlashPopupMode(): string {
    if (this.composerPopupMode === 'commands') {
      if (this.getCommandCount() === 0 && this.availableCommands.length > 0) {
        return 'slash_all';
      }
      return 'commands';
    }
    if (this.composerPopupMode === 'skills') {
      if (this.getSkillCount() === 0 && this.availableCommands.length > 0) {
        return 'slash_all';
      }
      return 'skills';
    }
    return 'slash_all';
  }

  private handleInputChanged(val: string): void {
    this.inputText = val;
    if (val.length === 0) {
      this.closeComposerPopup();
      return;
    }
    // 查找末尾未以空白结束的当前输入词元（支持 @file 与行首/文末 /指令）
    let tokenStart = val.length;
    for (let i = val.length - 1; i >= 0; i--) {
      if (this.isComposerWhitespace(val.charAt(i))) {
        break;
      }
      tokenStart = i;
    }
    if (tokenStart >= val.length) {
      this.closeComposerPopup();
      return;
    }
    const token = val.substring(tokenStart);
    if (token.startsWith('@')) {
      this.activeTokenStart = tokenStart;
      this.composerPopupMode = 'files';
      const query = token.substring(1);
      this.composerQuery = query;
      this.scheduleFileSearch(query);
      return;
    }
    if (this.isSlashChar(token.charAt(0))) {
      this.activeTokenStart = tokenStart;
      this.composerQuery = token.substring(1);
      this.composerPopupMode = this.resolveSlashPopupMode();
      if (this.availableCommands.length === 0 && !this.isLoadingCommands) {
        this.loadAgentCommands(true);
      }
      return;
    }
    // 兼容中文等无空格场景（如「记得要符合ios的风格/」或「，/plan」），同时排除 URL 与文件路径
    for (let i = val.length - 1; i > tokenStart; i--) {
      if (this.isSlashChar(val.charAt(i))) {
        const prevCh = val.charAt(i - 1);
        if (!this.isAsciiPathPrefixChar(prevCh)) {
          this.activeTokenStart = i;
          this.composerQuery = val.substring(i + 1);
          this.composerPopupMode = this.resolveSlashPopupMode();
          if (this.availableCommands.length === 0 && !this.isLoadingCommands) {
            this.loadAgentCommands(true);
          }
          return;
        }
        break;
      }
    }
    this.closeComposerPopup();
  }

  private scheduleFileSearch(query: string): void {
    if (this.fileSearchTimer !== -1) {
      clearTimeout(this.fileSearchTimer);
      this.fileSearchTimer = -1;
    }
    const cwd = this.getEffectiveWorkspaceCwd();
    if (cwd.length === 0) {
      this.fileSuggestions = [];
      this.isSearchingFiles = false;
      return;
    }
    this.isSearchingFiles = true;
    const seq = ++this.fileSearchSeq;
    this.fileSearchTimer = setTimeout(() => {
      this.fileSearchTimer = -1;
      this.client.searchWorkspaceFiles(cwd, query, 30)
        .then((items: Array<WorkspaceFileSuggestion>) => {
          if (seq !== this.fileSearchSeq) {
            return;
          }
          this.fileSuggestions = items;
          this.isSearchingFiles = false;
        })
        .catch((err: Error) => {
          if (seq === this.fileSearchSeq) {
            this.isSearchingFiles = false;
            this.fileSuggestions = [];
          }
          hilog.warn(DOMAIN, TAG, 'searchWorkspaceFiles warning: %{public}s', err.message);
        });
    }, query.length === 0 ? 30 : 140);
  }

  private triggerQuickPopup(mode: string): void {
    const isSlashMode = mode === 'slash_all' || mode === 'commands' || mode === 'skills';
    const isCurrentSlash =
      this.composerPopupMode === 'slash_all' ||
      this.composerPopupMode === 'commands' ||
      this.composerPopupMode === 'skills';
    if (this.composerPopupMode === mode || (mode === 'slash_all' && isCurrentSlash)) {
      this.closeComposerPopup();
      return;
    }
    this.showAttachMenu = false;
    if (mode === 'files') {
      const trimmedEnd = this.inputText;
      if (this.activeTokenStart < 0 || !trimmedEnd.substring(this.activeTokenStart).startsWith('@')) {
        const needsSpace = trimmedEnd.length > 0 && !this.isComposerWhitespace(trimmedEnd.charAt(trimmedEnd.length - 1));
        const prefix = needsSpace ? `${trimmedEnd} @` : `${trimmedEnd}@`;
        this.activeTokenStart = prefix.length - 1;
        this.inputText = prefix;
      }
      this.composerPopupMode = 'files';
      this.composerQuery = '';
      this.scheduleFileSearch('');
      return;
    }
    if (isSlashMode) {
      const cur = this.inputText;
      const hasActiveSlash = this.activeTokenStart >= 0 &&
        this.activeTokenStart < cur.length &&
        this.isSlashChar(cur.charAt(this.activeTokenStart));
      if (!hasActiveSlash) {
        const needsSpace = cur.length > 0 && !this.isComposerWhitespace(cur.charAt(cur.length - 1));
        const nextText = needsSpace ? `${cur} /` : `${cur}/`;
        this.activeTokenStart = nextText.length - 1;
        this.inputText = nextText;
      }
      this.composerPopupMode = mode;
      this.composerQuery = '';
      if (this.availableCommands.length === 0 && !this.isLoadingCommands) {
        this.loadAgentCommands(true);
      }
    }
  }

  private formatAtMentionPath(rawPath: string): string {
    const clean = rawPath.replace(/\\/g, '/');
    return clean.indexOf(' ') >= 0 ? `@"${clean}" ` : `@${clean} `;
  }

  private selectFileSuggestion(entry: WorkspaceFileSuggestion): void {
    const insertion = this.formatAtMentionPath(entry.path);
    if (this.activeTokenStart >= 0 && this.activeTokenStart <= this.inputText.length) {
      const before = this.inputText.substring(0, this.activeTokenStart);
      this.inputText = `${before}${insertion}`;
    } else {
      const needsSpace = this.inputText.length > 0 && !this.inputText.endsWith(' ') && !this.inputText.endsWith('\n');
      this.inputText = `${this.inputText}${needsSpace ? ' ' : ''}${insertion}`;
    }
    this.closeComposerPopup();
  }

  private drillIntoDirectory(entry: WorkspaceFileSuggestion): void {
    const cleanDir = entry.path.replace(/\\/g, '/').replace(/\/+$/, '');
    const nextToken = `@${cleanDir}/`;
    if (this.activeTokenStart >= 0 && this.activeTokenStart <= this.inputText.length) {
      const before = this.inputText.substring(0, this.activeTokenStart);
      this.inputText = `${before}${nextToken}`;
    } else {
      const needsSpace = this.inputText.length > 0 && !this.inputText.endsWith(' ') && !this.inputText.endsWith('\n');
      const prefix = `${this.inputText}${needsSpace ? ' ' : ''}`;
      this.activeTokenStart = prefix.length;
      this.inputText = `${prefix}${nextToken}`;
    }
    this.composerPopupMode = 'files';
    this.composerQuery = `${cleanDir}/`;
    this.scheduleFileSearch(`${cleanDir}/`);
  }

  private selectCommandSuggestion(cmd: AgentSlashCommandItem): void {
    const insertion = `/${cmd.name} `;
    if (this.activeTokenStart >= 0 && this.activeTokenStart <= this.inputText.length) {
      const before = this.inputText.substring(0, this.activeTokenStart);
      const needsSpace = before.length > 0 && !this.isComposerWhitespace(before.charAt(before.length - 1));
      this.inputText = `${before}${needsSpace ? ' ' : ''}${insertion}`;
    } else {
      const needsSpace = this.inputText.length > 0 && !this.isComposerWhitespace(this.inputText.charAt(this.inputText.length - 1));
      this.inputText = `${this.inputText}${needsSpace ? ' ' : ''}${insertion}`;
    }
    this.closeComposerPopup();
  }

  private getCommandCount(): number {
    let n = 0;
    for (let i = 0; i < this.availableCommands.length; i++) {
      if (!this.availableCommands[i].isSkill()) {
        n += 1;
      }
    }
    return n;
  }

  private getSkillCount(): number {
    let n = 0;
    for (let i = 0; i < this.availableCommands.length; i++) {
      if (this.availableCommands[i].isSkill()) {
        n += 1;
      }
    }
    return n;
  }

  private getFilteredCommands(): Array<AgentSlashCommandItem> {
    const q = this.composerQuery.trim().toLowerCase();
    const out: Array<AgentSlashCommandItem> = [];
    for (let i = 0; i < this.availableCommands.length; i++) {
      const item = this.availableCommands[i];
      if (this.composerPopupMode === 'commands' && item.isSkill()) {
        continue;
      }
      if (this.composerPopupMode === 'skills' && !item.isSkill()) {
        continue;
      }
      if (q.length > 0) {
        const hay = `${item.name} ${item.description} ${item.argumentHint}`.toLowerCase();
        if (hay.indexOf(q) < 0) {
          continue;
        }
      }
      out.push(item);
    }
    return out;
  }

  private async pickImages(): Promise<void> {
    this.showAttachMenu = false;
    const picked = await FilePickerService.pickImagesAsAttachments(4);
    if (picked.length === 0) {
      return;
    }
    const next: Array<PendingComposerAttachment> = [];
    for (let i = 0; i < this.pendingAttachments.length; i++) {
      next.push(this.pendingAttachments[i]);
    }
    for (let i = 0; i < picked.length; i++) {
      next.push(picked[i]);
    }
    this.pendingAttachments = next;
  }

  private async pickDocuments(): Promise<void> {
    this.showAttachMenu = false;
    if (!this.abilityContext) {
      return;
    }
    const picked = await FilePickerService.pickDocumentsAsAttachments(this.abilityContext, 4);
    if (picked.length === 0) {
      return;
    }
    const next: Array<PendingComposerAttachment> = [];
    for (let i = 0; i < this.pendingAttachments.length; i++) {
      next.push(this.pendingAttachments[i]);
    }
    for (let i = 0; i < picked.length; i++) {
      next.push(picked[i]);
    }
    this.pendingAttachments = next;
  }

  private openBotDelegationPicker(): void {
    this.showAttachMenu = false;
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.currentAgentId.length === 0) {
      this.showToast('请先打开已有会话再委派');
      return;
    }
    this.composerPopupMode = 'bots';
    this.composerQuery = '';
    this.activeTokenStart = -1;
    this.botSearchQuery = '';
    this.botSearchError = '';
    this.loadBotDelegationTargets('');
  }

  private onBotSearchQueryChanged(query: string): void {
    this.botSearchQuery = query;
    if (this.botSearchTimer !== -1) {
      clearTimeout(this.botSearchTimer);
      this.botSearchTimer = -1;
    }
    this.botSearchTimer = setTimeout(() => {
      this.botSearchTimer = -1;
      if (this.composerPopupMode === 'bots') {
        this.loadBotDelegationTargets(this.botSearchQuery);
      }
    }, 180);
  }

  private loadBotDelegationTargets(query: string): void {
    const seq = ++this.botSearchSeq;
    this.isSearchingBots = true;
    this.botSearchError = '';
    this.client.searchBotDelegationTargets(query.trim())
      .then((items: Array<BotDelegationTarget>) => {
        if (seq !== this.botSearchSeq) {
          return;
        }
        this.botDelegationTargets = items;
        this.isSearchingBots = false;
      })
      .catch((err: Error) => {
        if (seq !== this.botSearchSeq) {
          return;
        }
        this.botDelegationTargets = [];
        this.isSearchingBots = false;
        const msg = err.message;
        if (
          msg.indexOf('not installed') >= 0 ||
          msg.indexOf('not found') >= 0 ||
          msg.indexOf('UNKNOWN_PLUGIN') >= 0 ||
          msg.indexOf('disabled') >= 0
        ) {
          this.botSearchError = '当前主机未启用 Paseo Bots 插件';
        } else {
          this.botSearchError = msg.length > 0 ? msg : '获取 Bot 列表失败';
        }
      });
  }

  private getSelectedBotDelegationId(): string {
    for (let i = 0; i < this.pendingAttachments.length; i++) {
      if (this.pendingAttachments[i].isBotDelegation()) {
        return this.pendingAttachments[i].botId;
      }
    }
    return '';
  }

  private selectBotDelegationTarget(target: BotDelegationTarget): void {
    if (this.currentAgentId.length === 0) {
      this.showToast('请先打开已有会话再委派');
      return;
    }
    const ownerBotId = this.agent ? this.agent.getOwnerBotId() : '';
    if (ownerBotId.length > 0 && ownerBotId === target.id) {
      this.showToast('请选择其他 Bot');
      return;
    }
    const wasSelected = this.getSelectedBotDelegationId() === target.id;
    const next: Array<PendingComposerAttachment> = [];
    for (let i = 0; i < this.pendingAttachments.length; i++) {
      if (!this.pendingAttachments[i].isBotDelegation()) {
        next.push(this.pendingAttachments[i]);
      }
    }
    if (!wasSelected) {
      next.push(PendingComposerAttachment.createBotDelegation(target));
      this.client.setBotDelegationSelection(this.currentAgentId, target.id, target.botName)
        .catch(() => {
          // 发送消息时会再次重试写入委派元数据
        });
    }
    this.pendingAttachments = next;
    this.closeComposerPopup();
  }

  private removeAttachment(id: string): void {
    const next: Array<PendingComposerAttachment> = [];
    for (let i = 0; i < this.pendingAttachments.length; i++) {
      if (this.pendingAttachments[i].id !== id) {
        next.push(this.pendingAttachments[i]);
      }
    }
    this.pendingAttachments = next;
  }

  private sendCurrentPrompt(): void {
    const trimmed = this.inputText.trim();
    const hasFiles = this.pendingAttachments.length > 0;
    if ((trimmed.length === 0 && !hasFiles) || this.isSending) {
      return;
    }
    let hasOnlyBotDelegation = hasFiles;
    for (let i = 0; i < this.pendingAttachments.length; i++) {
      if (!this.pendingAttachments[i].isBotDelegation()) {
        hasOnlyBotDelegation = false;
        break;
      }
    }
    if (trimmed.length === 0 && hasOnlyBotDelegation) {
      this.showToast('请输入要委派给 Bot 的任务内容');
      return;
    }
    if (this.currentAgentId.length === 0 && this.pendingCreationTaskId.length > 0 && this.creationPhase === 'failed') {
      this.showToast('会话创建失败，请先点击「重试创建」');
      return;
    }
    this.isSending = true;
    this.clearPromptSuggestion();
    const hasForkCtx = this.hasPendingForkAttachment();
    const promptToSend = trimmed.length > 0
      ? trimmed
      : (hasForkCtx ? '基于以上对话上下文继续。' : '请查看我附带的图片/文件。');
    const filesToSend: Array<PendingComposerAttachment> = [];
    for (let i = 0; i < this.pendingAttachments.length; i++) {
      filesToSend.push(this.pendingAttachments[i]);
    }
    this.inputText = '';
    this.pendingAttachments = [];
    this.showAttachMenu = false;
    this.closeComposerPopup();

    const optimisticImages: Array<TimelineImageItem> = [];
    const delegatedBotLabels: Array<string> = [];
    let normalFileCount = 0;
    for (let i = 0; i < filesToSend.length; i++) {
      const f = filesToSend[i];
      if (f.isForkContext()) {
        continue;
      }
      if (f.isBotDelegation()) {
        delegatedBotLabels.push(f.fileName);
        continue;
      }
      normalFileCount += 1;
      if (f.isImage) {
        optimisticImages.push(new TimelineImageItem(
          f.id,
          f.fileName,
          f.mimeType,
          f.size,
          '',
          f.uri
        ));
      }
    }
    const subParts: Array<string> = [];
    if (delegatedBotLabels.length > 0) {
      subParts.push(`委派给 ${delegatedBotLabels.join('、')}`);
    }
    if (hasForkCtx) {
      subParts.push('附带分叉上下文');
    }
    if (normalFileCount > 0) {
      subParts.push(`附带 ${normalFileCount} 个文件/图片`);
    }
    const subtitle = subParts.join(' · ');
    const optimisticKey = `opt_u_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
    const next = this.copyTimeline();
    next.push(new TimelineMessageItem(
      optimisticKey,
      0,
      0,
      'user',
      promptToSend,
      '你',
      subtitle,
      '',
      '',
      '',
      new Date().toISOString(),
      optimisticImages
    ));
    this.timeline = next;
    this.scrollToBottom(true);

    // 若会话仍在后台初始化，先暂存待发消息，Agent 就绪后自动发出
    if (this.currentAgentId.length === 0 && this.pendingCreationTaskId.length > 0) {
      this.queuedPromptText = this.queuedPromptText.length > 0
        ? `${this.queuedPromptText}\n${promptToSend}`
        : promptToSend;
      for (let i = 0; i < filesToSend.length; i++) {
        this.queuedAttachments.push(filesToSend[i]);
      }
      this.queuedOptimisticKeys.push(optimisticKey);
      this.isSending = false;
      this.showToast('已排队，会话就绪后将自动发送');
      return;
    }

    this.clearCurrentAgentAttentionIfNeeded();
    this.client.sendAgentMessage(this.currentAgentId, promptToSend, filesToSend)
      .then(() => {
        this.isSending = false;
      })
      .catch((err: Error) => {
        this.isSending = false;
        this.removeOptimisticTimelineItems([optimisticKey]);
        this.inputText = trimmed;
        this.pendingAttachments = filesToSend;
        this.showToast(`发送失败：${err.message}`);
      });
  }

  private stopCurrentRun(): void {
    const teamBot = this.linkedBot !== null && this.linkedBot.isTeam ? this.linkedBot : null;
    if (teamBot) {
      this.client.stopTeamSession(this.currentAgentId, teamBot.hostId)
        .then(() => {
          this.showToast('已发送停止指令');
        })
        .catch(() => {
          this.client.cancelAgent(this.currentAgentId)
            .then(() => {
              this.showToast('已发送停止指令');
            })
            .catch((err: Error) => {
              this.showToast(`停止失败：${err.message}`);
            });
        });
      return;
    }
    this.client.cancelAgent(this.currentAgentId)
      .then(() => {
        this.showToast('已发送停止指令');
      })
      .catch((err: Error) => {
        this.showToast(`停止失败：${err.message}`);
      });
  }

  private submitPermission(req: PermissionRequestItem, behavior: 'allow' | 'deny', actionId: string = ''): void {
    try {
      this.client.respondToPermission(this.currentAgentId, req.id, behavior, actionId);
      this.removePermission(req.id);
      this.showToast(behavior === 'allow' ? '已允许执行' : '已拒绝执行');
    } catch (e) {
      const msg = e instanceof Error ? e.message : '提交审批失败';
      this.showToast(msg);
    }
  }

  private getEffectiveModes(): Array<AgentModeItem> {
    if (this.agent && this.agent.availableModes.length > 0) {
      return this.agent.availableModes;
    }
    const provId = this.agent ? this.agent.provider : '';
    for (let i = 0; i < this.providers.length; i++) {
      if (this.providers[i].provider === provId && this.providers[i].modes.length > 0) {
        return this.providers[i].modes;
      }
    }
    return [];
  }

  private getCurrentAgentModelInfo(): ProviderModelInfo | null {
    if (!this.agent) {
      return null;
    }
    for (let i = 0; i < this.providers.length; i++) {
      const prov = this.providers[i];
      if (prov.provider !== this.agent.provider) {
        continue;
      }
      if (this.agent.runtimeModelId.length > 0) {
        const byRuntime = prov.findModel(this.agent.runtimeModelId);
        if (byRuntime) {
          return byRuntime;
        }
      }
      if (this.agent.model.length > 0) {
        const byModel = prov.findModel(this.agent.model);
        if (byModel) {
          return byModel;
        }
      }
      return prov.findModel('');
    }
    return null;
  }

  private getEffectiveThinkingOptions(): Array<ThinkingOptionItem> {
    if (!this.agent) {
      return [];
    }
    return this.agent.getEffectiveThinkingOptions(this.getCurrentAgentModelInfo());
  }

  private getResolvedThinkingOptionIdForCurrentAgent(): string {
    if (!this.agent) {
      return '';
    }
    return this.agent.getResolvedThinkingOptionId(this.getCurrentAgentModelInfo());
  }

  private getCurrentThinkingLabel(): string {
    const resolvedId = this.getResolvedThinkingOptionIdForCurrentAgent();
    const opts = this.getEffectiveThinkingOptions();
    for (let i = 0; i < opts.length; i++) {
      if (opts[i].id === resolvedId) {
        return opts[i].getFriendlyLabel();
      }
    }
    if (resolvedId.length > 0) {
      return formatThinkingOptionIdLabel(resolvedId);
    }
    return '默认';
  }

  private isCurrentThinkingEnabled(): boolean {
    const resolvedId = this.getResolvedThinkingOptionIdForCurrentAgent();
    if (resolvedId.length === 0) {
      return false;
    }
    const low = resolvedId.trim().replace(/[\s_-]+/g, '').toLowerCase();
    return low !== 'off' && low !== 'none' && low !== 'disabled';
  }

  private hasThinkingControls(): boolean {
    return this.getEffectiveThinkingOptions().length > 0;
  }

  private getCurrentAgentControls(): Array<AgentOptionControlItem> {
    return this.agent ? this.agent.controls : [];
  }

  private getAutoAcceptControl(): AgentOptionControlItem | null {
    return this.agent ? this.agent.getControlByKey('auto_accept') : null;
  }

  private getActiveOptionSelectControl(): AgentOptionControlItem | null {
    if (!this.agent || this.activeOptionSelectKey.length === 0) {
      return null;
    }
    return this.agent.getControlByKey(this.activeOptionSelectKey);
  }

  private applyThinkingOptionChange(option: ThinkingOptionItem): void {
    if (!this.agent || this.isSwitchingThinking) {
      return;
    }
    this.isSwitchingThinking = true;
    this.client.setAgentThinkingOption(this.currentAgentId, option.id, this.agent.provider)
      .then((notice: string) => {
        this.isSwitchingThinking = false;
        this.closeBottomSheet();
        if (this.agent) {
          const nextAgent = this.agent.clone();
          nextAgent.thinkingOptionId = option.id;
          nextAgent.effectiveThinkingOptionId = option.id;
          nextAgent.runtimeThinkingOptionId = option.id;
          this.agent = nextAgent;
        }
        this.showToast(notice.length > 0 ? notice : `思考模式已切换为：${option.getFriendlyLabel()}`);
      })
      .catch((err: Error) => {
        this.isSwitchingThinking = false;
        this.showToast(`切换思考模式失败：${err.message}`);
      });
  }

  private toggleAgentOptionControl(ctrl: AgentOptionControlItem, explicitNext?: boolean): void {
    if (!this.agent || !ctrl.isToggle() || this.updatingOptionKey.length > 0) {
      return;
    }
    const nextVal = explicitNext !== undefined ? explicitNext : !ctrl.getEffectiveBool();
    this.updatingOptionKey = ctrl.key;
    this.client.setAgentOptionToggle(this.currentAgentId, ctrl.key, nextVal, this.agent.provider)
      .then((notice: string) => {
        this.updatingOptionKey = '';
        if (this.agent) {
          const nextAgent = this.agent.clone();
          const target = nextAgent.getControlByKey(ctrl.key);
          if (target) {
            target.boolValue = nextVal;
            target.hasExplicitValue = true;
          }
          this.agent = nextAgent;
        }
        if (notice.length > 0) {
          this.showToast(notice);
        } else if (ctrl.isAutoAccept()) {
          this.showToast(nextVal ? '已开启自动批准权限 (Auto accept)' : '已关闭自动批准权限');
        } else {
          this.showToast(`${ctrl.getFriendlyLabel()}已${nextVal ? '开启' : '关闭'}`);
        }
      })
      .catch((err: Error) => {
        this.updatingOptionKey = '';
        this.showToast(`更新${ctrl.getFriendlyLabel()}失败：${err.message}`);
      });
  }

  private applyAgentOptionSelectChoice(ctrl: AgentOptionControlItem, choice: AgentOptionChoiceItem): void {
    if (!this.agent || !ctrl.isSelect() || this.updatingOptionKey.length > 0) {
      return;
    }
    this.updatingOptionKey = ctrl.key;
    this.client.setAgentOptionSelect(this.currentAgentId, ctrl.key, choice.value, this.agent.provider)
      .then((notice: string) => {
        this.updatingOptionKey = '';
        this.closeBottomSheet();
        if (this.agent) {
          const nextAgent = this.agent.clone();
          const target = nextAgent.getControlByKey(ctrl.key);
          if (target) {
            target.strValue = choice.value;
            target.hasExplicitValue = true;
          }
          this.agent = nextAgent;
        }
        this.showToast(notice.length > 0 ? notice : `${ctrl.getFriendlyLabel()}已切换为：${choice.label}`);
      })
      .catch((err: Error) => {
        this.updatingOptionKey = '';
        this.showToast(`切换${ctrl.getFriendlyLabel()}失败：${err.message}`);
      });
  }

  private getOptionChipBg(ctrl: AgentOptionControlItem): string {
    if (!ctrl.isActiveHighlight()) {
      return PaseoColors.BG_SURFACE;
    }
    if (ctrl.isAutoAccept()) {
      return PaseoColors.SUCCESS_BG;
    }
    if (ctrl.key === 'fast_mode' || ctrl.key === 'speed') {
      return PaseoColors.WARNING_BG;
    }
    if (ctrl.key === 'ultracode') {
      return PaseoColors.INDIGO_BG;
    }
    return PaseoColors.ACCENT_SOFT;
  }

  private getOptionChipBorder(ctrl: AgentOptionControlItem): string {
    if (!ctrl.isActiveHighlight()) {
      return PaseoColors.BORDER_SUBTLE;
    }
    if (ctrl.isAutoAccept()) {
      return PaseoColors.SUCCESS_BORDER;
    }
    if (ctrl.key === 'fast_mode' || ctrl.key === 'speed') {
      return PaseoColors.WARNING_BORDER;
    }
    if (ctrl.key === 'ultracode') {
      return PaseoColors.INDIGO_BORDER;
    }
    return PaseoColors.ACCENT_BORDER;
  }

  private getOptionChipText(ctrl: AgentOptionControlItem): string {
    if (!ctrl.isActiveHighlight()) {
      return PaseoColors.TEXT_SECONDARY;
    }
    if (ctrl.isAutoAccept()) {
      return PaseoColors.SUCCESS_TEXT;
    }
    if (ctrl.key === 'fast_mode' || ctrl.key === 'speed') {
      return PaseoColors.WARNING_TEXT;
    }
    if (ctrl.key === 'ultracode') {
      return PaseoColors.INDIGO_TEXT;
    }
    return PaseoColors.ACCENT_TEXT;
  }

  private applyModeChange(mode: AgentModeItem): void {
    if (!this.agent || this.isSwitchingMode) {
      return;
    }
    this.isSwitchingMode = true;
    this.client.setAgentMode(this.currentAgentId, mode.id, this.agent.provider)
      .then(() => {
        this.isSwitchingMode = false;
        this.closeBottomSheet();
        if (this.agent) {
          const nextAgent = this.agent.clone();
          nextAgent.currentModeId = mode.id;
          this.agent = nextAgent;
        }
        this.showToast(`权限已切换为：${mode.getFriendlyLabel()}`);
      })
      .catch((err: Error) => {
        this.isSwitchingMode = false;
        this.showToast(`切换失败：${err.message}`);
      });
  }

  private getModelsForSelectedProvider(): Array<ProviderModelInfo> {
    const pid = this.selectedProviderId.length > 0
      ? this.selectedProviderId
      : (this.agent ? this.agent.provider : '');
    for (let i = 0; i < this.providers.length; i++) {
      if (this.providers[i].provider === pid) {
        return this.providers[i].models;
      }
    }
    return [];
  }

  private applyProviderOrModelSwitch(providerId: string, modelId: string): void {
    if (!this.agent || this.isSwitchingProvider) {
      return;
    }
    this.isSwitchingProvider = true;
    const isSameProvider = providerId === this.agent.provider;
    if (isSameProvider) {
      this.client.setAgentModel(this.currentAgentId, modelId, providerId)
        .then(() => {
          this.isSwitchingProvider = false;
          this.closeBottomSheet();
          if (this.agent) {
            const nextAgent = this.agent.clone();
            nextAgent.model = modelId;
            nextAgent.runtimeModelId = modelId;
            this.agent = nextAgent;
          }
          this.showToast(`模型已切换为：${modelId}`);
        })
        .catch((err: Error) => {
          this.isSwitchingProvider = false;
          this.showToast(`切换模型失败：${err.message}`);
        });
      return;
    }

    this.client.switchAgentProvider(this.currentAgentId, providerId, modelId, '')
      .then((updated: AgentSummary | null) => {
        this.isSwitchingProvider = false;
        this.closeBottomSheet();
        if (updated) {
          this.agent = updated;
          this.selectedProviderId = updated.provider;
          this.availableCommands = [];
          this.loadAgentCommands(true);
        }
        this.showToast(`已切换为 ${providerId}`);
      })
      .catch((err: Error) => {
        this.isSwitchingProvider = false;
        this.showToast(`切换 Agent 失败：${err.message}`);
      });
  }

  private copyContent(text: string): void {
    if (text.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.showToast('已复制到剪贴板');
      });
    } catch (_e) {
      // ignore
    }
  }

  private showToast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1800 });
    } catch (_e) {
      // ignore
    }
  }

  private openImagePreview(uri: string, alt: string = ''): void {
    if (uri.trim().length === 0) {
      return;
    }
    this.previewLoadSeq += 1;
    this.previewImageSource = uri;
    this.previewImageUri = uri;
    this.previewImageAlt = alt;
    this.previewLoading = false;
    this.previewErrorText = '';
    this.previewScale = 1;
    this.previewLastScale = 1;
    this.previewOffsetX = 0;
    this.previewOffsetY = 0;
    this.previewLastOffsetX = 0;
    this.previewLastOffsetY = 0;
  }

  private openImageSourcePreview(source: string, alt: string = '', forceRefresh: boolean = false): void {
    const trimmed = source.trim();
    if (trimmed.length === 0) {
      return;
    }
    this.previewLoadSeq += 1;
    const seq = this.previewLoadSeq;
    const wsRoot = this.getEffectiveWorkspaceCwd();
    this.previewImageSource = trimmed;
    this.previewImageAlt = alt.length > 0 ? alt : '图片预览';
    this.previewScale = 1;
    this.previewLastScale = 1;
    this.previewOffsetX = 0;
    this.previewOffsetY = 0;
    this.previewLastOffsetX = 0;
    this.previewLastOffsetY = 0;
    this.previewErrorText = '';

    if (!forceRefresh) {
      const cached = NativeImageCacheService.getInstance().peekCachedUri(trimmed, wsRoot);
      if (cached.length > 0) {
        this.previewImageUri = cached;
        this.previewLoading = false;
        return;
      }
    }

    this.previewImageUri = '';
    this.previewLoading = true;
    NativeImageCacheService.getInstance()
      .resolveImageUri(trimmed, wsRoot, '', forceRefresh)
      .then((uri: string) => {
        if (seq !== this.previewLoadSeq) {
          return;
        }
        this.previewImageUri = uri;
        this.previewLoading = false;
        this.previewErrorText = '';
      })
      .catch((err: Error) => {
        if (seq !== this.previewLoadSeq) {
          return;
        }
        this.previewLoading = false;
        this.previewErrorText = err.message && err.message.length > 0 ? err.message : '图片加载失败';
      });
  }

  private closeImagePreview(): void {
    this.previewLoadSeq += 1;
    this.previewImageUri = '';
    this.previewImageSource = '';
    this.previewImageAlt = '';
    this.previewLoading = false;
    this.previewErrorText = '';
    this.previewScale = 1;
    this.previewLastScale = 1;
    this.previewOffsetX = 0;
    this.previewOffsetY = 0;
    this.previewLastOffsetX = 0;
    this.previewLastOffsetY = 0;
  }

  private getTimelineItemImages(item: TimelineMessageItem): Array<ExtractedImageRef> {
    if (item.kind === 'tool') {
      return extractToolCardImageRefs(item.title, item.text, item.detailText);
    }
    if (item.kind === 'reasoning') {
      return extractImageRefsFromText(item.text);
    }
    return [];
  }

  private getBareReasoningImages(text: string): Array<ExtractedImageRef> {
    const all = extractImageRefsFromText(text);
    if (all.length === 0) {
      return [];
    }
    // 剔除已经被 Markdown 语法 [label](url) / ![alt](url) 内嵌展示过的图片，避免展开时重复渲染
    const withoutMdLinks = text.replace(/!?\[[^\]]*\]\([^)\r\n]+\)/g, ' ');
    return extractImageRefsFromText(withoutMdLinks);
  }

  private handleSavePreviewImageToGallery(result: SaveButtonOnClickResult): void {
    if (this.isSavingPreviewImage) {
      return;
    }
    if (result !== SaveButtonOnClickResult.SUCCESS) {
      this.showToast('相册保存授权未通过，请重试');
      return;
    }
    if (!this.abilityContext) {
      this.showToast('系统上下文未就绪');
      return;
    }
    if (this.previewImageUri.length === 0) {
      this.showToast('图片尚未加载完成');
      return;
    }
    this.isSavingPreviewImage = true;
    NativeImageCacheService.getInstance()
      .saveImageToGallery(this.abilityContext, this.previewImageUri, this.previewImageAlt)
      .then(() => {
        this.isSavingPreviewImage = false;
        this.showToast('已保存到手机相册');
      })
      .catch((err: Error) => {
        this.isSavingPreviewImage = false;
        const msg = err.message && err.message.length > 0 ? err.message : '保存失败';
        this.showToast(`保存失败：${msg}`);
      });
  }

  private resetPreviewZoom(): void {
    try {
      this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
        this.previewScale = 1;
        this.previewLastScale = 1;
        this.previewOffsetX = 0;
        this.previewOffsetY = 0;
        this.previewLastOffsetX = 0;
        this.previewLastOffsetY = 0;
      });
    } catch (_e) {
      this.previewScale = 1;
      this.previewLastScale = 1;
      this.previewOffsetX = 0;
      this.previewOffsetY = 0;
      this.previewLastOffsetX = 0;
      this.previewLastOffsetY = 0;
    }
  }

  private handlePreviewSingleTap(): void {
    if (this.previewScale > 1.05) {
      this.resetPreviewZoom();
      return;
    }
    this.closeImagePreview();
  }

  private togglePreviewZoom(): void {
    if (this.previewScale > 1.2) {
      this.resetPreviewZoom();
    } else {
      try {
        this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
          this.previewScale = 2.4;
          this.previewLastScale = 2.4;
        });
      } catch (_e) {
        this.previewScale = 2.4;
        this.previewLastScale = 2.4;
      }
    }
  }

  private getSessionDisplayName(): string {
    if (this.linkedBot && this.linkedBot.name.trim().length > 0) {
      return this.linkedBot.name.trim();
    }
    if (this.currentWorkspace && this.currentWorkspace.getDisplayName().length > 0) {
      return this.currentWorkspace.getDisplayName();
    }
    if (this.agent) {
      return this.agent.getDisplayTitle();
    }
    if (this.pendingCreationTitle.length > 0) {
      return this.pendingCreationTitle;
    }
    return this.navParam.initialTitle.length > 0 ? this.navParam.initialTitle : 'Agent 会话';
  }

  private getSessionSubtitle(): string {
    if (this.linkedBot) {
      return this.linkedBot.isTeam ? 'Bot 团队' : '个人助手 Bot';
    }
    if (this.currentWorkspace) {
      const parts: Array<string> = [];
      if (this.currentWorkspace.projectDisplayName.length > 0) {
        parts.push(this.currentWorkspace.projectDisplayName);
      }
      if (this.currentWorkspace.branch.length > 0) {
        parts.push(this.currentWorkspace.branch);
      }
      if (parts.length > 0) {
        return parts.join(' · ');
      }
    }
    if (this.agent) {
      return this.agent.projectName.length > 0 ? this.agent.projectName : this.agent.getShortPath();
    }
    if (this.pendingCreationSubtitle.length > 0) {
      return this.pendingCreationSubtitle;
    }
    return '';
  }

  private getTabLabel(ag: AgentSummary, index: number): string {
    if (ag.title.trim().length > 0) {
      const t = ag.title.trim();
      return t.length > 14 ? `${t.substring(0, 14)}…` : t;
    }
    if (ag.provider.length > 0) {
      return `${ag.provider} #${index + 1}`;
    }
    return `标签 ${index + 1}`;
  }

  private getCurrentStateBucket(): SessionStateBucket {
    if (this.pendingPermissions.length > 0) {
      return 'needs_input';
    }
    if (this.creationPhase === 'failed') {
      return 'failed';
    }
    if (this.pendingCreationTaskId.length > 0 || this.isAgentRunning()) {
      return 'running';
    }
    if (!this.agent) {
      return 'done';
    }
    return this.agent.deriveStateBucket();
  }

  private getModeBadgeBg(): string {
    const id = this.agent ? this.agent.currentModeId.toLowerCase() : '';
    if (id === 'bypasspermissions' || id === 'full-access' || id === 'yolo') {
      return PaseoColors.DANGER_BG;
    }
    if (id === 'default') {
      return PaseoColors.WARNING_BG;
    }
    if (id === 'plan') {
      return PaseoColors.ACCENT_SOFT;
    }
    return PaseoColors.BG_CARD;
  }

  private getModeBadgeBorder(): string {
    const id = this.agent ? this.agent.currentModeId.toLowerCase() : '';
    if (id === 'bypasspermissions' || id === 'full-access' || id === 'yolo') {
      return PaseoColors.DANGER_BORDER;
    }
    if (id === 'default') {
      return PaseoColors.WARNING_BORDER;
    }
    if (id === 'plan') {
      return PaseoColors.ACCENT_BORDER;
    }
    return PaseoColors.BORDER_DEFAULT;
  }

  private getModeBadgeText(): string {
    const id = this.agent ? this.agent.currentModeId.toLowerCase() : '';
    if (id === 'bypasspermissions' || id === 'full-access' || id === 'yolo') {
      return PaseoColors.DANGER_TEXT;
    }
    if (id === 'default') {
      return PaseoColors.WARNING_TEXT;
    }
    if (id === 'plan') {
      return PaseoColors.ACCENT_TEXT;
    }
    return PaseoColors.TEXT_SECONDARY;
  }

  private getProviderChipLabel(): string {
    if (!this.agent) {
      return '选择 Agent';
    }
    const p = this.agent.provider.length > 0 ? this.agent.provider : 'agent';
    const m = this.agent.model.length > 0 ? this.agent.model : '';
    const shortM = m.length > 10 ? `${m.substring(0, 10)}…` : m;
    return shortM.length > 0 ? `${p}·${shortM}` : p;
  }

  private isAgentRunning(): boolean {
    if (this.agent !== null && (this.agent.status === 'running' || this.agent.status === 'initializing')) {
      return true;
    }
    if (this.streamTurnRunning) {
      return true;
    }
    if (this.agent === null && this.linkedBot !== null && !this.linkedBot.offline && this.linkedBot.running) {
      return true;
    }
    return false;
  }

  private getTimelineItemVisualStatus(item: TimelineMessageItem, index: number): string {
    const isLastItem = index >= 0 && index === this.timeline.length - 1;
    const agentRunning = this.isAgentRunning();
    const st = item.status.toLowerCase();

    if (item.kind === 'error') {
      return 'failed';
    }
    if (item.kind === 'tool') {
      if (st === 'failed' || st === 'error' || st === 'canceled') {
        return 'failed';
      }
      if (st === 'running' || st === 'pending' || st === 'in_progress') {
        if (this.agent !== null && (this.agent.status === 'closed' || this.agent.status === 'error') && !this.streamTurnRunning && this.pendingPermissions.length === 0) {
          return this.agent.status === 'error' ? 'failed' : 'completed';
        }
        return 'running';
      }
      return 'completed';
    }
    if (item.kind === 'bot_delegation') {
      if (item.actionAgentId.length > 0) {
        const child = this.client.getCachedAgentById(item.actionAgentId);
        if (child) {
          if (child.status === 'running' || child.status === 'initializing') {
            return 'running';
          }
          if (child.status === 'error') {
            return 'failed';
          }
          return 'completed';
        }
      }
      if (st === 'failed' || st === 'error') {
        return 'failed';
      }
      if (st === 'running') {
        return 'running';
      }
      return 'completed';
    }
    if (item.kind === 'todo') {
      if (st === 'failed' || st === 'error') {
        return 'failed';
      }
      if (st === 'running') {
        return 'running';
      }
      if (agentRunning && isLastItem && item.todoItems.length > 0 &&
        this.getPlanCompletedCount(item.todoItems) < item.todoItems.length) {
        return 'running';
      }
      return 'completed';
    }
    if (item.kind === 'reasoning' || item.kind === 'assistant') {
      if (agentRunning && isLastItem) {
        return 'running';
      }
      return 'completed';
    }
    if (st === 'running' || st === 'pending' || st === 'in_progress') {
      return 'running';
    }
    if (st === 'failed' || st === 'error') {
      return 'failed';
    }
    return 'completed';
  }

  private getStatusLabel(): string {
    if (this.pendingPermissions.length > 0) {
      return '待审批';
    }
    if (this.creationPhase === 'failed') {
      return '创建失败';
    }
    if (this.pendingCreationTaskId.length > 0) {
      return this.creationStatusLabel.length > 0 ? this.creationStatusLabel : '初始化中';
    }
    if (this.isAgentRunning()) {
      return '运行中';
    }
    if (!this.agent) {
      return '加载中';
    }
    if (this.agent.waitingOn > 0) {
      return '等待中';
    }
    if (this.agent.status === 'error') {
      return '出错';
    }
    if (this.agent.status === 'closed') {
      return '已结束';
    }
    return '空闲';
  }

  private hasSendableComposerContent(): boolean {
    return this.inputText.trim().length > 0 || this.pendingAttachments.length > 0;
  }

  private hasTopComposerStatusStrip(): boolean {
    return true;
  }

  private getOrderedCreateProviders(): Array<ProviderSnapshotItem> {
    const out: Array<ProviderSnapshotItem> = [];
    for (let i = 0; i < this.providers.length; i++) {
      if (this.providers[i].provider === this.createProviderId) {
        out.push(this.providers[i]);
        break;
      }
    }
    for (let i = 0; i < this.providers.length; i++) {
      if (this.providers[i].provider !== this.createProviderId) {
        out.push(this.providers[i]);
      }
    }
    return out;
  }

  @Builder
  private createProviderModePickerSection() {
    Column({ space: 12 }) {
      Column({ space: 8 }) {
        Text('Agent 供应商')
          .fontSize(PaseoType.CAPTION)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_MUTED)
          .width('100%')

        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.getOrderedCreateProviders(), (p: ProviderSnapshotItem) => {
              Row() {
                Text(p.label)
                  .fontSize(13)
                  .fontWeight(this.createProviderId === p.provider ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.createProviderId === p.provider ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              }
              .height(36)
              .padding({ left: 13, right: 13 })
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(this.createProviderId === p.provider ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.createProviderId === p.provider ? PaseoColors.ACCENT : PaseoColors.BORDER_DEFAULT
              })
              .onClick(() => {
                this.pendingCreateDefaultPrefs = null;
                this.createProviderId = p.provider;
                this.createDraftOptionEdits = [];
                this.createDraftControls = [];
                this.pickCreateModelAndModeFor(p);
                this.refreshCreateDraftControls();
              })
            }, (p: ProviderSnapshotItem) => p.provider)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')

      if (this.getCreateProviderObj() && this.getCreateProviderObj()!.models.length > 0) {
        Column({ space: 8 }) {
          Text('模型')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.getCreateProviderObj()!.models, (m: ProviderModelInfo) => {
                Row() {
                  Text(m.label)
                    .fontSize(12)
                    .fontWeight(this.createModelId === m.id ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.createModelId === m.id ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SECONDARY)
                }
                .height(34)
                .padding({ left: 12, right: 12 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(this.createModelId === m.id ? PaseoColors.TEAL_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.createModelId === m.id ? PaseoColors.TEAL : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.pendingCreateDefaultPrefs = null;
                  this.createModelId = m.id;
                  this.syncCreateThinkingForModel(this.getCreateProviderObj(), this.createThinkingOptionId);
                  this.refreshCreateDraftControls();
                })
              }, (m: ProviderModelInfo) => `${this.createProviderId}_${m.id}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        .width('100%')
      }

      if (this.getCreateThinkingOptions().length > 0) {
        Column({ space: 8 }) {
          Text('思考模式')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.getCreateThinkingOptions(), (opt: ThinkingOptionItem) => {
                Row() {
                  Text(opt.getFriendlyLabel())
                    .fontSize(12)
                    .fontWeight(this.createThinkingOptionId === opt.id ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.createThinkingOptionId === opt.id ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_SECONDARY)
                }
                .height(34)
                .padding({ left: 12, right: 12 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(this.createThinkingOptionId === opt.id ? PaseoColors.INDIGO_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.createThinkingOptionId === opt.id ? PaseoColors.INDIGO : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.pendingCreateDefaultPrefs = null;
                  this.createThinkingOptionId = opt.id;
                  this.refreshCreateDraftControls();
                })
              }, (opt: ThinkingOptionItem) => `${this.createProviderId}_${this.createModelId}_${opt.id}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .align(Alignment.Start)
          .width('100%')
        }
        .width('100%')
      }

      if (this.getCreateProviderObj() && this.getCreateProviderObj()!.modes.length > 0) {
        Column({ space: 8 }) {
          Text('权限模式')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.getCreateProviderObj()!.modes, (md: AgentModeItem) => {
              Row() {
                Text(md.getFriendlyLabel())
                  .fontSize(12)
                  .fontWeight(this.createModeId === md.id ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.createModeId === md.id ? PaseoColors.WARNING_TEXT : PaseoColors.TEXT_SECONDARY)
              }
              .height(34)
              .padding({ left: 12, right: 12 })
              .margin({ right: 8, bottom: 8 })
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(this.createModeId === md.id ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.createModeId === md.id ? PaseoColors.WARNING_BORDER : PaseoColors.BORDER_DEFAULT
              })
              .onClick(() => {
                this.pendingCreateDefaultPrefs = null;
                this.createModeId = md.id;
                this.refreshCreateDraftControls();
              })
            }, (md: AgentModeItem) => `${this.createProviderId}_${md.id}`)
          }
          .width('100%')
        }
        .width('100%')
      }

      if (this.createDraftControls.length > 0) {
        Column({ space: 8 }) {
          Text('Agent 选项')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          ForEach(this.createDraftControls, (ctrl: AgentOptionControlItem) => {
            if (ctrl.isToggle()) {
              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text(ctrl.getFriendlyLabel())
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                  if (ctrl.getFriendlySubtitle().length > 0) {
                    Text(ctrl.getFriendlySubtitle())
                      .fontSize(11)
                      .fontColor(PaseoColors.TEXT_MUTED)
                      .maxLines(2)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Toggle({ type: ToggleType.Switch, isOn: ctrl.getEffectiveBool() })
                  .selectedColor(ctrl.isAutoAccept() ? PaseoColors.SUCCESS : PaseoColors.ACCENT)
                  .onChange((isOn: boolean) => {
                    this.pendingCreateDefaultPrefs = null;
                    this.setCreateDraftToggleOption(ctrl.key, isOn);
                  })
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: ctrl.getEffectiveBool()
                  ? (ctrl.isAutoAccept() ? PaseoColors.SUCCESS_BORDER : PaseoColors.ACCENT_BORDER)
                  : PaseoColors.BORDER_SUBTLE
              })
            } else if (ctrl.choices.length > 0) {
              Column({ space: 6 }) {
                Text(ctrl.getFriendlyLabel())
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_SECONDARY)
                  .width('100%')

                Scroll() {
                  Row({ space: 8 }) {
                    ForEach(ctrl.choices, (ch: AgentOptionChoiceItem) => {
                      Row() {
                        Text(ch.label)
                          .fontSize(12)
                          .fontWeight(ctrl.getEffectiveStr() === ch.value ? FontWeight.Medium : FontWeight.Normal)
                          .fontColor(ctrl.getEffectiveStr() === ch.value ? PaseoColors.ACCENT_TEXT : PaseoColors.TEXT_SECONDARY)
                      }
                      .height(32)
                      .padding({ left: 11, right: 11 })
                      .borderRadius(PaseoRadius.SM)
                      .backgroundColor(ctrl.getEffectiveStr() === ch.value ? PaseoColors.ACCENT_SOFT : PaseoColors.BG_CARD)
                      .border({
                        width: 1,
                        color: ctrl.getEffectiveStr() === ch.value ? PaseoColors.ACCENT : PaseoColors.BORDER_DEFAULT
                      })
                      .onClick(() => {
                        this.pendingCreateDefaultPrefs = null;
                        this.setCreateDraftSelectOption(ctrl.key, ch.value);
                      })
                    }, (ch: AgentOptionChoiceItem) => `${ctrl.key}_${ch.value}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .align(Alignment.Start)
                .width('100%')
              }
              .width('100%')
            }
          }, (ctrl: AgentOptionControlItem) => `${this.createProviderId}_${ctrl.key}_${ctrl.getEffectiveBool()}_${ctrl.getEffectiveStr()}`)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  private modePickerSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('修改权限模式')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text('控制当前标签页执行工具和编辑文件时的审批策略')
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .onClick(() => {
          this.closeBottomSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 12 }) {

        if (this.getAutoAcceptControl()) {
          Row({ space: 12 }) {
            Column({ space: 3 }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                  .fontSize(14)
                  .fontColor([
                    this.getAutoAcceptControl()!.getEffectiveBool()
                      ? PaseoColors.SUCCESS_TEXT
                      : PaseoColors.TEXT_MUTED
                  ])
                Text('自动批准权限请求')
                  .fontSize(PaseoType.BODY)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
              }
              Text(this.getAutoAcceptControl()!.getFriendlySubtitle())
                .fontSize(PaseoType.CAPTION)
                .fontColor(PaseoColors.TEXT_MUTED)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({
              type: ToggleType.Switch,
              isOn: this.getAutoAcceptControl()!.getEffectiveBool()
            })
              .selectedColor(PaseoColors.SUCCESS)
              .enabled(this.updatingOptionKey.length === 0)
              .onChange((isOn: boolean) => {
                const ctrl = this.getAutoAcceptControl();
                if (ctrl && isOn !== ctrl.getEffectiveBool()) {
                  this.toggleAgentOptionControl(ctrl, isOn);
                }
              })
          }
          .width('100%')
          .padding(14)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(
            this.getAutoAcceptControl()!.getEffectiveBool()
              ? PaseoColors.SUCCESS_BG
              : PaseoColors.BG_CARD
          )
          .border({
            width: 1,
            color: this.getAutoAcceptControl()!.getEffectiveBool()
              ? PaseoColors.SUCCESS_BORDER
              : PaseoColors.BORDER_SUBTLE
          })
        }

        if (this.getEffectiveModes().length === 0) {
          Text('当前 Agent 不支持动态切换权限模式')
            .fontSize(13)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')
            .padding({ top: 12, bottom: 12 })
        } else {
          ForEach(this.getEffectiveModes(), (m: AgentModeItem) => {
            Row({ space: 10 }) {
              Column({ space: 3 }) {
                Row({ space: 6 }) {
                  Text(m.getFriendlyLabel())
                    .fontSize(PaseoType.BODY)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                  Text(m.id)
                    .fontSize(11)
                    .fontColor(PaseoColors.TEXT_SUBTLE)
                }
                if (m.description.length > 0) {
                  Text(m.description)
                    .fontSize(PaseoType.CAPTION)
                    .fontColor(PaseoColors.TEXT_MUTED)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (this.agent && this.agent.currentModeId === m.id) {
                Text('当前')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.SUCCESS_TEXT)
                  .backgroundColor(PaseoColors.SUCCESS_BG)
                  .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
                  .borderRadius(6)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              }
            }
            .width('100%')
            .padding(14)
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({
              width: 1,
              color: (this.agent && this.agent.currentModeId === m.id) ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE
            })
            .onClick(() => {
              this.applyModeChange(m);
            })
          }, (m: AgentModeItem) => m.id)
        }
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 2, bottom: this.safeBottom + 24 })
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  @Builder
  private thinkingPickerSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('思考模式')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text(
            this.getCurrentAgentModelInfo()
              ? `${this.getCurrentAgentModelInfo()!.label} · 调整推理深度与思考强度`
              : '调整当前模型的推理深度与思考强度'
          )
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .onClick(() => {
          this.closeBottomSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 12 }) {

        if (this.getEffectiveThinkingOptions().length === 0) {
          Text('当前模型没有可切换的思考模式选项')
            .fontSize(13)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')
            .padding({ top: 12, bottom: 12 })
        } else {
          ForEach(this.getEffectiveThinkingOptions(), (opt: ThinkingOptionItem) => {
            Row({ space: 10 }) {
              Column({ space: 3 }) {
                Row({ space: 6 }) {
                  Text(opt.getFriendlyLabel())
                    .fontSize(PaseoType.BODY)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                  Text(opt.label !== opt.getFriendlyLabel() ? opt.label : opt.id)
                    .fontSize(11)
                    .fontColor(PaseoColors.TEXT_SUBTLE)
                }
                if (opt.description.length > 0) {
                  Text(opt.description)
                    .fontSize(PaseoType.CAPTION)
                    .fontColor(PaseoColors.TEXT_MUTED)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (this.getResolvedThinkingOptionIdForCurrentAgent() === opt.id) {
                Text('当前')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.INDIGO_TEXT)
                  .backgroundColor(PaseoColors.INDIGO_BG)
                  .border({ width: 1, color: PaseoColors.INDIGO_BORDER })
                  .borderRadius(6)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              }
            }
            .width('100%')
            .padding(14)
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({
              width: 1,
              color: this.getResolvedThinkingOptionIdForCurrentAgent() === opt.id
                ? PaseoColors.INDIGO
                : PaseoColors.BORDER_SUBTLE
            })
            .onClick(() => {
              this.applyThinkingOptionChange(opt);
            })
          }, (opt: ThinkingOptionItem) => `${opt.id}_${this.getResolvedThinkingOptionIdForCurrentAgent()}`)
        }
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 2, bottom: this.safeBottom + 24 })
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  @Builder
  private optionSelectSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.getActiveOptionSelectControl() ? this.getActiveOptionSelectControl()!.getFriendlyLabel() : '选项配置')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          if (this.getActiveOptionSelectControl() && this.getActiveOptionSelectControl()!.getFriendlySubtitle().length > 0) {
            Text(this.getActiveOptionSelectControl()!.getFriendlySubtitle())
              .fontSize(PaseoType.CAPTION)
              .fontColor(PaseoColors.TEXT_MUTED)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .onClick(() => {
          this.closeBottomSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 12 }) {

        if (this.getActiveOptionSelectControl()) {
          ForEach(this.getActiveOptionSelectControl()!.choices, (ch: AgentOptionChoiceItem) => {
            Row({ space: 10 }) {
              Column({ space: 3 }) {
                Text(ch.label)
                  .fontSize(PaseoType.BODY)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                if (ch.description.length > 0) {
                  Text(ch.description)
                    .fontSize(PaseoType.CAPTION)
                    .fontColor(PaseoColors.TEXT_MUTED)
                    .maxLines(2)
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (this.getActiveOptionSelectControl()!.getEffectiveStr() === ch.value) {
                Text('当前')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.SUCCESS_TEXT)
                  .backgroundColor(PaseoColors.SUCCESS_BG)
                  .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
                  .borderRadius(6)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              }
            }
            .width('100%')
            .padding(14)
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({
              width: 1,
              color: this.getActiveOptionSelectControl()!.getEffectiveStr() === ch.value
                ? PaseoColors.ACCENT
                : PaseoColors.BORDER_SUBTLE
            })
            .onClick(() => {
              const ctrl = this.getActiveOptionSelectControl();
              if (ctrl) {
                this.applyAgentOptionSelectChoice(ctrl, ch);
              }
            })
          }, (ch: AgentOptionChoiceItem) => ch.value)
        }
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 2, bottom: this.safeBottom + 24 })
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  @Builder
  private providerPickerSheetBuilder() {
    Column({ space: 14 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('切换供应商与模型')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text('修改当前标签页所使用的 AI 供应商或模型')
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .onClick(() => {
          this.closeBottomSheet();
        })
      }
      .width('100%')

      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.providers, (p: ProviderSnapshotItem) => {
            Row() {
              Text(p.label)
                .fontSize(13)
                .fontWeight(this.selectedProviderId === p.provider ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.selectedProviderId === p.provider ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
            }
            .height(36)
            .padding({ left: 14, right: 14 })
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(this.selectedProviderId === p.provider ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .border({
              width: 1,
              color: this.selectedProviderId === p.provider ? PaseoColors.ACCENT : PaseoColors.BORDER_DEFAULT
            })
            .onClick(() => {
              this.selectedProviderId = p.provider;
            })
          }, (p: ProviderSnapshotItem) => p.provider)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      if (this.getModelsForSelectedProvider().length === 0) {
        Button(`切换到 ${this.selectedProviderId}（默认模型）`)
          .width('100%')
          .height(44)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(PaseoColors.ACCENT_BG)
          .borderRadius(PaseoRadius.MD)
          .enabled(!this.isSwitchingProvider && this.selectedProviderId.length > 0)
          .onClick(() => {
            this.applyProviderOrModelSwitch(this.selectedProviderId, '');
          })
      } else {
        // 模型列表独立滚动：外层 Column 固定 100% 高度 + layoutWeight(1)，
        // 避免 bindSheet 内 Scroll 按内容撑开后无法滚动、底部模型被裁切
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.getModelsForSelectedProvider(), (m: ProviderModelInfo) => {
              Row() {
                Column({ space: 2 }) {
                  Text(m.label)
                    .fontSize(PaseoType.BODY_SM)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                  Text(m.id)
                    .fontSize(11)
                    .fontColor(PaseoColors.TEXT_SUBTLE)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                if (this.agent && this.agent.provider === this.selectedProviderId && this.agent.model === m.id) {
                  Text('当前')
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.SUCCESS_TEXT)
                    .backgroundColor(PaseoColors.SUCCESS_BG)
                    .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
                    .borderRadius(6)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                }
              }
              .width('100%')
              .padding(13)
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: (this.agent && this.agent.provider === this.selectedProviderId && this.agent.model === m.id)
                  ? PaseoColors.ACCENT
                  : PaseoColors.BORDER_SUBTLE
              })
              .onClick(() => {
                this.applyProviderOrModelSwitch(this.selectedProviderId, m.id);
              })
            }, (m: ProviderModelInfo) => `${this.selectedProviderId}_${m.id}`)
          }
          .width('100%')
          .padding({ bottom: this.safeBottom + 24 })
        }
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(BarState.Auto)
        .align(Alignment.Top)
        .edgeEffect(EdgeEffect.Spring)
        .layoutWeight(1)
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 18, right: 18, top: 18 })
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  @Builder
  private agentSwitcherSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(`当前会话标签 (${this.siblingAgents.length})`)
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text(this.getSessionDisplayName())
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .onClick(() => {
          this.closeBottomSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 12 }) {

        // 双操作按钮：在原会话新建标签 vs 新建独立会话
        Row({ space: 10 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.plus_square_on_square'))
              .fontSize(15)
              .fontColor([PaseoColors.TEAL_TEXT])
            Text('当前会话新建标签')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEAL_TEXT)
          }
          .layoutWeight(1)
          .height(42)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.TEAL_BG)
          .border({ width: 1, color: PaseoColors.TEAL_BORDER })
          .onClick(() => {
            this.openNewTabSheet();
          })

          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.plus_square_fill'))
              .fontSize(15)
              .fontColor([PaseoColors.ACCENT_TEXT])
            Text('新建独立会话')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
          }
          .layoutWeight(1)
          .height(42)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.ACCENT_SOFT)
          .border({ width: 1, color: PaseoColors.ACCENT_BORDER })
          .onClick(() => {
            this.openNewSessionSheet();
          })
        }
        .width('100%')

        ForEach(this.siblingAgents, (ag: AgentSummary, idx: number) => {
          Row({ space: 8 }) {
            Row({ space: 10 }) {
              SessionStatusIndicator({
                bucket: ag.deriveStateBucket(),
                indicatorSize: 13
              })
              Column({ space: 3 }) {
                Text(ag.title.trim().length > 0 ? ag.title.trim() : `标签 ${idx + 1}`)
                  .fontSize(PaseoType.BODY_SM)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(`${ag.provider}${ag.model.length > 0 ? ' · ' + ag.model : ''} · ${formatRelativeTime(ag.updatedAt)}`)
                  .fontSize(11)
                  .fontColor(PaseoColors.TEXT_MUTED)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (ag.id === this.currentAgentId) {
                Text('当前')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.SUCCESS_TEXT)
                  .backgroundColor(PaseoColors.SUCCESS_BG)
                  .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
                  .borderRadius(6)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              }
            }
            .layoutWeight(1)
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.switchToSiblingAgent(ag);
            })

            Row() {
              if (this.closingAgentId === ag.id) {
                LoadingProgress()
                  .width(14)
                  .height(14)
                  .color(PaseoColors.DANGER_TEXT)
              } else {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(13)
                  .fontColor([PaseoColors.TEXT_MUTED])
              }
            }
            .width(30)
            .height(30)
            .justifyContent(FlexAlign.Center)
            .borderRadius(PaseoRadius.SM)
            .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
            .enabled(this.closingAgentId.length === 0)
            .accessibilityText('关闭标签')
            .onClick(() => {
              this.requestCloseTab(ag);
            })
          }
          .width('100%')
          .padding({ left: 13, right: 10, top: 11, bottom: 11 })
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: ag.id === this.currentAgentId ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE })
        }, (ag: AgentSummary) => `${ag.id}_${ag.title}_${ag.status}_${ag.pendingPermissions.length}_${ag.requiresAttention}_${ag.attentionReason}_${ag.waitingOn}_${ag.updatedAt}_${this.closingAgentId === ag.id}`)
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 2, bottom: this.safeBottom + 24 })
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  /**
   * 在当前会话中新建标签（New Tab in Current Workspace）
   */
  @Builder
  private newTabInSessionSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.plus_square_on_square'))
            .fontSize(20)
            .fontColor([PaseoColors.TEAL_TEXT])
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.MD)
        .backgroundColor(PaseoColors.TEAL_BG)
        .border({ width: 1, color: PaseoColors.TEAL_BORDER })

        Column({ space: 2 }) {
          Text('在当前会话中新建标签')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text(`所属会话：${this.getSessionDisplayName()}`)
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .onClick(() => {
          this.closeBottomSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 6 }) {
            Text('标签名称（可选）')
              .fontSize(PaseoType.CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_MUTED)
              .width('100%')

            TextInput({ placeholder: '例如：接口排查 / 单元测试（留空自动命名）', text: this.createTitleText })
              .height(42)
              .fontSize(14)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .placeholderColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_INPUT)
              .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
              .borderRadius(PaseoRadius.MD)
              .onChange((v: string) => {
                this.createTitleText = v;
              })
          }
          .width('100%')

          this.createProviderModePickerSection()

          Column({ space: 6 }) {
            Text('首条指令（可选）')
              .fontSize(PaseoType.CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_MUTED)
              .width('100%')

            TextArea({ placeholder: '输入交给该标签的任务指令，留空将打开空白标签...', text: this.createPromptText })
              .height(92)
              .fontSize(14)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .placeholderColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_INPUT)
              .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
              .borderRadius(PaseoRadius.MD)
              .width('100%')
              .onChange((v: string) => {
                this.createPromptText = v;
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 2, bottom: 20 })
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
      .width('100%')

      Divider()
        .color(PaseoColors.BORDER_SUBTLE)

      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(44)
          .fontSize(14)
          .fontColor(PaseoColors.TEXT_SECONDARY)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .borderRadius(PaseoRadius.MD)
          .onClick(() => {
            this.closeBottomSheet();
          })

        Button(
          this.isCreatingItem
            ? '创建标签中...'
            : (this.createPromptText.trim().length > 0 ? '新建标签并发送' : '立即新建标签')
        )
          .layoutWeight(2)
          .height(44)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(PaseoColors.TEAL_BORDER)
          .borderRadius(PaseoRadius.MD)
          .enabled(!this.isCreatingItem)
          .onClick(() => {
            this.submitCreateTabInCurrentSession();
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 12, bottom: this.safeBottom + 16 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  /**
   * 新建独立会话（New Workspace Session）
   */
  @Builder
  private newSessionFromChatSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Row() {
          SymbolGlyph(this.pendingForkWorkspaceAttachment !== null
            ? $r('sys.symbol.arrow_triangle_divide')
            : $r('sys.symbol.plus_square_fill'))
            .fontSize(20)
            .fontColor([this.pendingForkWorkspaceAttachment !== null ? PaseoColors.TEAL_TEXT : PaseoColors.ACCENT_TEXT])
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.MD)
        .backgroundColor(this.pendingForkWorkspaceAttachment !== null ? PaseoColors.TEAL_BG : PaseoColors.ACCENT_SOFT)
        .border({
          width: 1,
          color: this.pendingForkWorkspaceAttachment !== null ? PaseoColors.TEAL_BORDER : PaseoColors.ACCENT_BORDER
        })

        Column({ space: 2 }) {
          Text(this.pendingForkWorkspaceAttachment !== null ? '分叉到新工作区' : '新建独立会话')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text(
            this.pendingForkWorkspaceAttachment !== null
              ? '携带所选节点之前的对话上下文创建新工作区'
              : (this.currentWorkspace && this.currentWorkspace.projectDisplayName.length > 0
                ? `在项目「${this.currentWorkspace.projectDisplayName}」创建全新会话工作区`
                : '创建全新独立会话工作区，不影响当前会话')
          )
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(15)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(34)
        .height(34)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .onClick(() => {
          this.pendingForkWorkspaceAttachment = null;
          this.closeBottomSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          if (this.pendingForkWorkspaceAttachment !== null) {
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.arrow_triangle_divide'))
                .fontSize(15)
                .fontColor([PaseoColors.TEAL_TEXT])
              Column({ space: 1 }) {
                Text(this.pendingForkWorkspaceAttachment.fileName)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(`已准备 ${this.pendingForkWorkspaceAttachment.getSizeLabel()} · 留空首条指令将在新工作区输入框预挂载`)
                  .fontSize(10)
                  .fontColor(PaseoColors.TEAL_TEXT)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.TEAL_BG)
            .border({ width: 1, color: PaseoColors.TEAL_BORDER })
          }

          if (this.buildWorkspaceFallback().projectRootPath.length > 0) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('本地目录')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.createIsolation === 'directory' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
                Text('在项目目录创建新会话')
                  .fontSize(10)
                  .fontColor(this.createIsolation === 'directory' ? PaseoColors.ACCENT_TEXT : PaseoColors.TEXT_SUBTLE)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(this.createIsolation === 'directory' ? PaseoColors.ACCENT_SOFT : PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.createIsolation === 'directory' ? PaseoColors.ACCENT : PaseoColors.BORDER_DEFAULT
              })
              .onClick(() => {
                this.createIsolation = 'directory';
              })

              if (this.currentWorkspace && this.currentWorkspace.isGitProject()) {
                Column({ space: 2 }) {
                  Text('Git Worktree')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.createIsolation === 'worktree' ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SECONDARY)
                  Text('独立分支隔离开发')
                    .fontSize(10)
                    .fontColor(this.createIsolation === 'worktree' ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SUBTLE)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                .padding({ left: 12, right: 12, top: 9, bottom: 9 })
                .borderRadius(PaseoRadius.MD)
                .backgroundColor(this.createIsolation === 'worktree' ? PaseoColors.TEAL_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.createIsolation === 'worktree' ? PaseoColors.TEAL : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.createIsolation = 'worktree';
                })
              }
            }
            .width('100%')
          }

          Column({ space: 6 }) {
            Text('会话名称（可选）')
              .fontSize(PaseoType.CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_MUTED)
              .width('100%')

            TextInput({ placeholder: '留空将根据首条指令自动命名', text: this.createTitleText })
              .height(42)
              .fontSize(14)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .placeholderColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_INPUT)
              .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
              .borderRadius(PaseoRadius.MD)
              .onChange((v: string) => {
                this.createTitleText = v;
              })
          }
          .width('100%')

          this.createProviderModePickerSection()

          Column({ space: 6 }) {
            Text('首条指令（可选）')
              .fontSize(PaseoType.CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_MUTED)
              .width('100%')

            TextArea({ placeholder: '输入新会话的首条指令，留空可直接进入空白会话...', text: this.createPromptText })
              .height(92)
              .fontSize(14)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .placeholderColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_INPUT)
              .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
              .borderRadius(PaseoRadius.MD)
              .width('100%')
              .onChange((v: string) => {
                this.createPromptText = v;
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 2, bottom: 20 })
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
      .width('100%')

      Divider()
        .color(PaseoColors.BORDER_SUBTLE)

      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(44)
          .fontSize(14)
          .fontColor(PaseoColors.TEXT_SECONDARY)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .borderRadius(PaseoRadius.MD)
          .onClick(() => {
            this.pendingForkWorkspaceAttachment = null;
            this.closeBottomSheet();
          })

        Button(
          this.isCreatingItem
            ? '创建会话中...'
            : (this.pendingForkWorkspaceAttachment !== null
              ? (this.createPromptText.trim().length > 0 ? '分叉并发送指令' : '分叉到新工作区')
              : (this.createPromptText.trim().length > 0 ? '创建会话并发送' : '立即新建会话'))
        )
          .layoutWeight(2)
          .height(44)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(this.pendingForkWorkspaceAttachment !== null ? PaseoColors.TEAL_BORDER : PaseoColors.ACCENT_BG)
          .borderRadius(PaseoRadius.MD)
          .enabled(!this.isCreatingItem)
          .onClick(() => {
            this.submitCreateNewSessionFromChat();
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 12, bottom: this.safeBottom + 16 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  /**
   * 审批授权专页 Sheet（点击系统审批通知直达或从会话展开查看全部待审批项）
   */
  @Builder
  private permissionsSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.exclamationmark_shield_fill'))
            .fontSize(20)
            .fontColor([PaseoColors.WARNING_CHIP_TEXT])
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.MD)
        .backgroundColor(PaseoColors.WARNING_CHIP_BG)

        Column({ space: 2 }) {
          Text(`权限审批授权 (${this.pendingPermissions.length})`)
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text(this.getSessionDisplayName())
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .onClick(() => {
          this.closeBottomSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          if (this.pendingPermissions.length === 0) {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                .fontSize(30)
                .fontColor([PaseoColors.SUCCESS])
              Text('当前没有待审批请求')
                .fontSize(PaseoType.BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text('所有权限请求均已处理完毕')
                .fontSize(PaseoType.CAPTION)
                .fontColor(PaseoColors.TEXT_MUTED)
            }
            .width('100%')
            .padding({ top: 32, bottom: 32 })
          } else {
            ForEach(this.pendingPermissions, (perm: PermissionRequestItem) => {
              this.permissionCard(perm)
            }, (perm: PermissionRequestItem) => `sheet_perm_${perm.id}`)
          }
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 2, bottom: this.safeBottom + 24 })
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  /**
   * 聊天页更多操作与重命名弹窗（重命名会话 / 标签、始终展开推理开关、置顶、新建、Web 版）
   */
  @Builder
  private chatMoreSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.square_and_pencil'))
            .fontSize(20)
            .fontColor([PaseoColors.ACCENT_TEXT])
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.MD)
        .backgroundColor(PaseoColors.ACCENT_SOFT)
        .border({ width: 1, color: PaseoColors.ACCENT_BORDER })

        Column({ space: 2 }) {
          Text('会话操作与显示')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text(this.getSessionDisplayName())
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .onClick(() => {
          this.closeBottomSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {

        // 1. 重命名当前会话（Workspace 工作区名称）
        if (this.currentWorkspace) {
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('重命名会话（工作区）')
                  .fontSize(PaseoType.CAPTION)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                Text('显示在首页会话列表与顶部，不影响标签名')
                  .fontSize(11)
                  .fontColor(PaseoColors.TEXT_MUTED)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (this.currentWorkspace.hasExplicitTitle()) {
                Text('恢复自动')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.ACCENT_TEXT)
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(PaseoRadius.SM)
                  .backgroundColor(PaseoColors.ACCENT_SOFT)
                  .onClick(() => {
                    this.submitRenameCurrentWorkspace(true);
                  })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Row({ space: 8 }) {
              TextInput({ placeholder: '输入新会话名称...', text: this.renameWorkspaceDraft })
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .fontColor(PaseoColors.TEXT_PRIMARY)
                .placeholderColor(PaseoColors.TEXT_SUBTLE)
                .backgroundColor(PaseoColors.BG_INPUT)
                .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
                .borderRadius(PaseoRadius.MD)
                .onChange((v: string) => {
                  this.renameWorkspaceDraft = v;
                })

              Button(this.isRenamingWorkspace ? '保存中' : '保存')
                .height(42)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .backgroundColor(PaseoColors.ACCENT_BG)
                .borderRadius(PaseoRadius.MD)
                .enabled(!this.isRenamingWorkspace)
                .onClick(() => {
                  this.submitRenameCurrentWorkspace(false);
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
        }

        // 2. 重命名当前标签（Agent Tab 名称，独立于工作区会话名）
        if (this.agent) {
          Column({ space: 8 }) {
            Column({ space: 2 }) {
              Text(this.currentWorkspace ? '重命名当前标签' : '重命名会话')
                .fontSize(PaseoType.CAPTION)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              if (this.currentWorkspace) {
                Text('仅修改当前标签页名称（顶部标签栏与标签列表）')
                  .fontSize(11)
                  .fontColor(PaseoColors.TEXT_MUTED)
              }
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            Row({ space: 8 }) {
              TextInput({ placeholder: '输入标签名称...', text: this.renameAgentDraft })
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .fontColor(PaseoColors.TEXT_PRIMARY)
                .placeholderColor(PaseoColors.TEXT_SUBTLE)
                .backgroundColor(PaseoColors.BG_INPUT)
                .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
                .borderRadius(PaseoRadius.MD)
                .onChange((v: string) => {
                  this.renameAgentDraft = v;
                })

              Button(this.isRenamingAgent ? '保存中' : '保存')
                .height(42)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .backgroundColor(PaseoColors.TEAL_BORDER)
                .borderRadius(PaseoRadius.MD)
                .enabled(!this.isRenamingAgent)
                .onClick(() => {
                  this.submitRenameCurrentAgent();
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
        }

        // 3. 思考模式 & Agent 选项开关（含 Auto accept permission prompts）
        if (this.hasThinkingControls() || this.getCurrentAgentControls().length > 0) {
          Column({ space: 10 }) {
            if (this.hasThinkingControls()) {
              Row({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.wand_and_stars'))
                  .fontSize(17)
                  .fontColor([this.isCurrentThinkingEnabled() ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_SECONDARY])
                Column({ space: 2 }) {
                  Text('思考模式')
                    .fontSize(PaseoType.BODY_SM)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                  Text(`当前：${this.getCurrentThinkingLabel()}`)
                    .fontSize(PaseoType.MICRO)
                    .fontColor(PaseoColors.TEXT_MUTED)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(14)
                  .fontColor([PaseoColors.TEXT_SUBTLE])
              }
              .width('100%')
              .padding(14)
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.isCurrentThinkingEnabled() ? PaseoColors.INDIGO_BORDER : PaseoColors.BORDER_SUBTLE
              })
              .onClick(() => {
                this.openBottomSheet('thinking');
              })
            }

            ForEach(this.getCurrentAgentControls(), (ctrl: AgentOptionControlItem) => {
              if (ctrl.isToggle()) {
                Row({ space: 12 }) {
                  Column({ space: 3 }) {
                    Text(ctrl.getFriendlyLabel())
                      .fontSize(PaseoType.BODY_SM)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(PaseoColors.TEXT_PRIMARY)
                    if (ctrl.getFriendlySubtitle().length > 0) {
                      Text(ctrl.getFriendlySubtitle())
                        .fontSize(PaseoType.MICRO)
                        .fontColor(PaseoColors.TEXT_MUTED)
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Toggle({ type: ToggleType.Switch, isOn: ctrl.getEffectiveBool() })
                    .selectedColor(ctrl.isAutoAccept() ? PaseoColors.SUCCESS : PaseoColors.ACCENT)
                    .enabled(this.updatingOptionKey.length === 0)
                    .onChange((isOn: boolean) => {
                      if (isOn !== ctrl.getEffectiveBool()) {
                        this.toggleAgentOptionControl(ctrl, isOn);
                      }
                    })
                }
                .width('100%')
                .padding(14)
                .borderRadius(PaseoRadius.MD)
                .backgroundColor(ctrl.isAutoAccept() && ctrl.getEffectiveBool() ? PaseoColors.SUCCESS_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: ctrl.isAutoAccept() && ctrl.getEffectiveBool() ? PaseoColors.SUCCESS_BORDER : PaseoColors.BORDER_SUBTLE
                })
              } else {
                Row({ space: 10 }) {
                  Column({ space: 2 }) {
                    Text(ctrl.getFriendlyLabel())
                      .fontSize(PaseoType.BODY_SM)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(PaseoColors.TEXT_PRIMARY)
                    Text(`当前：${ctrl.getSelectedChoiceLabel()}`)
                      .fontSize(PaseoType.MICRO)
                      .fontColor(PaseoColors.TEXT_MUTED)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(14)
                    .fontColor([PaseoColors.TEXT_SUBTLE])
                }
                .width('100%')
                .padding(14)
                .borderRadius(PaseoRadius.MD)
                .backgroundColor(PaseoColors.BG_CARD)
                .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
                .onClick(() => {
                  this.activeOptionSelectKey = ctrl.key;
                  this.openBottomSheet('option_select');
                })
              }
            }, (ctrl: AgentOptionControlItem) => `more_${ctrl.key}_${ctrl.getEffectiveBool()}_${ctrl.getEffectiveStr()}`)
          }
          .width('100%')
        }

        // 4. 详细程度：始终展开推理过程（与全局设置双向同步）
        Row({ space: 12 }) {
          Column({ space: 3 }) {
            Text('始终展开推理过程')
              .fontSize(PaseoType.BODY_SM)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_PRIMARY)
            Text('关闭时将思考和工具过程折叠为汇总条，开启时始终展开')
              .fontSize(PaseoType.MICRO)
              .fontColor(PaseoColors.TEXT_MUTED)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.alwaysExpandReasoning })
            .selectedColor(PaseoColors.SUCCESS)
            .onChange((isOn: boolean) => {
              if (this.abilityContext) {
                NativeProfileStore.saveAlwaysExpandReasoning(this.abilityContext, isOn);
              } else {
                AppStorage.setOrCreate<boolean>(APP_STORAGE_ALWAYS_EXPAND_REASONING, isOn);
              }
            })
        }
        .width('100%')
        .padding(14)
        .borderRadius(PaseoRadius.MD)
        .backgroundColor(PaseoColors.BG_CARD)
        .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })

        // 4. 分叉当前会话（支持随时分叉截至最新内容，含流式进行中的回复）
        if (this.currentAgentId.length > 0) {
          Row({ space: 8 }) {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.arrow_triangle_divide'))
                .fontSize(14)
                .fontColor([PaseoColors.TEAL_TEXT])
              Text('分叉到新标签页')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEAL_TEXT)
            }
            .layoutWeight(1)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.TEAL_BORDER })
            .onClick(() => {
              this.closeBottomSheet();
              this.executeForkFromTurn(null, 'tab');
            })

            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.arrow_triangle_divide'))
                .fontSize(14)
                .fontColor([PaseoColors.ACCENT_TEXT])
              Text('分叉到新工作区')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.ACCENT_TEXT)
            }
            .layoutWeight(1)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.ACCENT_BORDER })
            .onClick(() => {
              this.closeBottomSheet();
              this.executeForkFromTurn(null, 'workspace');
            })
          }
          .width('100%')
        }

        // 5. 快捷操作网格（新建标签 / 新建会话 / 置顶 / 全部标签 / Web 版）
        Row({ space: 8 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.plus_square_on_square'))
              .fontSize(15)
              .fontColor([PaseoColors.TEAL_TEXT])
            Text('新建标签')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEAL_TEXT)
          }
          .layoutWeight(1)
          .height(42)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.TEAL_BG)
          .border({ width: 1, color: PaseoColors.TEAL_BORDER })
          .onClick(() => {
            this.openNewTabSheet();
          })

          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.plus_square_fill'))
              .fontSize(15)
              .fontColor([PaseoColors.ACCENT_TEXT])
            Text('新建会话')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
          }
          .layoutWeight(1)
          .height(42)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.ACCENT_SOFT)
          .border({ width: 1, color: PaseoColors.ACCENT_BORDER })
          .onClick(() => {
            this.openNewSessionSheet();
          })
        }
        .width('100%')

        Column({ space: 8 }) {
          Row({ space: 10 }) {
            SymbolGlyph(this.isPinnedAgent ? $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'))
              .fontSize(17)
              .fontColor([this.isPinnedAgent ? PaseoColors.WARNING : PaseoColors.TEXT_SECONDARY])
            Text(this.isPinnedAgent ? '取消置顶当前标签' : '置顶当前标签')
              .fontSize(PaseoType.BODY_SM)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .layoutWeight(1)
          }
          .width('100%')
          .height(44)
          .padding({ left: 14, right: 14 })
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
          .onClick(() => {
            this.closeBottomSheet();
            this.togglePinCurrentAgent();
          })

          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.rectangle_stack'))
              .fontSize(17)
              .fontColor([PaseoColors.TEXT_SECONDARY])
            Text(`切换会话内标签 (${Math.max(1, this.siblingAgents.length)})`)
              .fontSize(PaseoType.BODY_SM)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(14)
              .fontColor([PaseoColors.TEXT_SUBTLE])
          }
          .width('100%')
          .height(44)
          .padding({ left: 14, right: 14 })
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
          .onClick(() => {
            this.openBottomSheet('switcher');
          })

          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.discover'))
              .fontSize(17)
              .fontColor([PaseoColors.ACCENT_TEXT])
            Text('在 Web 完整版中打开')
              .fontSize(PaseoType.BODY_SM)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(14)
              .fontColor([PaseoColors.TEXT_SUBTLE])
          }
          .width('100%')
          .height(44)
          .padding({ left: 14, right: 14 })
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
          .onClick(() => {
            this.closeBottomSheet();
            this.onOpenWebFallback(this.currentAgentId);
          })

          if (this.agent && this.currentAgentId.length > 0) {
            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                .fontSize(17)
                .fontColor([PaseoColors.DANGER_TEXT])
              Text('关闭当前标签')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.DANGER_TEXT)
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(14)
                .fontColor([PaseoColors.DANGER_TEXT])
            }
            .width('100%')
            .height(44)
            .padding({ left: 14, right: 14 })
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.DANGER_BG)
            .border({ width: 1, color: PaseoColors.DANGER_BORDER })
            .enabled(this.closingAgentId.length === 0)
            .onClick(() => {
              const target = this.agent;
              this.closeBottomSheet();
              this.requestCloseTab(target);
            })
          }
        }
        .width('100%')
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 2, bottom: this.safeBottom + 24 })
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  @Builder
  private activeSheetBuilder() {
    if (this.activeSheetType === 'mode') {
      this.modePickerSheetBuilder()
    } else if (this.activeSheetType === 'thinking') {
      this.thinkingPickerSheetBuilder()
    } else if (this.activeSheetType === 'option_select') {
      this.optionSelectSheetBuilder()
    } else if (this.activeSheetType === 'provider') {
      this.providerPickerSheetBuilder()
    } else if (this.activeSheetType === 'new_tab') {
      this.newTabInSessionSheetBuilder()
    } else if (this.activeSheetType === 'new_session') {
      this.newSessionFromChatSheetBuilder()
    } else if (this.activeSheetType === 'permissions') {
      this.permissionsSheetBuilder()
    } else if (this.activeSheetType === 'chat_more') {
      this.chatMoreSheetBuilder()
    } else {
      this.agentSwitcherSheetBuilder()
    }
  }

  @Builder
  private permissionCard(req: PermissionRequestItem) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_shield_fill'))
            .fontSize(12)
            .fontColor([PaseoColors.WARNING_CHIP_TEXT])
          Text('待审批')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.WARNING_CHIP_TEXT)
        }
        .backgroundColor(PaseoColors.WARNING_CHIP_BG)
        .borderRadius(6)
        .padding({ left: 7, right: 7, top: 3, bottom: 3 })

        Text(req.title.length > 0 ? req.title : req.name)
          .fontSize(PaseoType.BODY_SM)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.WARNING_TEXT)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (!this.showActiveSheet || this.activeSheetType !== 'permissions') {
          Text('全屏查看')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.WARNING_TEXT)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor('#3D2A0D')
            .onClick(() => {
              this.openBottomSheet('permissions');
            })
        }
      }
      .width('100%')

      if (req.description.length > 0) {
        Text(req.description)
          .fontSize(PaseoType.CAPTION)
          .lineHeight(18)
          .fontColor(PaseoColors.TEXT_SECONDARY)
          .width('100%')
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      if (req.preview.length > 0) {
        Text(req.preview)
          .fontSize(12)
          .fontFamily('monospace')
          .lineHeight(18)
          .fontColor(PaseoColors.TEXT_SECONDARY)
          .backgroundColor(PaseoColors.BG_CODE)
          .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
          .borderRadius(PaseoRadius.SM)
          .padding(10)
          .width('100%')
          .maxLines(5)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      if (req.actions.length > 0) {
        Row({ space: 8 }) {
          ForEach(req.actions, (act: PermissionActionOption) => {
            Button(act.label)
              .layoutWeight(1)
              .height(42)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(
                act.behavior === 'deny' || act.variant === 'danger'
                  ? PaseoColors.DANGER_SOLID
                  : (act.variant === 'secondary' ? PaseoColors.BG_CARD_ELEVATED : PaseoColors.SUCCESS)
              )
              .onClick(() => {
                const bh: 'allow' | 'deny' = act.behavior === 'deny' ? 'deny' : 'allow';
                this.submitPermission(req, bh, act.id);
              })
          }, (act: PermissionActionOption) => act.id)
        }
        .width('100%')
      } else {
        Row({ space: 10 }) {
          Button('拒绝')
            .layoutWeight(1)
            .height(42)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.DANGER_TEXT)
            .backgroundColor(PaseoColors.DANGER_BG)
            .borderRadius(PaseoRadius.MD)
            .onClick(() => {
              this.submitPermission(req, 'deny');
            })
          Button('允许执行')
            .layoutWeight(1)
            .height(42)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .backgroundColor(PaseoColors.SUCCESS)
            .borderRadius(PaseoRadius.MD)
            .onClick(() => {
              this.submitPermission(req, 'allow');
            })
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(15)
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(PaseoColors.WARNING_BG)
    .border({ width: 0.8, color: PaseoColors.WARNING_BORDER })
  }

  @Builder
  private planStepRow(step: PlanStepItem) {
    Row({ space: 8 }) {
      if (step.isCompleted()) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(13)
          .fontColor([PaseoColors.SUCCESS])
          .margin({ top: 2 })
      } else if (step.isInProgress()) {
        SymbolGlyph($r('sys.symbol.circle_lefthalf_inset_filled'))
          .fontSize(13)
          .fontColor([PaseoColors.SUCCESS])
          .margin({ top: 2 })
      } else {
        SymbolGlyph($r('sys.symbol.circle'))
          .fontSize(13)
          .fontColor([PaseoColors.TEXT_SUBTLE])
          .margin({ top: 2 })
      }

      Text(step.getDisplayText())
        .fontSize(13)
        .lineHeight(19)
        .fontWeight(step.isInProgress() ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(
          step.isCompleted()
            ? PaseoColors.TEXT_MUTED
            : (step.isInProgress() ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_SECONDARY)
        )
        .decoration({
          type: step.isCompleted() ? TextDecorationType.LineThrough : TextDecorationType.None,
          color: PaseoColors.TEXT_MUTED
        })
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  private extractedImagesStrip(images: Array<ExtractedImageRef>, keyPrefix: string, singleLarge: boolean = false) {
    if (images.length === 1 && singleLarge) {
      Column() {
        NativeImageView({
          source: images[0].url,
          alt: images[0].alt,
          workspaceRoot: this.getEffectiveWorkspaceCwd(),
          compact: false,
          autoHideIfMissing: true,
          onPreview: (uri: string, alt: string) => {
            this.openImagePreview(uri, alt);
          }
        })
      }
      .width('100%')
      .onClick(() => {
        // 阻止冒泡到外层工具卡片展开/收起
      })
    } else if (images.length > 0) {
      Scroll() {
        Row({ space: 8 }) {
          ForEach(images, (img: ExtractedImageRef, iIdx: number) => {
            Column({ space: 4 }) {
              NativeImageView({
                source: img.url,
                alt: img.alt,
                workspaceRoot: this.getEffectiveWorkspaceCwd(),
                compact: true,
                autoHideIfMissing: true,
                onPreview: (uri: string, alt: string) => {
                  this.openImagePreview(uri, alt);
                }
              })
              Text(img.alt)
                .fontSize(10)
                .fontColor(PaseoColors.TEXT_MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width(108)
            }
            .alignItems(HorizontalAlign.Start)
            .onClick(() => {
              this.openImageSourcePreview(img.url, img.alt);
            })
          }, (img: ExtractedImageRef, iIdx: number) => `${keyPrefix}_eximg_${iIdx}_${img.url}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')
    }
  }

  @Builder
  private forkTurnMenuBuilder(item: TimelineMessageItem) {
    Column({ space: 2 }) {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.arrow_triangle_divide'))
          .fontSize(16)
          .fontColor([PaseoColors.TEXT_PRIMARY])
        Text('分叉到新标签页')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
      }
      .width(196)
      .height(44)
      .padding({ left: 14, right: 14 })
      .borderRadius(PaseoRadius.SM)
      .onClick(() => {
        this.executeForkFromTurn(item, 'tab');
      })

      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.arrow_triangle_divide'))
          .fontSize(16)
          .fontColor([PaseoColors.TEXT_PRIMARY])
        Text('分叉到新工作区')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
      }
      .width(196)
      .height(44)
      .padding({ left: 14, right: 14 })
      .borderRadius(PaseoRadius.SM)
      .onClick(() => {
        this.executeForkFromTurn(item, 'workspace');
      })
    }
    .padding(6)
    .backgroundColor(PaseoColors.BG_CARD)
    .borderRadius(PaseoRadius.MD)
    .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
  }

  @Builder
  private promptSuggestionCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.wand_and_stars'))
            .fontSize(13)
            .fontColor([PaseoColors.ACCENT_TEXT])
        }
        .width(24)
        .height(24)
        .justifyContent(FlexAlign.Center)
        .borderRadius(8)
        .backgroundColor(PaseoColors.ACCENT_SOFT)

        Text('下一条建议')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.ACCENT_TEXT)

        Blank()

        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(11)
            .fontColor([PaseoColors.TEXT_MUTED])
        }
        .width(24)
        .height(24)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .onClick(() => {
          this.clearPromptSuggestion();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.promptSuggestionText)
        .fontSize(PaseoType.BODY_SM)
        .lineHeight(21)
        .fontColor(PaseoColors.TEXT_PRIMARY)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .onClick(() => {
          this.fillPromptSuggestion();
        })

      Row({ space: 8 }) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.square_and_pencil'))
            .fontSize(12)
            .fontColor([PaseoColors.ACCENT_TEXT])
          Text('填入')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.ACCENT_TEXT)
        }
        .height(32)
        .padding({ left: 13, right: 13 })
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.ACCENT_SOFT)
        .onClick(() => {
          this.fillPromptSuggestion();
        })

        Row({ space: 4 }) {
          SymbolGlyph(this.promptSuggestionCopied ? $r('sys.symbol.checkmark') : $r('sys.symbol.rectangle_on_rectangle'))
            .fontSize(12)
            .fontColor([this.promptSuggestionCopied ? PaseoColors.SUCCESS_TEXT : PaseoColors.TEXT_SECONDARY])
          Text(this.promptSuggestionCopied ? '已复制' : '复制')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.promptSuggestionCopied ? PaseoColors.SUCCESS_TEXT : PaseoColors.TEXT_PRIMARY)
        }
        .height(32)
        .padding({ left: 13, right: 13 })
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(this.promptSuggestionCopied ? PaseoColors.SUCCESS_BG : PaseoColors.BG_CARD_ELEVATED)
        .onClick(() => {
          this.copyPromptSuggestion();
        })

        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.arrow_up'))
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(['#FFFFFF'])
          Text(this.isSending ? '发送中' : '发送')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
        }
        .height(32)
        .padding({ left: 14, right: 14 })
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(this.isSending ? PaseoColors.BG_COMPOSER_DISABLED : PaseoColors.ACCENT_BG)
        .enabled(!this.isSending)
        .onClick(() => {
          this.sendPromptSuggestion();
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .alignItems(VerticalAlign.Center)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(14)
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(PaseoColors.BG_CARD)
  }

  @Builder
  private workGroupRow(entry: TimelineDisplayEntry) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        if (entry.isRunning) {
          TimelineItemStatusIndicator({
            status: 'running',
            indicatorSize: 13
          })
        } else if (entry.hasFailure) {
          Row()
            .width(6)
            .height(6)
            .borderRadius(3)
            .backgroundColor(PaseoColors.DANGER)
        }
        if (!entry.isRunning || this.isWorkGroupExpanded(entry.key)) {
          SymbolGlyph(
            this.isWorkGroupExpanded(entry.key)
              ? $r('sys.symbol.chevron_down')
              : $r('sys.symbol.wrench_and_screwdriver')
          )
            .fontSize(13)
            .fontColor([
              this.isWorkGroupExpanded(entry.key)
                ? PaseoColors.TEXT_SECONDARY
                : (entry.hasFailure ? PaseoColors.DANGER_TEXT : PaseoColors.TEXT_SUBTLE)
            ])
        }
        Text(entry.summaryLabel)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(
            this.isWorkGroupExpanded(entry.key) || entry.isRunning
              ? PaseoColors.TEXT_PRIMARY
              : PaseoColors.TEXT_SECONDARY
          )
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.isWorkGroupExpanded(entry.key)) {
          Text(`${entry.items.length} 步`)
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        } else {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(11)
            .fontColor([PaseoColors.CHEVRON])
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .alignItems(VerticalAlign.Center)
      .padding({ left: 12, right: 12, top: 9, bottom: 9 })
      .borderRadius(PaseoRadius.MD)
      .backgroundColor(
        this.isWorkGroupExpanded(entry.key)
          ? PaseoColors.BG_CARD
          : PaseoColors.BG_SURFACE
      )
      .border({
        width: 0.5,
        color: entry.hasFailure
          ? PaseoColors.DANGER_BORDER
          : (entry.isRunning
            ? PaseoColors.ACCENT_BORDER
            : (this.isWorkGroupExpanded(entry.key) ? PaseoColors.BORDER_DEFAULT : PaseoColors.BORDER_SUBTLE))
      })
      .stateStyles({
        pressed: {
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        }
      })
      .accessibilityText(
        this.isWorkGroupExpanded(entry.key)
          ? `${entry.summaryLabel}，已展开，轻点收起`
          : `${entry.summaryLabel}，${entry.isRunning ? '执行中，' : ''}已折叠，轻点展开 ${entry.items.length} 条过程`
      )
      .onClick(() => {
        this.toggleWorkGroupExpanded(entry.key);
      })

      if (this.isWorkGroupExpanded(entry.key)) {
        Row() {
          Column({ space: 2 }) {
            ForEach(entry.items, (child: TimelineMessageItem, childIdx: number) => {
              this.workGroupChildRow(
                child,
                childIdx < entry.timelineIndices.length ? entry.timelineIndices[childIdx] : -1
              )
            }, (child: TimelineMessageItem, childIdx: number) => {
              const idx = childIdx < entry.timelineIndices.length ? entry.timelineIndices[childIdx] : -1;
              return `${child.key}_${child.status}_${this.getTimelineItemVisualStatus(child, idx)}_${child.text.length}_${child.images.length}_${this.isWorkGroupChildExpanded(child)}`;
            })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 10, top: 2, bottom: 2 })
          .border({ width: { left: 1.5 }, color: entry.isRunning ? PaseoColors.ACCENT_BORDER : PaseoColors.BORDER_SUBTLE })
        }
        .width('100%')
        .padding({ left: 10 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private workGroupChildRow(child: TimelineMessageItem, timelineIdx: number) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        if (this.getTimelineItemVisualStatus(child, timelineIdx) === 'running') {
          TimelineItemStatusIndicator({
            status: 'running',
            indicatorSize: 13
          })
        } else {
          SymbolGlyph(this.getCompactWorkRowIcon(child))
            .fontSize(13)
            .fontColor([this.getCompactWorkRowIconColor(child)])
        }
        Text(getCompactWorkRowLabel(child))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(
            child.kind === 'reasoning'
              ? PaseoColors.INDIGO_TEXT
              : (this.isWorkItemFailed(child) ? PaseoColors.DANGER_TEXT : PaseoColors.TEXT_SECONDARY)
          )
          .maxLines(1)
          .flexShrink(0)
        if (child.kind === 'reasoning') {
          if (child.subtitle.length > 0) {
            Text(child.subtitle)
              .fontSize(11)
              .fontColor(PaseoColors.TEXT_SUBTLE)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          } else {
            Blank()
          }
        } else if (getCompactWorkRowPreview(child).length > 0) {
          Text(getCompactWorkRowPreview(child))
            .fontSize(12)
            .fontFamily('monospace')
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        } else {
          Blank()
        }
        if (this.getTimelineItemImages(child).length > 0) {
          Row({ space: 3 }) {
            SymbolGlyph($r('sys.symbol.picture'))
              .fontSize(10)
              .fontColor([PaseoColors.ACCENT_TEXT])
            Text(`${this.getTimelineItemImages(child).length} 图`)
              .fontSize(10)
              .fontColor(PaseoColors.ACCENT_TEXT)
          }
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.ACCENT_SOFT)
        }
        SymbolGlyph(
          this.isWorkGroupChildExpanded(child)
            ? $r('sys.symbol.chevron_down')
            : $r('sys.symbol.chevron_right')
        )
          .fontSize(10)
          .fontColor([PaseoColors.CHEVRON])
      }
      .width('100%')
      .constraintSize({ minHeight: 36 })
      .alignItems(VerticalAlign.Center)
      .padding({ left: 8, right: 8, top: 7, bottom: 7 })
      .borderRadius(PaseoRadius.SM)
      .backgroundColor(
        this.isWorkGroupChildExpanded(child)
          ? PaseoColors.BG_CARD_SUBTLE
          : Color.Transparent
      )
      .stateStyles({
        pressed: {
          .backgroundColor(PaseoColors.BG_CARD)
        }
      })
      .accessibilityText(
        `${getCompactWorkRowLabel(child)} ${getCompactWorkRowPreview(child)}，${this.isWorkGroupChildExpanded(child) ? '已展开，轻点收起' : '轻点查看详情'}`
      )
      .onClick(() => {
        this.toggleWorkGroupChildExpanded(child);
      })

      if (this.isWorkGroupChildExpanded(child)) {
        if (child.kind === 'reasoning') {
          Column({ space: 8 }) {
            NativeMarkdownView({
              content: child.text,
              workspaceRoot: this.getEffectiveWorkspaceCwd(),
              onImageClick: (uri: string, alt: string) => {
                this.openImagePreview(uri, alt);
              },
              onImageSourceClick: (source: string, alt: string) => {
                this.openImageSourcePreview(source, alt);
              }
            })
            if (this.getBareReasoningImages(child.text).length > 0) {
              this.extractedImagesStrip(this.getBareReasoningImages(child.text), `wg_r_${child.key}`, false)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
          .border({ width: { left: 2 }, color: PaseoColors.INDIGO_BORDER })
        } else {
          Column({ space: 6 }) {
            if (child.text.length > 0) {
              Text(child.text)
                .fontSize(12)
                .fontFamily('monospace')
                .lineHeight(18)
                .fontColor(PaseoColors.TEXT_MUTED)
                .width('100%')
            }
            if (this.getTimelineItemImages(child).length > 0) {
              if (this.getTimelineItemImages(child).length === 1) {
                NativeImageView({
                  source: this.getTimelineItemImages(child)[0].url,
                  alt: this.getTimelineItemImages(child)[0].alt,
                  workspaceRoot: this.getEffectiveWorkspaceCwd(),
                  compact: false,
                  autoHideIfMissing: true,
                  onPreview: (uri: string, alt: string) => {
                    this.openImagePreview(uri, alt);
                  }
                })
              } else {
                this.extractedImagesStrip(this.getTimelineItemImages(child), `wg_t_${child.key}`, false)
              }
            }
            if (child.detailText.length > 0) {
              Text(child.detailText)
                .fontSize(12)
                .fontFamily('monospace')
                .lineHeight(18)
                .fontColor(PaseoColors.TEXT_SECONDARY)
                .backgroundColor(PaseoColors.BG_CODE)
                .border({ width: 0.5, color: PaseoColors.BORDER_SUBTLE })
                .borderRadius(PaseoRadius.SM)
                .padding(10)
                .width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
          .border({ width: 0.5, color: PaseoColors.BORDER_SUBTLE })
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private timelineRow(item: TimelineMessageItem, index: number) {
    if (item.kind === 'user') {
      Row() {
        Blank()
        Column({ space: 6 }) {
          if (item.images.length > 0) {
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
              ForEach(item.images, (img: TimelineImageItem, imgIdx: number) => {
                Row() {
                  NativeImageView({
                    source: img.path,
                    alt: img.fileName,
                    workspaceRoot: this.agent ? this.agent.cwd : '',
                    localUriHint: img.localUri,
                    compact: true,
                    onPreview: (uri: string, alt: string) => {
                      this.openImagePreview(uri, alt);
                    }
                  })
                }
                .margin({ right: 6, bottom: 6 })
              }, (img: TimelineImageItem, imgIdx: number) => `${item.key}_img_${imgIdx}_${img.id}_${img.path}_${img.localUri}`)
            }
          }
          if (item.text.length > 0) {
            Text(item.text)
              .fontSize(PaseoType.BODY)
              .lineHeight(23)
              .fontColor('#FFFFFF')
          }
          if (item.subtitle.length > 0 && item.images.length === 0) {
            Text(item.subtitle)
              .fontSize(11)
              .fontColor('#DBEAFE')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .constraintSize({ maxWidth: '84%' })
        .padding({ left: 15, right: 15, top: 11, bottom: 11 })
        .borderRadius({ topLeft: 20, topRight: 20, bottomLeft: 20, bottomRight: 6 })
        .backgroundColor(PaseoColors.ACCENT_BG)
        .onClick(() => {
          this.copyContent(item.text);
        })
      }
      .width('100%')
    } else if (item.kind === 'assistant') {
      Column({ space: 8 }) {
        Row({ space: 6 }) {
          Row({ space: 6 }) {
            TimelineItemStatusIndicator({
              status: this.getTimelineItemVisualStatus(item, index),
              indicatorSize: 13
            })
            SymbolGlyph($r('sys.symbol.wand_and_stars'))
              .fontSize(12)
              .fontColor([PaseoColors.ACCENT_TEXT])
            Text(this.agent && this.agent.provider.length > 0 ? this.agent.provider : 'Agent')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_SECONDARY)
          }
          .alignItems(VerticalAlign.Center)

          Blank()

          if (item.timestamp.length > 0) {
            Text(formatRelativeTime(item.timestamp))
              .fontSize(11)
              .fontColor(PaseoColors.TEXT_SUBTLE)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        NativeMarkdownView({
          content: item.text,
          workspaceRoot: this.getEffectiveWorkspaceCwd(),
          onImageClick: (uri: string, alt: string) => {
            this.openImagePreview(uri, alt);
          },
          onImageSourceClick: (source: string, alt: string) => {
            this.openImageSourcePreview(source, alt);
          }
        })

        // 底部左侧快捷操作栏（Apple iOS 无框胶囊操作）
        Row({ space: 8 }) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.rectangle_on_rectangle'))
              .fontSize(12)
              .fontColor([PaseoColors.TEXT_SECONDARY])
            Text('复制')
              .fontSize(12)
              .fontColor(PaseoColors.TEXT_SECONDARY)
          }
          .height(28)
          .padding({ left: 10, right: 10 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .accessibilityText('复制此回复')
          .onClick(() => {
            this.copyContent(item.text);
          })

          Row({ space: 4 }) {
            if (this.forkingItemKey === item.key) {
              LoadingProgress()
                .width(12)
                .height(12)
                .color(PaseoColors.TEAL_TEXT)
            } else {
              SymbolGlyph($r('sys.symbol.arrow_triangle_divide'))
                .fontSize(12)
                .fontColor([PaseoColors.TEAL_TEXT])
            }
            Text(this.forkingItemKey === item.key ? '分叉中…' : '分叉')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEAL_TEXT)
          }
          .height(28)
          .padding({ left: 10, right: 10 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .accessibilityText('分叉此回复到新标签页或新工作区')
          .bindMenu(this.forkTurnMenuBuilder(item), {
            placement: Placement.BottomLeft,
            backgroundColor: PaseoColors.BG_CARD,
            backgroundBlurStyle: BlurStyle.COMPONENT_THICK
          })

          if (this.getTurnFooterLabel(item.key).length > 0) {
            Text(this.getTurnFooterLabel(item.key))
              .fontSize(11)
              .fontColor(PaseoColors.TEXT_SUBTLE)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .padding({ left: 4, right: 4, top: 6, bottom: 6 })
              .accessibilityText(this.getTurnFooterAccessibilityLabel(item.key))
              .onClick(() => {
                this.toggleTurnTimestampReveal(item.key);
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ top: 2 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 13 })
      .borderRadius(PaseoRadius.LG)
      .backgroundColor(PaseoColors.BG_CARD)
    } else if (item.kind === 'reasoning') {
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          TimelineItemStatusIndicator({
            status: this.getTimelineItemVisualStatus(item, index),
            indicatorSize: 13
          })
          SymbolGlyph(this.isReasoningExpanded(item.key) ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([PaseoColors.INDIGO_TEXT])
          Text('思考过程')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.INDIGO_TEXT)
          Text(item.subtitle)
            .fontSize(11)
            .fontColor(PaseoColors.TEXT_SUBTLE)
          if (this.getTimelineItemImages(item).length > 0) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.picture'))
                .fontSize(10)
                .fontColor([PaseoColors.ACCENT_TEXT])
              Text(`${this.getTimelineItemImages(item).length} 图`)
                .fontSize(10)
                .fontColor(PaseoColors.ACCENT_TEXT)
            }
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
          }
          Blank()
          Text(this.isReasoningExpanded(item.key) ? '收起' : '展开')
            .fontSize(11)
            .fontColor(PaseoColors.TEXT_SUBTLE)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ top: 2, bottom: 2 })
        .onClick(() => {
          this.toggleReasoningExpanded(item.key);
        })

        if (this.isReasoningExpanded(item.key)) {
          Column({ space: 8 }) {
            NativeMarkdownView({
              content: item.text,
              workspaceRoot: this.getEffectiveWorkspaceCwd(),
              onImageClick: (uri: string, alt: string) => {
                this.openImagePreview(uri, alt);
              },
              onImageSourceClick: (source: string, alt: string) => {
                this.openImageSourcePreview(source, alt);
              }
            })
            if (this.getBareReasoningImages(item.text).length > 0) {
              this.extractedImagesStrip(this.getBareReasoningImages(item.text), `r_exp_${item.key}`, false)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 10, top: 2, bottom: 2 })
          .border({ width: { left: 2 }, color: PaseoColors.INDIGO_BORDER })
        } else {
          if (item.text.trim().length > 0) {
            Text(this.getReasoningPreview(item.text))
              .fontSize(12)
              .fontColor(PaseoColors.TEXT_SUBTLE)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .onClick(() => {
                this.toggleReasoningExpanded(item.key);
              })
          }
          if (this.getTimelineItemImages(item).length > 0) {
            this.extractedImagesStrip(this.getTimelineItemImages(item), `r_col_${item.key}`, false)
          }
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 9, bottom: 9 })
      .borderRadius(PaseoRadius.MD)
      .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
      .border({
        width: 1,
        color: this.isReasoningExpanded(item.key) ? PaseoColors.INDIGO_BG : PaseoColors.BORDER_SUBTLE
      })
    } else if (item.kind === 'tool') {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          TimelineItemStatusIndicator({
            status: this.getTimelineItemVisualStatus(item, index),
            indicatorSize: 13
          })
          SymbolGlyph($r('sys.symbol.wrench_and_screwdriver'))
            .fontSize(12)
            .fontColor([PaseoColors.TEXT_MUTED])
          Text(item.title)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.getTimelineItemImages(item).length > 0) {
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.picture'))
                .fontSize(10)
                .fontColor([PaseoColors.ACCENT_TEXT])
              Text(`${this.getTimelineItemImages(item).length} 图`)
                .fontSize(10)
                .fontColor(PaseoColors.ACCENT_TEXT)
            }
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
          }
          Text(this.isExpanded(item.key) ? '收起' : '详情')
            .fontSize(11)
            .fontColor(PaseoColors.ACCENT_TEXT)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.toggleExpanded(item.key);
        })

        if (item.text.length > 0) {
          Text(item.text)
            .fontSize(12)
            .fontFamily('monospace')
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')
            .maxLines(this.isExpanded(item.key) ? 40 : 2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .onClick(() => {
              this.toggleExpanded(item.key);
            })
        }

        if (this.getTimelineItemImages(item).length > 0) {
          if (this.isExpanded(item.key) && this.getTimelineItemImages(item).length === 1) {
            NativeImageView({
              source: this.getTimelineItemImages(item)[0].url,
              alt: this.getTimelineItemImages(item)[0].alt,
              workspaceRoot: this.getEffectiveWorkspaceCwd(),
              compact: false,
              autoHideIfMissing: true,
              onPreview: (uri: string, alt: string) => {
                this.openImagePreview(uri, alt);
              }
            })
          } else {
            this.extractedImagesStrip(this.getTimelineItemImages(item), `t_${item.key}`, false)
          }
        }

        if (this.isExpanded(item.key) && item.detailText.length > 0) {
          Text(item.detailText)
            .fontSize(12)
            .fontFamily('monospace')
            .lineHeight(18)
            .fontColor(PaseoColors.TEXT_SECONDARY)
            .backgroundColor(PaseoColors.BG_CODE)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
            .borderRadius(PaseoRadius.SM)
            .padding(10)
            .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .borderRadius(PaseoRadius.MD)
      .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
      .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
    } else if (item.kind === 'todo' && item.todoItems.length > 0) {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          TimelineItemStatusIndicator({
            status: this.getTimelineItemVisualStatus(item, index),
            indicatorSize: 13
          })
          SymbolGlyph($r('sys.symbol.list_checkmark'))
            .fontSize(14)
            .fontColor([PaseoColors.SUCCESS])
          Text('计划')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Blank()
          Text(`${this.getPlanCompletedCount(item.todoItems)}/${item.todoItems.length}`)
            .fontSize(12)
            .fontFamily('monospace')
            .fontWeight(FontWeight.Medium)
            .fontColor(
              this.getPlanCompletedCount(item.todoItems) === item.todoItems.length
                ? PaseoColors.SUCCESS_TEXT
                : PaseoColors.TEXT_MUTED
            )
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 绿色进度条（与桌面端计划卡片保持一致）
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(3)
            .borderRadius(2)
            .backgroundColor(PaseoColors.BORDER_SUBTLE)
          Row()
            .width(`${this.getPlanProgressPercent(item.todoItems)}%`)
            .height(3)
            .borderRadius(2)
            .backgroundColor(PaseoColors.SUCCESS)
        }
        .width('100%')
        .height(3)

        Column({ space: 6 }) {
          ForEach(item.todoItems, (step: PlanStepItem, sIdx: number) => {
            this.planStepRow(step)
          }, (step: PlanStepItem, sIdx: number) => `${item.key}_st_${sIdx}_${step.status}_${step.text}`)
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 12 })
      .borderRadius(PaseoRadius.MD)
      .backgroundColor(PaseoColors.BG_CARD)
      .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
    } else if (item.kind === 'bot_delegation') {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          TimelineItemStatusIndicator({
            status: this.getTimelineItemVisualStatus(item, index),
            indicatorSize: 13
          })
          Row() {
            SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
              .fontSize(15)
              .fontColor([PaseoColors.INDIGO_TEXT])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(8)
          .backgroundColor(PaseoColors.INDIGO_BG)

          Column({ space: 2 }) {
            if (item.title.length > 0) {
              Text(item.title)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.INDIGO_TEXT)
            }
            Text(item.text)
              .fontSize(13)
              .lineHeight(20)
              .fontColor(PaseoColors.TEXT_PRIMARY)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (item.actionAgentId.length > 0) {
            Row({ space: 4 }) {
              Text(item.subtitle.length > 0 ? item.subtitle : '查看运行')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(12)
                .fontColor(['#FFFFFF'])
            }
            .height(30)
            .padding({ left: 10, right: 8 })
            .borderRadius(PaseoRadius.SM)
            .backgroundColor(PaseoColors.INDIGO_BORDER)
            .onClick(() => {
              this.switchToAgentId(item.actionAgentId);
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(12)
      .borderRadius(PaseoRadius.MD)
      .backgroundColor(PaseoColors.BG_CARD)
      .border({ width: 1, color: PaseoColors.INDIGO_BORDER })
    } else if (item.kind === 'error') {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          TimelineItemStatusIndicator({
            status: 'failed',
            indicatorSize: 13
          })
          Text('执行错误')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.DANGER_TEXT)
        }
        .alignItems(VerticalAlign.Center)
        Text(item.text)
          .fontSize(13)
          .lineHeight(20)
          .fontColor('#FEE2E2')
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(12)
      .borderRadius(PaseoRadius.MD)
      .backgroundColor(PaseoColors.DANGER_BG)
      .border({ width: 1, color: PaseoColors.DANGER_BORDER })
    } else {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          TimelineItemStatusIndicator({
            status: this.getTimelineItemVisualStatus(item, index),
            indicatorSize: 13
          })
          if (item.title.length > 0) {
            Text(item.title)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
          } else {
            Text(item.text)
              .fontSize(13)
              .lineHeight(20)
              .fontColor(PaseoColors.TEXT_SECONDARY)
              .layoutWeight(1)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        if (item.title.length > 0) {
          Text(item.text)
            .fontSize(13)
            .lineHeight(20)
            .fontColor(PaseoColors.TEXT_SECONDARY)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(12)
      .borderRadius(PaseoRadius.MD)
      .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
      .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
    }
  }

  @Builder
  private composerAutocompletePanel() {
    Column({ space: 6 }) {
      if (this.composerPopupMode === 'plan') {
        // 计划浮层面板（点击底部「计划 x/y ^」展开）
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.list_checkmark'))
            .fontSize(14)
            .fontColor([PaseoColors.SUCCESS])
          Text('计划')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Blank()
          Text(`${this.getPlanCompletedCount(this.latestPlanSteps)}/${this.latestPlanSteps.length}`)
            .fontSize(12)
            .fontFamily('monospace')
            .fontWeight(FontWeight.Medium)
            .fontColor(
              this.latestPlanSteps.length > 0 &&
                this.getPlanCompletedCount(this.latestPlanSteps) === this.latestPlanSteps.length
                ? PaseoColors.SUCCESS_TEXT
                : PaseoColors.TEXT_MUTED
            )

          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([PaseoColors.TEXT_MUTED])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(6)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            this.closeComposerPopup();
          })
        }
        .width('100%')
        .padding({ left: 12, right: 8, top: 10, bottom: 2 })

        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(3)
            .borderRadius(2)
            .backgroundColor(PaseoColors.BORDER_SUBTLE)
          Row()
            .width(`${this.getPlanProgressPercent(this.latestPlanSteps)}%`)
            .height(3)
            .borderRadius(2)
            .backgroundColor(PaseoColors.SUCCESS)
        }
        .width('100%')
        .height(3)
        .padding({ left: 12, right: 12 })

        if (this.latestPlanSteps.length === 0) {
          Text('当前会话暂无执行计划')
            .fontSize(12)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 12 })
        } else {
          Scroll() {
            Column({ space: 7 }) {
              ForEach(this.latestPlanSteps, (step: PlanStepItem, sIdx: number) => {
                this.planStepRow(step)
              }, (step: PlanStepItem, sIdx: number) => `pop_plan_${sIdx}_${step.status}_${step.text}`)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 4, bottom: 10 })
          }
          .scrollable(ScrollDirection.Vertical)
          .align(Alignment.Top)
          .edgeEffect(EdgeEffect.Spring)
          .constraintSize({ maxHeight: 220 })
          .scrollBar(BarState.Auto)
          .width('100%')
        }
      } else if (this.composerPopupMode === 'metrics') {
        // Tokens 速率与上下文用量详情浮层
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.bolt_fill'))
            .fontSize(14)
            .fontColor([this.isAgentRunning() ? PaseoColors.WARNING : PaseoColors.ACCENT_TEXT])
          Text('Tokens 速率与用量')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Blank()
          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([PaseoColors.TEXT_MUTED])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(6)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            this.closeComposerPopup();
          })
        }
        .width('100%')
        .padding({ left: 12, right: 8, top: 10, bottom: 2 })

        Scroll() {
          Column({ space: 10 }) {
          Row({ space: 10 }) {
            Column({ space: 3 }) {
              Text('输出速率')
                .fontSize(11)
                .fontColor(PaseoColors.TEXT_MUTED)
              Text(this.tokenSpeedValue > 0 ? this.formatTokenSpeedLabel() : (this.isAgentRunning() ? '测速中…' : '暂无速率'))
                .fontSize(18)
                .fontFamily('monospace')
                .fontWeight(FontWeight.Bold)
                .fontColor(this.tokenSpeedValue > 0 ? PaseoColors.WARNING_TEXT : PaseoColors.TEXT_SECONDARY)
              Text(
                this.tokenSpeedSource === 'turn_speed_live'
                  ? '来源：Turn Speed 实时流速率（与电脑端同源）'
                  : (this.tokenSpeedSource === 'turn_speed_decode'
                    ? '来源：Turn Speed 解码速率（与电脑端同源）'
                    : (this.tokenSpeedSource === 'observatory'
                      ? (this.tokenSpeedArrival ? '来源：主机日志到达速率（2分钟均值）' : '来源：主机日志实时统计（2分钟均值）')
                      : (this.tokenSpeedSource === 'metric'
                        ? '来源：供应商指标（兜底）'
                        : '来源：最近一轮输出估算（兜底）')))
              )
                .fontSize(10)
                .fontColor(PaseoColors.TEXT_SUBTLE)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (this.currentUsage && this.currentUsage.getContextPercent() >= 0) {
              Column({ space: 3 }) {
                Text('上下文占用')
                  .fontSize(11)
                  .fontColor(PaseoColors.TEXT_MUTED)
                Text(`${this.currentUsage.getContextPercent()}%`)
                  .fontSize(18)
                  .fontFamily('monospace')
                  .fontWeight(FontWeight.Bold)
                  .fontColor(
                    this.currentUsage.getContextPercent() >= 85
                      ? PaseoColors.DANGER_TEXT
                      : (this.currentUsage.getContextPercent() >= 65 ? PaseoColors.WARNING_TEXT : PaseoColors.TEAL_TEXT)
                  )
                Text(
                  `${this.formatCompactTokens(
                    this.currentUsage.contextWindowUsedTokens > 0
                      ? this.currentUsage.contextWindowUsedTokens
                      : (this.currentUsage.inputTokens + this.currentUsage.cachedInputTokens)
                  )} / ${this.formatCompactTokens(this.currentUsage.contextWindowMaxTokens)}`
                )
                  .fontSize(10)
                  .fontFamily('monospace')
                  .fontColor(PaseoColors.TEXT_SUBTLE)
              }
              .alignItems(HorizontalAlign.End)
            }
          }
          .width('100%')

          if (this.currentUsage && this.currentUsage.hasData()) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('输入')
                  .fontSize(10)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
                Text(this.formatCompactTokens(this.currentUsage.inputTokens))
                  .fontSize(12)
                  .fontFamily('monospace')
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .padding(8)
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(PaseoColors.BG_CARD_SUBTLE)

              Column({ space: 2 }) {
                Text('缓存命中')
                  .fontSize(10)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
                Text(this.formatCompactTokens(this.currentUsage.cachedInputTokens))
                  .fontSize(12)
                  .fontFamily('monospace')
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEAL_TEXT)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .padding(8)
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(PaseoColors.BG_CARD_SUBTLE)

              Column({ space: 2 }) {
                Text('输出')
                  .fontSize(10)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
                Text(this.formatCompactTokens(this.currentUsage.outputTokens))
                  .fontSize(12)
                  .fontFamily('monospace')
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.ACCENT_TEXT)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .padding(8)
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
            }
            .width('100%')
          }

          if (this.currentMetrics.length > 0) {
            Column({ space: 4 }) {
              ForEach(this.currentMetrics, (m: AgentMetricItem, mIdx: number) => {
                Row() {
                  Text(m.label)
                    .fontSize(11)
                    .fontColor(PaseoColors.TEXT_MUTED)
                  Blank()
                  Text(m.value)
                    .fontSize(11)
                    .fontFamily('monospace')
                    .fontWeight(FontWeight.Medium)
                    .fontColor(
                      m.tone === 'danger'
                        ? PaseoColors.DANGER_TEXT
                        : (m.tone === 'warning'
                          ? PaseoColors.WARNING_TEXT
                          : (m.tone === 'ok' ? PaseoColors.SUCCESS_TEXT : PaseoColors.TEXT_PRIMARY))
                    )
                }
                .width('100%')
              }, (m: AgentMetricItem, mIdx: number) => `metric_${mIdx}_${m.label}_${m.value}`)
            }
            .width('100%')
            .padding({ top: 4 })
          }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 4, bottom: 12 })
        }
        .scrollable(ScrollDirection.Vertical)
        .align(Alignment.Top)
        .edgeEffect(EdgeEffect.Spring)
        .constraintSize({ maxHeight: 240 })
        .scrollBar(BarState.Auto)
        .width('100%')
      } else if (this.composerPopupMode === 'bookmarks') {
        // 快捷书签列表浮层（点击书签直接原样拼接到聊天输入框末尾）
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.bookmark_fill'))
            .fontSize(14)
            .fontColor([PaseoColors.ACCENT_TEXT])
          Text('快捷书签')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          if (this.quickBookmarks.length > 0) {
            Text(`${this.quickBookmarks.length} 条`)
              .fontSize(11)
              .fontFamily('monospace')
              .fontColor(PaseoColors.TEXT_MUTED)
          }
          Blank()
          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([PaseoColors.TEXT_MUTED])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(6)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            this.closeComposerPopup();
          })
        }
        .width('100%')
        .padding({ left: 12, right: 8, top: 10, bottom: 2 })

        if (this.quickBookmarks.length === 0) {
          Text('暂无快捷书签，请在首页「设置」中添加')
            .fontSize(12)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 12 })
        } else {
          Scroll() {
            Column({ space: 6 }) {
              ForEach(this.quickBookmarks, (bm: QuickBookmarkItem, bmIdx: number) => {
                Row({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.bookmark'))
                    .fontSize(12)
                    .fontColor([PaseoColors.ACCENT_TEXT])
                  Text(bm.text)
                    .fontSize(13)
                    .lineHeight(19)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                    .maxLines(3)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
                .padding({ left: 10, right: 10, top: 9, bottom: 9 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
                .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
                .onClick(() => {
                  this.appendQuickBookmarkToInput(bm);
                })
              }, (bm: QuickBookmarkItem, bmIdx: number) => `pop_bm_${bm.id}_${bmIdx}_${bm.text}`)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 4, bottom: 10 })
          }
          .scrollable(ScrollDirection.Vertical)
          .align(Alignment.Top)
          .edgeEffect(EdgeEffect.Spring)
          .constraintSize({ maxHeight: 220 })
          .scrollBar(BarState.Auto)
          .width('100%')
        }
      } else if (this.composerPopupMode === 'bots') {
        // 添加 Bot 委派目标浮层（对齐 PC Paseo addAttachmentSource: bot-delegation）
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
            .fontSize(15)
            .fontColor([PaseoColors.INDIGO_TEXT])
          Text('添加 Bot')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .layoutWeight(1)

          if (this.isSearchingBots) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(PaseoColors.INDIGO)
          }

          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([PaseoColors.TEXT_MUTED])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(6)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            this.closeComposerPopup();
          })
        }
        .width('100%')
        .padding({ left: 10, right: 8, top: 8, bottom: 2 })

        Row() {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(14)
              .fontColor([PaseoColors.TEXT_SUBTLE])
            TextInput({ placeholder: '搜索 Bot', text: this.botSearchQuery })
              .layoutWeight(1)
              .height(34)
              .fontSize(13)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .placeholderColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(Color.Transparent)
              .padding({ left: 0, right: 0 })
              .onChange((val: string) => {
                this.onBotSearchQueryChanged(val);
              })
            if (this.botSearchQuery.length > 0) {
              Row() {
                SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                  .fontSize(14)
                  .fontColor([PaseoColors.TEXT_SUBTLE])
              }
              .width(24)
              .height(24)
              .justifyContent(FlexAlign.Center)
              .onClick(() => {
                this.onBotSearchQueryChanged('');
              })
            }
          }
          .width('100%')
          .height(36)
          .padding({ left: 10, right: 8 })
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(PaseoColors.BG_INPUT)
          .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
        }
        .width('100%')
        .padding({ left: 8, right: 8, bottom: 2 })

        if (this.botSearchError.length > 0) {
          Text(this.botSearchError)
            .fontSize(12)
            .fontColor(PaseoColors.DANGER_TEXT)
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 12 })
        } else if (!this.isSearchingBots && this.botDelegationTargets.length === 0) {
          Text(this.botSearchQuery.trim().length > 0 ? '未找到匹配的 Bot' : '当前主机暂无可委派的 Bot')
            .fontSize(12)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 12 })
        } else {
          List({ space: 4 }) {
            ForEach(this.botDelegationTargets, (target: BotDelegationTarget) => {
              ListItem() {
                Row({ space: 10 }) {
                  Row() {
                    Text(target.getBadgeLetter())
                      .fontSize(13)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#0F172A')
                  }
                  .width(30)
                  .height(30)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(9)
                  .backgroundColor(target.color)

                  Column({ space: 2 }) {
                    Text(target.title)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(PaseoColors.TEXT_PRIMARY)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (target.subtitle.length > 0) {
                      Text(target.subtitle)
                        .fontSize(11)
                        .fontColor(PaseoColors.TEXT_MUTED)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (this.getSelectedBotDelegationId() === target.id) {
                    SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                      .fontSize(16)
                      .fontColor([PaseoColors.INDIGO])
                  }
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(
                  this.getSelectedBotDelegationId() === target.id
                    ? PaseoColors.INDIGO_BG
                    : PaseoColors.BG_CARD_SUBTLE
                )
                .border({
                  width: 1,
                  color: this.getSelectedBotDelegationId() === target.id
                    ? PaseoColors.INDIGO_BORDER
                    : Color.Transparent
                })
                .onClick(() => {
                  this.selectBotDelegationTarget(target);
                })
              }
            }, (target: BotDelegationTarget) => `bdel_opt_${target.id}_${target.title}_${this.getSelectedBotDelegationId() === target.id}`)
          }
          .constraintSize({ maxHeight: 204 })
          .width('100%')
          .padding({ left: 8, right: 8, bottom: 8 })
          .edgeEffect(EdgeEffect.Spring)
        }
      } else if (this.composerPopupMode === 'files') {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.folder_fill'))
            .fontSize(14)
            .fontColor([PaseoColors.TEAL_TEXT])
          Text(
            this.composerQuery.length > 0
              ? `@files · ${this.composerQuery}`
              : '@files · 选择工作区文件/目录'
          )
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          if (this.isSearchingFiles) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(PaseoColors.TEAL)
          }

          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([PaseoColors.TEXT_MUTED])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(6)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            this.closeComposerPopup();
          })
        }
        .width('100%')
        .padding({ left: 10, right: 8, top: 8, bottom: 4 })

        if (!this.isSearchingFiles && this.fileSuggestions.length === 0) {
          Text(this.getEffectiveWorkspaceCwd().length === 0 ? '当前会话未绑定工作目录' : '未匹配到文件，继续输入关键词搜索...')
            .fontSize(12)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 12 })
        } else {
          List({ space: 4 }) {
            ForEach(this.fileSuggestions, (entry: WorkspaceFileSuggestion) => {
              ListItem() {
                Row({ space: 8 }) {
                  SymbolGlyph(entry.isDirectory() ? $r('sys.symbol.folder_fill') : $r('sys.symbol.doc_text'))
                    .fontSize(15)
                    .fontColor([entry.isDirectory() ? PaseoColors.WARNING : PaseoColors.TEAL_TEXT])

                  Column({ space: 1 }) {
                    Text(entry.getBaseName())
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(PaseoColors.TEXT_PRIMARY)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (entry.getParentDir().length > 0) {
                      Text(entry.getParentDir())
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontColor(PaseoColors.TEXT_SUBTLE)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (entry.isDirectory()) {
                    Text('引用')
                      .fontSize(11)
                      .fontColor(PaseoColors.TEAL_TEXT)
                      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                      .borderRadius(6)
                      .backgroundColor(PaseoColors.TEAL_BG)
                      .onClick(() => {
                        this.selectFileSuggestion(entry);
                      })

                    SymbolGlyph($r('sys.symbol.chevron_right'))
                      .fontSize(13)
                      .fontColor([PaseoColors.TEXT_MUTED])
                  }
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
                .onClick(() => {
                  if (entry.isDirectory()) {
                    this.drillIntoDirectory(entry);
                  } else {
                    this.selectFileSuggestion(entry);
                  }
                })
              }
            }, (entry: WorkspaceFileSuggestion) => `${entry.kind}_${entry.path}`)
          }
          .constraintSize({ maxHeight: 204 })
          .width('100%')
          .padding({ left: 8, right: 8, bottom: 8 })
          .edgeEffect(EdgeEffect.Spring)
        }
      } else {
        // /commands 与 /skills 选择面板
        Row({ space: 6 }) {
          Row() {
            Text('全部')
              .fontSize(11)
              .fontWeight(this.composerPopupMode === 'slash_all' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.composerPopupMode === 'slash_all' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
          }
          .height(26)
          .padding({ left: 9, right: 9 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.composerPopupMode === 'slash_all' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            this.composerPopupMode = 'slash_all';
          })

          Row() {
            Text(`/commands (${this.getCommandCount()})`)
              .fontSize(11)
              .fontWeight(this.composerPopupMode === 'commands' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.composerPopupMode === 'commands' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
          }
          .height(26)
          .padding({ left: 9, right: 9 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.composerPopupMode === 'commands' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            this.composerPopupMode = 'commands';
          })

          Row() {
            Text(`/skills (${this.getSkillCount()})`)
              .fontSize(11)
              .fontWeight(this.composerPopupMode === 'skills' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.composerPopupMode === 'skills' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
          }
          .height(26)
          .padding({ left: 9, right: 9 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.composerPopupMode === 'skills' ? PaseoColors.INDIGO_BORDER : PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            this.composerPopupMode = 'skills';
          })

          Blank()

          if (this.isLoadingCommands) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(PaseoColors.ACCENT)
          }

          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(12)
              .fontColor([PaseoColors.TEXT_MUTED])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(6)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            this.closeComposerPopup();
          })
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 8, bottom: 4 })

        if (!this.isLoadingCommands && this.getFilteredCommands().length === 0) {
          Text(
            this.availableCommands.length === 0
              ? '当前 Agent 未上报可用的 /commands 或 /skills'
              : (this.composerQuery.trim().length === 0
                ? (this.composerPopupMode === 'skills'
                  ? '当前 Agent 暂无可用的 /skills'
                  : (this.composerPopupMode === 'commands'
                    ? '当前 Agent 暂无可用的 /commands'
                    : '当前 Agent 未上报可用的 /commands 或 /skills'))
                : `未找到匹配 "/${this.composerQuery}" 的命令或技能`)
          )
            .fontSize(12)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 12 })
        } else {
          List({ space: 4 }) {
            ForEach(this.getFilteredCommands(), (cmd: AgentSlashCommandItem) => {
              ListItem() {
                Row({ space: 8 }) {
                  Text(cmd.isSkill() ? 'SKILL' : 'CMD')
                    .fontSize(9)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(cmd.isSkill() ? PaseoColors.INDIGO_TEXT : PaseoColors.ACCENT_TEXT)
                    .backgroundColor(cmd.isSkill() ? PaseoColors.INDIGO_BG : PaseoColors.ACCENT_SOFT)
                    .border({
                      width: 1,
                      color: cmd.isSkill() ? PaseoColors.INDIGO_BORDER : PaseoColors.ACCENT_BORDER
                    })
                    .borderRadius(5)
                    .padding({ left: 5, right: 5, top: 2, bottom: 2 })

                  Column({ space: 2 }) {
                    Row({ space: 6 }) {
                      Text(`/${cmd.name}`)
                        .fontSize(13)
                        .fontFamily('monospace')
                        .fontWeight(FontWeight.Medium)
                        .fontColor(PaseoColors.TEXT_PRIMARY)
                      if (cmd.argumentHint.length > 0) {
                        Text(cmd.argumentHint)
                          .fontSize(11)
                          .fontColor(PaseoColors.TEXT_SUBTLE)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                      }
                    }
                    .width('100%')

                    if (cmd.description.length > 0) {
                      Text(cmd.description)
                        .fontSize(11)
                        .fontColor(PaseoColors.TEXT_MUTED)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
                .onClick(() => {
                  this.selectCommandSuggestion(cmd);
                })
              }
            }, (cmd: AgentSlashCommandItem) => `${cmd.kind}_${cmd.name}`)
          }
          .constraintSize({ maxHeight: this.keyboardHeight > 0 ? 176 : 216 })
          .width('100%')
          .padding({ left: 8, right: 8, bottom: 8 })
          .edgeEffect(EdgeEffect.Spring)
        }
      }
    }
    .width('100%')
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(PaseoColors.BG_GLASS)
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .border({ width: 0.5, color: PaseoColors.BORDER_DEFAULT })
    .shadow({ radius: 22, color: 'rgba(0,0,0,0.48)', offsetY: -4 })
  }

  @Builder
  private imageLightboxOverlay() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        if (this.previewLoading) {
          Column({ space: 12 }) {
            LoadingProgress()
              .width(38)
              .height(38)
              .color(PaseoColors.ACCENT)
            Text('正在从主机拉取原图…')
              .fontSize(13)
              .fontColor(PaseoColors.TEXT_SECONDARY)
          }
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        } else if (this.previewErrorText.length > 0) {
          Column({ space: 12 }) {
            SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
              .fontSize(32)
              .fontColor([PaseoColors.DANGER])
            Text('图片无法显示')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_PRIMARY)
            Text(this.previewErrorText)
              .fontSize(12)
              .fontColor(PaseoColors.TEXT_MUTED)
              .textAlign(TextAlign.Center)
              .padding({ left: 28, right: 28 })
            if (this.previewImageSource.length > 0) {
              Button('重试加载')
                .height(38)
                .fontSize(13)
                .fontColor('#FFFFFF')
                .backgroundColor(PaseoColors.ACCENT_BG)
                .borderRadius(PaseoRadius.MD)
                .padding({ left: 16, right: 16 })
                .onClick(() => {
                  this.openImageSourcePreview(this.previewImageSource, this.previewImageAlt, true);
                })
            }
          }
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        } else if (this.previewImageUri.length > 0) {
          Image(this.previewImageUri)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .scale({ x: this.previewScale, y: this.previewScale })
            .translate({ x: this.previewOffsetX, y: this.previewOffsetY })
            .onError(() => {
              this.previewErrorText = '图片解码失败';
            })
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(PaseoColors.BG_SCRIM)
      .gesture(
        GestureGroup(GestureMode.Parallel,
          GestureGroup(GestureMode.Exclusive,
            TapGesture({ count: 2 })
              .onAction(() => {
                this.togglePreviewZoom();
              }),
            TapGesture({ count: 1 })
              .onAction(() => {
                this.handlePreviewSingleTap();
              })
          ),
          PinchGesture({ fingers: 2 })
            .onActionUpdate((event: GestureEvent) => {
              const next = Math.max(1, Math.min(4, this.previewLastScale * event.scale));
              this.previewScale = next;
              if (next <= 1.02) {
                this.previewOffsetX = 0;
                this.previewOffsetY = 0;
                this.previewLastOffsetX = 0;
                this.previewLastOffsetY = 0;
              }
            })
            .onActionEnd(() => {
              this.previewLastScale = this.previewScale;
            }),
          PanGesture({ fingers: 1 })
            .onActionUpdate((event: GestureEvent) => {
              if (this.previewScale > 1.05) {
                this.previewOffsetX = this.previewLastOffsetX + event.offsetX;
                this.previewOffsetY = this.previewLastOffsetY + event.offsetY;
              }
            })
            .onActionEnd(() => {
              if (this.previewScale > 1.05) {
                this.previewLastOffsetX = this.previewOffsetX;
                this.previewLastOffsetY = this.previewOffsetY;
              }
            })
        )
      )

      Row({ space: 10 }) {
        Text(this.previewImageAlt.length > 0 ? this.previewImageAlt : '图片预览')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.previewScale > 1.05) {
          Button('还原')
            .height(34)
            .fontSize(12)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
            .borderRadius(PaseoRadius.SM)
            .padding({ left: 10, right: 10 })
            .onClick(() => {
              this.resetPreviewZoom();
            })
        }

        Button('关闭')
          .height(32)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .borderRadius(PaseoRadius.PILL)
          .padding({ left: 14, right: 14 })
          .onClick(() => {
            this.closeImagePreview();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.safeTop + 10, bottom: 12 })
      .backgroundColor('#B3000000')
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)

      if (!this.previewLoading && this.previewErrorText.length === 0 && this.previewImageUri.length > 0) {
        Column({ space: 10 }) {
          Row({ space: 10 }) {
            SaveButton({
              icon: SaveIconStyle.LINES,
              text: SaveDescription.SAVE_IMAGE,
              buttonType: ButtonType.Capsule
            })
              .height(38)
              .fontSize(13)
              .iconSize(15)
              .fontColor('#FFFFFF')
              .iconColor('#FFFFFF')
              .backgroundColor(PaseoColors.ACCENT_BG)
              .padding({ left: 16, right: 16 })
              .onClick((_event: ClickEvent, result: SaveButtonOnClickResult) => {
                this.handleSavePreviewImageToGallery(result);
              })

            Text(this.previewScale > 1.05 ? '轻点还原 · 双击缩放' : '轻点收起 · 双击放大')
              .fontSize(11)
              .fontColor(PaseoColors.TEXT_SECONDARY)
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .borderRadius(PaseoRadius.PILL)
              .backgroundColor(PaseoColors.BG_GLASS)
              .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
          }
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .position({ x: 0, y: '100%' })
        .markAnchor({ x: 0, y: 66 + this.safeBottom })
      }
    }
    .width('100%')
    .height('100%')
    .zIndex(999)
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          // Apple iOS 顶部导航栏（毛玻璃质感 + 圆形按钮 + 0.5vp 发丝分隔线）
          Column({ space: 8 }) {
            // 第一行：iOS 圆形返回 + 会话标题与状态 + 圆形控制栏/更多按钮
            Row({ space: 10 }) {
              Row() {
                SymbolGlyph($r('sys.symbol.chevron_left'))
                  .fontSize(17)
                  .fontColor([PaseoColors.ACCENT])
              }
              .width(34)
              .height(34)
              .justifyContent(FlexAlign.Center)
              .borderRadius(PaseoRadius.PILL)
              .backgroundColor(PaseoColors.BG_CARD)
              .responseRegion({ x: -5, y: -5, width: 44, height: 44 })
              .accessibilityText('返回工作区列表')
              .onClick(() => {
                this.pathStack.pop();
              })

              Column({ space: 2 }) {
                Row({ space: 6 }) {
                  SessionStatusIndicator({
                    bucket: this.getCurrentStateBucket(),
                    indicatorSize: 13
                  })

                  Text(this.getSessionDisplayName())
                    .fontSize(PaseoType.TITLE_SM)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                .width('100%')

                Row({ space: 5 }) {
                  Text(
                    this.getSessionSubtitle().length > 0
                      ? `${this.getSessionSubtitle()} · ${this.agent ? this.agent.getCurrentModeLabel() : ''}`
                      : (this.agent ? `${this.agent.getCurrentModeLabel()} · ${this.getProviderChipLabel()}` : this.getStatusLabel())
                  )
                    .fontSize(11.5)
                    .fontColor(PaseoColors.TEXT_SUBTLE)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .onClick(() => {
                this.showChatControls = !this.showChatControls;
              })

              // Apple iOS 圆形折叠/展开控制栏按钮
              Row() {
                SymbolGlyph($r('sys.symbol.slider_horizontal_2'))
                  .fontSize(15)
                  .fontColor([this.showChatControls ? '#FFFFFF' : PaseoColors.TEXT_PRIMARY])
              }
              .width(34)
              .height(34)
              .justifyContent(FlexAlign.Center)
              .borderRadius(PaseoRadius.PILL)
              .backgroundColor(this.showChatControls ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
              .responseRegion({ x: -5, y: -5, width: 44, height: 44 })
              .accessibilityText('展开或收起会话控制条')
              .onClick(() => {
                this.showChatControls = !this.showChatControls;
              })

              // Apple iOS 圆形更多操作按钮
              Row() {
                SymbolGlyph($r('sys.symbol.more'))
                  .fontSize(16)
                  .fontColor([PaseoColors.TEXT_PRIMARY])
              }
              .width(34)
              .height(34)
              .justifyContent(FlexAlign.Center)
              .borderRadius(PaseoRadius.PILL)
              .backgroundColor(PaseoColors.BG_CARD)
              .responseRegion({ x: -5, y: -5, width: 44, height: 44 })
              .accessibilityText('更多会话操作与显示设置')
              .onClick(() => {
                this.openChatMoreSheet();
              })
            }
            .width('100%')

            // 多标签栏：Apple iOS 无框胶囊标签页
            if (this.siblingAgents.length > 1 || this.showChatControls) {
              Row({ space: 6 }) {
                Scroll() {
                  Row({ space: 6 }) {
                    ForEach(this.siblingAgents, (ag: AgentSummary, idx: number) => {
                      Row({ space: 4 }) {
                        Row({ space: 6 }) {
                          SessionStatusIndicator({
                            bucket: ag.deriveStateBucket(),
                            indicatorSize: 11
                          })
                          Text(this.getTabLabel(ag, idx))
                            .fontSize(12)
                            .fontWeight(ag.id === this.currentAgentId ? FontWeight.Medium : FontWeight.Normal)
                            .fontColor(ag.id === this.currentAgentId ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_MUTED)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .constraintSize({ maxWidth: 110 })
                        }
                        .height('100%')
                        .alignItems(VerticalAlign.Center)
                        .padding({ left: 11, right: 2 })
                        .onClick(() => {
                          this.switchToAgentId(ag.id);
                        })

                        Row() {
                          if (this.closingAgentId === ag.id) {
                            LoadingProgress()
                              .width(10)
                              .height(10)
                              .color(PaseoColors.DANGER_TEXT)
                          } else {
                            SymbolGlyph($r('sys.symbol.xmark'))
                              .fontSize(10)
                              .fontColor([ag.id === this.currentAgentId ? PaseoColors.TEXT_SECONDARY : PaseoColors.TEXT_SUBTLE])
                          }
                        }
                        .width(22)
                        .height(22)
                        .margin({ right: 4 })
                        .justifyContent(FlexAlign.Center)
                        .borderRadius(PaseoRadius.PILL)
                        .enabled(this.closingAgentId.length === 0)
                        .accessibilityText('关闭标签')
                        .onClick(() => {
                          this.requestCloseTab(ag);
                        })
                      }
                      .height(30)
                      .alignItems(VerticalAlign.Center)
                      .borderRadius(PaseoRadius.PILL)
                      .backgroundColor(ag.id === this.currentAgentId ? PaseoColors.BG_CARD_ELEVATED : PaseoColors.BG_CARD)
                      .border({
                        width: ag.id === this.currentAgentId ? 0.8 : 0,
                        color: ag.id === this.currentAgentId ? PaseoColors.ACCENT : Color.Transparent
                      })
                    }, (ag: AgentSummary, idx: number) => `${ag.id}_${idx}_${ag.status}_${ag.pendingPermissions.length}_${ag.requiresAttention}_${ag.attentionReason}_${ag.waitingOn}_${ag.title}_${this.closingAgentId === ag.id}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .layoutWeight(1)

                // 固定在标签栏最右侧：在原会话中新建标签
                Row({ space: 4 }) {
                  SymbolGlyph($r('sys.symbol.plus_square_on_square'))
                    .fontSize(12)
                    .fontColor([PaseoColors.TEAL_TEXT])
                  Text('新标签')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.TEAL_TEXT)
                }
                .height(30)
                .padding({ left: 10, right: 11 })
                .borderRadius(PaseoRadius.PILL)
                .backgroundColor(PaseoColors.TEAL_BG)
                .onClick(() => {
                  this.openNewTabSheet();
                })
              }
              .width('100%')
            }

            // 折叠式控制条：权限模式 / 供应商模型 / 新建独立会话 / 切换标签
            if (this.showChatControls) {
              Scroll() {
                Row({ space: 8 }) {
                  Row({ space: 5 }) {
                    SymbolGlyph($r('sys.symbol.ohos_lock'))
                      .fontSize(12)
                      .fontColor([this.getModeBadgeText()])
                    Text(this.agent ? this.agent.getCurrentModeLabel() : '权限模式')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.getModeBadgeText())
                    SymbolGlyph($r('sys.symbol.chevron_down'))
                      .fontSize(10)
                      .fontColor([this.getModeBadgeText()])
                  }
                  .height(30)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(PaseoRadius.SM)
                  .backgroundColor(this.getModeBadgeBg())
                  .border({ width: 1, color: this.getModeBadgeBorder() })
                  .onClick(() => {
                    this.openBottomSheet('mode');
                  })

                  Row({ space: 5 }) {
                    SymbolGlyph($r('sys.symbol.wand_and_stars'))
                      .fontSize(12)
                      .fontColor([PaseoColors.TEXT_SECONDARY])
                    Text(this.getProviderChipLabel())
                      .fontSize(12)
                      .fontColor(PaseoColors.TEXT_PRIMARY)
                    SymbolGlyph($r('sys.symbol.chevron_down'))
                      .fontSize(10)
                      .fontColor([PaseoColors.TEXT_MUTED])
                  }
                  .height(30)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(PaseoRadius.SM)
                  .backgroundColor(PaseoColors.BG_CARD)
                  .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
                  .onClick(() => {
                    if (this.agent) {
                      this.selectedProviderId = this.agent.provider;
                    }
                    if (this.providers.length === 0) {
                      this.client.fetchProvidersSnapshot().catch(() => {});
                    }
                    this.openBottomSheet('provider');
                  })

                  if (this.hasThinkingControls()) {
                    Row({ space: 5 }) {
                      SymbolGlyph($r('sys.symbol.wand_and_stars'))
                        .fontSize(12)
                        .fontColor([this.isCurrentThinkingEnabled() ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_SECONDARY])
                      Text(`思考·${this.getCurrentThinkingLabel()}`)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.isCurrentThinkingEnabled() ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_SECONDARY)
                      SymbolGlyph($r('sys.symbol.chevron_down'))
                        .fontSize(10)
                        .fontColor([this.isCurrentThinkingEnabled() ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_MUTED])
                    }
                    .height(30)
                    .padding({ left: 10, right: 10 })
                    .borderRadius(PaseoRadius.SM)
                    .backgroundColor(this.isCurrentThinkingEnabled() ? PaseoColors.INDIGO_BG : PaseoColors.BG_CARD)
                    .border({
                      width: 1,
                      color: this.isCurrentThinkingEnabled() ? PaseoColors.INDIGO_BORDER : PaseoColors.BORDER_DEFAULT
                    })
                    .onClick(() => {
                      this.openBottomSheet('thinking');
                    })
                  }

                  ForEach(this.getCurrentAgentControls(), (ctrl: AgentOptionControlItem) => {
                    Row({ space: 5 }) {
                      SymbolGlyph(
                        ctrl.isAutoAccept()
                          ? (ctrl.getEffectiveBool()
                            ? $r('sys.symbol.checkmark_circle_fill')
                            : $r('sys.symbol.ohos_lock'))
                          : $r('sys.symbol.bolt_fill')
                      )
                        .fontSize(12)
                        .fontColor([this.getOptionChipText(ctrl)])
                      Text(ctrl.getShortChipLabel())
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.getOptionChipText(ctrl))
                    }
                    .height(30)
                    .padding({ left: 10, right: 10 })
                    .borderRadius(PaseoRadius.SM)
                    .backgroundColor(this.getOptionChipBg(ctrl))
                    .border({ width: 1, color: this.getOptionChipBorder(ctrl) })
                    .onClick(() => {
                      if (ctrl.isToggle()) {
                        this.toggleAgentOptionControl(ctrl);
                      } else {
                        this.activeOptionSelectKey = ctrl.key;
                        this.openBottomSheet('option_select');
                      }
                    })
                  }, (ctrl: AgentOptionControlItem) => `hdr_${ctrl.key}_${ctrl.getEffectiveBool()}_${ctrl.getEffectiveStr()}`)

                  Row({ space: 4 }) {
                    SymbolGlyph($r('sys.symbol.plus_square_fill'))
                      .fontSize(12)
                      .fontColor([PaseoColors.ACCENT_TEXT])
                    Text('新会话')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(PaseoColors.ACCENT_TEXT)
                  }
                  .height(30)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(PaseoRadius.SM)
                  .backgroundColor(PaseoColors.ACCENT_SOFT)
                  .border({ width: 1, color: PaseoColors.ACCENT_BORDER })
                  .onClick(() => {
                    this.openNewSessionSheet();
                  })

                  Row({ space: 4 }) {
                    SymbolGlyph($r('sys.symbol.square_and_pencil'))
                      .fontSize(12)
                      .fontColor([PaseoColors.TEXT_MUTED])
                    Text('重命名')
                      .fontSize(12)
                      .fontColor(PaseoColors.TEXT_SECONDARY)
                  }
                  .height(30)
                  .padding({ left: 9, right: 9 })
                  .borderRadius(PaseoRadius.SM)
                  .backgroundColor(PaseoColors.BG_CARD)
                  .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
                  .onClick(() => {
                    this.openChatMoreSheet();
                  })
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .align(Alignment.Start)
              .width('100%')
              .padding({ left: 2, right: 2 })
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: this.safeTop + this.islandInsetTop + 6, bottom: 9 })
          .backgroundColor('#0D0D0F')
          .border({ width: { bottom: 0.5 }, color: PaseoColors.SEPARATOR })

          // 粘性权限审批区（多条并发审批时限高滚动，避免挤出时间线与输入框）
          if (this.pendingPermissions.length > 0) {
            Scroll() {
              Column({ space: 8 }) {
                ForEach(this.pendingPermissions, (perm: PermissionRequestItem) => {
                  this.permissionCard(perm)
                }, (perm: PermissionRequestItem) => perm.id)
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 6 })
            }
            .scrollable(ScrollDirection.Vertical)
            .scrollBar(BarState.Auto)
            .align(Alignment.Top)
            .edgeEffect(EdgeEffect.Spring)
            .constraintSize({ maxHeight: '42%' })
            .width('100%')
            .backgroundColor(PaseoColors.BG_CANVAS)
          }

          // 时间线主区域
          if (this.isLoading) {
            Column({ space: 10 }) {
              LoadingProgress()
                .width(36)
                .height(36)
                .color(PaseoColors.ACCENT)
              Text('正在加载对话记录...')
                .fontSize(13)
                .fontColor(PaseoColors.TEXT_MUTED)
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else if (this.errorText.length > 0 && this.timeline.length === 0) {
            Column({ space: 12 }) {
              Text('加载失败')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text(this.errorText)
                .fontSize(13)
                .fontColor(PaseoColors.TEXT_MUTED)
                .textAlign(TextAlign.Center)
                .padding({ left: 24, right: 24 })
              Row({ space: 10 }) {
                Button('重试')
                  .height(40)
                  .fontSize(14)
                  .fontColor('#FFFFFF')
                  .backgroundColor(PaseoColors.ACCENT_BG)
                  .borderRadius(PaseoRadius.MD)
                  .onClick(() => {
                    const prof = this.client.getActiveProfile();
                    if (this.client.getConnectionState().status !== 'connected' && prof) {
                      this.isLoading = true;
                      this.errorText = '';
                      this.client.connect(prof);
                    } else {
                      this.loadInitialTimeline();
                    }
                  })
                if (this.connStatus !== 'connected') {
                  Button('切自建中继')
                    .height(40)
                    .fontSize(14)
                    .fontColor('#FFFFFF')
                    .backgroundColor(PaseoColors.TEAL_BORDER)
                    .borderRadius(PaseoRadius.MD)
                    .onClick(() => {
                      this.isLoading = true;
                      this.errorText = '';
                      this.client.switchChannel('relay');
                    })
                }
                Button('Web 版')
                  .height(40)
                  .fontSize(14)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                  .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                  .borderRadius(PaseoRadius.MD)
                  .onClick(() => {
                    this.onOpenWebFallback(this.currentAgentId);
                  })
              }
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            List({ space: 10, scroller: this.scroller }) {
              if (this.hasOlder) {
                ListItem() {
                  Row() {
                    Button(this.isLoadingOlder ? '加载中...' : '加载更早消息')
                      .height(34)
                      .fontSize(12)
                      .fontColor(PaseoColors.ACCENT_TEXT)
                      .backgroundColor(PaseoColors.BG_CARD)
                      .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
                      .borderRadius(PaseoRadius.PILL)
                      .onClick(() => {
                        this.loadOlderTimeline();
                      })
                  }
                  .width('100%')
                  .justifyContent(FlexAlign.Center)
                  .padding({ top: 4, bottom: 4 })
                }
              }

              if (this.pendingCreationTaskId.length > 0) {
                ListItem() {
                  if (this.creationPhase === 'failed') {
                    Column({ space: 10 }) {
                      Row({ space: 8 }) {
                        SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                          .fontSize(18)
                          .fontColor([PaseoColors.DANGER])
                        Text('创建会话失败')
                          .fontSize(PaseoType.BODY)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(PaseoColors.TEXT_PRIMARY)
                      }
                      .width('100%')

                      Text(this.creationErrorText.length > 0 ? this.creationErrorText : '网络或服务端异常，请重试')
                        .fontSize(12)
                        .fontColor(PaseoColors.DANGER_TEXT)
                        .width('100%')

                      Row({ space: 8 }) {
                        Button('返回')
                          .height(36)
                          .fontSize(13)
                          .fontColor(PaseoColors.TEXT_SECONDARY)
                          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                          .borderRadius(PaseoRadius.MD)
                          .onClick(() => {
                            this.pathStack.pop();
                          })

                        Button('重试创建')
                          .height(36)
                          .fontSize(13)
                          .fontWeight(FontWeight.Medium)
                          .fontColor('#FFFFFF')
                          .backgroundColor(PaseoColors.ACCENT_BG)
                          .borderRadius(PaseoRadius.MD)
                          .onClick(() => {
                            this.retryPendingCreation();
                          })
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding(14)
                    .borderRadius(PaseoRadius.LG)
                    .backgroundColor(PaseoColors.DANGER_BG)
                    .border({ width: 1, color: PaseoColors.DANGER_BORDER })
                  } else {
                    Row({ space: 10 }) {
                      LoadingProgress()
                        .width(18)
                        .height(18)
                        .color(PaseoColors.ACCENT)
                      Column({ space: 2 }) {
                        Text(this.creationStatusLabel.length > 0 ? this.creationStatusLabel : '正在初始化新会话…')
                          .fontSize(13)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(PaseoColors.TEXT_PRIMARY)
                        Text('已进入会话，现在就可以直接输入指令，就绪后自动发出')
                          .fontSize(11)
                          .fontColor(PaseoColors.TEXT_MUTED)
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                    }
                    .width('100%')
                    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                    .borderRadius(PaseoRadius.LG)
                    .backgroundColor(PaseoColors.BG_CARD)
                    .border({ width: 1, color: PaseoColors.ACCENT_BORDER })
                  }
                }
              }

              if (this.timeline.length === 0 && this.pendingCreationTaskId.length === 0) {
                ListItem() {
                  Column({ space: 8 }) {
                    SymbolGlyph($r('sys.symbol.wand_and_stars'))
                      .fontSize(28)
                      .fontColor([PaseoColors.ACCENT])
                    Text('准备就绪')
                      .fontSize(PaseoType.BODY)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(PaseoColors.TEXT_PRIMARY)
                    Text('发送任务指令或附带图片/文档即可开始执行')
                      .fontSize(PaseoType.CAPTION)
                      .fontColor(PaseoColors.TEXT_MUTED)
                      .textAlign(TextAlign.Center)
                  }
                  .width('100%')
                  .padding({ top: 56, left: 24, right: 24 })
                }
              }

              ForEach(this.displayEntries, (entry: TimelineDisplayEntry) => {
                ListItem() {
                  if (entry.kind === 'work_group') {
                    this.workGroupRow(entry)
                  } else if (entry.item !== null) {
                    this.timelineRow(entry.item, entry.timelineIndex)
                  }
                }
              }, (entry: TimelineDisplayEntry) => {
                if (entry.kind === 'work_group') {
                  return `${entry.key}_${entry.items.length}_${entry.summaryLabel}_${entry.hasFailure}_${entry.isRunning}_${this.isWorkGroupExpanded(entry.key)}_${this.getWorkGroupChildrenStateTag(entry)}`;
                }
                const item = entry.item!;
                const idx = entry.timelineIndex;
                return `${item.key}_${item.text.length}_${item.status}_${this.getTimelineItemVisualStatus(item, idx)}_${item.images.length}_${item.todoItems.length}_${item.subtitle}_${this.forkingItemKey === item.key}_${this.alwaysExpandReasoning}_${this.toggledReasoningKeys.indexOf(item.key) >= 0}_${this.expandedKeys.indexOf(item.key) >= 0}_${this.getTurnDurationKeyTag(item.key)}`;
              })

              if (this.promptSuggestionText.length > 0 && !this.isAgentRunning()) {
                ListItem() {
                  this.promptSuggestionCard()
                }
              }
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ left: 12, right: 12, top: 12, bottom: 12 })
            .edgeEffect(EdgeEffect.Spring)
            .onDidScroll((_scrollOffset: number, _scrollState: ScrollState) => {
              this.updateAtBottomState();
            })
            .onScrollStop(() => {
              this.updateAtBottomState();
            })
          }

          // 底部输入停靠区（UI/UX Pro Max · 统一悬浮双层全宽输入卡片，参考 ChatGPT / Claude / Cursor / Paseo Official）
          Column({ space: 8 }) {
            // 浮动 @files / /commands / /skills / Plan / Metrics 面板
            if (this.composerPopupMode.length > 0) {
              this.composerAutocompletePanel()
            }

            // 展开式附件选择栏（点击左下角 + 按钮后弹出）
            if (this.showAttachMenu) {
              Row({ space: 10 }) {
                Row({ space: 6 }) {
                  SymbolGlyph($r('sys.symbol.picture'))
                    .fontSize(16)
                    .fontColor([PaseoColors.ACCENT_TEXT])
                  Text('相册图片')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                }
                .layoutWeight(1)
                .height(42)
                .justifyContent(FlexAlign.Center)
                .borderRadius(PaseoRadius.LG)
                .backgroundColor(PaseoColors.BG_COMPOSER)
                .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
                .onClick(() => {
                  this.pickImages();
                })

                Row({ space: 6 }) {
                  SymbolGlyph($r('sys.symbol.doc_text'))
                    .fontSize(16)
                    .fontColor([PaseoColors.TEAL_TEXT])
                  Text('选择文档')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                }
                .layoutWeight(1)
                .height(42)
                .justifyContent(FlexAlign.Center)
                .borderRadius(PaseoRadius.LG)
                .backgroundColor(PaseoColors.BG_COMPOSER)
                .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
                .onClick(() => {
                  this.pickDocuments();
                })

                Row({ space: 6 }) {
                  SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
                    .fontSize(16)
                    .fontColor([PaseoColors.INDIGO_TEXT])
                  Text('添加 Bot')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                }
                .layoutWeight(1)
                .height(42)
                .justifyContent(FlexAlign.Center)
                .borderRadius(PaseoRadius.LG)
                .backgroundColor(
                  this.getSelectedBotDelegationId().length > 0
                    ? PaseoColors.INDIGO_BG
                    : PaseoColors.BG_COMPOSER
                )
                .border({
                  width: 1,
                  color: this.getSelectedBotDelegationId().length > 0
                    ? PaseoColors.INDIGO_BORDER
                    : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.openBotDelegationPicker();
                })
              }
              .width('100%')
            }

            // 轻量遥测与任务状态条
            if (this.hasTopComposerStatusStrip()) {
              Scroll() {
                Row({ space: 6 }) {
                  if (this.latestPlanSteps.length > 0) {
                    Row({ space: 5 }) {
                      SymbolGlyph($r('sys.symbol.list_checkmark'))
                        .fontSize(11)
                        .fontColor([
                          this.composerPopupMode === 'plan'
                            ? '#FFFFFF'
                            : (this.getPlanCompletedCount(this.latestPlanSteps) === this.latestPlanSteps.length
                              ? PaseoColors.SUCCESS_TEXT
                              : PaseoColors.TEXT_SECONDARY)
                        ])
                      Text(`计划 ${this.getPlanCompletedCount(this.latestPlanSteps)}/${this.latestPlanSteps.length}`)
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.composerPopupMode === 'plan' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
                      SymbolGlyph(this.composerPopupMode === 'plan' ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_up'))
                        .fontSize(10)
                        .fontColor([this.composerPopupMode === 'plan' ? '#FFFFFF' : PaseoColors.TEXT_MUTED])
                    }
                    .height(26)
                    .padding({ left: 9, right: 9 })
                    .borderRadius(PaseoRadius.PILL)
                    .backgroundColor(this.composerPopupMode === 'plan' ? PaseoColors.SUCCESS_BORDER : PaseoColors.BG_SURFACE)
                    .border({
                      width: 1,
                      color: this.composerPopupMode === 'plan' ? PaseoColors.SUCCESS : PaseoColors.BORDER_SUBTLE
                    })
                    .onClick(() => {
                      this.togglePlanPopup();
                    })
                  }

                  if (this.tokenSpeedValue > 0 || this.isAgentRunning() || (this.currentUsage && this.currentUsage.hasData())) {
                    Row({ space: 4 }) {
                      SymbolGlyph($r('sys.symbol.bolt'))
                        .fontSize(11)
                        .fontColor([
                          this.composerPopupMode === 'metrics'
                            ? '#FFFFFF'
                            : (this.isAgentRunning() ? PaseoColors.WARNING : PaseoColors.TEXT_MUTED)
                        ])
                      Text(
                        this.tokenSpeedValue > 0
                          ? this.formatTokenSpeedLabel()
                          : (this.isAgentRunning()
                            ? '测速中…'
                            : (this.currentUsage && this.currentUsage.getContextPercent() >= 0
                              ? `${this.currentUsage.getContextPercent()}%`
                              : `${this.formatCompactTokens(this.currentUsage ? this.currentUsage.outputTokens : 0)} tok`))
                      )
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.composerPopupMode === 'metrics' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
                    }
                    .height(26)
                    .padding({ left: 9, right: 10 })
                    .borderRadius(PaseoRadius.PILL)
                    .backgroundColor(this.composerPopupMode === 'metrics' ? PaseoColors.ACCENT_BG : PaseoColors.BG_SURFACE)
                    .border({
                      width: 1,
                      color: this.composerPopupMode === 'metrics'
                        ? PaseoColors.ACCENT
                        : (this.isAgentRunning() ? PaseoColors.WARNING_BORDER : PaseoColors.BORDER_SUBTLE)
                    })
                    .onClick(() => {
                      this.toggleMetricsPopup();
                    })
                  }

                  Row({ space: 4 }) {
                    SymbolGlyph(
                      this.composerPopupMode === 'bookmarks'
                        ? $r('sys.symbol.bookmark_fill')
                        : $r('sys.symbol.bookmark')
                    )
                      .fontSize(11)
                      .fontColor([
                        this.composerPopupMode === 'bookmarks'
                          ? '#FFFFFF'
                          : (this.quickBookmarks.length > 0 ? PaseoColors.ACCENT_TEXT : PaseoColors.TEXT_SECONDARY)
                      ])
                    Text(this.quickBookmarks.length > 0 ? `书签 ${this.quickBookmarks.length}` : '书签')
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.composerPopupMode === 'bookmarks' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
                  }
                  .height(26)
                  .padding({ left: 9, right: 10 })
                  .borderRadius(PaseoRadius.PILL)
                  .backgroundColor(this.composerPopupMode === 'bookmarks' ? PaseoColors.ACCENT_BG : PaseoColors.BG_SURFACE)
                  .border({
                    width: 1,
                    color: this.composerPopupMode === 'bookmarks' ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE
                  })
                  .onClick(() => {
                    this.toggleBookmarksPopup();
                  })

                  if (!this.isAtBottom) {
                    Row() {
                      SymbolGlyph($r('sys.symbol.chevron_down'))
                        .fontSize(12)
                        .fontColor([PaseoColors.ACCENT_TEXT])
                    }
                    .width(26)
                    .height(26)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(PaseoRadius.PILL)
                    .backgroundColor(PaseoColors.BG_SURFACE)
                    .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
                    .onClick(() => {
                      this.scrollToBottom(true);
                    })
                  }

                  if (this.pendingPermissions.length > 0) {
                    Row({ space: 4 }) {
                      SymbolGlyph($r('sys.symbol.exclamationmark_shield_fill'))
                        .fontSize(11)
                        .fontColor([PaseoColors.WARNING_CHIP_TEXT])
                      Text(`待审批 ${this.pendingPermissions.length}`)
                        .fontSize(11)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(PaseoColors.WARNING_CHIP_TEXT)
                    }
                    .height(26)
                    .padding({ left: 9, right: 10 })
                    .borderRadius(PaseoRadius.PILL)
                    .backgroundColor(PaseoColors.WARNING_CHIP_BG)
                    .onClick(() => {
                      this.openBottomSheet('permissions');
                    })
                  }
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .align(Alignment.Start)
              .width('100%')
              .padding({ left: 2, right: 2 })
            }

            // 统一圆角悬浮输入卡片（顶部全宽无边框输入区 + 底部集成工具栏 + 同心圆形发送/停止主钮）
            Column({ space: 0 }) {
              if (this.pendingAttachments.length > 0) {
                Scroll() {
                  Row({ space: 8 }) {
                    ForEach(this.pendingAttachments, (att: PendingComposerAttachment) => {
                      Row({ space: 8 }) {
                        if (att.isBotDelegation()) {
                          Row() {
                            Text(att.botName.length > 0 ? att.botName.substring(0, 1).toUpperCase() : 'B')
                              .fontSize(14)
                              .fontWeight(FontWeight.Bold)
                              .fontColor('#0F172A')
                          }
                          .width(32)
                          .height(32)
                          .justifyContent(FlexAlign.Center)
                          .borderRadius(9)
                          .backgroundColor(att.botColor)
                        } else if (att.isForkContext()) {
                          Row() {
                            SymbolGlyph($r('sys.symbol.arrow_triangle_divide'))
                              .fontSize(16)
                              .fontColor([PaseoColors.TEAL_TEXT])
                          }
                          .width(32)
                          .height(32)
                          .justifyContent(FlexAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(PaseoColors.TEAL_BG)
                        } else if (att.isImage && att.uri.length > 0) {
                          Image(att.uri)
                            .width(38)
                            .height(38)
                            .objectFit(ImageFit.Cover)
                            .borderRadius(8)
                            .onClick(() => {
                              this.openImagePreview(att.uri, att.fileName);
                            })
                        } else {
                          Row() {
                            SymbolGlyph($r('sys.symbol.doc_text'))
                              .fontSize(16)
                              .fontColor([PaseoColors.ACCENT_TEXT])
                          }
                          .width(32)
                          .height(32)
                          .justifyContent(FlexAlign.Center)
                          .borderRadius(8)
                          .backgroundColor(PaseoColors.ACCENT_SOFT)
                        }
                        Column({ space: 1 }) {
                          Text(att.fileName)
                            .fontSize(12)
                            .fontWeight(att.isBotDelegation() ? FontWeight.Medium : FontWeight.Normal)
                            .fontColor(PaseoColors.TEXT_PRIMARY)
                            .maxLines(1)
                            .constraintSize({ maxWidth: (att.isForkContext() || att.isBotDelegation()) ? 148 : 112 })
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text(att.getSizeLabel())
                            .fontSize(10)
                            .maxLines(1)
                            .constraintSize({ maxWidth: 148 })
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .fontColor(
                              att.isBotDelegation()
                                ? PaseoColors.INDIGO_TEXT
                                : (att.isForkContext() ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_MUTED)
                            )
                        }
                        .alignItems(HorizontalAlign.Start)

                        Row() {
                          SymbolGlyph($r('sys.symbol.xmark'))
                            .fontSize(11)
                            .fontColor([PaseoColors.TEXT_SECONDARY])
                        }
                        .width(24)
                        .height(24)
                        .justifyContent(FlexAlign.Center)
                        .borderRadius(PaseoRadius.PILL)
                        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                        .onClick(() => {
                          this.removeAttachment(att.id);
                        })
                      }
                      .padding({ left: 6, right: 6, top: 5, bottom: 5 })
                      .borderRadius(PaseoRadius.MD)
                      .backgroundColor(
                        att.isBotDelegation()
                          ? PaseoColors.INDIGO_BG
                          : (att.isForkContext() ? PaseoColors.TEAL_BG : PaseoColors.BG_SURFACE)
                      )
                      .border({
                        width: 1,
                        color: att.isBotDelegation()
                          ? PaseoColors.INDIGO_BORDER
                          : (att.isForkContext() ? PaseoColors.TEAL_BORDER : PaseoColors.BORDER_SUBTLE)
                      })
                    }, (att: PendingComposerAttachment) => att.id)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .align(Alignment.Start)
                .width('100%')
                .padding({ left: 12, right: 12, top: 10, bottom: 2 })
              }

              // 全宽输入区：占满整个卡片宽度，彻底解决窄框折行问题
              TextArea({
                placeholder: this.pendingCreationTaskId.length > 0
                  ? (this.hasPendingForkAttachment() ? '已附带分叉上下文，输入新方向指令…' : '会话初始化中，可先输入指令…')
                  : (this.hasPendingForkAttachment() ? '已附带分叉上下文，输入新方向指令…' : '给 Agent 发消息，@ 文件 · / 指令'),
                text: this.inputText
              })
                .width('100%')
                .constraintSize({ minHeight: 44, maxHeight: 144 })
                .fontSize(PaseoType.BODY)
                .lineHeight(22)
                .fontColor(PaseoColors.TEXT_PRIMARY)
                .placeholderColor(PaseoColors.TEXT_SUBTLE)
                .caretColor(PaseoColors.ACCENT)
                .backgroundColor(Color.Transparent)
                .padding({
                  left: 16,
                  right: 16,
                  top: this.pendingAttachments.length > 0 ? 8 : 12,
                  bottom: 4
                })
                .onFocus(() => {
                  this.isComposerFocused = true;
                })
                .onBlur(() => {
                  this.isComposerFocused = false;
                })
                .onChange((val: string) => {
                  this.handleInputChanged(val);
                })
                .onKeyEvent((event: KeyEvent) => {
                  if (
                    event.type === KeyType.Down &&
                    event.keyCode === 2049 &&
                    this.inputText.length === 0 &&
                    this.promptSuggestionText.length > 0
                  ) {
                    event.stopPropagation();
                    this.fillPromptSuggestion();
                  }
                })

              // 卡片内底部集成工具栏：左侧 + / @ / /指令，右侧同心圆形主操作钮（发送 / 停止）
              Row({ space: 6 }) {
                // 左侧功能按钮组
                Row({ space: 6 }) {
                  Row() {
                    SymbolGlyph(this.showAttachMenu ? $r('sys.symbol.xmark') : $r('sys.symbol.plus'))
                      .fontSize(17)
                      .fontColor([this.showAttachMenu ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_SECONDARY])
                  }
                  .width(36)
                  .height(36)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(PaseoRadius.PILL)
                  .backgroundColor(this.showAttachMenu ? PaseoColors.BG_COMPOSER_ACTION : Color.Transparent)
                  .onClick(() => {
                    this.showAttachMenu = !this.showAttachMenu;
                  })

                  Row({ space: 4 }) {
                    Text('@')
                      .fontSize(13)
                      .fontFamily('monospace')
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.composerPopupMode === 'files' ? '#FFFFFF' : PaseoColors.TEAL_TEXT)
                    Text('文件')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.composerPopupMode === 'files' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
                  }
                  .height(32)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(PaseoRadius.PILL)
                  .backgroundColor(this.composerPopupMode === 'files' ? PaseoColors.TEAL_BORDER : PaseoColors.BG_COMPOSER_ACTION)
                  .onClick(() => {
                    this.triggerQuickPopup('files');
                  })

                  Row({ space: 4 }) {
                    Text('/')
                      .fontSize(13)
                      .fontFamily('monospace')
                      .fontWeight(FontWeight.Bold)
                      .fontColor(
                        (this.composerPopupMode === 'slash_all' || this.composerPopupMode === 'commands' || this.composerPopupMode === 'skills')
                          ? '#FFFFFF'
                          : PaseoColors.ACCENT_TEXT
                      )
                    Text(this.availableCommands.length > 0 ? `指令 ${this.availableCommands.length}` : '指令')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(
                        (this.composerPopupMode === 'slash_all' || this.composerPopupMode === 'commands' || this.composerPopupMode === 'skills')
                          ? '#FFFFFF'
                          : PaseoColors.TEXT_SECONDARY
                      )
                  }
                  .height(32)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(PaseoRadius.PILL)
                  .backgroundColor(
                    (this.composerPopupMode === 'slash_all' || this.composerPopupMode === 'commands' || this.composerPopupMode === 'skills')
                      ? PaseoColors.ACCENT_BG
                      : PaseoColors.BG_COMPOSER_ACTION
                  )
                  .onClick(() => {
                    this.triggerQuickPopup('slash_all');
                  })
                }
                .alignItems(VerticalAlign.Center)

                Blank()

                // 右侧主操作区：运行且无输入时显示单一圆形停止钮；运行且有输入时双圆形钮；空闲时单一圆形上箭头发送钮
                Row({ space: 8 }) {
                  if (this.isAgentRunning()) {
                    Row() {
                      Row()
                        .width(this.hasSendableComposerContent() ? 10 : 12)
                        .height(this.hasSendableComposerContent() ? 10 : 12)
                        .borderRadius(3)
                        .backgroundColor(this.hasSendableComposerContent() ? PaseoColors.DANGER_TEXT : '#FFFFFF')
                    }
                    .width(36)
                    .height(36)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(PaseoRadius.PILL)
                    .backgroundColor(this.hasSendableComposerContent() ? PaseoColors.DANGER_BG : PaseoColors.DANGER_SOLID)
                    .border(
                      this.hasSendableComposerContent()
                        ? { width: 1, color: PaseoColors.DANGER_BORDER }
                        : { width: 0, color: Color.Transparent }
                    )
                    .onClick(() => {
                      this.stopCurrentRun();
                    })
                  }

                  if (!this.isAgentRunning() || this.hasSendableComposerContent()) {
                    Row() {
                      if (this.isSending) {
                        LoadingProgress()
                          .width(18)
                          .height(18)
                          .color('#FFFFFF')
                      } else {
                        SymbolGlyph($r('sys.symbol.arrow_up'))
                          .fontSize(18)
                          .fontWeight(FontWeight.Bold)
                          .fontColor([
                            this.hasSendableComposerContent()
                              ? '#FFFFFF'
                              : PaseoColors.TEXT_SUBTLE
                          ])
                      }
                    }
                    .width(36)
                    .height(36)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(PaseoRadius.PILL)
                    .backgroundColor(
                      this.hasSendableComposerContent()
                        ? PaseoColors.ACCENT_BG
                        : PaseoColors.BG_COMPOSER_DISABLED
                    )
                    .enabled(this.hasSendableComposerContent() && !this.isSending)
                    .onClick(() => {
                      this.sendCurrentPrompt();
                    })
                  }
                }
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .padding({ left: 8, right: 8, top: 2, bottom: 8 })
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .borderRadius(PaseoRadius.COMPOSER)
            .backgroundColor(PaseoColors.BG_COMPOSER)
            .border({
              width: this.isComposerFocused ? 1 : 0.5,
              color: this.isComposerFocused ? PaseoColors.BORDER_COMPOSER_FOCUS : PaseoColors.BORDER_DEFAULT
            })
            .shadow({
              radius: 20,
              color: '#59000000',
              offsetX: 0,
              offsetY: -3
            })
          }
          .width('100%')
          .padding({
            left: 12,
            right: 12,
            top: 6,
            bottom: this.keyboardHeight > 0 ? 8 : (this.safeBottom + 8)
          })
          .backgroundColor(PaseoColors.BG_CANVAS)
        }
        .width('100%')
        .height('100%')
        .backgroundColor(PaseoColors.BG_CANVAS)
        .bindSheet($$this.showActiveSheet, this.activeSheetBuilder(), {
          detents: [SheetSize.LARGE, SheetSize.MEDIUM],
          preferType: this.breakpoint === 'sm' ? SheetType.BOTTOM : SheetType.CENTER,
          scrollSizeMode: ScrollSizeMode.CONTINUOUS,
          backgroundColor: PaseoColors.BG_SURFACE,
          dragBar: true,
          showClose: false,
          onDisappear: () => {
            this.showActiveSheet = false;
          }
        })

        if (this.closedTabUndoAgentId.length > 0) {
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
              .fontSize(17)
              .fontColor([PaseoColors.ACCENT_TEXT])

            Text(`已关闭标签「${this.closedTabUndoTitle}」`)
              .fontSize(PaseoType.BODY_SM)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Text('撤销')
              .fontSize(PaseoType.BODY_SM)
              .fontWeight(FontWeight.Bold)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .padding({ left: 10, right: 4, top: 6, bottom: 6 })
              .onClick(() => {
                this.undoLastClosedTab();
              })
          }
          .width('92%')
          .constraintSize({ maxWidth: 480 })
          .margin({ bottom: this.keyboardHeight > 0 ? 124 : (this.safeBottom + 148) })
          .padding({ left: 16, right: 14, top: 12, bottom: 12 })
          .borderRadius(PaseoRadius.LG)
          .backgroundColor(PaseoColors.BG_GLASS)
          .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
          .border({ width: 0.5, color: PaseoColors.BORDER_STRONG })
          .shadow({ radius: 22, color: 'rgba(0,0,0,0.48)', offsetY: 6 })
        }

        if (this.previewImageUri.length > 0 || this.previewImageSource.length > 0) {
          this.imageLightboxOverlay()
        }
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
    .onBackPressed(() => {
      if (this.previewImageUri.length > 0 || this.previewImageSource.length > 0) {
        this.closeImagePreview();
        return true;
      }
      return false;
    })
  }
}
