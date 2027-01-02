import { common } from '@kit.AbilityKit';
import { curves } from '@kit.ArkUI';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostConfig } from '../model/HostConfig';
import {
  AgentModeItem,
  AgentOptionChoiceItem,
  AgentOptionControlItem,
  AgentSummary,
  APP_STORAGE_ALWAYS_EXPAND_REASONING,
  APP_STORAGE_CURRENT_VIEWING_AGENT_ID,
  APP_STORAGE_DEFAULT_AGENT_PREFS_JSON,
  APP_STORAGE_FLOATING_ORB_ENABLED,
  APP_STORAGE_ISLAND_INSET_TOP,
  APP_STORAGE_OPEN_ISLAND_SEQ,
  APP_STORAGE_QUICK_BOOKMARKS_JSON,
  AgyAccountsPayload,
  ArchivedWorkspaceSummary,
  BotSummary,
  DefaultAgentPrefs,
  DraftOptionEntry,
  FloatingOrbPosition,
  formatRelativeTime,
  formatThinkingOptionIdLabel,
  getStandardThinkingPresets,
  matchThinkingOptionForModel,
  NativeHostProfile,
  NativeProfileStore,
  ProjectWorkspaceGroup,
  ProviderModelInfo,
  ProviderSnapshotItem,
  QuickBookmarkItem,
  ResolvedAgentSelection,
  resolveDefaultAgentSelection,
  SessionIsolationMode,
  SessionStateBucket,
  ThinkingOptionItem,
  TransportChannel,
  WorkspaceSummary
} from '../model/PaseoModels';
import { AgyAccountsTabPanel } from '../components/AgyAccountsTabPanel';
import { FloatingSessionOrbOverlay } from '../components/FloatingSessionOrbOverlay';
import { SessionStatusIndicator } from '../components/SessionStatusIndicator';
import { WorkspaceSwipeArchiveRow } from '../components/WorkspaceSwipeArchiveRow';
import { OFFLINE_VIRTUAL_ORIGIN } from '../service/OfflineAssetService';
import {
  BatchRestoreResult,
  ChannelLatencySnapshot,
  NativeConnectionState,
  PaseoClientListener,
  PaseoNativeClient,
  WorkspaceArchiveResult,
  ProjectRemoveResult
} from '../service/PaseoNativeClient';
import {
  APP_STORAGE_KEEP_ALIVE_ENABLED,
  BackgroundKeepAliveService
} from '../service/BackgroundKeepAliveService';
import { NotificationService } from '../service/NotificationService';
import { PaseoColors, PaseoRadius, PaseoSpace, PaseoType } from '../theme/DesignTokens';
import { NativeChatNavParam, NativeChatPage } from './NativeChatPage';
import { PaseoWebPage } from './PaseoWebPage';

const DOMAIN = 0x0000;
const TAG = 'PaseoNativeHome';
const CHANNEL_LATENCY_REFRESH_MS = 10000;

type HomeTab = 'workspaces' | 'pinned' | 'attention' | 'running' | 'recent' | 'bots' | 'archived' | 'agy_accounts';

@Entry
@Component
struct Index {
  private pathStack: NavPathStack = new NavPathStack();
  private client: PaseoNativeClient = PaseoNativeClient.getInstance();
  private listener: PaseoClientListener | null = null;

  @StorageProp('paseo_safe_top') safeTop: number = 36;
  @StorageProp(APP_STORAGE_ISLAND_INSET_TOP) islandInsetTop: number = 0;
  @StorageProp('paseo_safe_bottom') safeBottom: number = 28;
  @StorageProp('paseo_breakpoint') breakpoint: string = 'sm';
  @StorageProp('paseo_foreground_seq') @Watch('onForegroundResumed') foregroundSeq: number = 0;
  @StorageProp('paseo_last_bg_duration_ms') lastBgDurationMs: number = 0;
  @StorageProp('paseo_network_change_seq') @Watch('onNetworkChanged') networkChangeSeq: number = 0;
  @StorageProp('paseo_nav_target_seq') @Watch('onNotificationDeepLink') navTargetSeq: number = 0;
  @StorageProp(APP_STORAGE_OPEN_ISLAND_SEQ) @Watch('onSystemIslandOpenRequest') openIslandSeq: number = 0;
  @StorageProp(APP_STORAGE_FLOATING_ORB_ENABLED) floatingOrbEnabled: boolean = true;
  @StorageProp(APP_STORAGE_CURRENT_VIEWING_AGENT_ID) currentViewingAgentId: string = '';
  @StorageProp(APP_STORAGE_KEEP_ALIVE_ENABLED) keepAliveEnabled: boolean = true;
  @StorageProp(APP_STORAGE_ALWAYS_EXPAND_REASONING) alwaysExpandReasoning: boolean = false;
  @StorageProp(APP_STORAGE_DEFAULT_AGENT_PREFS_JSON) defaultAgentPrefsJson: string = '';

  @State isFloatingOrbExpanded: boolean = false;

  @State notificationEnabled: boolean = true;
  @State showChannelBar: boolean = false;
  @State showSearchBar: boolean = false;

  @State profiles: Array<NativeHostProfile> = [];
  @State activeProfileId: string = 'builtin-default';
  @State preferChannel: TransportChannel = 'auto';
  @State connStatus: string = 'connecting';
  @State activeChannel: string = '';
  @State endpointLabel: string = '';
  @State connError: string = '';
  @State serverVersion: string = '';
  @State activeLatencyMs: number = -1;
  @State directLatencyMs: number = -1;
  @State relayLatencyMs: number = -1;
  @State isProbingLatency: boolean = false;

  @State agents: Array<AgentSummary> = [];
  @State workspaces: Array<WorkspaceSummary> = [];
  @State projectGroups: Array<ProjectWorkspaceGroup> = [];
  @State expandedProjectIds: Array<string> = [];
  @State providers: Array<ProviderSnapshotItem> = [];
  @State pinnedAgentIds: Array<string> = [];
  @State bots: Array<BotSummary> = [];
  @State botsPluginAvailable: boolean = true;
  @State isLoadingBots: boolean = false;
  @State openingBotId: string = '';

  // 已归档会话管理与多选恢复状态
  @State archivedWorkspaces: Array<ArchivedWorkspaceSummary> = [];
  @State archivedWorkspacesHasMore: boolean = false;
  @State archivedWorkspacesSupported: boolean = true;
  @State isLoadingArchived: boolean = false;
  @State isLoadingMoreArchived: boolean = false;
  @State isArchivedMultiSelect: boolean = false;
  @State selectedArchivedIds: Array<string> = [];
  @State restoringArchivedIds: Array<string> = [];
  @State isBatchRestoringArchived: boolean = false;

  // Antigravity 账号插件（agy-accounts，经电脑主机 Clash 代理执行）
  @State agyAccountsPayloadVersion: number = 0;
  @State agyAccountsCount: number = 0;
  @State agyActiveAccountNumber: number = 0;
  @State agyAccountsPluginAvailable: boolean = true;
  @State isLoadingAgyAccounts: boolean = false;
  @State agyExternalRefreshSeq: number = 0;

  @State activeTab: HomeTab = 'workspaces';
  @State searchQuery: string = '';
  @State showClosedAgents: boolean = false;
  @State isRefreshing: boolean = false;

  // 左滑归档状态与底部「撤销」提示条
  @State archivingWorkspaceIds: Array<string> = [];
  @State removingProjectIds: Array<string> = [];
  @State archiveUndoWorkspaceId: string = '';
  @State archiveUndoAgentId: string = '';
  @State archiveUndoTitle: string = '';
  @State closingAgentIds: Array<string> = [];
  private isUndoingArchive: boolean = false;
  private archiveUndoTimer: number = -1;

  // 统一单 bindSheet 控制器：'host' | 'bookmarks' | 'new_session' | 'new_tab' | 'session_actions'
  @State showActiveSheet: boolean = false;
  @State activeSheetType: string = '';

  // 快捷书签管理状态（仅在首页设置内维护）
  @State quickBookmarks: Array<QuickBookmarkItem> = [];
  @State newBookmarkDraft: string = '';
  @State editingBookmarkId: string = '';
  @State editingBookmarkDraft: string = '';

  // 默认 Agent 配置编辑草稿（设置 -> 默认新建配置）
  @State defaultDraftProvider: string = '';
  @State defaultDraftModel: string = '';
  @State defaultDraftMode: string = '';
  @State defaultDraftThinking: string = '';
  @State defaultDraftAutoAccept: boolean = false;
  private newFormUserEdited: boolean = false;

  // 会话操作（重命名 / 新建标签 / 置顶）弹窗状态
  @State actionWorkspace: WorkspaceSummary | null = null;
  @State actionAgent: AgentSummary | null = null;
  @State renameDraftText: string = '';
  @State isRenamingSession: boolean = false;
  @State pairInputText: string = '';
  @State draftName: string = '';
  @State draftLanEndpoint: string = '';
  @State draftPassword: string = '';
  @State showManualAddForm: boolean = false;

  // 新建会话（创建全新 Workspace）与新建标签（原会话中创建 Agent Tab）共享供应商/模型/模式状态
  @State targetProjectId: string = '';
  @State targetProjectName: string = '';
  @State targetProjectRootPath: string = '';
  @State targetProjectIsGit: boolean = false;
  @State sessionIsolation: SessionIsolationMode = 'directory';
  @State newSessionTitle: string = '';

  @State targetWorkspace: WorkspaceSummary | null = null;
  @State newTabTitle: string = '';

  @State selectedProvider: string = 'claude';
  @State selectedModel: string = '';
  @State selectedMode: string = '';
  @State selectedThinkingOptionId: string = '';
  @State draftControls: Array<AgentOptionControlItem> = [];
  @State draftOptionEdits: Array<DraftOptionEntry> = [];
  @State isLoadingDraftControls: boolean = false;
  private draftControlsSeq: number = 0;
  @State initialPromptText: string = '';
  @State isSubmittingCreate: boolean = false;

  private abilityContext: common.UIAbilityContext | null = null;
  private hasAutoExpandedFirst: boolean = false;
  private latencyRefreshTimer: number = -1;

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.abilityContext = ctx;
    this.client.attachContext(ctx);

    this.profiles = NativeProfileStore.loadProfiles(ctx);
    this.activeProfileId = NativeProfileStore.loadActiveProfileId(ctx);
    this.pinnedAgentIds = NativeProfileStore.loadPinnedAgentIds(ctx);
    this.bots = this.client.getCachedBots();
    this.botsPluginAvailable = this.client.isBotsPluginAvailable();
    this.archivedWorkspaces = this.client.getCachedArchivedWorkspaces();
    this.archivedWorkspacesHasMore = this.client.hasMoreArchivedWorkspaces();
    this.archivedWorkspacesSupported = this.client.isArchivedWorkspacesSupported();
    this.applyAgyAccountsSnapshot(
      this.client.getCachedAgyAccounts(),
      this.client.isAgyAccountsPluginAvailable()
    );
    NativeProfileStore.loadAlwaysExpandReasoning(ctx);
    NativeProfileStore.loadDynamicIslandEnabled(ctx);
    NativeProfileStore.loadFloatingOrbEnabled(ctx);
    NativeProfileStore.loadFloatingOrbPosition(ctx);
    this.quickBookmarks = NativeProfileStore.loadQuickBookmarks(ctx);
    NativeProfileStore.loadDefaultAgentPrefs(ctx);

    const active = this.getActiveProfile();
    if (active) {
      this.preferChannel = active.preferChannel;
    }

    const initialLatency = this.client.getChannelLatency();
    this.activeLatencyMs = initialLatency.activeMs;
    this.directLatencyMs = initialLatency.directMs;
    this.relayLatencyMs = initialLatency.relayMs;
    this.isProbingLatency = initialLatency.probing;

    const initialConn = this.client.getConnectionState();
    this.connStatus = initialConn.status;
    this.activeChannel = initialConn.activeChannel;
    this.endpointLabel = initialConn.endpointLabel;
    this.connError = initialConn.errorMessage;
    this.serverVersion = initialConn.serverVersion;
    this.agents = this.client.getCachedAgents();
    this.workspaces = this.client.getCachedWorkspaces();
    this.providers = this.client.getCachedProviders();
    if (this.workspaces.length > 0 || this.agents.length > 0) {
      this.syncProjectGroups();
    }

    this.listener = {
      onConnectionStateChanged: (state: NativeConnectionState) => {
        this.connStatus = state.status;
        this.activeChannel = state.activeChannel;
        this.endpointLabel = state.endpointLabel;
        this.connError = state.errorMessage;
        this.serverVersion = state.serverVersion;
        if (state.status === 'connected' || state.status === 'error') {
          this.isRefreshing = false;
        }
        this.syncChannelLatencyRefreshTimer();
      },
      onLatencyChanged: (latency: ChannelLatencySnapshot) => {
        this.activeLatencyMs = latency.activeMs;
        this.directLatencyMs = latency.directMs;
        this.relayLatencyMs = latency.relayMs;
        this.isProbingLatency = latency.probing;
      },
      onAgentsChanged: (list: Array<AgentSummary>) => {
        this.agents = list;
        this.scheduleSyncProjectGroups();
        this.isRefreshing = false;
      },
      onWorkspacesChanged: (list: Array<WorkspaceSummary>) => {
        this.workspaces = list;
        if (this.actionWorkspace) {
          const refreshed = this.client.getCachedWorkspaceById(this.actionWorkspace.id);
          if (refreshed) {
            this.actionWorkspace = refreshed;
          }
        }
        this.scheduleSyncProjectGroups();
        this.isRefreshing = false;
      },
      onProvidersChanged: (list: Array<ProviderSnapshotItem>) => {
        this.providers = list;
        if ((this.activeSheetType === 'new_session' || this.activeSheetType === 'new_tab') && !this.newFormUserEdited) {
          this.applyDefaultAgentPrefsToNewForm();
        } else {
          this.syncDefaultProviderSelection();
        }
      },
      onBotsChanged: (list: Array<BotSummary>, pluginAvailable: boolean) => {
        this.bots = list;
        this.botsPluginAvailable = pluginAvailable;
        this.isLoadingBots = false;
      },
      onAgyAccountsChanged: (payload: AgyAccountsPayload | null, pluginAvailable: boolean) => {
        this.applyAgyAccountsSnapshot(payload, pluginAvailable);
        this.isLoadingAgyAccounts = false;
      },
      onArchivedWorkspacesChanged: (
        list: Array<ArchivedWorkspaceSummary>,
        hasMore: boolean,
        supported: boolean
      ) => {
        this.archivedWorkspaces = list;
        this.archivedWorkspacesHasMore = hasMore;
        this.archivedWorkspacesSupported = supported;
        this.isLoadingArchived = false;
        this.isLoadingMoreArchived = false;
        this.pruneStaleArchivedSelections(list);
      }
    };
    this.client.addListener(this.listener);

    if (active) {
      this.client.ensureConnected(active);
    }
    this.refreshNotificationStatus();
    this.consumePendingDeepLinkIfNeeded();
  }

  aboutToDisappear(): void {
    this.stopChannelLatencyRefresh();
    this.clearArchiveUndoTimer();
    if (this.listener) {
      this.client.removeListener(this.listener);
      this.listener = null;
    }
  }

  private projectGroupsSyncScheduled: boolean = false;

  private scheduleSyncProjectGroups(): void {
    if (this.projectGroupsSyncScheduled) {
      return;
    }
    this.projectGroupsSyncScheduled = true;
    Promise.resolve().then(() => {
      this.projectGroupsSyncScheduled = false;
      this.syncProjectGroups();
    });
  }

  private buildGroupMembershipKey(groups: Array<ProjectWorkspaceGroup>): string {
    const parts: Array<string> = [];
    for (let i = 0; i < groups.length; i++) {
      const wsIds: Array<string> = [];
      for (let j = 0; j < groups[i].workspaces.length; j++) {
        wsIds.push(groups[i].workspaces[j].id);
      }
      parts.push(`${groups[i].projectId}[${wsIds.join(',')}]`);
    }
    return parts.join('|');
  }

  private syncProjectGroups(): void {
    const groups = this.client.getCachedProjectGroups();
    // 仅在已有列表上发生会话成员/排序变化时开启弹簧动画；首次加载或切主机不触发左滑飞入
    const animateChange = this.projectGroups.length > 0 &&
      groups.length > 0 &&
      this.buildGroupMembershipKey(groups) !== this.buildGroupMembershipKey(this.projectGroups);
    const applyGroups = () => {
      this.projectGroups = groups;
      if (!this.hasAutoExpandedFirst && groups.length > 0 && this.expandedProjectIds.length === 0) {
        this.hasAutoExpandedFirst = true;
        this.expandedProjectIds = [groups[0].projectId];
      }
    };
    if (animateChange) {
      try {
        this.getUIContext().animateTo({ curve: curves.springMotion() }, applyGroups);
      } catch (_e) {
        applyGroups();
      }
    } else {
      applyGroups();
    }
  }

  private onForegroundResumed(): void {
    if (this.foregroundSeq > 0) {
      this.client.handleForegroundResume(this.lastBgDurationMs);
      this.refreshNotificationStatus();
      if (this.showChannelBar || this.connStatus === 'error') {
        this.client.probeAllChannelLatencies();
      }
    }
  }

  private onNotificationDeepLink(): void {
    this.consumePendingDeepLinkIfNeeded();
  }

  private onSystemIslandOpenRequest(): void {
    if (this.openIslandSeq > 0) {
      this.closeHomeSheet();
      this.isFloatingOrbExpanded = true;
    }
  }

  private navigateFromDynamicIsland(agentId: string, title: string, focusPermission: boolean): void {
    if (agentId.length === 0) {
      return;
    }
    this.closeHomeSheet();
    const names = this.pathStack.getAllPathName();
    if (names.length > 0 && names[names.length - 1] === 'NativeChatPage') {
      AppStorage.setOrCreate<string>('paseo_nav_target_agent_id', agentId);
      AppStorage.setOrCreate<string>('paseo_nav_target_title', title);
      AppStorage.setOrCreate<string>('paseo_nav_target_kind', focusPermission ? 'permission' : 'completed');
      const prevSeq = AppStorage.get<number>('paseo_nav_target_seq') ?? 0;
      AppStorage.setOrCreate<number>('paseo_nav_target_seq', prevSeq + 1);
      return;
    }
    if (names.length > 0) {
      this.pathStack.pop();
    }
    this.openChatById(agentId, title, focusPermission);
  }

  private consumePendingDeepLinkIfNeeded(): void {
    // 若当前顶部已在 NativeChatPage，由 NativeChatPage 直接切换目标会话，避免重复入栈
    if (this.pathStack.size() > 0) {
      return;
    }
    const targetAgentId = AppStorage.get<string>('paseo_nav_target_agent_id') ?? '';
    if (targetAgentId.length === 0) {
      return;
    }
    const targetTitle = AppStorage.get<string>('paseo_nav_target_title') ?? '';
    const targetKind = AppStorage.get<string>('paseo_nav_target_kind') ?? '';
    AppStorage.setOrCreate<string>('paseo_nav_target_agent_id', '');
    AppStorage.setOrCreate<string>('paseo_nav_target_title', '');
    AppStorage.setOrCreate<string>('paseo_nav_target_kind', '');
    this.closeHomeSheet();
    this.openChatById(targetAgentId, targetTitle, targetKind === 'permission');
  }

  private refreshNotificationStatus(): void {
    NotificationService.isPermissionEnabled()
      .then((enabled: boolean) => {
        this.notificationEnabled = enabled;
      })
      .catch(() => {});
  }

  private requestNotificationAuth(): void {
    if (!this.abilityContext) {
      return;
    }
    NotificationService.ensurePermission(this.abilityContext)
      .then((enabled: boolean) => {
        this.notificationEnabled = enabled;
        this.showToast(enabled ? '系统通知权限已开启' : '请在系统设置中允许 Paseo 发送通知');
      })
      .catch(() => {});
  }

  private sendTestDeepLinkNotification(): void {
    if (!this.abilityContext) {
      return;
    }
    let sampleAgent: AgentSummary | null = null;
    if (this.agents.length > 0) {
      sampleAgent = this.agents[0];
    }
    const agentId = sampleAgent ? sampleAgent.id : '';
    const title = sampleAgent ? this.getAgentCardPrimaryTitle(sampleAgent) : '测试会话';
    if (agentId.length === 0) {
      this.showToast('当前暂无会话可供直达测试');
      return;
    }
    const tabSub = sampleAgent ? this.getAgentCardTabSubtitle(sampleAgent) : '';
    const testBody = tabSub.length > 0
      ? `${tabSub} · 点击此通知将直接打开该会话页面`
      : '点击此通知将直接打开该会话页面';
    NotificationService.publishAgentAlert(
      this.abilityContext,
      `${title} · 任务已完成`,
      testBody,
      '通知测试',
      {
        agentId: agentId,
        title: title,
        alertKind: 'completed'
      }
    ).then((id: number) => {
      this.showToast(id >= 0 ? '测试通知已发送，下拉通知栏点击即可验证直达' : '通知权限未开启');
      this.refreshNotificationStatus();
    });
  }

  private onNetworkChanged(): void {
    if (this.networkChangeSeq > 0) {
      this.client.handleNetworkChanged();
    }
  }

  private reloadPinnedAgents(): void {
    if (this.abilityContext) {
      this.pinnedAgentIds = NativeProfileStore.loadPinnedAgentIds(this.abilityContext);
    }
  }

  private isAgentPinned(agentId: string): boolean {
    return this.pinnedAgentIds.indexOf(agentId) >= 0;
  }

  private togglePinAgent(agentId: string): void {
    if (!this.abilityContext) {
      return;
    }
    const idx = this.pinnedAgentIds.indexOf(agentId);
    const next: Array<string> = [];
    for (let i = 0; i < this.pinnedAgentIds.length; i++) {
      if (i !== idx) {
        next.push(this.pinnedAgentIds[i]);
      }
    }
    if (idx < 0) {
      next.unshift(agentId);
      this.showToast('已置顶标签');
    } else {
      this.showToast('已取消置顶');
    }
    this.pinnedAgentIds = next;
    NativeProfileStore.savePinnedAgentIds(this.abilityContext, next);
  }

  private togglePinWorkspace(ws: WorkspaceSummary): void {
    const nextPinned = !ws.isPinned();
    this.client.setWorkspacePinned(ws.id, nextPinned)
      .then(() => {
        this.showToast(nextPinned ? '会话已置顶（已同步 Paseo）' : '已取消会话置顶');
      })
      .catch((err: Error) => {
        this.showToast(`置顶操作失败：${err.message}`);
      });
  }

  private clearArchiveUndoTimer(): void {
    if (this.archiveUndoTimer >= 0) {
      clearTimeout(this.archiveUndoTimer);
      this.archiveUndoTimer = -1;
    }
  }

  private dismissArchiveUndo(): void {
    this.clearArchiveUndoTimer();
    this.archiveUndoWorkspaceId = '';
    this.archiveUndoAgentId = '';
    this.archiveUndoTitle = '';
  }

  private showArchiveUndoBar(ws: WorkspaceSummary): void {
    this.clearArchiveUndoTimer();
    this.archiveUndoWorkspaceId = ws.id;
    this.archiveUndoAgentId = '';
    this.archiveUndoTitle = ws.getDisplayName();
    this.archiveUndoTimer = setTimeout(() => {
      this.dismissArchiveUndo();
    }, 7000);
  }

  private showCloseAgentUndoBar(ag: AgentSummary): void {
    this.clearArchiveUndoTimer();
    this.archiveUndoWorkspaceId = '';
    this.archiveUndoAgentId = ag.id;
    this.archiveUndoTitle = ag.getDisplayTitle();
    this.archiveUndoTimer = setTimeout(() => {
      this.dismissArchiveUndo();
    }, 7000);
  }

  private isAgentClosing(agentId: string): boolean {
    return this.closingAgentIds.indexOf(agentId) >= 0;
  }

  private markAgentClosing(agentId: string, closing: boolean): void {
    const next: Array<string> = [];
    for (let i = 0; i < this.closingAgentIds.length; i++) {
      if (this.closingAgentIds[i] !== agentId) {
        next.push(this.closingAgentIds[i]);
      }
    }
    if (closing) {
      next.push(agentId);
    }
    this.closingAgentIds = next;
  }

  private closeAgentFromList(ag: AgentSummary): void {
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.isAgentClosing(ag.id)) {
      return;
    }
    const isRunning = ag.status === 'running' || ag.status === 'initializing';
    if (isRunning) {
      try {
        this.getUIContext().showAlertDialog({
          title: '关闭运行中的标签？',
          message: `「${ag.getDisplayTitle()}」正在运行中，关闭将归档该标签并停止当前任务。`,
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
              this.performCloseAgentFromList(ag);
            }
          }
        });
      } catch (_e) {
        this.performCloseAgentFromList(ag);
      }
      return;
    }
    this.performCloseAgentFromList(ag);
  }

  private performCloseAgentFromList(ag: AgentSummary): void {
    if (this.isAgentClosing(ag.id)) {
      return;
    }
    this.markAgentClosing(ag.id, true);
    this.client.archiveAgent(ag.id)
      .then(() => {
        this.markAgentClosing(ag.id, false);
        if (this.client.isUnarchiveAgentSupported()) {
          this.showCloseAgentUndoBar(ag);
        } else {
          this.showToast(`已关闭标签「${ag.getDisplayTitle()}」`);
        }
      })
      .catch((err: Error) => {
        this.markAgentClosing(ag.id, false);
        this.showToast(`关闭标签失败：${err.message}`);
      });
  }

  private isWorkspaceArchiving(wsId: string): boolean {
    return this.archivingWorkspaceIds.indexOf(wsId) >= 0;
  }

  private markWorkspaceArchiving(wsId: string, archiving: boolean): void {
    const next: Array<string> = [];
    for (let i = 0; i < this.archivingWorkspaceIds.length; i++) {
      if (this.archivingWorkspaceIds[i] !== wsId) {
        next.push(this.archivingWorkspaceIds[i]);
      }
    }
    if (archiving) {
      next.push(wsId);
    }
    this.archivingWorkspaceIds = next;
  }

  private archiveWorkspaceFromList(ws: WorkspaceSummary): boolean {
    const latest = this.findWorkspaceById(ws.id) ?? ws;
    return this.performArchiveWorkspace(latest, false);
  }

  private archiveWorkspaceById(wsId: string): boolean {
    const latest = this.findWorkspaceById(wsId);
    if (!latest) {
      return false;
    }
    return this.performArchiveWorkspace(latest, false);
  }

  private performArchiveWorkspace(ws: WorkspaceSummary, force: boolean): boolean {
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return false;
    }
    if (this.isWorkspaceArchiving(ws.id)) {
      return false;
    }
    this.markWorkspaceArchiving(ws.id, true);
    this.client.archiveWorkspace(ws.id, force)
      .then((result: WorkspaceArchiveResult) => {
        this.markWorkspaceArchiving(ws.id, false);
        if (result.canceled) {
          this.showToast('归档已取消');
          return;
        }
        const succeeded = result.archivedAt.length > 0 ||
          (result.error.length === 0 && result.warnings.length === 0);
        if (succeeded) {
          if (this.actionWorkspace && this.actionWorkspace.id === ws.id) {
            this.closeHomeSheet();
          }
          this.showArchiveUndoBar(ws);
        } else if (result.warnings.length > 0) {
          this.showArchiveWarningsConfirm(ws, result.warnings);
        } else {
          this.showArchiveErrorAlert(result.error.length > 0 ? result.error : '归档会话失败');
        }
      })
      .catch((err: Error) => {
        this.markWorkspaceArchiving(ws.id, false);
        this.showToast(`归档失败：${err.message}`);
      });
    return true;
  }

  private showArchiveErrorAlert(message: string): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '归档失败',
        message: message,
        autoCancel: true,
        confirm: {
          value: '知道了',
          fontColor: PaseoColors.TEXT_PRIMARY,
          action: () => {}
        }
      });
    } catch (_e) {
      this.showToast(`归档失败：${message}`);
    }
  }

  private showArchiveWarningsConfirm(ws: WorkspaceSummary, warnings: Array<string>): void {
    try {
      this.getUIContext().showAlertDialog({
        title: `归档「${ws.getDisplayName()}」前请确认`,
        message: `${warnings.join('\n')}\n\n继续强制归档将忽略以上风险。`,
        autoCancel: true,
        primaryButton: {
          value: '取消',
          fontColor: PaseoColors.TEXT_SECONDARY,
          action: () => {}
        },
        secondaryButton: {
          value: '强制归档',
          fontColor: PaseoColors.DANGER,
          action: () => {
            this.performArchiveWorkspace(ws, true);
          }
        }
      });
    } catch (_e) {
      this.showToast(`无法归档：${warnings.join('；')}`);
    }
  }

  // ===== 移除项目（project.remove.request） =====

  private isProjectRemovable(grp: ProjectWorkspaceGroup): boolean {
    const pid = grp.projectId;
    // 本地聚合出的虚拟分组（按名称 / 未分组）在服务端没有对应项目，不可移除
    return pid.length > 0 && pid !== 'ungrouped' && !pid.startsWith('name:');
  }

  private isProjectRemoving(projectId: string): boolean {
    return this.removingProjectIds.indexOf(projectId) >= 0;
  }

  private markProjectRemoving(projectId: string, removing: boolean): void {
    const next: Array<string> = [];
    for (let i = 0; i < this.removingProjectIds.length; i++) {
      if (this.removingProjectIds[i] !== projectId) {
        next.push(this.removingProjectIds[i]);
      }
    }
    if (removing) {
      next.push(projectId);
    }
    this.removingProjectIds = next;
  }

  private findProjectGroupById(projectId: string): ProjectWorkspaceGroup | null {
    for (let i = 0; i < this.projectGroups.length; i++) {
      if (this.projectGroups[i].projectId === projectId) {
        return this.projectGroups[i];
      }
    }
    return null;
  }

  private confirmRemoveProject(projectId: string): void {
    const grp = this.findProjectGroupById(projectId);
    if (!grp) {
      return;
    }
    if (!this.isProjectRemovable(grp)) {
      this.showToast('该分组不是主机上的项目，无法移除');
      return;
    }
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.isProjectRemoving(projectId)) {
      return;
    }
    const projectName = grp.projectName;
    const wsCount = grp.workspaces.length;
    let detail = '该项目将从 Paseo 中移除，磁盘上的项目目录不会被删除。';
    if (wsCount > 0) {
      detail = `将归档该项目下的 ${wsCount} 个会话并从 Paseo 中移除该项目，磁盘上的项目目录不会被删除。`;
      if (grp.runningCount > 0) {
        detail += `\n\n其中 ${grp.runningCount} 个会话仍在运行，移除后将被停止。`;
      }
    }
    try {
      this.getUIContext().showAlertDialog({
        title: `移除项目「${projectName}」？`,
        message: detail,
        autoCancel: true,
        primaryButton: {
          value: '取消',
          fontColor: PaseoColors.TEXT_SECONDARY,
          action: () => {}
        },
        secondaryButton: {
          value: '移除',
          fontColor: PaseoColors.DANGER,
          action: () => {
            this.performRemoveProject(projectId, projectName, false);
          }
        }
      });
    } catch (_e) {
      this.showToast('无法打开确认对话框，请重试');
    }
  }

  private performRemoveProject(projectId: string, projectName: string, force: boolean): void {
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.isProjectRemoving(projectId)) {
      return;
    }
    this.markProjectRemoving(projectId, true);
    this.client.removeProject(projectId, force)
      .then((result: ProjectRemoveResult) => {
        this.markProjectRemoving(projectId, false);
        if (result.accepted) {
          if (this.actionWorkspace && this.actionWorkspace.projectId === projectId) {
            this.closeHomeSheet();
          }
          this.expandedProjectIds = this.expandedProjectIds.filter((id: string) => id !== projectId);
          this.showToast(`已移除项目「${projectName}」`);
          return;
        }
        if (result.blocked.length > 0) {
          this.showProjectRemoveBlockedConfirm(projectId, projectName, result);
          return;
        }
        this.showProjectRemoveErrorAlert(result.error.length > 0 ? result.error : '移除项目失败');
      })
      .catch((err: Error) => {
        this.markProjectRemoving(projectId, false);
        this.showProjectRemoveErrorAlert(err.message);
      });
  }

  private showProjectRemoveBlockedConfirm(projectId: string, projectName: string, result: ProjectRemoveResult): void {
    const lines: Array<string> = [];
    for (let i = 0; i < result.blocked.length; i++) {
      const b = result.blocked[i];
      const ws = this.findWorkspaceById(b.workspaceId);
      const label = ws ? ws.getDisplayName() : b.workspaceId;
      const reason = b.warnings.length > 0 ? b.warnings.join('；') : '存在未完成的工作';
      lines.push(`• ${label}：${reason}`);
    }
    try {
      this.getUIContext().showAlertDialog({
        title: `移除「${projectName}」前请确认`,
        message: `以下会话存在风险：\n${lines.join('\n')}\n\n继续强制移除将忽略以上风险。`,
        autoCancel: true,
        primaryButton: {
          value: '取消',
          fontColor: PaseoColors.TEXT_SECONDARY,
          action: () => {}
        },
        secondaryButton: {
          value: '强制移除',
          fontColor: PaseoColors.DANGER,
          action: () => {
            this.performRemoveProject(projectId, projectName, true);
          }
        }
      });
    } catch (_e) {
      this.showToast(`无法移除项目：${lines.join('；')}`);
    }
  }

  private showProjectRemoveErrorAlert(message: string): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '移除项目失败',
        message: message,
        autoCancel: true,
        confirm: {
          value: '知道了',
          fontColor: PaseoColors.TEXT_PRIMARY,
          action: () => {}
        }
      });
    } catch (_e) {
      this.showToast(`移除项目失败：${message}`);
    }
  }

  @Builder
  private projectHeaderMenuBuilder(projectId: string) {
    Column({ space: 2 }) {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(16)
          .fontColor([PaseoColors.TEXT_PRIMARY])
        Text('新建会话')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
      }
      .width(176)
      .height(44)
      .padding({ left: 14, right: 14 })
      .borderRadius(PaseoRadius.SM)
      .onClick(() => {
        this.openNewSessionModal(this.findProjectGroupById(projectId));
      })

      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.trash'))
          .fontSize(16)
          .fontColor([PaseoColors.DANGER])
        Text('移除项目')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.DANGER)
      }
      .width(176)
      .height(44)
      .padding({ left: 14, right: 14 })
      .borderRadius(PaseoRadius.SM)
      .onClick(() => {
        this.confirmRemoveProject(projectId);
      })
    }
    .padding(4)
  }

  private undoLastArchive(): void {
    const wsId = this.archiveUndoWorkspaceId;
    const agId = this.archiveUndoAgentId;
    if ((wsId.length === 0 && agId.length === 0) || this.isUndoingArchive) {
      return;
    }
    this.dismissArchiveUndo();
    this.isUndoingArchive = true;
    if (wsId.length > 0) {
      this.client.undoArchiveWorkspace(wsId)
        .then(() => {
          this.isUndoingArchive = false;
          this.showToast('已恢复归档的会话');
        })
        .catch((err: Error) => {
          this.isUndoingArchive = false;
          this.showToast(`撤销归档失败：${err.message}`);
        });
    } else {
      this.client.unarchiveAgent(agId)
        .then(() => {
          this.isUndoingArchive = false;
          this.showToast('已恢复关闭的标签');
        })
        .catch((err: Error) => {
          this.isUndoingArchive = false;
          this.showToast(`恢复标签失败：${err.message}`);
        });
    }
  }

  private getActiveProfile(): NativeHostProfile | null {
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === this.activeProfileId) {
        return this.profiles[i];
      }
    }
    return this.profiles.length > 0 ? this.profiles[0] : null;
  }

  private openWorkspaceActions(ws: WorkspaceSummary): void {
    const latest = this.findWorkspaceById(ws.id) ?? ws;
    this.actionWorkspace = latest;
    this.actionAgent = null;
    this.renameDraftText = (!latest.hasExplicitTitle() && latest.getDisplayName() === '新会话')
      ? ''
      : latest.getDisplayName();
    this.isRenamingSession = false;
    this.openHomeSheet('session_actions');
  }

  private openWorkspaceActionsById(wsId: string): void {
    const latest = this.findWorkspaceById(wsId);
    if (latest) {
      this.openWorkspaceActions(latest);
    }
  }

  private openAgentActions(ag: AgentSummary): void {
    this.actionAgent = ag;
    this.actionWorkspace = ag.workspaceId.length > 0 ? this.client.getCachedWorkspaceById(ag.workspaceId) : null;
    this.renameDraftText = ag.getDisplayTitle();
    this.isRenamingSession = false;
    this.openHomeSheet('session_actions');
  }

  private submitRenameAction(clearWorkspaceTitle: boolean = false): void {
    if (this.isRenamingSession) {
      return;
    }
    if (this.actionWorkspace && !this.actionAgent) {
      const wsId = this.actionWorkspace.id;
      const nextTitle = clearWorkspaceTitle ? '' : this.renameDraftText.trim();
      if (!clearWorkspaceTitle && nextTitle.length === 0) {
        this.showToast('请输入会话名称，或点击恢复默认');
        return;
      }
      this.isRenamingSession = true;
      this.client.renameWorkspace(wsId, nextTitle)
        .then(() => {
          this.isRenamingSession = false;
          this.closeHomeSheet();
          this.showToast(clearWorkspaceTitle ? '已恢复自动命名' : '会话已重命名');
        })
        .catch((err: Error) => {
          this.isRenamingSession = false;
          this.showToast(`重命名失败：${err.message}`);
        });
      return;
    }
    if (this.actionAgent) {
      const agId = this.actionAgent.id;
      const nextName = this.renameDraftText.trim();
      if (nextName.length === 0) {
        this.showToast('请输入会话名称');
        return;
      }
      this.isRenamingSession = true;
      this.client.renameAgent(agId, nextName)
        .then(() => {
          this.isRenamingSession = false;
          this.closeHomeSheet();
          this.showToast('会话标签已重命名');
        })
        .catch((err: Error) => {
          this.isRenamingSession = false;
          this.showToast(`重命名失败：${err.message}`);
        });
    }
  }

  private openHomeSheet(sheetType: string): void {
    this.activeSheetType = sheetType;
    this.showActiveSheet = true;
  }

  private closeHomeSheet(): void {
    this.showActiveSheet = false;
  }

  private selectProfile(profile: NativeHostProfile): void {
    this.activeProfileId = profile.id;
    this.preferChannel = profile.preferChannel;
    if (this.abilityContext) {
      NativeProfileStore.saveActiveProfileId(this.abilityContext, profile.id);
    }
    this.agents = [];
    this.workspaces = [];
    this.projectGroups = [];
    this.bots = [];
    this.botsPluginAvailable = true;
    this.openingBotId = '';
    this.archivedWorkspaces = [];
    this.archivedWorkspacesHasMore = false;
    this.archivedWorkspacesSupported = true;
    this.exitArchivedMultiSelect();
    this.dismissArchiveUndo();
    this.archivingWorkspaceIds = [];
    this.closingAgentIds = [];
    this.removingProjectIds = [];
    this.isUndoingArchive = false;
    this.hasAutoExpandedFirst = false;
    this.expandedProjectIds = [];
    this.client.connect(profile);
    this.closeHomeSheet();
    this.showToast(`正在连接 ${profile.name}...`);
  }

  private syncChannelLatencyRefreshTimer(): void {
    if (this.showChannelBar || this.connStatus === 'error') {
      if (this.latencyRefreshTimer < 0) {
        this.startChannelLatencyRefresh();
      }
    } else {
      this.stopChannelLatencyRefresh();
    }
  }

  private startChannelLatencyRefresh(): void {
    this.client.probeAllChannelLatencies();
    this.stopChannelLatencyRefresh();
    this.latencyRefreshTimer = setInterval(() => {
      if (this.showChannelBar || this.connStatus === 'error') {
        this.client.probeAllChannelLatencies();
      } else {
        this.stopChannelLatencyRefresh();
      }
    }, CHANNEL_LATENCY_REFRESH_MS);
  }

  private stopChannelLatencyRefresh(): void {
    if (this.latencyRefreshTimer >= 0) {
      clearInterval(this.latencyRefreshTimer);
      this.latencyRefreshTimer = -1;
    }
  }

  private handleChannelSegmentTap(channel: TransportChannel): void {
    if (this.preferChannel === channel && this.connStatus === 'connected') {
      this.client.probeAllChannelLatencies();
      return;
    }
    this.switchPreferChannel(channel);
  }

  private getAutoLatencyMs(): number {
    if (this.preferChannel === 'auto' && this.connStatus === 'connected' && this.activeLatencyMs > 0) {
      return this.activeLatencyMs;
    }
    const directMs = this.getDirectLatencyMs();
    if (directMs > 0) {
      return directMs;
    }
    const relayMs = this.getRelayLatencyMs();
    if (relayMs > 0) {
      return relayMs;
    }
    if (this.connStatus === 'connected' && this.activeLatencyMs > 0) {
      return this.activeLatencyMs;
    }
    if (directMs === -2 && relayMs === -2) {
      return -2;
    }
    return -1;
  }

  private getDirectLatencyMs(): number {
    if (this.connStatus === 'connected' && this.activeChannel === 'direct' && this.activeLatencyMs > 0) {
      return this.activeLatencyMs;
    }
    return this.directLatencyMs;
  }

  private getRelayLatencyMs(): number {
    if (this.connStatus === 'connected' && this.activeChannel === 'relay' && this.activeLatencyMs > 0) {
      return this.activeLatencyMs;
    }
    return this.relayLatencyMs;
  }

  private formatLatencyText(ms: number): string {
    if (ms > 0) {
      return `${ms}ms`;
    }
    if (ms === -2) {
      return '离线';
    }
    return this.isProbingLatency ? '...' : '--';
  }

  private getLatencyTextColor(ms: number, selected: boolean): string {
    if (ms > 0) {
      if (ms < 80) {
        return selected ? PaseoColors.SUCCESS_TEXT : PaseoColors.SUCCESS;
      }
      if (ms < 200) {
        return selected ? PaseoColors.WARNING_TEXT : PaseoColors.WARNING;
      }
      return selected ? PaseoColors.DANGER_TEXT : PaseoColors.DANGER;
    }
    return PaseoColors.TEXT_SUBTLE;
  }

  private getAutoDotColor(): string {
    if (this.connStatus === 'error' || this.connStatus === 'disconnected') {
      return PaseoColors.DANGER;
    }
    if (this.connStatus === 'connecting' || this.connStatus === 'handshaking') {
      return PaseoColors.WARNING;
    }
    const autoMs = this.getAutoLatencyMs();
    if (autoMs >= 200) {
      return PaseoColors.DANGER;
    }
    if (autoMs >= 80) {
      return PaseoColors.WARNING;
    }
    return PaseoColors.SUCCESS;
  }

  private getChannelAccessibilityText(label: string, selected: boolean, ms: number): string {
    const stateDesc = selected ? '已选中' : '未选中';
    const latencyDesc = ms > 0 ? `延迟 ${ms} 毫秒` : (ms === -2 ? '通道离线' : '正在测速');
    return `${label}，${stateDesc}，${latencyDesc}`;
  }

  private switchPreferChannel(channel: TransportChannel): void {
    const active = this.getActiveProfile();
    if (!active || !this.abilityContext) {
      return;
    }
    active.preferChannel = channel;
    this.preferChannel = channel;
    NativeProfileStore.saveProfiles(this.abilityContext, this.profiles);
    this.client.switchChannel(channel);
    const label = channel === 'relay'
      ? '自建 E2EE 中继'
      : (channel === 'direct' ? '局域网直连' : '自动（智能竞速）');
    this.showToast(`已切换通道：${label}`);
  }

  private openChatById(agentId: string, title: string, focusPermission: boolean = false): void {
    this.client.clearAgentAttentionIfNeeded(agentId);
    this.pathStack.pushPathByName('NativeChatPage', new NativeChatNavParam(agentId, title, focusPermission));
  }

  private openPendingChat(taskId: string, title: string): void {
    this.pathStack.pushPathByName('NativeChatPage', new NativeChatNavParam('', title, false, taskId));
  }

  private openWorkspacePrimaryById(wsId: string): void {
    const latest = this.findWorkspaceById(wsId);
    if (latest) {
      this.openWorkspacePrimary(latest);
    }
  }

  private openWorkspacePrimary(ws: WorkspaceSummary): void {
    const latest = this.findWorkspaceById(ws.id) ?? ws;
    if (this.client.isWorkspacePendingUndo(latest.id)) {
      this.showToast('会话正在恢复中，请稍候...');
      return;
    }
    if (latest.primaryAgentId.length > 0) {
      this.openChatById(
        latest.primaryAgentId,
        latest.getDisplayName().length > 0 ? latest.getDisplayName() : latest.primaryAgentTitle
      );
      return;
    }
    const fallbackAgent = this.client.getPrimaryAgentForWorkspace(latest.id);
    if (fallbackAgent) {
      this.openChatById(
        fallbackAgent.id,
        latest.getDisplayName().length > 0 ? latest.getDisplayName() : fallbackAgent.getDisplayTitle()
      );
      return;
    }
    const pendingTask = this.client.findActiveCreationTaskForWorkspace(latest.id);
    if (pendingTask) {
      this.openPendingChat(
        pendingTask.taskId,
        latest.getDisplayName().length > 0 ? latest.getDisplayName() : pendingTask.workspaceName
      );
      return;
    }
    this.openNewTabModal(latest);
  }

  private openWebFallback(agentId: string = ''): void {
    const active = this.getActiveProfile();
    const isRelay = this.activeChannel === 'relay' || (active !== null && active.preferChannel === 'relay');
    const hostId = isRelay ? 'selfhosted-relay' : 'builtin-offline';
    const preferParam = isRelay ? 'relay' : 'direct';
    const targetUrl = agentId.length > 0
      ? `${OFFLINE_VIRTUAL_ORIGIN}/?prefer=${preferParam}&agentId=${encodeURIComponent(agentId)}`
      : `${OFFLINE_VIRTUAL_ORIGIN}/?prefer=${preferParam}`;
    const webHost = new HostConfig(
      hostId,
      isRelay ? '公网 · 自建中继（Web 完整版）' : '局域网直连（Web 完整版）',
      targetUrl,
      true,
      true,
      true
    );
    this.pathStack.pushPathByName('PaseoWebPage', webHost);
  }

  private triggerRefresh(): void {
    this.isRefreshing = true;
    this.client.probeAllChannelLatencies();
    if (this.connStatus !== 'connected') {
      const active = this.getActiveProfile();
      if (active) {
        this.client.connect(active);
      } else {
        this.isRefreshing = false;
      }
      return;
    }
    if (this.activeTab === 'agy_accounts') {
      this.agyExternalRefreshSeq += 1;
      return;
    }
    this.client.refreshWorkspacesAndAgents(true)
      .then(() => {
        this.isRefreshing = false;
      })
      .catch((err: Error) => {
        this.isRefreshing = false;
        this.showToast(`刷新失败：${err.message}`);
      });
  }

  private async scanPairingQR(): Promise<void> {
    if (!this.abilityContext) {
      return;
    }
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: true
    };
    try {
      const res: scanBarcode.ScanResult = await scanBarcode.startScanForResult(this.abilityContext, options);
      const scanned = res.originalValue ? res.originalValue.trim() : '';
      if (scanned.length > 0) {
        this.applyPairingText(scanned);
      }
    } catch (e) {
      const err = e as BusinessError;
      if (err.code !== 1000500002) {
        hilog.error(DOMAIN, TAG, 'scanPairingQR failed: %{public}s', err.message);
        this.showToast('扫码失败，请重试');
      }
    }
  }

  private applyPairingText(raw: string): boolean {
    if (!this.abilityContext) {
      return false;
    }
    const parsed = NativeProfileStore.parsePairingInput(raw);
    if (!parsed.ok) {
      this.showToast(parsed.error);
      return false;
    }

    let matched: NativeHostProfile | null = null;
    if (parsed.serverId.length > 0) {
      for (let i = 0; i < this.profiles.length; i++) {
        if (this.profiles[i].serverId === parsed.serverId) {
          matched = this.profiles[i];
          break;
        }
      }
    }

    if (matched) {
      if (parsed.lanEndpoint.length > 0) {
        matched.lanEndpoint = parsed.lanEndpoint;
        matched.lanUseTls = parsed.lanUseTls;
      }
      if (parsed.relayEndpoint.length > 0) {
        matched.relayEndpoint = parsed.relayEndpoint;
        matched.relayUseTls = parsed.relayUseTls;
      }
      if (parsed.daemonPublicKeyB64.length > 0) {
        matched.daemonPublicKeyB64 = parsed.daemonPublicKeyB64;
      }
      if (parsed.password.length > 0) {
        matched.password = parsed.password;
      }
      NativeProfileStore.saveProfiles(this.abilityContext, this.profiles);
      this.selectProfile(matched);
      return true;
    }

    const newProfile = new NativeHostProfile(
      `host_${Date.now()}`,
      parsed.label.length > 0 ? parsed.label : '新配对主机',
      parsed.serverId,
      parsed.lanEndpoint,
      parsed.lanUseTls,
      parsed.relayEndpoint,
      parsed.relayUseTls,
      parsed.daemonPublicKeyB64,
      parsed.password,
      parsed.relayEndpoint.length > 0 && parsed.lanEndpoint.length === 0 ? 'relay' : 'auto'
    );
    const updated: Array<NativeHostProfile> = [newProfile];
    for (let i = 0; i < this.profiles.length; i++) {
      updated.push(this.profiles[i]);
    }
    this.profiles = updated;
    NativeProfileStore.saveProfiles(this.abilityContext, updated);
    this.selectProfile(newProfile);
    return true;
  }

  private addManualLanHost(): void {
    if (!this.abilityContext) {
      return;
    }
    let endpoint = this.draftLanEndpoint.trim();
    if (endpoint.length === 0) {
      this.showToast('请输入局域网地址，例如 192.168.3.14:6767');
      return;
    }
    endpoint = endpoint.replace(/^https?:\/\//i, '').replace(/^wss?:\/\//i, '').replace(/^tcp:\/\//i, '');
    const slashIdx = endpoint.indexOf('/');
    if (slashIdx >= 0) {
      endpoint = endpoint.substring(0, slashIdx);
    }
    if (endpoint.indexOf(':') < 0) {
      endpoint = `${endpoint}:6767`;
    }
    const name = this.draftName.trim().length > 0 ? this.draftName.trim() : endpoint;
    const newProfile = new NativeHostProfile(
      `host_${Date.now()}`,
      name,
      '',
      endpoint,
      false,
      '',
      true,
      '',
      this.draftPassword.trim(),
      'direct'
    );
    const updated: Array<NativeHostProfile> = [newProfile];
    for (let i = 0; i < this.profiles.length; i++) {
      updated.push(this.profiles[i]);
    }
    this.profiles = updated;
    NativeProfileStore.saveProfiles(this.abilityContext, updated);
    this.draftName = '';
    this.draftLanEndpoint = '';
    this.draftPassword = '';
    this.showManualAddForm = false;
    this.selectProfile(newProfile);
  }

  private deleteProfile(profileId: string): void {
    if (!this.abilityContext || profileId === 'builtin-default') {
      return;
    }
    const kept: Array<NativeHostProfile> = [];
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id !== profileId) {
        kept.push(this.profiles[i]);
      }
    }
    this.profiles = kept;
    NativeProfileStore.saveProfiles(this.abilityContext, kept);
    if (this.activeProfileId === profileId && kept.length > 0) {
      this.selectProfile(kept[0]);
    }
  }

  private persistQuickBookmarks(next: Array<QuickBookmarkItem>): void {
    this.quickBookmarks = next;
    if (this.abilityContext) {
      NativeProfileStore.saveQuickBookmarks(this.abilityContext, next);
    } else {
      AppStorage.setOrCreate<string>(
        APP_STORAGE_QUICK_BOOKMARKS_JSON,
        NativeProfileStore.serializeQuickBookmarks(next)
      );
    }
  }

  private openBookmarksManageView(): void {
    this.newBookmarkDraft = '';
    this.editingBookmarkId = '';
    this.editingBookmarkDraft = '';
    if (this.abilityContext) {
      this.quickBookmarks = NativeProfileStore.loadQuickBookmarks(this.abilityContext);
    }
    this.activeSheetType = 'bookmarks';
    this.showActiveSheet = true;
  }

  private addQuickBookmark(): void {
    const raw = this.newBookmarkDraft;
    if (raw.trim().length === 0) {
      this.showToast('请输入书签内容');
      return;
    }
    const next: Array<QuickBookmarkItem> = [];
    for (let i = 0; i < this.quickBookmarks.length; i++) {
      next.push(this.quickBookmarks[i]);
    }
    const newItem = new QuickBookmarkItem(`bm_${Date.now()}_${next.length}`, raw);
    next.push(newItem);
    this.persistQuickBookmarks(next);
    this.newBookmarkDraft = '';
    this.showToast('已添加快捷书签');
  }

  private startEditQuickBookmark(item: QuickBookmarkItem): void {
    this.editingBookmarkId = item.id;
    this.editingBookmarkDraft = item.text;
  }

  private cancelEditQuickBookmark(): void {
    this.editingBookmarkId = '';
    this.editingBookmarkDraft = '';
  }

  private saveEditQuickBookmark(): void {
    if (this.editingBookmarkId.length === 0) {
      return;
    }
    const nextText = this.editingBookmarkDraft;
    if (nextText.trim().length === 0) {
      this.showToast('书签内容不能为空');
      return;
    }
    const next: Array<QuickBookmarkItem> = [];
    for (let i = 0; i < this.quickBookmarks.length; i++) {
      const cur = this.quickBookmarks[i];
      if (cur.id === this.editingBookmarkId) {
        next.push(new QuickBookmarkItem(cur.id, nextText));
      } else {
        next.push(cur);
      }
    }
    this.persistQuickBookmarks(next);
    this.editingBookmarkId = '';
    this.editingBookmarkDraft = '';
    this.showToast('已更新快捷书签');
  }

  private moveQuickBookmark(index: number, delta: number): void {
    const target = index + delta;
    if (index < 0 || index >= this.quickBookmarks.length || target < 0 || target >= this.quickBookmarks.length) {
      return;
    }
    const next: Array<QuickBookmarkItem> = [];
    for (let i = 0; i < this.quickBookmarks.length; i++) {
      next.push(this.quickBookmarks[i]);
    }
    const temp = next[index];
    next[index] = next[target];
    next[target] = temp;
    this.persistQuickBookmarks(next);
  }

  private deleteQuickBookmark(id: string): void {
    const next: Array<QuickBookmarkItem> = [];
    for (let i = 0; i < this.quickBookmarks.length; i++) {
      if (this.quickBookmarks[i].id !== id) {
        next.push(this.quickBookmarks[i]);
      }
    }
    if (this.editingBookmarkId === id) {
      this.editingBookmarkId = '';
      this.editingBookmarkDraft = '';
    }
    this.persistQuickBookmarks(next);
    this.showToast('已删除快捷书签');
  }

  private syncDefaultProviderSelection(): void {
    if (this.providers.length === 0) {
      return;
    }
    let matched: ProviderSnapshotItem | null = null;
    for (let i = 0; i < this.providers.length; i++) {
      if (this.providers[i].provider === this.selectedProvider) {
        matched = this.providers[i];
        break;
      }
    }
    if (!matched) {
      matched = this.providers[0];
      this.selectedProvider = matched.provider;
      this.pickDefaultModelAndModeFor(matched);
      return;
    }
    let modelValid = this.selectedModel.length > 0 && matched.models.length === 0;
    for (let i = 0; i < matched.models.length; i++) {
      if (matched.models[i].id === this.selectedModel) {
        modelValid = true;
        break;
      }
    }
    let modeValid = this.selectedMode.length > 0 && matched.modes.length === 0;
    for (let i = 0; i < matched.modes.length; i++) {
      if (matched.modes[i].id === this.selectedMode) {
        modeValid = true;
        break;
      }
    }
    const keepModel = modelValid ? this.selectedModel : '';
    const keepMode = modeValid ? this.selectedMode : '';
    const keepThinking = this.selectedThinkingOptionId;
    this.pickDefaultModelAndModeFor(matched);
    if (keepModel.length > 0) {
      this.selectedModel = keepModel;
    }
    if (keepMode.length > 0) {
      this.selectedMode = keepMode;
    }
    this.syncSelectedThinkingForModel(matched, keepThinking);
    this.refreshHomeDraftControls();
  }

  private pickDefaultModelAndModeFor(prov: ProviderSnapshotItem): void {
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
    this.selectedModel = defaultModel;

    if (prov.defaultModeId.length > 0) {
      this.selectedMode = prov.defaultModeId;
    } else if (prov.modes.length > 0) {
      this.selectedMode = prov.modes[0].id;
    } else {
      this.selectedMode = '';
    }
    this.syncSelectedThinkingForModel(prov, '');
  }

  private syncSelectedThinkingForModel(prov: ProviderSnapshotItem | null, preferredId: string): void {
    if (!prov) {
      this.selectedThinkingOptionId = preferredId;
      return;
    }
    const modelObj = prov.findModel(this.selectedModel);
    if (!modelObj || modelObj.thinkingOptions.length === 0) {
      this.selectedThinkingOptionId = '';
      return;
    }
    const want = preferredId.length > 0 ? preferredId : this.getDefaultAgentPrefs().thinkingOptionId;
    this.selectedThinkingOptionId = matchThinkingOptionForModel(modelObj, want);
  }

  private getSelectedThinkingOptions(): Array<ThinkingOptionItem> {
    const prov = this.getSelectedProviderObj();
    if (!prov) {
      return [];
    }
    const modelObj = prov.findModel(this.selectedModel);
    return modelObj ? modelObj.thinkingOptions : [];
  }

  private getDefaultDraftThinkingOptions(): Array<ThinkingOptionItem> {
    const prov = this.getDefaultDraftProviderObj();
    if (prov) {
      const modelObj = prov.findModel(this.defaultDraftModel);
      if (modelObj && modelObj.thinkingOptions.length > 0) {
        return modelObj.thinkingOptions;
      }
    }
    return getStandardThinkingPresets();
  }

  private getSettingsThinkingPresets(): Array<ThinkingOptionItem> {
    const prefs = this.getDefaultAgentPrefs();
    if (prefs.provider.length > 0) {
      for (let i = 0; i < this.providers.length; i++) {
        if (this.providers[i].provider === prefs.provider) {
          const modelObj = this.providers[i].findModel(prefs.model);
          if (modelObj && modelObj.thinkingOptions.length > 0) {
            return modelObj.thinkingOptions;
          }
          break;
        }
      }
    }
    return getStandardThinkingPresets();
  }

  private setQuickDefaultThinking(thinkingId: string): void {
    const cur = this.getDefaultAgentPrefs();
    const next = new DefaultAgentPrefs(
      cur.provider,
      cur.model,
      cur.mode,
      thinkingId.trim(),
      cur.autoAccept
    );
    const json = NativeProfileStore.serializeDefaultAgentPrefs(next);
    AppStorage.setOrCreate<string>(APP_STORAGE_DEFAULT_AGENT_PREFS_JSON, json);
    this.defaultAgentPrefsJson = json;
    this.defaultDraftThinking = next.thinkingOptionId;
    if (this.abilityContext) {
      NativeProfileStore.saveDefaultAgentPrefs(this.abilityContext, next);
    }
    this.showToast(
      next.thinkingOptionId.length > 0
        ? `默认思考模式已设为：${formatThinkingOptionIdLabel(next.thinkingOptionId)}`
        : '默认思考模式已恢复为模型默认'
    );
  }

  private setQuickDefaultAutoAccept(enabled: boolean): void {
    const cur = this.getDefaultAgentPrefs();
    if (cur.autoAccept === enabled) {
      return;
    }
    const next = new DefaultAgentPrefs(
      cur.provider,
      cur.model,
      cur.mode,
      cur.thinkingOptionId,
      enabled
    );
    const json = NativeProfileStore.serializeDefaultAgentPrefs(next);
    AppStorage.setOrCreate<string>(APP_STORAGE_DEFAULT_AGENT_PREFS_JSON, json);
    this.defaultAgentPrefsJson = json;
    this.defaultDraftAutoAccept = enabled;
    if (this.abilityContext) {
      NativeProfileStore.saveDefaultAgentPrefs(this.abilityContext, next);
    }
    this.showToast(enabled ? '已开启默认自动批准权限 (Auto accept)' : '已关闭默认自动批准权限');
  }

  private getEffectiveHomeDraftOptions(): Array<DraftOptionEntry> {
    const out: Array<DraftOptionEntry> = [];
    const seenKeys: Set<string> = new Set<string>();
    for (let i = 0; i < this.draftOptionEdits.length; i++) {
      const edit = this.draftOptionEdits[i];
      if (this.draftControls.length > 0) {
        let ctrlExists = false;
        for (let j = 0; j < this.draftControls.length; j++) {
          if (this.draftControls[j].key === edit.key) {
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
    for (let i = 0; i < this.draftControls.length; i++) {
      const ctrl = this.draftControls[i];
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

  private setHomeDraftToggleOption(key: string, value: boolean): void {
    const next: Array<DraftOptionEntry> = [];
    let replaced = false;
    for (let i = 0; i < this.draftOptionEdits.length; i++) {
      if (this.draftOptionEdits[i].key === key) {
        next.push(new DraftOptionEntry(key, 'boolean', value, ''));
        replaced = true;
      } else {
        next.push(this.draftOptionEdits[i].clone());
      }
    }
    if (!replaced) {
      next.push(new DraftOptionEntry(key, 'boolean', value, ''));
    }
    this.draftOptionEdits = next;
    const nextCtrls: Array<AgentOptionControlItem> = [];
    for (let i = 0; i < this.draftControls.length; i++) {
      const cloned = this.draftControls[i].clone();
      if (cloned.key === key) {
        cloned.boolValue = value;
        cloned.hasExplicitValue = true;
      }
      nextCtrls.push(cloned);
    }
    this.draftControls = nextCtrls;
  }

  private setHomeDraftSelectOption(key: string, value: string): void {
    const next: Array<DraftOptionEntry> = [];
    let replaced = false;
    for (let i = 0; i < this.draftOptionEdits.length; i++) {
      if (this.draftOptionEdits[i].key === key) {
        next.push(new DraftOptionEntry(key, 'string', false, value));
        replaced = true;
      } else {
        next.push(this.draftOptionEdits[i].clone());
      }
    }
    if (!replaced) {
      next.push(new DraftOptionEntry(key, 'string', false, value));
    }
    this.draftOptionEdits = next;
    const nextCtrls: Array<AgentOptionControlItem> = [];
    for (let i = 0; i < this.draftControls.length; i++) {
      const cloned = this.draftControls[i].clone();
      if (cloned.key === key) {
        cloned.strValue = value;
        cloned.hasExplicitValue = true;
      }
      nextCtrls.push(cloned);
    }
    this.draftControls = nextCtrls;
  }

  private refreshHomeDraftControls(): void {
    if (this.connStatus !== 'connected' || this.selectedProvider.trim().length === 0) {
      return;
    }
    let cwd = '';
    if (this.activeSheetType === 'new_tab' && this.targetWorkspace) {
      cwd = this.targetWorkspace.workspaceDirectory;
    } else if (this.sessionIsolation !== 'managed_directory') {
      cwd = this.targetProjectRootPath;
    }
    this.draftControlsSeq += 1;
    const seq = this.draftControlsSeq;
    this.isLoadingDraftControls = true;
    this.client.fetchDraftControls(
      this.selectedProvider,
      cwd,
      this.selectedMode,
      this.selectedModel,
      this.selectedThinkingOptionId,
      this.draftOptionEdits
    )
      .then((ctrls: Array<AgentOptionControlItem>) => {
        if (seq !== this.draftControlsSeq) {
          return;
        }
        this.isLoadingDraftControls = false;
        this.draftControls = ctrls;
      })
      .catch(() => {
        if (seq !== this.draftControlsSeq) {
          return;
        }
        this.isLoadingDraftControls = false;
        this.draftControls = [];
      });
  }

  private getSelectedProviderObj(): ProviderSnapshotItem | null {
    for (let i = 0; i < this.providers.length; i++) {
      if (this.providers[i].provider === this.selectedProvider) {
        return this.providers[i];
      }
    }
    return null;
  }

  private getDefaultAgentPrefs(): DefaultAgentPrefs {
    if (this.defaultAgentPrefsJson.length > 0) {
      return NativeProfileStore.parseDefaultAgentPrefsJson(this.defaultAgentPrefsJson);
    }
    if (this.abilityContext) {
      return NativeProfileStore.loadDefaultAgentPrefs(this.abilityContext);
    }
    return new DefaultAgentPrefs();
  }

  private applyDefaultAgentPrefsToNewForm(): void {
    const prefs = this.getDefaultAgentPrefs();
    this.draftControls = [];
    this.draftOptionEdits = prefs.autoAccept
      ? [new DraftOptionEntry('auto_accept', 'boolean', true, '')]
      : [];
    if (this.providers.length === 0) {
      if (prefs.isSet()) {
        this.selectedProvider = prefs.provider;
        this.selectedModel = prefs.model;
        this.selectedMode = prefs.mode;
      }
      this.selectedThinkingOptionId = prefs.thinkingOptionId;
      this.refreshHomeDraftControls();
      return;
    }
    if (prefs.isSet() || prefs.thinkingOptionId.length > 0) {
      const resolved: ResolvedAgentSelection =
        resolveDefaultAgentSelection(prefs, this.providers, this.selectedProvider);
      this.selectedProvider = resolved.provider;
      this.selectedModel = resolved.model;
      this.selectedMode = resolved.mode;
      this.selectedThinkingOptionId = resolved.thinkingOptionId;
      this.refreshHomeDraftControls();
    } else {
      this.syncDefaultProviderSelection();
    }
  }

  private ensureProvidersLoaded(): void {
    if (this.providers.length === 0 && this.connStatus === 'connected') {
      this.client.fetchProvidersSnapshot()
        .then(() => {
          if (!this.newFormUserEdited &&
            (this.activeSheetType === 'new_session' || this.activeSheetType === 'new_tab')) {
            this.applyDefaultAgentPrefsToNewForm();
          }
        })
        .catch(() => {});
    } else if (!this.newFormUserEdited) {
      this.applyDefaultAgentPrefsToNewForm();
    }
  }

  private openDefaultAgentPrefsEditor(): void {
    const prefs = this.getDefaultAgentPrefs();
    this.defaultDraftProvider = prefs.provider;
    this.defaultDraftModel = prefs.model;
    this.defaultDraftMode = prefs.mode;
    this.defaultDraftThinking = prefs.thinkingOptionId;
    this.defaultDraftAutoAccept = prefs.autoAccept;
    if (this.providers.length === 0 && this.connStatus === 'connected') {
      this.client.fetchProvidersSnapshot().catch(() => {});
    }
    this.activeSheetType = 'default_agent';
    this.showActiveSheet = true;
  }

  private getDefaultDraftProviderObj(): ProviderSnapshotItem | null {
    for (let i = 0; i < this.providers.length; i++) {
      if (this.providers[i].provider === this.defaultDraftProvider) {
        return this.providers[i];
      }
    }
    return null;
  }

  private selectDefaultDraftProvider(p: ProviderSnapshotItem): void {
    this.defaultDraftProvider = p.provider;
    const resolved: ResolvedAgentSelection =
      resolveDefaultAgentSelection(new DefaultAgentPrefs(p.provider, '', ''), this.providers, p.provider);
    this.defaultDraftModel = resolved.model;
    this.defaultDraftMode = resolved.mode;
    this.defaultDraftThinking = resolved.thinkingOptionId;
  }

  private saveDefaultAgentPrefsSettings(clearAll: boolean): void {
    const prefs = clearAll
      ? new DefaultAgentPrefs()
      : new DefaultAgentPrefs(
        this.defaultDraftProvider.trim(),
        this.defaultDraftProvider.trim().length > 0 ? this.defaultDraftModel.trim() : '',
        this.defaultDraftProvider.trim().length > 0 ? this.defaultDraftMode.trim() : '',
        this.defaultDraftThinking.trim(),
        this.defaultDraftAutoAccept
      );
    const json = NativeProfileStore.serializeDefaultAgentPrefs(prefs);
    AppStorage.setOrCreate<string>(APP_STORAGE_DEFAULT_AGENT_PREFS_JSON, json);
    this.defaultAgentPrefsJson = json;
    if (this.abilityContext) {
      NativeProfileStore.saveDefaultAgentPrefs(this.abilityContext, prefs);
    }
    this.showToast(
      (prefs.isSet() || prefs.thinkingOptionId.length > 0 || prefs.autoAccept)
        ? '已保存默认配置，新建会话/标签将自动引用'
        : '已恢复为默认自动选择'
    );
    this.activeSheetType = 'host';
  }

  private getDefaultAgentPrefsSummary(): string {
    const prefs = this.getDefaultAgentPrefs();
    if (!prefs.isSet()) {
      const autoParts: Array<string> = [];
      if (prefs.thinkingOptionId.length > 0) {
        autoParts.push(`思考:${formatThinkingOptionIdLabel(prefs.thinkingOptionId)}`);
      }
      if (prefs.autoAccept) {
        autoParts.push('自动批准权限');
      }
      if (autoParts.length > 0) {
        return `自动选择供应商 · ${autoParts.join(' · ')}`;
      }
      return '未设置 · 新建时默认跟随当前/首个可用供应商';
    }
    let providerLabel = prefs.provider;
    let modelLabel = prefs.model.length > 0 ? prefs.model : '默认模型';
    let modeLabel = prefs.mode.length > 0 ? prefs.mode : '默认权限';
    let thinkingLabel = prefs.thinkingOptionId.length > 0 ? formatThinkingOptionIdLabel(prefs.thinkingOptionId) : '';
    for (let i = 0; i < this.providers.length; i++) {
      const prov = this.providers[i];
      if (prov.provider !== prefs.provider) {
        continue;
      }
      providerLabel = prov.label;
      for (let j = 0; j < prov.models.length; j++) {
        if (prov.models[j].id === prefs.model) {
          modelLabel = prov.models[j].label;
          break;
        }
      }
      if (prefs.model.length === 0) {
        modelLabel = '供应商默认模型';
      }
      const modelObj = prov.findModel(prefs.model);
      if (modelObj && prefs.thinkingOptionId.length > 0) {
        for (let t = 0; t < modelObj.thinkingOptions.length; t++) {
          if (modelObj.thinkingOptions[t].id === prefs.thinkingOptionId) {
            thinkingLabel = modelObj.thinkingOptions[t].getFriendlyLabel();
            break;
          }
        }
      }
      for (let k = 0; k < prov.modes.length; k++) {
        if (prov.modes[k].id === prefs.mode) {
          modeLabel = prov.modes[k].getFriendlyLabel();
          break;
        }
      }
      if (prefs.mode.length === 0) {
        modeLabel = '供应商默认权限';
      }
      break;
    }
    const parts: Array<string> = [providerLabel, modelLabel];
    if (thinkingLabel.length > 0) {
      parts.push(`思考:${thinkingLabel}`);
    }
    parts.push(modeLabel);
    if (prefs.autoAccept) {
      parts.push('自动批准');
    }
    return parts.join(' · ');
  }

  private selectTargetProjectForNewSession(grp: ProjectWorkspaceGroup | null): void {
    if (grp) {
      this.targetProjectId = grp.projectId;
      this.targetProjectName = grp.projectName;
      this.targetProjectRootPath = grp.rootPath;
      this.targetProjectIsGit = grp.isGitProject();
      this.sessionIsolation = grp.rootPath.length > 0 ? 'directory' : 'managed_directory';
    } else {
      this.targetProjectId = '';
      this.targetProjectName = '独立会话（无项目）';
      this.targetProjectRootPath = '';
      this.targetProjectIsGit = false;
      this.sessionIsolation = 'managed_directory';
    }
  }

  /**
   * 打开「新建独立会话」弹窗（将创建全新 Workspace + 首标签，不复用原会话）
   */
  private openNewSessionModal(grp: ProjectWorkspaceGroup | null): void {
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    this.targetWorkspace = null;
    this.newSessionTitle = '';
    this.initialPromptText = '';
    this.newFormUserEdited = false;
    if (grp) {
      this.selectTargetProjectForNewSession(grp);
    } else if (this.projectGroups.length > 0) {
      this.selectTargetProjectForNewSession(this.projectGroups[0]);
    } else {
      this.selectTargetProjectForNewSession(null);
    }
    if (this.abilityContext) {
      NativeProfileStore.loadDefaultAgentPrefs(this.abilityContext);
    }
    this.applyDefaultAgentPrefsToNewForm();
    this.ensureProvidersLoaded();
    this.openHomeSheet('new_session');
  }

  /**
   * 打开「在原会话中新建标签」弹窗（在指定 Workspace 中追加一个新 Agent Tab）
   */
  private openNewTabModal(ws: WorkspaceSummary): void {
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    this.targetWorkspace = ws;
    this.newTabTitle = '';
    this.initialPromptText = '';
    this.newFormUserEdited = false;
    if (this.abilityContext) {
      NativeProfileStore.loadDefaultAgentPrefs(this.abilityContext);
    }
    this.applyDefaultAgentPrefsToNewForm();
    this.ensureProvidersLoaded();
    this.openHomeSheet('new_tab');
  }

  private submitCreateSession(): void {
    if (this.isSubmittingCreate) {
      return;
    }
    const providerId = this.selectedProvider.length > 0 ? this.selectedProvider : 'claude';
    const targetPid = this.targetProjectId;
    const task = this.client.startWorkspaceSessionCreation(
      targetPid,
      this.targetProjectRootPath,
      this.sessionIsolation,
      this.newSessionTitle,
      providerId,
      this.selectedModel,
      this.selectedMode,
      this.initialPromptText,
      [],
      this.selectedThinkingOptionId,
      this.getEffectiveHomeDraftOptions()
    );
    if (targetPid.length > 0 && this.expandedProjectIds.indexOf(targetPid) < 0) {
      const next = this.expandedProjectIds.slice();
      next.push(targetPid);
      this.expandedProjectIds = next;
    }
    this.closeHomeSheet();
    // 让出 60ms 给 bindSheet 退场帧，避免弹窗收起动画与页面入栈动画抢占主线程导致卡顿
    setTimeout(() => {
      this.openPendingChat(task.taskId, task.workspaceName);
    }, 60);
  }

  private submitCreateTab(): void {
    const ws = this.targetWorkspace;
    if (!ws || this.isSubmittingCreate) {
      return;
    }
    const providerId = this.selectedProvider.length > 0 ? this.selectedProvider : 'claude';
    const task = this.client.startAgentTabCreation(
      ws,
      providerId,
      this.selectedModel,
      this.selectedMode,
      this.initialPromptText,
      this.newTabTitle,
      [],
      this.selectedThinkingOptionId,
      this.getEffectiveHomeDraftOptions()
    );
    this.closeHomeSheet();
    setTimeout(() => {
      this.openPendingChat(task.taskId, task.workspaceName);
    }, 60);
  }

  private getAttentionAgents(): Array<AgentSummary> {
    const q = this.searchQuery.trim().toLowerCase();
    const out: Array<AgentSummary> = [];
    for (let i = 0; i < this.agents.length; i++) {
      const ag = this.agents[i];
      const bucket = ag.deriveStateBucket();
      const needsAction = bucket === 'needs_input' || bucket === 'failed' || bucket === 'attention';
      if (!needsAction) {
        continue;
      }
      if (q.length > 0 && !this.matchesAgentQuery(ag, q)) {
        continue;
      }
      out.push(ag);
    }
    return out;
  }

  private getRunningAgents(): Array<AgentSummary> {
    const q = this.searchQuery.trim().toLowerCase();
    const out: Array<AgentSummary> = [];
    for (let i = 0; i < this.agents.length; i++) {
      const ag = this.agents[i];
      if (ag.status !== 'running' && ag.status !== 'initializing') {
        continue;
      }
      if (q.length > 0 && !this.matchesAgentQuery(ag, q)) {
        continue;
      }
      out.push(ag);
    }
    return out;
  }

  private getRecentAgents(): Array<AgentSummary> {
    const q = this.searchQuery.trim().toLowerCase();
    const pinned: Array<AgentSummary> = [];
    const rest: Array<AgentSummary> = [];
    for (let i = 0; i < this.agents.length; i++) {
      const ag = this.agents[i];
      if (!this.showClosedAgents && ag.status === 'closed' && !this.isAgentPinned(ag.id)) {
        continue;
      }
      if (q.length > 0 && !this.matchesAgentQuery(ag, q)) {
        continue;
      }
      if (this.isAgentPinned(ag.id)) {
        pinned.push(ag);
      } else {
        rest.push(ag);
      }
    }
    const out: Array<AgentSummary> = [];
    for (let i = 0; i < pinned.length; i++) {
      out.push(pinned[i]);
    }
    for (let i = 0; i < rest.length; i++) {
      out.push(rest[i]);
    }
    return out;
  }

  private getPinnedWorkspaces(): Array<WorkspaceSummary> {
    const q = this.searchQuery.trim().toLowerCase();
    const out: Array<WorkspaceSummary> = [];
    for (let i = 0; i < this.workspaces.length; i++) {
      const ws = this.workspaces[i];
      if (!ws.isPinned()) {
        continue;
      }
      if (q.length > 0 && !this.matchesWorkspaceQuery(ws, q)) {
        continue;
      }
      out.push(ws);
    }
    return out;
  }

  private getPinnedAgents(): Array<AgentSummary> {
    const q = this.searchQuery.trim().toLowerCase();
    const out: Array<AgentSummary> = [];
    for (let i = 0; i < this.agents.length; i++) {
      const ag = this.agents[i];
      if (!this.isAgentPinned(ag.id)) {
        continue;
      }
      if (q.length > 0 && !this.matchesAgentQuery(ag, q)) {
        continue;
      }
      out.push(ag);
    }
    return out;
  }

  private getPinnedTotalCount(): number {
    let wsCount = 0;
    for (let i = 0; i < this.workspaces.length; i++) {
      if (this.workspaces[i].isPinned()) {
        wsCount += 1;
      }
    }
    let agCount = 0;
    for (let i = 0; i < this.agents.length; i++) {
      if (this.isAgentPinned(this.agents[i].id)) {
        agCount += 1;
      }
    }
    return wsCount + agCount;
  }

  private isProjectExpanded(projectId: string): boolean {
    if (this.searchQuery.trim().length > 0) {
      return true;
    }
    return this.expandedProjectIds.indexOf(projectId) >= 0;
  }

  private toggleProjectExpanded(projectId: string): void {
    const idx = this.expandedProjectIds.indexOf(projectId);
    const next: Array<string> = [];
    for (let i = 0; i < this.expandedProjectIds.length; i++) {
      if (i !== idx) {
        next.push(this.expandedProjectIds[i]);
      }
    }
    if (idx < 0) {
      next.push(projectId);
    }
    this.expandedProjectIds = next;
  }

  private getFilteredProjectGroups(): Array<ProjectWorkspaceGroup> {
    const q = this.searchQuery.trim().toLowerCase();
    if (q.length === 0) {
      return this.projectGroups;
    }
    const out: Array<ProjectWorkspaceGroup> = [];
    for (let i = 0; i < this.projectGroups.length; i++) {
      const grp = this.projectGroups[i];
      const nameMatch = grp.projectName.toLowerCase().indexOf(q) >= 0 || grp.rootPath.toLowerCase().indexOf(q) >= 0;
      if (nameMatch) {
        out.push(grp);
        continue;
      }
      const matchedWs: Array<WorkspaceSummary> = [];
      for (let j = 0; j < grp.workspaces.length; j++) {
        if (this.matchesWorkspaceQuery(grp.workspaces[j], q)) {
          matchedWs.push(grp.workspaces[j]);
        }
      }
      if (matchedWs.length > 0) {
        const filtered = new ProjectWorkspaceGroup(grp.projectId, grp.projectName, grp.rootPath, grp.projectKind);
        filtered.workspaces = matchedWs;
        let runCnt = 0;
        let permCnt = 0;
        for (let k = 0; k < matchedWs.length; k++) {
          runCnt += matchedWs[k].runningCount;
          permCnt += matchedWs[k].pendingPermissionCount;
        }
        filtered.runningCount = runCnt;
        filtered.pendingPermissionCount = permCnt;
        filtered.latestActivityTs = grp.latestActivityTs;
        out.push(filtered);
      }
    }
    return out;
  }

  private markWorkspaceReadAction(ws: WorkspaceSummary): void {
    this.client.clearWorkspaceAttention(ws.id)
      .then(() => {
        this.showToast('已标记为已读');
      })
      .catch((err: Error) => {
        this.showToast(`标记已读失败：${err.message}`);
      });
  }

  private markWorkspaceUnreadAction(ws: WorkspaceSummary): void {
    this.client.markWorkspaceUnread(ws.id)
      .then(() => {
        this.showToast('已标记为未读');
      })
      .catch((err: Error) => {
        this.showToast(`标记未读失败：${err.message}`);
      });
  }

  private findWorkspaceById(workspaceId: string): WorkspaceSummary | null {
    if (workspaceId.length === 0) {
      return null;
    }
    for (let i = 0; i < this.workspaces.length; i++) {
      if (this.workspaces[i].id === workspaceId) {
        return this.workspaces[i];
      }
    }
    return this.client.getCachedWorkspaceById(workspaceId);
  }

  private getAgentWorkspaceName(ag: AgentSummary): string {
    const ws = this.findWorkspaceById(ag.workspaceId);
    if (ws) {
      const name = ws.getDisplayName().trim();
      if (name.length > 0) {
        return name;
      }
    }
    return '';
  }

  private getAgentCardPrimaryTitle(ag: AgentSummary): string {
    const bot = this.client.findBotForAgent(ag);
    if (bot && bot.name.trim().length > 0) {
      return bot.name.trim();
    }
    const wsName = this.getAgentWorkspaceName(ag);
    if (wsName.length > 0) {
      return wsName;
    }
    return ag.getDisplayTitle();
  }

  private getAgentCardTabSubtitle(ag: AgentSummary): string {
    const bot = this.client.findBotForAgent(ag);
    if (bot) {
      return '';
    }
    const wsName = this.getAgentWorkspaceName(ag);
    const tabTitle = ag.getDisplayTitle().trim();
    if (wsName.length > 0 && tabTitle.length > 0 && tabTitle !== wsName) {
      return tabTitle;
    }
    return '';
  }

  private getAgentProjectLabel(ag: AgentSummary): string {
    const bot = this.client.findBotForAgent(ag);
    if (bot) {
      return bot.isTeam ? 'Bot 团队' : '个人助手 Bot';
    }
    const ws = this.findWorkspaceById(ag.workspaceId);
    if (ws && ws.projectDisplayName.trim().length > 0) {
      return ws.projectDisplayName.trim();
    }
    if (ag.projectName.trim().length > 0) {
      return ag.projectName.trim();
    }
    return ag.getShortPath();
  }

  private getAgentBranchLabel(ag: AgentSummary): string {
    const ws = this.findWorkspaceById(ag.workspaceId);
    return ws && ws.branch.trim().length > 0 ? ws.branch.trim() : '';
  }

  private matchesAgentQuery(ag: AgentSummary, q: string): boolean {
    const hay = `${this.getAgentWorkspaceName(ag)} ${this.getAgentBranchLabel(ag)} ${ag.getDisplayTitle()} ${ag.projectName} ${ag.cwd} ${ag.provider} ${ag.model}`.toLowerCase();
    return hay.indexOf(q) >= 0;
  }

  private matchesWorkspaceQuery(ws: WorkspaceSummary, q: string): boolean {
    const hay = `${ws.getDisplayName()} ${ws.projectDisplayName} ${ws.branch} ${ws.workspaceDirectory} ${ws.primaryAgentTitle}`.toLowerCase();
    return hay.indexOf(q) >= 0;
  }

  private getLinkedAgentForBot(bot: BotSummary): AgentSummary | null {
    const targetId = bot.unreadAgentId.length > 0 ? bot.unreadAgentId : bot.agentId;
    if (targetId.length === 0) {
      return null;
    }
    for (let i = 0; i < this.agents.length; i++) {
      if (this.agents[i].id === targetId) {
        return this.agents[i];
      }
    }
    return this.client.getCachedAgentById(targetId);
  }

  private getFilteredBots(): Array<BotSummary> {
    const q = this.searchQuery.trim().toLowerCase();
    if (q.length === 0) {
      return this.bots;
    }
    const out: Array<BotSummary> = [];
    for (let i = 0; i < this.bots.length; i++) {
      const bot = this.bots[i];
      const hay = `${bot.name} ${bot.role} ${bot.delegationNote} ${bot.memberNames.join(' ')} ${bot.isTeam ? 'team 团队' : 'bot 机器人'}`.toLowerCase();
      if (hay.indexOf(q) >= 0) {
        out.push(bot);
      }
    }
    return out;
  }

  private getBotAttentionCount(): number {
    let count = 0;
    for (let i = 0; i < this.bots.length; i++) {
      const bucket = this.bots[i].deriveStateBucket(this.getLinkedAgentForBot(this.bots[i]));
      if (bucket === 'needs_input' || bucket === 'failed' || bucket === 'attention') {
        count += 1;
      }
    }
    return count;
  }

  private refreshBotsNow(): void {
    if (this.connStatus !== 'connected') {
      return;
    }
    this.isLoadingBots = true;
    this.client.fetchBots()
      .then(() => {
        this.isLoadingBots = false;
      })
      .catch(() => {
        this.isLoadingBots = false;
      });
  }

  private applyAgyAccountsSnapshot(payload: AgyAccountsPayload | null, pluginAvailable: boolean): void {
    this.agyAccountsPluginAvailable = pluginAvailable;
    this.agyAccountsCount = payload ? payload.accounts.length : 0;
    this.agyActiveAccountNumber = payload && payload.hasActiveNumber ? payload.activeNumber : 0;
    this.agyAccountsPayloadVersion += 1;
  }

  private refreshAgyAccountsNow(liveRefresh: boolean = false): void {
    if (this.connStatus !== 'connected') {
      return;
    }
    this.isLoadingAgyAccounts = true;
    this.client.fetchAgyAccounts(liveRefresh)
      .then(() => {
        this.isLoadingAgyAccounts = false;
      })
      .catch(() => {
        this.isLoadingAgyAccounts = false;
      });
  }

  private getDefaultWorkspaceCwdForHostTerminal(): string {
    for (let i = 0; i < this.workspaces.length; i++) {
      const ws = this.workspaces[i];
      if (ws.workspaceDirectory.trim().length > 0) {
        return ws.workspaceDirectory.trim();
      }
      if (ws.projectRootPath.trim().length > 0) {
        return ws.projectRootPath.trim();
      }
    }
    for (let i = 0; i < this.projectGroups.length; i++) {
      if (this.projectGroups[i].rootPath.trim().length > 0) {
        return this.projectGroups[i].rootPath.trim();
      }
    }
    return '';
  }

  private getDefaultWorkspaceIdForHostTerminal(): string {
    if (this.workspaces.length > 0) {
      return this.workspaces[0].id;
    }
    return '';
  }

  private openBotItem(bot: BotSummary): void {
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    if (bot.offline) {
      this.showToast('该 Bot 所在主机当前离线');
      return;
    }
    if (this.openingBotId.length > 0) {
      return;
    }
    this.openingBotId = bot.id;
    const linked = this.getLinkedAgentForBot(bot);
    const focusPermission = bot.waiting || bot.unreadPermission ||
      (linked !== null && (linked.pendingPermissions.length > 0 || linked.attentionReason === 'permission'));
    this.client.openBotChat(bot)
      .then((agentId: string) => {
        this.openingBotId = '';
        this.openChatById(agentId, bot.name, focusPermission);
      })
      .catch((err: Error) => {
        this.openingBotId = '';
        this.showToast(`打开 Bot 失败：${err.message}`);
      });
  }

  @Builder
  private botCard(bot: BotSummary) {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          Row() {
            if (bot.isTeam) {
              SymbolGlyph($r('sys.symbol.person_2_fill'))
                .fontSize(17)
                .fontColor(['#FFFFFF'])
            } else {
              Text(bot.getBadgeLetter())
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor('#0F172A')
            }
          }
          .width(38)
          .height(38)
          .justifyContent(FlexAlign.Center)
          .borderRadius(12)
          .backgroundColor(bot.isTeam ? PaseoColors.INDIGO_BORDER : bot.getAccentColor())

          if (bot.deriveStateBucket(this.getLinkedAgentForBot(bot)) !== 'done') {
            Row() {
              SessionStatusIndicator({
                bucket: bot.deriveStateBucket(this.getLinkedAgentForBot(bot)),
                indicatorSize: 12
              })
            }
            .padding(2)
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(PaseoColors.BG_CARD)
            .translate({ x: 3, y: 3 })
          }
        }
        .width(38)
        .height(38)

        Column({ space: 3 }) {
          Row({ space: 6 }) {
            Text(bot.name)
              .fontSize(PaseoType.BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (bot.isTeam) {
              Text('TEAM')
                .fontSize(9)
                .fontWeight(FontWeight.Bold)
                .fontColor(PaseoColors.INDIGO_TEXT)
                .backgroundColor(PaseoColors.INDIGO_BG)
                .border({ width: 1, color: PaseoColors.INDIGO_BORDER })
                .borderRadius(5)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            } else if (bot.primary) {
              Text('主助手')
                .fontSize(9)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEAL_TEXT)
                .backgroundColor(PaseoColors.TEAL_BG)
                .border({ width: 1, color: PaseoColors.TEAL_BORDER })
                .borderRadius(5)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            }
          }
          .width('100%')

          Text(bot.getRolePreview())
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.openingBotId === bot.id) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color(PaseoColors.ACCENT)
        } else if (bot.offline) {
          Text('离线')
            .fontSize(PaseoType.MICRO)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        } else if (bot.deriveStateBucket(this.getLinkedAgentForBot(bot)) === 'needs_input') {
          Text('待处理')
            .fontSize(PaseoType.MICRO)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.WARNING_CHIP_TEXT)
            .backgroundColor(PaseoColors.WARNING_CHIP_BG)
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        } else if (bot.deriveStateBucket(this.getLinkedAgentForBot(bot)) === 'failed') {
          Text('出错')
            .fontSize(PaseoType.MICRO)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.DANGER_TEXT)
            .backgroundColor(PaseoColors.DANGER_BG)
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        } else if (bot.deriveStateBucket(this.getLinkedAgentForBot(bot)) === 'running') {
          Text('运行中')
            .fontSize(PaseoType.MICRO)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.ACCENT_TEXT)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        } else if (bot.deriveStateBucket(this.getLinkedAgentForBot(bot)) === 'attention') {
          Text('新消息')
            .fontSize(PaseoType.MICRO)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.SUCCESS_TEXT)
            .backgroundColor(PaseoColors.SUCCESS_BG)
            .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
        } else {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(13)
            .fontColor([PaseoColors.CHEVRON])
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(PaseoRadius.LG)
    .opacity(bot.offline ? 0.55 : 1)
    .backgroundColor(
      bot.deriveStateBucket(this.getLinkedAgentForBot(bot)) === 'needs_input'
        ? PaseoColors.WARNING_BG
        : PaseoColors.BG_CARD
    )
    .stateStyles({
      normal: {
        .backgroundColor(
          bot.deriveStateBucket(this.getLinkedAgentForBot(bot)) === 'needs_input'
            ? PaseoColors.WARNING_BG
            : PaseoColors.BG_CARD
        )
      },
      pressed: {
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
      }
    })
    .border({
      width: (bot.deriveStateBucket(this.getLinkedAgentForBot(bot)) === 'needs_input' || bot.hasUnread()) ? 0.8 : 0,
      color: bot.deriveStateBucket(this.getLinkedAgentForBot(bot)) === 'needs_input'
        ? PaseoColors.WARNING_BORDER
        : (bot.hasUnread() ? PaseoColors.SUCCESS_BORDER : Color.Transparent)
    })
    .onClick(() => {
      this.openBotItem(bot);
    })
  }

  private pruneStaleArchivedSelections(list: Array<ArchivedWorkspaceSummary>): void {
    if (this.selectedArchivedIds.length === 0) {
      return;
    }
    const validSet: Set<string> = new Set<string>();
    for (let i = 0; i < list.length; i++) {
      validSet.add(list[i].workspaceId);
    }
    const next: Array<string> = [];
    for (let i = 0; i < this.selectedArchivedIds.length; i++) {
      if (validSet.has(this.selectedArchivedIds[i])) {
        next.push(this.selectedArchivedIds[i]);
      }
    }
    this.selectedArchivedIds = next;
    if (list.length === 0 && this.isArchivedMultiSelect) {
      this.isArchivedMultiSelect = false;
    }
  }

  private refreshArchivedWorkspaces(loadMore: boolean = false): void {
    if (this.connStatus !== 'connected') {
      return;
    }
    if (loadMore) {
      if (this.isLoadingMoreArchived || !this.archivedWorkspacesHasMore) {
        return;
      }
      this.isLoadingMoreArchived = true;
    } else {
      this.isLoadingArchived = true;
    }
    this.client.fetchArchivedWorkspaces('', loadMore)
      .then(() => {
        this.isLoadingArchived = false;
        this.isLoadingMoreArchived = false;
      })
      .catch((err: Error) => {
        this.isLoadingArchived = false;
        this.isLoadingMoreArchived = false;
        if (!loadMore && this.archivedWorkspacesSupported) {
          this.showToast(`加载已归档失败：${err.message}`);
        }
      });
  }

  private getFilteredArchivedWorkspaces(): Array<ArchivedWorkspaceSummary> {
    const q = this.searchQuery.trim().toLowerCase();
    if (q.length === 0) {
      return this.archivedWorkspaces;
    }
    const out: Array<ArchivedWorkspaceSummary> = [];
    for (let i = 0; i < this.archivedWorkspaces.length; i++) {
      const item = this.archivedWorkspaces[i];
      const agentTitles: Array<string> = [];
      for (let j = 0; j < item.agents.length; j++) {
        agentTitles.push(`${item.agents[j].title} ${item.agents[j].provider}`);
      }
      const hay = `${item.getDisplayName()} ${item.projectName} ${item.branch} ${agentTitles.join(' ')}`.toLowerCase();
      if (hay.indexOf(q) >= 0) {
        out.push(item);
      }
    }
    return out;
  }

  private isArchivedSelected(wsId: string): boolean {
    return this.selectedArchivedIds.indexOf(wsId) >= 0;
  }

  private toggleArchivedSelection(wsId: string): void {
    const idx = this.selectedArchivedIds.indexOf(wsId);
    const next: Array<string> = [];
    for (let i = 0; i < this.selectedArchivedIds.length; i++) {
      if (i !== idx) {
        next.push(this.selectedArchivedIds[i]);
      }
    }
    if (idx < 0) {
      next.push(wsId);
    }
    this.selectedArchivedIds = next;
  }

  private enterArchivedMultiSelect(initialId: string = ''): void {
    this.isArchivedMultiSelect = true;
    if (initialId.length > 0 && !this.isArchivedSelected(initialId)) {
      const next = this.selectedArchivedIds.slice();
      next.push(initialId);
      this.selectedArchivedIds = next;
    }
  }

  private exitArchivedMultiSelect(): void {
    this.isArchivedMultiSelect = false;
    this.selectedArchivedIds = [];
  }

  private isAllFilteredArchivedSelected(): boolean {
    const filtered = this.getFilteredArchivedWorkspaces();
    if (filtered.length === 0) {
      return false;
    }
    for (let i = 0; i < filtered.length; i++) {
      if (!this.isArchivedSelected(filtered[i].workspaceId)) {
        return false;
      }
    }
    return true;
  }

  private toggleSelectAllArchived(): void {
    const filtered = this.getFilteredArchivedWorkspaces();
    if (filtered.length === 0) {
      return;
    }
    if (this.isAllFilteredArchivedSelected()) {
      const filteredSet: Set<string> = new Set<string>();
      for (let i = 0; i < filtered.length; i++) {
        filteredSet.add(filtered[i].workspaceId);
      }
      const kept: Array<string> = [];
      for (let i = 0; i < this.selectedArchivedIds.length; i++) {
        if (!filteredSet.has(this.selectedArchivedIds[i])) {
          kept.push(this.selectedArchivedIds[i]);
        }
      }
      this.selectedArchivedIds = kept;
    } else {
      const next = this.selectedArchivedIds.slice();
      for (let i = 0; i < filtered.length; i++) {
        const id = filtered[i].workspaceId;
        if (next.indexOf(id) < 0) {
          next.push(id);
        }
      }
      this.selectedArchivedIds = next;
    }
  }

  private isArchivedRestoring(wsId: string): boolean {
    return this.restoringArchivedIds.indexOf(wsId) >= 0;
  }

  private markArchivedRestoring(wsId: string, restoring: boolean): void {
    const next: Array<string> = [];
    for (let i = 0; i < this.restoringArchivedIds.length; i++) {
      if (this.restoringArchivedIds[i] !== wsId) {
        next.push(this.restoringArchivedIds[i]);
      }
    }
    if (restoring) {
      next.push(wsId);
    }
    this.restoringArchivedIds = next;
  }

  private restoreSingleArchivedWorkspace(item: ArchivedWorkspaceSummary): void {
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.isArchivedRestoring(item.workspaceId) || this.isBatchRestoringArchived) {
      return;
    }
    this.markArchivedRestoring(item.workspaceId, true);
    this.client.restoreArchivedWorkspace(item.workspaceId)
      .then(() => {
        this.markArchivedRestoring(item.workspaceId, false);
        this.showToast(`已恢复「${item.getDisplayName()}」`);
      })
      .catch((err: Error) => {
        this.markArchivedRestoring(item.workspaceId, false);
        this.showToast(`恢复失败：${err.message}`);
      });
  }

  private restoreSelectedArchivedWorkspaces(): void {
    if (this.connStatus !== 'connected') {
      this.showToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.selectedArchivedIds.length === 0 || this.isBatchRestoringArchived) {
      return;
    }
    const targetIds = this.selectedArchivedIds.slice();
    this.isBatchRestoringArchived = true;
    for (let i = 0; i < targetIds.length; i++) {
      this.markArchivedRestoring(targetIds[i], true);
    }
    this.client.restoreArchivedWorkspacesBatch(targetIds)
      .then((res: BatchRestoreResult) => {
        this.isBatchRestoringArchived = false;
        for (let i = 0; i < targetIds.length; i++) {
          this.markArchivedRestoring(targetIds[i], false);
        }
        if (res.failedItems.length === 0) {
          this.exitArchivedMultiSelect();
          this.showToast(`已成功恢复 ${res.succeededIds.length} 个会话`);
        } else {
          // 保留失败项选中状态以便重试
          const failedIds: Array<string> = [];
          for (let i = 0; i < res.failedItems.length; i++) {
            failedIds.push(res.failedItems[i].workspaceId);
          }
          this.selectedArchivedIds = failedIds;
          const firstErr = res.failedItems[0].error;
          this.showToast(
            res.succeededIds.length > 0
              ? `已恢复 ${res.succeededIds.length} 个，${res.failedItems.length} 个失败：${firstErr}`
              : `批量恢复失败：${firstErr}`
          );
        }
      })
      .catch((err: Error) => {
        this.isBatchRestoringArchived = false;
        for (let i = 0; i < targetIds.length; i++) {
          this.markArchivedRestoring(targetIds[i], false);
        }
        this.showToast(`批量恢复失败：${err.message}`);
      });
  }

  private openArchivedWorkspacePreview(item: ArchivedWorkspaceSummary): void {
    const primaryAgentId = item.getPrimaryAgentId();
    if (primaryAgentId.length > 0) {
      this.openChatById(primaryAgentId, item.getDisplayName());
      return;
    }
    this.showToast('该归档会话暂无对话记录，可直接点击恢复');
  }

  @Builder
  private archivedWorkspaceCard(item: ArchivedWorkspaceSummary) {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        if (this.isArchivedMultiSelect) {
          Row() {
            if (this.isArchivedSelected(item.workspaceId)) {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                .fontSize(22)
                .fontColor([PaseoColors.ACCENT])
            } else {
              Row()
                .width(20)
                .height(20)
                .borderRadius(10)
                .border({ width: 1.5, color: PaseoColors.BORDER_STRONG })
            }
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .flexShrink(0)
        } else {
          Row() {
            SymbolGlyph($r('sys.symbol.archivebox_fill'))
              .fontSize(16)
              .fontColor([PaseoColors.TEXT_MUTED])
          }
          .width(34)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .borderRadius(10)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .flexShrink(0)
        }

        Column({ space: 3 }) {
          Text(item.getDisplayName())
            .fontSize(PaseoType.BODY)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          if (item.getPrimaryAgentTitle().length > 0) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.rectangle_stack'))
                .fontSize(11)
                .fontColor([PaseoColors.TEXT_SUBTLE])
              Text(
                item.agents.length > 1
                  ? `${item.getPrimaryAgentTitle()}（共 ${item.agents.length} 个标签）`
                  : item.getPrimaryAgentTitle()
              )
                .fontSize(PaseoType.CAPTION)
                .fontColor(PaseoColors.TEXT_SECONDARY)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            }
            .width('100%')
          }

          Row({ space: 6 }) {
            if (item.projectName.length > 0) {
              Text(item.projectName)
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 120 })
            }

            if (item.branch.length > 0) {
              Text(item.branch)
                .fontSize(10)
                .fontColor(PaseoColors.TEAL_TEXT)
                .backgroundColor(PaseoColors.TEAL_BG)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .maxLines(1)
                .constraintSize({ maxWidth: 96 })
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            if (item.getPrimaryProvider().length > 0) {
              Text(item.getPrimaryProvider())
                .fontSize(10)
                .fontColor(PaseoColors.TEXT_SUBTLE)
                .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            }

            Blank()

            Text(`归档于 ${formatRelativeTime(item.archivedAt)}`)
              .fontSize(10)
              .fontColor(PaseoColors.TEXT_SUBTLE)
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (!this.isArchivedMultiSelect) {
          if (this.isArchivedRestoring(item.workspaceId)) {
            Row() {
              LoadingProgress()
                .width(18)
                .height(18)
                .color(PaseoColors.ACCENT)
            }
            .width(56)
            .height(32)
            .justifyContent(FlexAlign.Center)
          } else {
            Button('恢复')
              .height(30)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
              .borderRadius(PaseoRadius.PILL)
              .padding({ left: 13, right: 13 })
              .onClick(() => {
                this.restoreSingleArchivedWorkspace(item);
              })
          }
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(
      this.isArchivedMultiSelect && this.isArchivedSelected(item.workspaceId)
        ? PaseoColors.ACCENT_SOFT
        : PaseoColors.BG_CARD
    )
    .stateStyles({
      normal: {
        .backgroundColor(
          this.isArchivedMultiSelect && this.isArchivedSelected(item.workspaceId)
            ? PaseoColors.ACCENT_SOFT
            : PaseoColors.BG_CARD
        )
      },
      pressed: {
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
      }
    })
    .border({
      width: (this.isArchivedMultiSelect && this.isArchivedSelected(item.workspaceId)) ? 1 : 0,
      color: (this.isArchivedMultiSelect && this.isArchivedSelected(item.workspaceId))
        ? PaseoColors.ACCENT
        : Color.Transparent
    })
    .onClick(() => {
      if (this.isArchivedMultiSelect) {
        this.toggleArchivedSelection(item.workspaceId);
      } else {
        this.openArchivedWorkspacePreview(item);
      }
    })
    .gesture(
      LongPressGesture({ repeat: false })
        .onAction(() => {
          if (!this.isArchivedMultiSelect) {
            this.enterArchivedMultiSelect(item.workspaceId);
          }
        })
    )
  }

  private getGridColumns(): number {
    if (this.breakpoint === 'lg') {
      return 3;
    }
    if (this.breakpoint === 'md') {
      return 2;
    }
    return 1;
  }

  private getHorizontalPadding(): number {
    if (this.breakpoint === 'lg') {
      return 28;
    }
    if (this.breakpoint === 'md') {
      return 20;
    }
    return 16;
  }

  private getConnectionDotColor(): string {
    if (this.connStatus === 'connected') {
      return PaseoColors.SUCCESS;
    }
    if (this.connStatus === 'connecting' || this.connStatus === 'handshaking') {
      return PaseoColors.WARNING;
    }
    return PaseoColors.DANGER;
  }

  private getConnectionStatusText(): string {
    if (this.connStatus === 'connected') {
      const chan = this.activeChannel === 'relay' ? '中继在线' : '局域网在线';
      return this.serverVersion.length > 0
        ? `${chan} · v${this.serverVersion}`
        : `${chan} · ${this.endpointLabel}`;
    }
    if (this.connStatus === 'handshaking') {
      return this.activeChannel === 'relay' ? '中继握手中...' : '局域网认证中...';
    }
    if (this.connStatus === 'connecting') {
      return this.activeChannel === 'relay' ? '连接中继中...' : '连接局域网中...';
    }
    return '未连接 · 点击重试';
  }

  private showToast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1800 });
    } catch (_e) {
      // ignore
    }
  }

  @Builder
  private pageMap(name: string, param: Object) {
    if (name === 'NativeChatPage') {
      NativeChatPage({
        navParam: param as NativeChatNavParam,
        pathStack: this.pathStack,
        onOpenWebFallback: (agentId: string) => {
          this.openWebFallback(agentId);
        },
        onPinnedAgentsChanged: () => {
          this.reloadPinnedAgents();
        }
      })
    } else if (name === 'PaseoWebPage') {
      PaseoWebPage({
        host: param as HostConfig,
        pathStack: this.pathStack
      })
    }
  }

  @Builder
  private providerModelModePickerSection() {
    Column({ space: 12 }) {
      // 1. Agent 供应商
      Column({ space: 8 }) {
        Text('Agent 供应商')
          .fontSize(PaseoType.CAPTION)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_MUTED)
          .width('100%')

        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.providers, (p: ProviderSnapshotItem) => {
              Row({ space: 6 }) {
                Text(p.label)
                  .fontSize(13)
                  .fontWeight(this.selectedProvider === p.provider ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.selectedProvider === p.provider ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              }
              .height(36)
              .padding({ left: 14, right: 14 })
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(this.selectedProvider === p.provider ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.selectedProvider === p.provider ? PaseoColors.ACCENT : PaseoColors.BORDER_DEFAULT
              })
              .onClick(() => {
                this.newFormUserEdited = true;
                this.selectedProvider = p.provider;
                this.draftOptionEdits = [];
                this.draftControls = [];
                this.pickDefaultModelAndModeFor(p);
                this.refreshHomeDraftControls();
              })
            }, (p: ProviderSnapshotItem) => p.provider)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')

      // 2. 模型
      if (this.getSelectedProviderObj() && this.getSelectedProviderObj()!.models.length > 0) {
        Column({ space: 8 }) {
          Text('模型')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.getSelectedProviderObj()!.models, (m: ProviderModelInfo) => {
                Row() {
                  Text(m.label)
                    .fontSize(12)
                    .fontWeight(this.selectedModel === m.id ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.selectedModel === m.id ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SECONDARY)
                }
                .height(34)
                .padding({ left: 12, right: 12 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(this.selectedModel === m.id ? PaseoColors.TEAL_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.selectedModel === m.id ? PaseoColors.TEAL : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.newFormUserEdited = true;
                  this.selectedModel = m.id;
                  this.syncSelectedThinkingForModel(this.getSelectedProviderObj(), this.selectedThinkingOptionId);
                  this.refreshHomeDraftControls();
                })
              }, (m: ProviderModelInfo) => `${this.selectedProvider}_${m.id}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        .width('100%')
      }

      // 2.5 思考模式
      if (this.getSelectedThinkingOptions().length > 0) {
        Column({ space: 8 }) {
          Text('思考模式')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.getSelectedThinkingOptions(), (opt: ThinkingOptionItem) => {
                Row() {
                  Text(opt.getFriendlyLabel())
                    .fontSize(12)
                    .fontWeight(this.selectedThinkingOptionId === opt.id ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.selectedThinkingOptionId === opt.id ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_SECONDARY)
                }
                .height(34)
                .padding({ left: 12, right: 12 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(this.selectedThinkingOptionId === opt.id ? PaseoColors.INDIGO_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.selectedThinkingOptionId === opt.id ? PaseoColors.INDIGO : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.newFormUserEdited = true;
                  this.selectedThinkingOptionId = opt.id;
                  this.refreshHomeDraftControls();
                })
              }, (opt: ThinkingOptionItem) => `${this.selectedProvider}_${this.selectedModel}_${opt.id}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .align(Alignment.Start)
          .width('100%')
        }
        .width('100%')
      }

      // 3. 权限模式
      if (this.getSelectedProviderObj() && this.getSelectedProviderObj()!.modes.length > 0) {
        Column({ space: 8 }) {
          Text('权限模式')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.getSelectedProviderObj()!.modes, (md: AgentModeItem) => {
              Row() {
                Text(md.getFriendlyLabel())
                  .fontSize(12)
                  .fontWeight(this.selectedMode === md.id ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.selectedMode === md.id ? PaseoColors.WARNING_TEXT : PaseoColors.TEXT_SECONDARY)
              }
              .height(34)
              .padding({ left: 12, right: 12 })
              .margin({ right: 8, bottom: 8 })
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(this.selectedMode === md.id ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.selectedMode === md.id ? PaseoColors.WARNING_BORDER : PaseoColors.BORDER_DEFAULT
              })
              .onClick(() => {
                this.newFormUserEdited = true;
                this.selectedMode = md.id;
                this.refreshHomeDraftControls();
              })
            }, (md: AgentModeItem) => `${this.selectedProvider}_${md.id}`)
          }
          .width('100%')
        }
        .width('100%')
      }

      // 4. Agent 选项（含 Auto accept permission prompts）
      if (this.draftControls.length > 0) {
        Column({ space: 8 }) {
          Text('Agent 选项')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          ForEach(this.draftControls, (ctrl: AgentOptionControlItem) => {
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
                    this.newFormUserEdited = true;
                    this.setHomeDraftToggleOption(ctrl.key, isOn);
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
                        this.newFormUserEdited = true;
                        this.setHomeDraftSelectOption(ctrl.key, ch.value);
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
          }, (ctrl: AgentOptionControlItem) => `${this.selectedProvider}_${ctrl.key}_${ctrl.getEffectiveBool()}_${ctrl.getEffectiveStr()}`)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  private agentCard(item: AgentSummary) {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        SessionStatusIndicator({
          bucket: item.deriveStateBucket(),
          indicatorSize: 14
        })

        Text(this.getAgentCardPrimaryTitle(item))
          .fontSize(PaseoType.BODY)
          .fontWeight(item.deriveStateBucket() !== 'done' ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(PaseoColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (item.deriveStateBucket() === 'needs_input') {
          Text(item.pendingPermissions.length > 0 ? `待审批 ${item.pendingPermissions.length}` : '待处理')
            .fontSize(PaseoType.MICRO)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.WARNING_CHIP_TEXT)
            .backgroundColor(PaseoColors.WARNING_CHIP_BG)
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        } else if (item.deriveStateBucket() === 'running') {
          Text('运行中')
            .fontSize(PaseoType.MICRO)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.ACCENT_TEXT)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        } else if (item.deriveStateBucket() === 'waiting') {
          Text('等待中')
            .fontSize(PaseoType.MICRO)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.ACCENT_TEXT)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        } else if (item.deriveStateBucket() === 'failed') {
          Text('出错')
            .fontSize(PaseoType.MICRO)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.DANGER_TEXT)
            .backgroundColor(PaseoColors.DANGER_BG)
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        } else if (item.deriveStateBucket() === 'attention') {
          Text('已完成')
            .fontSize(PaseoType.MICRO)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.SUCCESS_TEXT)
            .backgroundColor(PaseoColors.SUCCESS_BG)
            .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
        }

        Row() {
          SymbolGlyph($r('sys.symbol.more'))
            .fontSize(15)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .onClick(() => {
          this.openAgentActions(item);
        })
      }
      .width('100%')

      if (this.getAgentCardTabSubtitle(item).length > 0) {
        Row({ space: 5 }) {
          SymbolGlyph($r('sys.symbol.rectangle_stack'))
            .fontSize(12)
            .fontColor([PaseoColors.TEXT_SUBTLE])
          Text(this.getAgentCardTabSubtitle(item))
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_SECONDARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
      }

      Row({ space: 8 }) {
        Text(this.getAgentProjectLabel(item))
          .fontSize(PaseoType.CAPTION)
          .fontColor(PaseoColors.TEXT_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.getAgentBranchLabel(item).length > 0) {
          Text(this.getAgentBranchLabel(item))
            .fontSize(10)
            .fontColor(PaseoColors.TEAL_TEXT)
            .backgroundColor(PaseoColors.TEAL_BG)
            .borderRadius(5)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .maxLines(1)
            .constraintSize({ maxWidth: 100 })
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }

        if (item.provider.length > 0) {
          Text(item.provider)
            .fontSize(PaseoType.MICRO)
            .fontColor(PaseoColors.TEXT_SECONDARY)
            .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
        }

        Text(formatRelativeTime(item.updatedAt))
          .fontSize(PaseoType.MICRO)
          .fontColor(PaseoColors.TEXT_SUBTLE)
      }
      .width('100%')

      if (item.lastError.length > 0) {
        Text(item.lastError)
          .fontSize(PaseoType.CAPTION)
          .fontColor(PaseoColors.DANGER_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(item.pendingPermissions.length > 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
    .stateStyles({
      normal: {
        .backgroundColor(item.pendingPermissions.length > 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
      },
      pressed: {
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
      }
    })
    .border({
      width: (item.pendingPermissions.length > 0 || this.isAgentPinned(item.id)) ? 0.8 : 0,
      color: item.pendingPermissions.length > 0
        ? PaseoColors.WARNING_BORDER
        : (this.isAgentPinned(item.id) ? PaseoColors.ACCENT : Color.Transparent)
    })
    .onClick(() => {
      this.openChatById(item.id, this.getAgentCardPrimaryTitle(item));
    })
  }

  private liveFilteredGroup(projectId: string, fallback: ProjectWorkspaceGroup): ProjectWorkspaceGroup {
    const groups = this.getFilteredProjectGroups();
    for (let i = 0; i < groups.length; i++) {
      if (groups[i].projectId === projectId) {
        return groups[i];
      }
    }
    return fallback;
  }

  private liveWorkspace(projectId: string, wsId: string, fallback: WorkspaceSummary): WorkspaceSummary {
    for (let i = 0; i < this.projectGroups.length; i++) {
      if (this.projectGroups[i].projectId === projectId) {
        const list = this.projectGroups[i].workspaces;
        for (let j = 0; j < list.length; j++) {
          if (list[j].id === wsId) {
            return list[j];
          }
        }
      }
    }
    for (let i = 0; i < this.workspaces.length; i++) {
      if (this.workspaces[i].id === wsId) {
        return this.workspaces[i];
      }
    }
    return fallback;
  }

  @Builder
  private projectGroupSection(grp: ProjectWorkspaceGroup, index: number = 0, total: number = 1) {
    Column({ space: 0 }) {
      // Apple iOS Inset Grouped 项目头部：系统圆角图标 + 清晰排版 + 圆形新建按钮 + iOS 指示箭头
      Row({ space: 12 }) {
        Row() {
          Text(this.liveFilteredGroup(grp.projectId, grp).badgeLetter)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
        }
        .width(34)
        .height(34)
        .justifyContent(FlexAlign.Center)
        .borderRadius(9)
        .backgroundColor(this.liveFilteredGroup(grp.projectId, grp).badgeColor)

        Column({ space: 2 }) {
          Text(this.liveFilteredGroup(grp.projectId, grp).projectName)
            .fontSize(PaseoType.BODY)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${this.liveFilteredGroup(grp.projectId, grp).workspaces.length} 个会话`)
            .fontSize(12)
            .fontColor(PaseoColors.TEXT_SUBTLE)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.liveFilteredGroup(grp.projectId, grp).pendingPermissionCount > 0) {
          Text(`待审批 ${this.liveFilteredGroup(grp.projectId, grp).pendingPermissionCount}`)
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.WARNING_CHIP_TEXT)
            .backgroundColor(PaseoColors.WARNING_CHIP_BG)
            .borderRadius(PaseoRadius.PILL)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
        } else if (this.liveFilteredGroup(grp.projectId, grp).runningCount > 0) {
          Row({ space: 4 }) {
            SessionStatusIndicator({ bucket: 'running', indicatorSize: 11 })
            Text(`${this.liveFilteredGroup(grp.projectId, grp).runningCount} 运行`)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
          }
          .backgroundColor(PaseoColors.ACCENT_SOFT)
          .borderRadius(PaseoRadius.PILL)
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        }

        // Apple iOS 圆形轻量新建会话按钮（44vp 扩展触控热区）
        if (this.isProjectRemoving(grp.projectId)) {
          LoadingProgress()
            .width(22)
            .height(22)
            .color(PaseoColors.DANGER)
            .margin({ left: 4, right: 4 })
        } else {
          Row() {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(15)
              .fontColor([PaseoColors.ACCENT])
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
          .accessibilityText('在此项目下新建独立会话')
          .onClick(() => {
            this.openNewSessionModal(this.liveFilteredGroup(grp.projectId, grp));
          })
        }

        Row() {
          SymbolGlyph(this.isProjectExpanded(grp.projectId) ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([PaseoColors.CHEVRON])
        }
        .width(16)
        .height(30)
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .constraintSize({ minHeight: 58 })
      .padding({ left: 14, right: 12, top: 10, bottom: 10 })
      .stateStyles({
        normal: {
          .backgroundColor(Color.Transparent)
        },
        pressed: {
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        }
      })
      .onClick(() => {
        this.toggleProjectExpanded(grp.projectId);
      })
      // 长按项目头部弹出 iOS 上下文菜单（新建会话 / 移除项目）
      .bindContextMenu(this.projectHeaderMenuBuilder(grp.projectId), ResponseType.LongPress, {
        backgroundColor: PaseoColors.BG_CARD,
        backgroundBlurStyle: BlurStyle.COMPONENT_THICK
      })

      // 展开后展示该项目内的全部独立会话（Workspaces），每条会话支持进入 & 新建标签
      if (this.isProjectExpanded(grp.projectId)) {
        Divider()
          .color(PaseoColors.SEPARATOR)
          .opacity(0.55)
          .strokeWidth(0.5)
          .margin({ left: 14, right: 14 })

        Column({ space: 6 }) {
          if (this.liveFilteredGroup(grp.projectId, grp).workspaces.length === 0) {
            Row({ space: 8 }) {
              Text('该项目暂无会话，点击右上角 + 创建首个会话')
                .fontSize(PaseoType.CAPTION)
                .fontColor(PaseoColors.TEXT_SUBTLE)
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 12, bottom: 10 })
          } else {
            ForEach(this.liveFilteredGroup(grp.projectId, grp).workspaces, (ws: WorkspaceSummary) => {
              Row() {
                WorkspaceSwipeArchiveRow({
                  bucket: this.liveWorkspace(grp.projectId, ws.id, ws).getStateBucket(),
                  displayName: this.liveWorkspace(grp.projectId, ws.id, ws).getDisplayName(),
                  pinned: this.liveWorkspace(grp.projectId, ws.id, ws).isPinned(),
                  branch: this.liveWorkspace(grp.projectId, ws.id, ws).branch,
                  agentCount: this.liveWorkspace(grp.projectId, ws.id, ws).agentCount,
                  activityAt: this.liveWorkspace(grp.projectId, ws.id, ws).activityAt,
                  pendingPermissionCount: this.liveWorkspace(grp.projectId, ws.id, ws).pendingPermissionCount,
                  isArchiving: this.isWorkspaceArchiving(ws.id),
                  onTap: () => {
                    this.openWorkspacePrimaryById(ws.id);
                  },
                  onMore: () => {
                    this.openWorkspaceActionsById(ws.id);
                  },
                  onArchive: (): boolean => {
                    return this.archiveWorkspaceById(ws.id);
                  }
                })
              }
              .width('100%')
              .transition(
                TransitionEffect.OPACITY
                  .combine(TransitionEffect.translate({ x: -120 }))
                  .animation({ curve: curves.springMotion() })
              )
            }, (ws: WorkspaceSummary) => ws.id)
          }

          // 移除项目入口（仅主机上真实存在的项目）
          if (this.isProjectRemovable(grp)) {
            Row({ space: 6 }) {
              if (this.isProjectRemoving(grp.projectId)) {
                LoadingProgress()
                  .width(15)
                  .height(15)
                  .color(PaseoColors.DANGER)
                Text('正在移除项目…')
                  .fontSize(PaseoType.CAPTION)
                  .fontColor(PaseoColors.DANGER)
              } else {
                SymbolGlyph($r('sys.symbol.trash'))
                  .fontSize(13)
                  .fontColor([PaseoColors.DANGER])
                Text('移除项目')
                  .fontSize(PaseoType.CAPTION)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.DANGER)
              }
            }
            .width('100%')
            .height(38)
            .padding({ left: 12, right: 12 })
            .borderRadius(PaseoRadius.SM)
            .onClick(() => {
              this.confirmRemoveProject(grp.projectId);
            })
          }
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 8, bottom: 10 })
      }

      // Apple iOS Inset Hairline Separator（与文本列左对齐，无外框重线）
      if (index < total - 1) {
        Divider()
          .color(PaseoColors.SEPARATOR)
          .opacity(0.55)
          .strokeWidth(0.5)
          .margin({ left: this.isProjectExpanded(grp.projectId) ? 0 : 60 })
      }
    }
    .width('100%')
    .clip(true)
    .borderRadius({
      topLeft: index === 0 ? PaseoRadius.LG : 0,
      topRight: index === 0 ? PaseoRadius.LG : 0,
      bottomLeft: index === total - 1 ? PaseoRadius.LG : 0,
      bottomRight: index === total - 1 ? PaseoRadius.LG : 0
    })
    .backgroundColor(PaseoColors.BG_CARD)
  }

  @Builder
  private pinnedWorkspaceItem(ws: WorkspaceSummary, isFirst: boolean, isLast: boolean, isGrouped: boolean) {
    Column({ space: 0 }) {
      Row({ space: 10 }) {
        SessionStatusIndicator({
          bucket: ws.getStateBucket(),
          indicatorSize: 13
        })

        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(ws.getDisplayName())
              .fontSize(PaseoType.BODY_SM)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .lineHeight(19)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (ws.getStateBucket() === 'needs_input') {
              Text(ws.pendingPermissionCount > 0 ? `待审批 ${ws.pendingPermissionCount}` : '待处理')
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor(PaseoColors.WARNING_CHIP_TEXT)
                .backgroundColor(PaseoColors.WARNING_CHIP_BG)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .flexShrink(0)
            } else if (ws.getStateBucket() === 'running') {
              Text(`${Math.max(1, ws.runningCount)} 运行`)
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.ACCENT_TEXT)
                .backgroundColor(PaseoColors.ACCENT_SOFT)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .flexShrink(0)
            } else if (ws.getStateBucket() === 'waiting') {
              Text('等待中')
                .fontSize(10)
                .fontColor(PaseoColors.ACCENT_TEXT)
                .backgroundColor(PaseoColors.ACCENT_SOFT)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .flexShrink(0)
            } else if (ws.getStateBucket() === 'failed') {
              Text('出错')
                .fontSize(10)
                .fontColor(PaseoColors.DANGER_TEXT)
                .backgroundColor(PaseoColors.DANGER_BG)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .flexShrink(0)
            } else if (ws.getStateBucket() === 'attention') {
              Text('已完成')
                .fontSize(10)
                .fontColor(PaseoColors.SUCCESS_TEXT)
                .backgroundColor(PaseoColors.SUCCESS_BG)
                .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 0.5, bottom: 0.5 })
                .flexShrink(0)
            }
          }
          .width('100%')

          if (ws.primaryAgentTitle.length > 0 && ws.primaryAgentTitle !== ws.getDisplayName()) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.rectangle_stack'))
                .fontSize(10)
                .fontColor([PaseoColors.TEXT_SUBTLE])
              Text(ws.primaryAgentTitle)
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_SECONDARY)
                .lineHeight(15)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            }
            .width('100%')
          }

          Row({ space: 6 }) {
            Text(ws.projectDisplayName.length > 0 ? ws.projectDisplayName : ws.workspaceDirectory)
              .fontSize(PaseoType.MICRO)
              .fontColor(PaseoColors.TEXT_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 112 })

            if (ws.branch.length > 0) {
              Text(ws.branch)
                .fontSize(10)
                .fontColor(PaseoColors.TEAL_TEXT)
                .backgroundColor(PaseoColors.TEAL_BG)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 0.5, bottom: 0.5 })
                .maxLines(1)
                .constraintSize({ maxWidth: 84 })
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            if (ws.agentCount > 1) {
              Text(`${ws.agentCount}标签`)
                .fontSize(10)
                .fontColor(PaseoColors.TEXT_SUBTLE)
                .flexShrink(0)
            }

            Text(formatRelativeTime(ws.activityAt))
              .fontSize(10)
              .fontColor(PaseoColors.TEXT_SUBTLE)
              .flexShrink(0)
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 8 }) {
          Row() {
            SymbolGlyph($r('sys.symbol.plus_square_on_square'))
              .fontSize(14)
              .fontColor([PaseoColors.ACCENT])
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .accessibilityText('在当前会话中新建标签')
          .responseRegion({ x: -4, y: -7, width: 38, height: 44 })
          .onClick(() => {
            this.openNewTabModal(ws);
          })

          Row() {
            SymbolGlyph($r('sys.symbol.more'))
              .fontSize(14)
              .fontColor([PaseoColors.TEXT_SECONDARY])
          }
          .width(30)
          .height(30)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .accessibilityText('更多会话操作')
          .responseRegion({ x: -4, y: -7, width: 38, height: 44 })
          .onClick(() => {
            this.openWorkspaceActions(ws);
          })
        }
        .flexShrink(0)
      }
      .width('100%')
      .constraintSize({ minHeight: 58 })
      .padding({ left: 14, right: 12, top: 9, bottom: 9 })
      .alignItems(VerticalAlign.Center)

      if (isGrouped && !isLast) {
        Divider()
          .color(PaseoColors.SEPARATOR)
          .opacity(0.55)
          .strokeWidth(0.5)
          .margin({ left: 37 })
      }
    }
    .width('100%')
    .clip(true)
    .borderRadius(isGrouped ? {
      topLeft: isFirst ? PaseoRadius.LG : 0,
      topRight: isFirst ? PaseoRadius.LG : 0,
      bottomLeft: isLast ? PaseoRadius.LG : 0,
      bottomRight: isLast ? PaseoRadius.LG : 0
    } : PaseoRadius.LG)
    .backgroundColor(ws.pendingPermissionCount > 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
    .stateStyles({
      normal: {
        .backgroundColor(ws.pendingPermissionCount > 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
      },
      pressed: {
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
      }
    })
    .border(ws.pendingPermissionCount > 0 ? {
      width: 0.8,
      color: PaseoColors.WARNING_BORDER
    } : {
      width: 0,
      color: Color.Transparent
    })
    .onClick(() => {
      this.openWorkspacePrimary(ws);
    })
  }

  @Builder
  private pinnedAgentItem(item: AgentSummary, isFirst: boolean, isLast: boolean, isGrouped: boolean) {
    Column({ space: 0 }) {
      Row({ space: 10 }) {
        SessionStatusIndicator({
          bucket: item.deriveStateBucket(),
          indicatorSize: 13
        })

        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(this.getAgentCardPrimaryTitle(item))
              .fontSize(PaseoType.BODY_SM)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .lineHeight(19)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (item.deriveStateBucket() === 'needs_input') {
              Text(item.pendingPermissions.length > 0 ? `待审批 ${item.pendingPermissions.length}` : '待处理')
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor(PaseoColors.WARNING_CHIP_TEXT)
                .backgroundColor(PaseoColors.WARNING_CHIP_BG)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .flexShrink(0)
            } else if (item.deriveStateBucket() === 'running') {
              Text('运行中')
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.ACCENT_TEXT)
                .backgroundColor(PaseoColors.ACCENT_SOFT)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .flexShrink(0)
            } else if (item.deriveStateBucket() === 'waiting') {
              Text('等待中')
                .fontSize(10)
                .fontColor(PaseoColors.ACCENT_TEXT)
                .backgroundColor(PaseoColors.ACCENT_SOFT)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .flexShrink(0)
            } else if (item.deriveStateBucket() === 'failed') {
              Text('出错')
                .fontSize(10)
                .fontColor(PaseoColors.DANGER_TEXT)
                .backgroundColor(PaseoColors.DANGER_BG)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .flexShrink(0)
            } else if (item.deriveStateBucket() === 'attention') {
              Text('已完成')
                .fontSize(10)
                .fontColor(PaseoColors.SUCCESS_TEXT)
                .backgroundColor(PaseoColors.SUCCESS_BG)
                .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 0.5, bottom: 0.5 })
                .flexShrink(0)
            }
          }
          .width('100%')

          if (this.getAgentCardTabSubtitle(item).length > 0) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.rectangle_stack'))
                .fontSize(10)
                .fontColor([PaseoColors.TEXT_SUBTLE])
              Text(this.getAgentCardTabSubtitle(item))
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_SECONDARY)
                .lineHeight(15)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            }
            .width('100%')
          }

          Row({ space: 6 }) {
            Text(this.getAgentProjectLabel(item))
              .fontSize(PaseoType.MICRO)
              .fontColor(PaseoColors.TEXT_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 108 })

            if (this.getAgentBranchLabel(item).length > 0) {
              Text(this.getAgentBranchLabel(item))
                .fontSize(10)
                .fontColor(PaseoColors.TEAL_TEXT)
                .backgroundColor(PaseoColors.TEAL_BG)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 0.5, bottom: 0.5 })
                .maxLines(1)
                .constraintSize({ maxWidth: 78 })
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            if (item.provider.length > 0) {
              Text(item.provider)
                .fontSize(10)
                .fontColor(PaseoColors.TEXT_SECONDARY)
                .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                .borderRadius(4)
                .padding({ left: 5, right: 5, top: 0.5, bottom: 0.5 })
                .flexShrink(0)
            }

            Text(formatRelativeTime(item.updatedAt))
              .fontSize(10)
              .fontColor(PaseoColors.TEXT_SUBTLE)
              .flexShrink(0)
          }
          .width('100%')

          if (item.lastError.length > 0) {
            Text(item.lastError)
              .fontSize(10)
              .fontColor(PaseoColors.DANGER_TEXT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          SymbolGlyph($r('sys.symbol.more'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .accessibilityText('更多标签操作')
        .responseRegion({ x: -7, y: -7, width: 44, height: 44 })
        .flexShrink(0)
        .onClick(() => {
          this.openAgentActions(item);
        })
      }
      .width('100%')
      .constraintSize({ minHeight: 58 })
      .padding({ left: 14, right: 12, top: 9, bottom: 9 })
      .alignItems(VerticalAlign.Center)

      if (isGrouped && !isLast) {
        Divider()
          .color(PaseoColors.SEPARATOR)
          .opacity(0.55)
          .strokeWidth(0.5)
          .margin({ left: 37 })
      }
    }
    .width('100%')
    .clip(true)
    .borderRadius(isGrouped ? {
      topLeft: isFirst ? PaseoRadius.LG : 0,
      topRight: isFirst ? PaseoRadius.LG : 0,
      bottomLeft: isLast ? PaseoRadius.LG : 0,
      bottomRight: isLast ? PaseoRadius.LG : 0
    } : PaseoRadius.LG)
    .backgroundColor(item.pendingPermissions.length > 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
    .stateStyles({
      normal: {
        .backgroundColor(item.pendingPermissions.length > 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
      },
      pressed: {
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
      }
    })
    .border(item.pendingPermissions.length > 0 ? {
      width: 0.8,
      color: PaseoColors.WARNING_BORDER
    } : {
      width: 0,
      color: Color.Transparent
    })
    .onClick(() => {
      this.openChatById(item.id, this.getAgentCardPrimaryTitle(item));
    })
  }

  @Builder
  private hostManageSheetBuilder() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text('设置与主机连接')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text('显示偏好、通知提醒与 Daemon 节点管理')
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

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
          this.closeHomeSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {

        // 快捷操作行：扫码配对 & Web 完整版（Apple iOS 无框大圆角胶囊卡片）
        Row({ space: 10 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.qrcode'))
              .fontSize(16)
              .fontColor([PaseoColors.TEAL_TEXT])
            Text('扫码配对主机')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_PRIMARY)
          }
          .layoutWeight(1)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .onClick(() => {
            this.closeHomeSheet();
            this.scanPairingQR();
          })

          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.discover'))
              .fontSize(16)
              .fontColor([PaseoColors.ACCENT_TEXT])
            Text('打开 Web 版')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
          }
          .layoutWeight(1)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.ACCENT_SOFT)
          .onClick(() => {
            this.closeHomeSheet();
            this.openWebFallback();
          })
        }
        .width('100%')

        // Apple iOS Settings 分组：详细程度
        Column({ space: 6 }) {
          Text('详细程度')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .padding({ left: 4 })
            .width('100%')

          Row({ space: 12 }) {
            Column({ space: 3 }) {
              Text('始终展开推理过程')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text('关闭时将已完成轮次的思考和工具过程折叠为汇总条，开启时始终展开')
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_SUBTLE)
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
          .padding({ left: 16, right: 14, top: 13, bottom: 13 })
          .borderRadius(PaseoRadius.LG)
          .backgroundColor(PaseoColors.BG_CARD)
        }
        .width('100%')

        // 默认 Agent 新建配置（供应商 / 模型 / 思考模式 / 权限模式 / 自动批准，新建会话与新建标签自动引用）
        Column({ space: 8 }) {
          Text('默认新建配置')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Row({ space: 12 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.wand_and_stars'))
                .fontSize(17)
                .fontColor([PaseoColors.ACCENT_TEXT])
            }
            .width(36)
            .height(36)
            .justifyContent(FlexAlign.Center)
            .borderRadius(PaseoRadius.SM)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
            .border({ width: 1, color: PaseoColors.ACCENT_BORDER })

            Column({ space: 3 }) {
              Text('默认 Agent 供应商 / 模型 / 权限')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text(this.getDefaultAgentPrefsSummary())
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_MUTED)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(14)
              .fontColor([PaseoColors.TEXT_MUTED])
          }
          .width('100%')
          .padding(14)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
          .onClick(() => {
            this.openDefaultAgentPrefsEditor();
          })

          // 设置页直达：默认思考模式
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('默认思考模式')
                  .fontSize(PaseoType.BODY_SM)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                Text('新建会话或标签时默认选用的思考强度（不支持的档位将自动匹配相近档位）')
                  .fontSize(PaseoType.MICRO)
                  .fontColor(PaseoColors.TEXT_MUTED)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Text(
                this.getDefaultAgentPrefs().thinkingOptionId.length > 0
                  ? formatThinkingOptionIdLabel(this.getDefaultAgentPrefs().thinkingOptionId)
                  : '模型默认'
              )
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(
                  this.getDefaultAgentPrefs().thinkingOptionId.length > 0
                    ? PaseoColors.INDIGO_TEXT
                    : PaseoColors.TEXT_MUTED
                )
                .backgroundColor(
                  this.getDefaultAgentPrefs().thinkingOptionId.length > 0
                    ? PaseoColors.INDIGO_BG
                    : PaseoColors.BG_CARD_ELEVATED
                )
                .border({
                  width: 1,
                  color: this.getDefaultAgentPrefs().thinkingOptionId.length > 0
                    ? PaseoColors.INDIGO_BORDER
                    : PaseoColors.BORDER_SUBTLE
                })
                .borderRadius(PaseoRadius.PILL)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            }
            .width('100%')

            Scroll() {
              Row({ space: 8 }) {
                Row() {
                  Text('模型默认')
                    .fontSize(12)
                    .fontWeight(this.getDefaultAgentPrefs().thinkingOptionId.length === 0 ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.getDefaultAgentPrefs().thinkingOptionId.length === 0 ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_SECONDARY)
                }
                .height(32)
                .padding({ left: 11, right: 11 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(this.getDefaultAgentPrefs().thinkingOptionId.length === 0 ? PaseoColors.INDIGO_BG : PaseoColors.BG_SURFACE)
                .border({
                  width: 1,
                  color: this.getDefaultAgentPrefs().thinkingOptionId.length === 0 ? PaseoColors.INDIGO : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.setQuickDefaultThinking('');
                })

                ForEach(this.getSettingsThinkingPresets(), (opt: ThinkingOptionItem) => {
                  Row() {
                    Text(opt.getFriendlyLabel())
                      .fontSize(12)
                      .fontWeight(this.getDefaultAgentPrefs().thinkingOptionId === opt.id ? FontWeight.Medium : FontWeight.Normal)
                      .fontColor(this.getDefaultAgentPrefs().thinkingOptionId === opt.id ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_SECONDARY)
                  }
                  .height(32)
                  .padding({ left: 11, right: 11 })
                  .borderRadius(PaseoRadius.SM)
                  .backgroundColor(this.getDefaultAgentPrefs().thinkingOptionId === opt.id ? PaseoColors.INDIGO_BG : PaseoColors.BG_SURFACE)
                  .border({
                    width: 1,
                    color: this.getDefaultAgentPrefs().thinkingOptionId === opt.id ? PaseoColors.INDIGO : PaseoColors.BORDER_DEFAULT
                  })
                  .onClick(() => {
                    this.setQuickDefaultThinking(opt.id);
                  })
                }, (opt: ThinkingOptionItem) => `quick_think_${opt.id}_${this.defaultAgentPrefsJson}`)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .align(Alignment.Start)
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })

          // 设置页直达：默认自动批准权限开关（Auto accept permission prompts）
          Row({ space: 12 }) {
            Column({ space: 3 }) {
              Text('默认自动批准权限请求')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text('Auto accept permission prompts（新建会话时默认开启）')
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_MUTED)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.getDefaultAgentPrefs().autoAccept })
              .selectedColor(PaseoColors.SUCCESS)
              .onChange((isOn: boolean) => {
                this.setQuickDefaultAutoAccept(isOn);
              })
          }
          .width('100%')
          .padding(14)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(this.getDefaultAgentPrefs().autoAccept ? PaseoColors.SUCCESS_BG : PaseoColors.BG_CARD)
          .border({
            width: 1,
            color: this.getDefaultAgentPrefs().autoAccept ? PaseoColors.SUCCESS_BORDER : PaseoColors.BORDER_SUBTLE
          })
        }
        .width('100%')

        // 快捷书签管理入口（聊天框上方悬浮书签图标的数据源）
        Column({ space: 8 }) {
          Text('快捷输入')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Row({ space: 12 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.bookmark_fill'))
                .fontSize(17)
                .fontColor([PaseoColors.ACCENT_TEXT])
            }
            .width(36)
            .height(36)
            .justifyContent(FlexAlign.Center)
            .borderRadius(PaseoRadius.SM)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
            .border({ width: 1, color: PaseoColors.ACCENT_BORDER })

            Column({ space: 3 }) {
              Text('快捷书签')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text(
                this.quickBookmarks.length > 0
                  ? `已设置 ${this.quickBookmarks.length} 条 · 添加、编辑、排序或删除`
                  : '添加常用短语或提示词，聊天时一键插入末尾'
              )
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_MUTED)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (this.quickBookmarks.length > 0) {
              Text(`${this.quickBookmarks.length}`)
                .fontSize(11)
                .fontFamily('monospace')
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.ACCENT_TEXT)
                .backgroundColor(PaseoColors.ACCENT_SOFT)
                .borderRadius(PaseoRadius.PILL)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            }

            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(14)
              .fontColor([PaseoColors.TEXT_MUTED])
          }
          .width('100%')
          .padding(14)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
          .onClick(() => {
            this.openBookmarksManageView();
          })
        }
        .width('100%')

      // Apple iOS Settings 分组：通知、保活与悬浮球（统一收拢进单个 Inset Grouped 容器 + 细分隔线）
        Column({ space: 6 }) {
          Text('提醒与后台')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .padding({ left: 4 })
            .width('100%')

          Column({ space: 0 }) {
            Row({ space: 10 }) {
              Column({ space: 3 }) {
                Text('系统通知权限')
                  .fontSize(PaseoType.BODY_SM)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                Text('任务完成与审批授权提醒，点击通知直达对应会话')
                  .fontSize(PaseoType.MICRO)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (this.notificationEnabled) {
                Row({ space: 6 }) {
                  Text('已开启')
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(PaseoColors.SUCCESS_TEXT)
                    .backgroundColor(PaseoColors.SUCCESS_BG)
                    .borderRadius(PaseoRadius.PILL)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })

                  Button('测直达')
                    .height(28)
                    .fontSize(11)
                    .fontColor(PaseoColors.ACCENT_TEXT)
                    .backgroundColor(PaseoColors.ACCENT_SOFT)
                    .borderRadius(PaseoRadius.PILL)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.sendTestDeepLinkNotification();
                    })
                }
              } else {
                Button('去授权')
                  .height(30)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.WARNING_CHIP_TEXT)
                  .backgroundColor(PaseoColors.WARNING_CHIP_BG)
                  .borderRadius(PaseoRadius.PILL)
                  .onClick(() => {
                    this.requestNotificationAuth();
                  })
              }
            }
            .width('100%')
            .padding({ left: 16, right: 14, top: 13, bottom: 13 })

            Divider()
              .color(PaseoColors.SEPARATOR)
              .opacity(0.55)
              .strokeWidth(0.5)
              .margin({ left: 16 })

            Row() {
              Column({ space: 3 }) {
                Text('后台长连接保活')
                  .fontSize(PaseoType.BODY_SM)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                Text('切后台持续接收审批提醒和任务完成通知')
                  .fontSize(PaseoType.MICRO)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.keepAliveEnabled })
                .selectedColor(PaseoColors.SUCCESS)
                .onChange((isOn: boolean) => {
                  if (this.abilityContext) {
                    BackgroundKeepAliveService.setEnabled(this.abilityContext, isOn);
                  }
                })
            }
            .width('100%')
            .padding({ left: 16, right: 14, top: 13, bottom: 13 })

            Divider()
              .color(PaseoColors.SEPARATOR)
              .opacity(0.55)
              .strokeWidth(0.5)
              .margin({ left: 16 })

            // 会话悬浮球设置（支持开关与位置复位）
            Row({ space: 10 }) {
              Column({ space: 3 }) {
                Text('会话悬浮球')
                  .fontSize(PaseoType.BODY_SM)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                Text('全应用拖动贴边常驻，点击查看运行中与已完成未读会话')
                  .fontSize(PaseoType.MICRO)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Button('复位')
                .height(28)
                .fontSize(11)
                .fontColor(this.floatingOrbEnabled ? PaseoColors.ACCENT_TEXT : PaseoColors.TEXT_SUBTLE)
                .backgroundColor(this.floatingOrbEnabled ? PaseoColors.ACCENT_SOFT : PaseoColors.BG_CARD_ELEVATED)
                .borderRadius(PaseoRadius.PILL)
                .padding({ left: 10, right: 10 })
                .enabled(this.floatingOrbEnabled)
                .onClick(() => {
                  if (this.abilityContext) {
                    NativeProfileStore.resetFloatingOrbPosition(this.abilityContext);
                  }
                  this.showToast('悬浮球位置已复位');
                })

              Toggle({ type: ToggleType.Switch, isOn: this.floatingOrbEnabled })
                .selectedColor(PaseoColors.SUCCESS)
                .onChange((isOn: boolean) => {
                  if (!isOn && this.isFloatingOrbExpanded) {
                    this.isFloatingOrbExpanded = false;
                  }
                  if (this.abilityContext) {
                    NativeProfileStore.saveFloatingOrbEnabled(this.abilityContext, isOn);
                  } else {
                    AppStorage.setOrCreate<boolean>(APP_STORAGE_FLOATING_ORB_ENABLED, isOn);
                  }
                })
            }
            .width('100%')
            .padding({ left: 16, right: 14, top: 13, bottom: 13 })
          }
          .width('100%')
          .borderRadius(PaseoRadius.LG)
          .backgroundColor(PaseoColors.BG_CARD)
        }
        .width('100%')

        Column({ space: 8 }) {
          Text('已配置主机')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          ForEach(this.profiles, (item: NativeHostProfile) => {
            Row({ space: 10 }) {
              Column({ space: 3 }) {
                Text(item.name)
                  .fontSize(PaseoType.BODY_SM)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                Text(
                  item.lanEndpoint.length > 0 && item.relayEndpoint.length > 0
                    ? `LAN ${item.lanEndpoint} · 中继 ${item.relayEndpoint}`
                    : (item.lanEndpoint.length > 0 ? `LAN ${item.lanEndpoint}` : `中继 ${item.relayEndpoint}`)
                )
                  .fontSize(PaseoType.MICRO)
                  .fontColor(PaseoColors.TEXT_MUTED)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (item.id === this.activeProfileId) {
                Text('当前连接')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.SUCCESS_TEXT)
                  .backgroundColor(PaseoColors.SUCCESS_BG)
                  .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
                  .borderRadius(6)
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              } else {
                Button('切换')
                  .height(34)
                  .fontSize(12)
                  .fontColor('#FFFFFF')
                  .backgroundColor(PaseoColors.ACCENT_BG)
                  .borderRadius(PaseoRadius.SM)
                  .onClick(() => {
                    this.selectProfile(item);
                  })
              }

              if (item.id !== 'builtin-default') {
                Row() {
                  SymbolGlyph($r('sys.symbol.trash'))
                    .fontSize(15)
                    .fontColor([PaseoColors.DANGER_TEXT])
                }
                .width(34)
                .height(34)
                .justifyContent(FlexAlign.Center)
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(PaseoColors.DANGER_BG)
                .onClick(() => {
                  this.deleteProfile(item.id);
                })
              }
            }
            .width('100%')
            .padding(12)
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({
              width: 1,
              color: item.id === this.activeProfileId ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE
            })
          }, (item: NativeHostProfile) => item.id)
        }
        .width('100%')

        Column({ space: 8 }) {
          Text('导入配对链接（#offer / relay:// / tcp://）')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Row({ space: 8 }) {
            TextInput({ placeholder: '粘贴 #offer=... 或 relay:// 或 IP:6767', text: this.pairInputText })
              .layoutWeight(1)
              .height(42)
              .fontSize(13)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .placeholderColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_INPUT)
              .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
              .borderRadius(PaseoRadius.MD)
              .onChange((val: string) => {
                this.pairInputText = val;
              })

            Button('导入')
              .height(42)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(PaseoColors.ACCENT_BG)
              .borderRadius(PaseoRadius.MD)
              .onClick(() => {
                if (this.applyPairingText(this.pairInputText)) {
                  this.pairInputText = '';
                }
              })
          }
          .width('100%')
        }
        .width('100%')

        if (!this.showManualAddForm) {
          Button('+ 手动添加局域网主机')
            .width('100%')
            .height(42)
            .fontSize(14)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
            .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
            .borderRadius(PaseoRadius.MD)
            .onClick(() => {
              this.showManualAddForm = true;
            })
        } else {
          Column({ space: 10 }) {
            TextInput({ placeholder: '主机名称（如：工作站）', text: this.draftName })
              .height(42)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .placeholderColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_INPUT)
              .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
              .borderRadius(PaseoRadius.MD)
              .onChange((v: string) => {
                this.draftName = v;
              })
            TextInput({ placeholder: 'IP:端口（如：192.168.3.14:6767）', text: this.draftLanEndpoint })
              .height(42)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .placeholderColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_INPUT)
              .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
              .borderRadius(PaseoRadius.MD)
              .onChange((v: string) => {
                this.draftLanEndpoint = v;
              })
            TextInput({ placeholder: 'Daemon 密码（无则留空）', text: this.draftPassword })
              .height(42)
              .fontColor(PaseoColors.TEXT_PRIMARY)
              .placeholderColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_INPUT)
              .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
              .borderRadius(PaseoRadius.MD)
              .onChange((v: string) => {
                this.draftPassword = v;
              })
            Row({ space: 10 }) {
              Button('取消')
                .layoutWeight(1)
                .height(42)
                .fontColor(PaseoColors.TEXT_SECONDARY)
                .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                .borderRadius(PaseoRadius.MD)
                .onClick(() => {
                  this.showManualAddForm = false;
                })
              Button('保存并连接')
                .layoutWeight(1)
                .height(42)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .backgroundColor(PaseoColors.ACCENT_BG)
                .borderRadius(PaseoRadius.MD)
                .onClick(() => {
                  this.addManualLanHost();
                })
            }
            .width('100%')
          }
          .width('100%')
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
   * 新建独立会话弹窗（创建全新 Workspace + 首标签）
   */
  @Builder
  private newSessionSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.plus_square_fill'))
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
          Text('新建独立会话')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text('创建全新会话工作区，与原有会话完全独立')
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
          this.closeHomeSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          // 1. 选择所属项目
        Column({ space: 8 }) {
          Text('所属项目')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.projectGroups, (grp: ProjectWorkspaceGroup) => {
                Row({ space: 6 }) {
                  Row() {
                    Text(grp.badgeLetter)
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#FFFFFF')
                  }
                  .width(18)
                  .height(18)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(5)
                  .backgroundColor(grp.badgeColor)

                  Text(grp.projectName)
                    .fontSize(12)
                    .fontWeight(this.targetProjectId === grp.projectId ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.targetProjectId === grp.projectId ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
                    .maxLines(1)
                }
                .height(36)
                .padding({ left: 10, right: 12 })
                .borderRadius(PaseoRadius.MD)
                .backgroundColor(this.targetProjectId === grp.projectId ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.targetProjectId === grp.projectId ? PaseoColors.ACCENT : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.selectTargetProjectForNewSession(grp);
                })
              }, (grp: ProjectWorkspaceGroup) => grp.projectId)

              Row({ space: 5 }) {
                SymbolGlyph($r('sys.symbol.folder_fill'))
                  .fontSize(13)
                  .fontColor([this.targetProjectId.length === 0 ? '#FFFFFF' : PaseoColors.TEXT_MUTED])
                Text('独立目录（无项目）')
                  .fontSize(12)
                  .fontColor(this.targetProjectId.length === 0 ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              }
              .height(36)
              .padding({ left: 10, right: 12 })
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(this.targetProjectId.length === 0 ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.targetProjectId.length === 0 ? PaseoColors.ACCENT : PaseoColors.BORDER_DEFAULT
              })
              .onClick(() => {
                this.selectTargetProjectForNewSession(null);
              })
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        .width('100%')

        // 2. 工作区模式（仅当选择了带本地目录的项目时显示）
        if (this.targetProjectRootPath.length > 0) {
          Column({ space: 8 }) {
            Text('工作区隔离方式')
              .fontSize(PaseoType.CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_MUTED)
              .width('100%')

            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('本地目录')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.sessionIsolation === 'directory' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
                Text('直接在项目目录新建会话')
                  .fontSize(10)
                  .fontColor(this.sessionIsolation === 'directory' ? PaseoColors.ACCENT_TEXT : PaseoColors.TEXT_SUBTLE)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(this.sessionIsolation === 'directory' ? PaseoColors.ACCENT_SOFT : PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.sessionIsolation === 'directory' ? PaseoColors.ACCENT : PaseoColors.BORDER_DEFAULT
              })
              .onClick(() => {
                this.sessionIsolation = 'directory';
              })

              if (this.targetProjectIsGit) {
                Column({ space: 2 }) {
                  Text('Git Worktree')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.sessionIsolation === 'worktree' ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SECONDARY)
                  Text('独立分支隔离并行开发')
                    .fontSize(10)
                    .fontColor(this.sessionIsolation === 'worktree' ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SUBTLE)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                .padding({ left: 12, right: 12, top: 9, bottom: 9 })
                .borderRadius(PaseoRadius.MD)
                .backgroundColor(this.sessionIsolation === 'worktree' ? PaseoColors.TEAL_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.sessionIsolation === 'worktree' ? PaseoColors.TEAL : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.sessionIsolation = 'worktree';
                })
              }
            }
            .width('100%')
          }
          .width('100%')
        }

        // 3. 会话名称（可选）
        Column({ space: 6 }) {
          Text('会话名称（可选）')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          TextInput({ placeholder: '留空将根据首条指令自动命名', text: this.newSessionTitle })
            .height(42)
            .fontSize(14)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .placeholderColor(PaseoColors.TEXT_SUBTLE)
            .backgroundColor(PaseoColors.BG_INPUT)
            .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
            .borderRadius(PaseoRadius.MD)
            .onChange((v: string) => {
              this.newSessionTitle = v;
            })
        }
        .width('100%')

        // 4. 供应商 / 模型 / 权限
        this.providerModelModePickerSection()

        // 5. 首条指令（可选）
        Column({ space: 6 }) {
          Text('首条任务指令（可选）')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          TextArea({ placeholder: '输入要交给 Agent 的任务指令，留空可直接进入空白会话...', text: this.initialPromptText })
            .height(96)
            .fontSize(14)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .placeholderColor(PaseoColors.TEXT_SUBTLE)
            .backgroundColor(PaseoColors.BG_INPUT)
            .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
            .borderRadius(PaseoRadius.MD)
            .width('100%')
            .onChange((val: string) => {
              this.initialPromptText = val;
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
            this.closeHomeSheet();
          })

        Button(
          this.isSubmittingCreate
            ? '创建会话中...'
            : (this.initialPromptText.trim().length > 0 ? '创建会话并发送' : '立即新建会话')
        )
          .layoutWeight(2)
          .height(44)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(PaseoColors.ACCENT_BG)
          .borderRadius(PaseoRadius.MD)
          .enabled(!this.isSubmittingCreate)
          .onClick(() => {
            this.submitCreateSession();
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
   * 在原会话（已有 Workspace）中新建标签（Agent Tab）弹窗
   */
  @Builder
  private newTabSheetBuilder() {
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
          Text('在原会话中新建标签')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text('在当前会话内开启并行 Agent 标签页，共享同一工作目录')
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
          this.closeHomeSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          // 所属会话上下文卡
        if (this.targetWorkspace) {
          Row({ space: 10 }) {
            SessionStatusIndicator({
              bucket: this.targetWorkspace.getStateBucket(),
              indicatorSize: 14
            })

            Column({ space: 2 }) {
              Text(`所属会话：${this.targetWorkspace.getDisplayName()}`)
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(
                this.targetWorkspace.branch.length > 0
                  ? `${this.targetWorkspace.branch} · ${this.targetWorkspace.workspaceDirectory}`
                  : this.targetWorkspace.workspaceDirectory
              )
                .fontSize(11)
                .fontColor(PaseoColors.TEXT_MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding(12)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
        }

        // 标签名称（可选）
        Column({ space: 6 }) {
          Text('标签名称（可选）')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          TextInput({ placeholder: '例如：代码审查 / 联调排查（留空自动命名）', text: this.newTabTitle })
            .height(42)
            .fontSize(14)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .placeholderColor(PaseoColors.TEXT_SUBTLE)
            .backgroundColor(PaseoColors.BG_INPUT)
            .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
            .borderRadius(PaseoRadius.MD)
            .onChange((v: string) => {
              this.newTabTitle = v;
            })
        }
        .width('100%')

        // 供应商 / 模型 / 权限
        this.providerModelModePickerSection()

        // 首条指令（可选）
        Column({ space: 6 }) {
          Text('首条任务指令（可选）')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          TextArea({ placeholder: '输入交给该标签的任务指令，留空将打开空白标签...', text: this.initialPromptText })
            .height(96)
            .fontSize(14)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .placeholderColor(PaseoColors.TEXT_SUBTLE)
            .backgroundColor(PaseoColors.BG_INPUT)
            .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
            .borderRadius(PaseoRadius.MD)
            .width('100%')
            .onChange((val: string) => {
              this.initialPromptText = val;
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
            this.closeHomeSheet();
          })

        Button(
          this.isSubmittingCreate
            ? '创建标签中...'
            : (this.initialPromptText.trim().length > 0 ? '新建标签并发送' : '立即新建标签')
        )
          .layoutWeight(2)
          .height(44)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(PaseoColors.TEAL_BORDER)
          .borderRadius(PaseoRadius.MD)
          .enabled(!this.isSubmittingCreate)
          .onClick(() => {
            this.submitCreateTab();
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
   * 会话操作与重命名弹窗（支持所有工作区会话与独立标签重命名、新建标签、置顶）
   */
  @Builder
  private sessionActionsSheetBuilder() {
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
          Text(this.actionAgent ? '管理会话标签' : '管理会话')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text(
            this.actionWorkspace
              ? (this.actionWorkspace.branch.length > 0
                ? `${this.actionWorkspace.projectDisplayName} · ${this.actionWorkspace.branch}`
                : this.actionWorkspace.projectDisplayName)
              : (this.actionAgent ? this.actionAgent.getShortPath() : '')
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
          this.closeHomeSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {

        // 重命名输入区
        Column({ space: 8 }) {
          Text(this.actionAgent ? '重命名标签' : '重命名会话')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          TextInput({ placeholder: '输入新的会话名称...', text: this.renameDraftText })
            .height(44)
            .fontSize(14)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .placeholderColor(PaseoColors.TEXT_SUBTLE)
            .backgroundColor(PaseoColors.BG_INPUT)
            .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
            .borderRadius(PaseoRadius.MD)
            .onChange((v: string) => {
              this.renameDraftText = v;
            })

          Row({ space: 8 }) {
            if (this.actionWorkspace && !this.actionAgent) {
              Button('恢复自动命名')
                .layoutWeight(1)
                .height(40)
                .fontSize(13)
                .fontColor(PaseoColors.TEXT_SECONDARY)
                .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                .borderRadius(PaseoRadius.MD)
                .enabled(!this.isRenamingSession)
                .onClick(() => {
                  this.submitRenameAction(true);
                })
            }

            Button(this.isRenamingSession ? '保存中...' : '保存名称')
              .layoutWeight(1)
              .height(40)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(PaseoColors.ACCENT_BG)
              .borderRadius(PaseoRadius.MD)
              .enabled(!this.isRenamingSession)
              .onClick(() => {
                this.submitRenameAction(false);
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(PaseoRadius.MD)
        .backgroundColor(PaseoColors.BG_CARD)
        .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })

        // 快捷操作列表
        Column({ space: 8 }) {
          if (this.actionWorkspace && !this.actionAgent) {
            if (this.actionWorkspace.hasClearableAttention()) {
              Row({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.checkmark_circle'))
                  .fontSize(17)
                  .fontColor([PaseoColors.STATUS_SUCCESS])
                Text('标为已读')
                  .fontSize(PaseoType.BODY_SM)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                  .layoutWeight(1)
              }
              .width('100%')
              .height(46)
              .padding({ left: 14, right: 14 })
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.BG_CARD)
              .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
              .onClick(() => {
                const ws = this.actionWorkspace;
                this.closeHomeSheet();
                if (ws) {
                  this.markWorkspaceReadAction(ws);
                }
              })
            } else if (this.actionWorkspace.canMarkUnread()) {
              Row({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.circle_lefthalf_inset_filled'))
                  .fontSize(17)
                  .fontColor([PaseoColors.STATUS_SUCCESS])
                Text('标为未读')
                  .fontSize(PaseoType.BODY_SM)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                  .layoutWeight(1)
              }
              .width('100%')
              .height(46)
              .padding({ left: 14, right: 14 })
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.BG_CARD)
              .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
              .onClick(() => {
                const ws = this.actionWorkspace;
                this.closeHomeSheet();
                if (ws) {
                  this.markWorkspaceUnreadAction(ws);
                }
              })
            }

            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.plus_square_on_square'))
                .fontSize(17)
                .fontColor([PaseoColors.TEAL_TEXT])
              Text('在当前会话中新建标签')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(14)
                .fontColor([PaseoColors.TEXT_SUBTLE])
            }
            .width('100%')
            .height(46)
            .padding({ left: 14, right: 14 })
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
            .onClick(() => {
              const ws = this.actionWorkspace;
              if (ws) {
                this.openNewTabModal(ws);
              }
            })

            Row({ space: 10 }) {
              SymbolGlyph(this.actionWorkspace.isPinned() ? $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'))
                .fontSize(17)
                .fontColor([this.actionWorkspace.isPinned() ? PaseoColors.WARNING : PaseoColors.TEXT_SECONDARY])
              Text(this.actionWorkspace.isPinned() ? '取消置顶会话' : '置顶会话')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
                .layoutWeight(1)
            }
            .width('100%')
            .height(46)
            .padding({ left: 14, right: 14 })
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
            .onClick(() => {
              const ws = this.actionWorkspace;
              this.closeHomeSheet();
              if (ws) {
                this.togglePinWorkspace(ws);
              }
            })

            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.archivebox'))
                .fontSize(17)
                .fontColor([PaseoColors.DANGER_TEXT])
              Text('归档会话')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.DANGER_TEXT)
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(14)
                .fontColor([PaseoColors.TEXT_SUBTLE])
            }
            .width('100%')
            .height(46)
            .padding({ left: 14, right: 14 })
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
            .onClick(() => {
              const ws = this.actionWorkspace;
              if (ws) {
                this.closeHomeSheet();
                this.archiveWorkspaceFromList(ws);
              }
            })
          } else if (this.actionAgent) {
            if (
              this.actionAgent.requiresAttention &&
              this.actionAgent.pendingPermissions.length === 0 &&
              this.actionAgent.attentionReason !== 'permission'
            ) {
              Row({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.checkmark_circle'))
                  .fontSize(17)
                  .fontColor([PaseoColors.SUCCESS])
                Text('标为已读（移出待处理）')
                  .fontSize(PaseoType.BODY_SM)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                  .layoutWeight(1)
              }
              .width('100%')
              .height(46)
              .padding({ left: 14, right: 14 })
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.BG_CARD)
              .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
              .onClick(() => {
                const agId = this.actionAgent ? this.actionAgent.id : '';
                this.closeHomeSheet();
                if (agId.length > 0) {
                  this.client.clearAgentAttentionIfNeeded(agId);
                  this.showToast('已标记为已读');
                }
              })
            }

            Row({ space: 10 }) {
              SymbolGlyph(this.isAgentPinned(this.actionAgent.id) ? $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'))
                .fontSize(17)
                .fontColor([this.isAgentPinned(this.actionAgent.id) ? PaseoColors.WARNING : PaseoColors.TEXT_SECONDARY])
              Text(this.isAgentPinned(this.actionAgent.id) ? '取消置顶标签' : '置顶标签')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
                .layoutWeight(1)
            }
            .width('100%')
            .height(46)
            .padding({ left: 14, right: 14 })
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
            .onClick(() => {
              const agId = this.actionAgent ? this.actionAgent.id : '';
              this.closeHomeSheet();
              if (agId.length > 0) {
                this.togglePinAgent(agId);
              }
            })

            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                .fontSize(17)
                .fontColor([PaseoColors.DANGER_TEXT])
              Text('关闭标签')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.DANGER_TEXT)
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(14)
                .fontColor([PaseoColors.DANGER_TEXT])
            }
            .width('100%')
            .height(46)
            .padding({ left: 14, right: 14 })
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.DANGER_BG)
            .border({ width: 1, color: PaseoColors.DANGER_BORDER })
            .onClick(() => {
              const ag = this.actionAgent;
              this.closeHomeSheet();
              if (ag) {
                this.closeAgentFromList(ag);
              }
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
  private bookmarksManageSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(16)
            .fontColor([PaseoColors.TEXT_PRIMARY])
        }
        .width(34)
        .height(34)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .onClick(() => {
          this.cancelEditQuickBookmark();
          this.activeSheetType = 'host';
        })

        Column({ space: 2 }) {
          Text('快捷书签')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text(`已保存 ${this.quickBookmarks.length} 条 · 点击书签将直接追加到聊天输入框末尾`)
            .fontSize(PaseoType.CAPTION)
            .fontColor(PaseoColors.TEXT_MUTED)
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
          this.cancelEditQuickBookmark();
          this.closeHomeSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {

        // 添加快捷书签表单
        Column({ space: 10 }) {
          Text('新增快捷书签')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          TextArea({
            placeholder: '输入一段常用文本或提示词…',
            text: this.newBookmarkDraft
          })
            .width('100%')
            .constraintSize({ minHeight: 72, maxHeight: 140 })
            .fontSize(PaseoType.BODY_SM)
            .lineHeight(20)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .placeholderColor(PaseoColors.TEXT_SUBTLE)
            .caretColor(PaseoColors.ACCENT)
            .backgroundColor(PaseoColors.BG_INPUT)
            .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
            .borderRadius(PaseoRadius.MD)
            .padding(10)
            .onChange((v: string) => {
              this.newBookmarkDraft = v;
            })

          Row({ space: 8 }) {
            Text('支持多行文本，插入时原样拼接到末尾')
              .fontSize(PaseoType.MICRO)
              .fontColor(PaseoColors.TEXT_SUBTLE)
              .layoutWeight(1)

            Button('添加书签')
              .height(36)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(
                this.newBookmarkDraft.trim().length > 0 ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD_ELEVATED
              )
              .borderRadius(PaseoRadius.SM)
              .padding({ left: 14, right: 14 })
              .enabled(this.newBookmarkDraft.trim().length > 0)
              .onClick(() => {
                this.addQuickBookmark();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(PaseoRadius.MD)
        .backgroundColor(PaseoColors.BG_CARD)
        .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })

        // 已保存书签列表（支持编辑 / 上下排序 / 删除）
        Column({ space: 8 }) {
          Row() {
            Text('书签列表')
              .fontSize(PaseoType.CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_MUTED)
            Blank()
            if (this.quickBookmarks.length > 1) {
              Text('点击上下箭头调整顺序')
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_SUBTLE)
            }
          }
          .width('100%')

          if (this.quickBookmarks.length === 0) {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.bookmark'))
                .fontSize(26)
                .fontColor([PaseoColors.TEXT_SUBTLE])
              Text('还没有快捷书签')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_SECONDARY)
              Text('在上方输入常用文本并点击「添加书签」即可保存')
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_SUBTLE)
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: 28, bottom: 28, left: 16, right: 16 })
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
          } else {
            ForEach(this.quickBookmarks, (item: QuickBookmarkItem, idx: number) => {
              Column({ space: 10 }) {
                if (this.editingBookmarkId === item.id) {
                  TextArea({
                    placeholder: '编辑书签内容…',
                    text: this.editingBookmarkDraft
                  })
                    .width('100%')
                    .constraintSize({ minHeight: 72, maxHeight: 150 })
                    .fontSize(PaseoType.BODY_SM)
                    .lineHeight(20)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                    .placeholderColor(PaseoColors.TEXT_SUBTLE)
                    .caretColor(PaseoColors.ACCENT)
                    .backgroundColor(PaseoColors.BG_INPUT)
                    .border({ width: 1, color: PaseoColors.ACCENT })
                    .borderRadius(PaseoRadius.SM)
                    .padding(10)
                    .onChange((v: string) => {
                      this.editingBookmarkDraft = v;
                    })

                  Row({ space: 8 }) {
                    Blank()
                    Button('取消')
                      .height(34)
                      .fontSize(12)
                      .fontColor(PaseoColors.TEXT_SECONDARY)
                      .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                      .borderRadius(PaseoRadius.SM)
                      .padding({ left: 12, right: 12 })
                      .onClick(() => {
                        this.cancelEditQuickBookmark();
                      })
                    Button('保存')
                      .height(34)
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#FFFFFF')
                      .backgroundColor(
                        this.editingBookmarkDraft.trim().length > 0 ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD_ELEVATED
                      )
                      .borderRadius(PaseoRadius.SM)
                      .padding({ left: 14, right: 14 })
                      .enabled(this.editingBookmarkDraft.trim().length > 0)
                      .onClick(() => {
                        this.saveEditQuickBookmark();
                      })
                  }
                  .width('100%')
                } else {
                  Row({ space: 10 }) {
                    Text(`${idx + 1}`)
                      .fontSize(11)
                      .fontFamily('monospace')
                      .fontWeight(FontWeight.Bold)
                      .fontColor(PaseoColors.ACCENT_TEXT)
                      .width(22)
                      .height(22)
                      .textAlign(TextAlign.Center)
                      .borderRadius(PaseoRadius.PILL)
                      .backgroundColor(PaseoColors.ACCENT_SOFT)

                    Text(item.text)
                      .fontSize(PaseoType.BODY_SM)
                      .lineHeight(20)
                      .fontColor(PaseoColors.TEXT_PRIMARY)
                      .maxLines(4)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)

                  Row({ space: 8 }) {
                    // 上移
                    Row({ space: 3 }) {
                      SymbolGlyph($r('sys.symbol.chevron_up'))
                        .fontSize(13)
                        .fontColor([idx > 0 ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_SUBTLE])
                      Text('上移')
                        .fontSize(11)
                        .fontColor(idx > 0 ? PaseoColors.TEXT_SECONDARY : PaseoColors.TEXT_SUBTLE)
                    }
                    .height(30)
                    .padding({ left: 8, right: 8 })
                    .borderRadius(PaseoRadius.SM)
                    .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                    .opacity(idx > 0 ? 1 : 0.45)
                    .enabled(idx > 0)
                    .onClick(() => {
                      this.moveQuickBookmark(idx, -1);
                    })

                    // 下移
                    Row({ space: 3 }) {
                      SymbolGlyph($r('sys.symbol.chevron_down'))
                        .fontSize(13)
                        .fontColor([
                          idx < this.quickBookmarks.length - 1 ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_SUBTLE
                        ])
                      Text('下移')
                        .fontSize(11)
                        .fontColor(
                          idx < this.quickBookmarks.length - 1 ? PaseoColors.TEXT_SECONDARY : PaseoColors.TEXT_SUBTLE
                        )
                    }
                    .height(30)
                    .padding({ left: 8, right: 8 })
                    .borderRadius(PaseoRadius.SM)
                    .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                    .opacity(idx < this.quickBookmarks.length - 1 ? 1 : 0.45)
                    .enabled(idx < this.quickBookmarks.length - 1)
                    .onClick(() => {
                      this.moveQuickBookmark(idx, 1);
                    })

                    Blank()

                    // 编辑
                    Row({ space: 4 }) {
                      SymbolGlyph($r('sys.symbol.square_and_pencil'))
                        .fontSize(13)
                        .fontColor([PaseoColors.ACCENT_TEXT])
                      Text('编辑')
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(PaseoColors.ACCENT_TEXT)
                    }
                    .height(30)
                    .padding({ left: 9, right: 9 })
                    .borderRadius(PaseoRadius.SM)
                    .backgroundColor(PaseoColors.ACCENT_SOFT)
                    .onClick(() => {
                      this.startEditQuickBookmark(item);
                    })

                    // 删除
                    Row() {
                      SymbolGlyph($r('sys.symbol.trash'))
                        .fontSize(14)
                        .fontColor([PaseoColors.DANGER_TEXT])
                    }
                    .width(30)
                    .height(30)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(PaseoRadius.SM)
                    .backgroundColor(PaseoColors.DANGER_BG)
                    .onClick(() => {
                      this.deleteQuickBookmark(item.id);
                    })
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.editingBookmarkId === item.id ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE
              })
            }, (item: QuickBookmarkItem, idx: number) => `${item.id}_${idx}_${item.text}_${this.editingBookmarkId === item.id}_${this.quickBookmarks.length}`)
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
  private defaultAgentPrefsSheetBuilder() {
    Column() {
      Row({ space: 10 }) {
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(16)
            .fontColor([PaseoColors.TEXT_PRIMARY])
        }
        .width(34)
        .height(34)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .onClick(() => {
          this.activeSheetType = 'host';
        })

        Column({ space: 2 }) {
          Text('默认 Agent 配置')
            .fontSize(PaseoType.TITLE_MD)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text('新建独立会话或新建标签时自动预选以下配置')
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
          this.closeHomeSheet();
        })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          if (this.providers.length === 0) {
          Row({ space: 10 }) {
            Column({ space: 3 }) {
              Text('供应商列表尚未加载')
                .fontSize(PaseoType.BODY_SM)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text(
                this.connStatus === 'connected'
                  ? '可点击下方按钮重新拉取主机支持的供应商、模型与权限模式'
                  : '请先连接 Paseo 主机以获取可选的模型与权限模式'
              )
                .fontSize(PaseoType.MICRO)
                .fontColor(PaseoColors.TEXT_MUTED)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Button('拉取')
              .height(32)
              .fontSize(12)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
              .borderRadius(PaseoRadius.SM)
              .enabled(this.connStatus === 'connected')
              .onClick(() => {
                this.client.fetchProvidersSnapshot().catch(() => {});
              })
          }
          .width('100%')
          .padding(12)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
        }

        // 1. Agent 供应商
        Column({ space: 8 }) {
          Text('默认 Agent 供应商')
            .fontSize(PaseoType.CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.providers, (p: ProviderSnapshotItem) => {
                Row() {
                  Text(p.label)
                    .fontSize(13)
                    .fontWeight(this.defaultDraftProvider === p.provider ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.defaultDraftProvider === p.provider ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
                }
                .height(36)
                .padding({ left: 14, right: 14 })
                .borderRadius(PaseoRadius.MD)
                .backgroundColor(this.defaultDraftProvider === p.provider ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.defaultDraftProvider === p.provider ? PaseoColors.ACCENT : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.selectDefaultDraftProvider(p);
                })
              }, (p: ProviderSnapshotItem) => p.provider)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')

          if (this.defaultDraftProvider.length > 0 && !this.getDefaultDraftProviderObj()) {
            Text(`已保存供应商：${this.defaultDraftProvider}（当前列表未包含，保存后若主机不支持将回退自动选择）`)
              .fontSize(11)
              .fontColor(PaseoColors.WARNING_TEXT)
              .width('100%')
          }
        }
        .width('100%')

        // 2. 默认模型
        if (this.defaultDraftProvider.length > 0) {
          Column({ space: 8 }) {
            Text('默认模型')
              .fontSize(PaseoType.CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_MUTED)
              .width('100%')

            Scroll() {
              Row({ space: 8 }) {
                Row() {
                  Text('供应商默认模型')
                    .fontSize(12)
                    .fontWeight(this.defaultDraftModel.length === 0 ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.defaultDraftModel.length === 0 ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SECONDARY)
                }
                .height(34)
                .padding({ left: 12, right: 12 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(this.defaultDraftModel.length === 0 ? PaseoColors.TEAL_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.defaultDraftModel.length === 0 ? PaseoColors.TEAL : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.defaultDraftModel = '';
                })

                if (this.getDefaultDraftProviderObj()) {
                  ForEach(this.getDefaultDraftProviderObj()!.models, (m: ProviderModelInfo) => {
                    Row() {
                      Text(m.label)
                        .fontSize(12)
                        .fontWeight(this.defaultDraftModel === m.id ? FontWeight.Medium : FontWeight.Normal)
                        .fontColor(this.defaultDraftModel === m.id ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SECONDARY)
                    }
                    .height(34)
                    .padding({ left: 12, right: 12 })
                    .borderRadius(PaseoRadius.SM)
                    .backgroundColor(this.defaultDraftModel === m.id ? PaseoColors.TEAL_BG : PaseoColors.BG_CARD)
                    .border({
                      width: 1,
                      color: this.defaultDraftModel === m.id ? PaseoColors.TEAL : PaseoColors.BORDER_DEFAULT
                    })
                    .onClick(() => {
                      this.defaultDraftModel = m.id;
                      const opts = this.getDefaultDraftThinkingOptions();
                      let stillValid = false;
                      for (let t = 0; t < opts.length; t++) {
                        if (opts[t].id === this.defaultDraftThinking) {
                          stillValid = true;
                          break;
                        }
                      }
                      if (!stillValid) {
                        this.defaultDraftThinking = '';
                      }
                    })
                  }, (m: ProviderModelInfo) => `default_${this.defaultDraftProvider}_${m.id}`)
                }
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
          }
          .width('100%')
        }

        // 2.5 默认思考模式（未固定供应商时同样支持配置全局默认思考档位）
        if (this.getDefaultDraftThinkingOptions().length > 0) {
          Column({ space: 8 }) {
            Text('默认思考模式')
              .fontSize(PaseoType.CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_MUTED)
              .width('100%')

            Scroll() {
              Row({ space: 8 }) {
                Row() {
                  Text('模型默认思考')
                    .fontSize(12)
                    .fontWeight(this.defaultDraftThinking.length === 0 ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.defaultDraftThinking.length === 0 ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_SECONDARY)
                }
                .height(34)
                .padding({ left: 12, right: 12 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(this.defaultDraftThinking.length === 0 ? PaseoColors.INDIGO_BG : PaseoColors.BG_CARD)
                .border({
                  width: 1,
                  color: this.defaultDraftThinking.length === 0 ? PaseoColors.INDIGO : PaseoColors.BORDER_DEFAULT
                })
                .onClick(() => {
                  this.defaultDraftThinking = '';
                })

                ForEach(this.getDefaultDraftThinkingOptions(), (opt: ThinkingOptionItem) => {
                  Row() {
                    Text(opt.getFriendlyLabel())
                      .fontSize(12)
                      .fontWeight(this.defaultDraftThinking === opt.id ? FontWeight.Medium : FontWeight.Normal)
                      .fontColor(this.defaultDraftThinking === opt.id ? PaseoColors.INDIGO_TEXT : PaseoColors.TEXT_SECONDARY)
                  }
                  .height(34)
                  .padding({ left: 12, right: 12 })
                  .borderRadius(PaseoRadius.SM)
                  .backgroundColor(this.defaultDraftThinking === opt.id ? PaseoColors.INDIGO_BG : PaseoColors.BG_CARD)
                  .border({
                    width: 1,
                    color: this.defaultDraftThinking === opt.id ? PaseoColors.INDIGO : PaseoColors.BORDER_DEFAULT
                  })
                  .onClick(() => {
                    this.defaultDraftThinking = opt.id;
                  })
                }, (opt: ThinkingOptionItem) => `default_think_${this.defaultDraftProvider}_${this.defaultDraftModel}_${opt.id}`)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .align(Alignment.Start)
            .width('100%')
          }
          .width('100%')
        }

        // 3. 默认权限模式
        if (this.defaultDraftProvider.length > 0) {
          Column({ space: 8 }) {
            Text('默认权限模式')
              .fontSize(PaseoType.CAPTION)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_MUTED)
              .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              Row() {
                Text('供应商默认权限')
                  .fontSize(12)
                  .fontWeight(this.defaultDraftMode.length === 0 ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.defaultDraftMode.length === 0 ? PaseoColors.WARNING_TEXT : PaseoColors.TEXT_SECONDARY)
              }
              .height(34)
              .padding({ left: 12, right: 12 })
              .margin({ right: 8, bottom: 8 })
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(this.defaultDraftMode.length === 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.defaultDraftMode.length === 0 ? PaseoColors.WARNING_BORDER : PaseoColors.BORDER_DEFAULT
              })
              .onClick(() => {
                this.defaultDraftMode = '';
              })

              if (this.getDefaultDraftProviderObj()) {
                ForEach(this.getDefaultDraftProviderObj()!.modes, (md: AgentModeItem) => {
                  Row() {
                    Text(md.getFriendlyLabel())
                      .fontSize(12)
                      .fontWeight(this.defaultDraftMode === md.id ? FontWeight.Medium : FontWeight.Normal)
                      .fontColor(this.defaultDraftMode === md.id ? PaseoColors.WARNING_TEXT : PaseoColors.TEXT_SECONDARY)
                  }
                  .height(34)
                  .padding({ left: 12, right: 12 })
                  .margin({ right: 8, bottom: 8 })
                  .borderRadius(PaseoRadius.SM)
                  .backgroundColor(this.defaultDraftMode === md.id ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD)
                  .border({
                    width: 1,
                    color: this.defaultDraftMode === md.id ? PaseoColors.WARNING_BORDER : PaseoColors.BORDER_DEFAULT
                  })
                  .onClick(() => {
                    this.defaultDraftMode = md.id;
                  })
                }, (md: AgentModeItem) => `default_${this.defaultDraftProvider}_${md.id}`)
              }
            }
            .width('100%')

            Text('提示：开启新建弹窗后仍可临时修改本次的供应商、模型、思考模式或权限，不影响此处保存的默认值。')
              .fontSize(11)
              .fontColor(PaseoColors.TEXT_MUTED)
              .width('100%')
          }
          .width('100%')
        }

        // 4. 默认自动批准权限（Auto accept permission prompts）
        Row({ space: 12 }) {
          Column({ space: 3 }) {
            Text('默认自动批准权限请求')
              .fontSize(PaseoType.BODY_SM)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_PRIMARY)
            Text('Auto accept permission prompts（对支持该开关的供应商默认开启）')
              .fontSize(PaseoType.MICRO)
              .fontColor(PaseoColors.TEXT_MUTED)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.defaultDraftAutoAccept })
            .selectedColor(PaseoColors.SUCCESS)
            .onChange((isOn: boolean) => {
              this.defaultDraftAutoAccept = isOn;
            })
        }
        .width('100%')
        .padding(14)
        .borderRadius(PaseoRadius.MD)
        .backgroundColor(this.defaultDraftAutoAccept ? PaseoColors.SUCCESS_BG : PaseoColors.BG_CARD)
        .border({
          width: 1,
          color: this.defaultDraftAutoAccept ? PaseoColors.SUCCESS_BORDER : PaseoColors.BORDER_SUBTLE
        })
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
        Button('恢复自动')
          .layoutWeight(1)
          .height(44)
          .fontSize(14)
          .fontColor(PaseoColors.TEXT_SECONDARY)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .borderRadius(PaseoRadius.MD)
          .onClick(() => {
            this.saveDefaultAgentPrefsSettings(true);
          })

        Button('保存默认配置')
          .layoutWeight(2)
          .height(44)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(PaseoColors.ACCENT_BG)
          .borderRadius(PaseoRadius.MD)
          .onClick(() => {
            this.saveDefaultAgentPrefsSettings(false);
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 12, bottom: this.safeBottom + 16 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
  }

  @Builder
  private activeHomeSheetBuilder() {
    if (this.activeSheetType === 'host') {
      this.hostManageSheetBuilder()
    } else if (this.activeSheetType === 'bookmarks') {
      this.bookmarksManageSheetBuilder()
    } else if (this.activeSheetType === 'default_agent') {
      this.defaultAgentPrefsSheetBuilder()
    } else if (this.activeSheetType === 'new_tab') {
      this.newTabSheetBuilder()
    } else if (this.activeSheetType === 'session_actions') {
      this.sessionActionsSheetBuilder()
    } else {
      this.newSessionSheetBuilder()
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
    Navigation(this.pathStack) {
      Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        // 顶部安全区 + Apple iOS 主导航栏
        Row({ space: 8 }) {
          Row({ space: 10 }) {
            Row() {
              Text('P')
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
            }
            .width(34)
            .height(34)
            .justifyContent(FlexAlign.Center)
            .borderRadius(9)
            .backgroundColor(PaseoColors.ACCENT_BG)

            Column({ space: 2 }) {
              Row({ space: 6 }) {
                Text('Paseo')
                  .fontSize(22)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                Row()
                  .width(7)
                  .height(7)
                  .borderRadius(4)
                  .backgroundColor(this.getConnectionDotColor())
              }
              Row({ space: 4 }) {
                Text(this.getConnectionStatusText())
                  .fontSize(12)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .flexShrink(1)
                SymbolGlyph(this.showChannelBar ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
                  .fontSize(10)
                  .fontColor([PaseoColors.CHEVRON])
                  .flexShrink(0)
              }
              .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .layoutWeight(1)
          .onClick(() => {
            if (this.connStatus !== 'connected') {
              this.triggerRefresh();
            } else {
              this.showChannelBar = !this.showChannelBar;
              this.syncChannelLatencyRefreshTimer();
            }
          })

          // Apple iOS 主操作胶囊 CTA：新建独立会话
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(14)
              .fontColor(['#FFFFFF'])
            Text('新会话')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
          }
          .height(34)
          .padding({ left: 12, right: 13 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.ACCENT_BG)
          .responseRegion({ x: 0, y: -5, width: '100%', height: 44 })
          .onClick(() => {
            this.openNewSessionModal(null);
          })

          // Apple iOS 圆形搜索按钮
          Row() {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(16)
              .fontColor([
                (this.showSearchBar || this.searchQuery.length > 0)
                  ? '#FFFFFF'
                  : PaseoColors.TEXT_PRIMARY
              ])
          }
          .width(34)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor((this.showSearchBar || this.searchQuery.length > 0) ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
          .responseRegion({ x: -5, y: -5, width: 44, height: 44 })
          .accessibilityText('搜索工作区与会话')
          .onClick(() => {
            this.showSearchBar = !this.showSearchBar;
          })

          // Apple iOS 圆形设置与主机管理按钮
          Row() {
            SymbolGlyph($r('sys.symbol.gearshape'))
              .fontSize(16)
              .fontColor([PaseoColors.TEXT_PRIMARY])
          }
          .width(34)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.BG_CARD)
          .responseRegion({ x: -5, y: -5, width: 44, height: 44 })
          .accessibilityText('打开设置与主机管理')
          .onClick(() => {
            this.openHomeSheet('host');
          })
        }
        .width('100%')
        .padding({
          left: this.getHorizontalPadding(),
          right: this.getHorizontalPadding(),
          top: this.safeTop + this.islandInsetTop + 8,
          bottom: 10
        })

        // Apple iOS UISegmentedControl 通道分段控制器（纯中性灰轨道 + 悬浮滑块，单行三段含实时 ms）
        if (this.showChannelBar || this.connStatus === 'error') {
          Row() {
            Row({ space: 2 }) {
              Row({ space: 3 }) {
                if (this.preferChannel === 'auto') {
                  Row()
                    .width(5)
                    .height(5)
                    .borderRadius(3)
                    .backgroundColor(this.getAutoDotColor())
                    .flexShrink(0)
                }
                Text('自动优先')
                  .fontSize(12)
                  .minFontSize(9.5)
                  .maxFontSize(12)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontWeight(this.preferChannel === 'auto' ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.preferChannel === 'auto' ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_MUTED)
                Text(this.formatLatencyText(this.getAutoLatencyMs()))
                  .fontSize(10)
                  .minFontSize(8.5)
                  .maxFontSize(10)
                  .maxLines(1)
                  .fontFeature('"tnum" on')
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.getLatencyTextColor(this.getAutoLatencyMs(), this.preferChannel === 'auto'))
                  .flexShrink(0)
              }
              .layoutWeight(11)
              .height(34)
              .padding({ left: 4, right: 4 })
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .borderRadius(8)
              .backgroundColor(this.preferChannel === 'auto' ? PaseoColors.BG_SEGMENT_ACTIVE : Color.Transparent)
              .shadow(this.preferChannel === 'auto' ? { radius: 6, color: 'rgba(0,0,0,0.35)', offsetY: 1 } : { radius: 0, color: Color.Transparent })
              .animation({ duration: 180, curve: Curve.EaseOut })
              .accessibilityText(this.getChannelAccessibilityText('自动优先', this.preferChannel === 'auto', this.getAutoLatencyMs()))
              .onClick(() => {
                this.handleChannelSegmentTap('auto');
              })

              Row({ space: 3 }) {
                SymbolGlyph($r('sys.symbol.wifi'))
                  .fontSize(11)
                  .fontColor([this.preferChannel === 'direct' ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SUBTLE])
                  .flexShrink(0)
                Text('局域网')
                  .fontSize(12)
                  .minFontSize(9.5)
                  .maxFontSize(12)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontWeight(this.preferChannel === 'direct' ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.preferChannel === 'direct' ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_MUTED)
                Text(this.formatLatencyText(this.getDirectLatencyMs()))
                  .fontSize(10)
                  .minFontSize(8.5)
                  .maxFontSize(10)
                  .maxLines(1)
                  .fontFeature('"tnum" on')
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.getLatencyTextColor(this.getDirectLatencyMs(), this.preferChannel === 'direct'))
                  .flexShrink(0)
              }
              .layoutWeight(10)
              .height(34)
              .padding({ left: 4, right: 4 })
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .borderRadius(8)
              .backgroundColor(this.preferChannel === 'direct' ? PaseoColors.BG_SEGMENT_ACTIVE : Color.Transparent)
              .shadow(this.preferChannel === 'direct' ? { radius: 6, color: 'rgba(0,0,0,0.35)', offsetY: 1 } : { radius: 0, color: Color.Transparent })
              .animation({ duration: 180, curve: Curve.EaseOut })
              .accessibilityText(this.getChannelAccessibilityText('局域网', this.preferChannel === 'direct', this.getDirectLatencyMs()))
              .onClick(() => {
                this.handleChannelSegmentTap('direct');
              })

              Row({ space: 3 }) {
                SymbolGlyph($r('sys.symbol.icloud'))
                  .fontSize(11)
                  .fontColor([this.preferChannel === 'relay' ? PaseoColors.TEAL_TEXT : PaseoColors.TEXT_SUBTLE])
                  .flexShrink(0)
                Text('自建中继')
                  .fontSize(12)
                  .minFontSize(9.5)
                  .maxFontSize(12)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontWeight(this.preferChannel === 'relay' ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.preferChannel === 'relay' ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_MUTED)
                Text(this.formatLatencyText(this.getRelayLatencyMs()))
                  .fontSize(10)
                  .minFontSize(8.5)
                  .maxFontSize(10)
                  .maxLines(1)
                  .fontFeature('"tnum" on')
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.getLatencyTextColor(this.getRelayLatencyMs(), this.preferChannel === 'relay'))
                  .flexShrink(0)
              }
              .layoutWeight(12)
              .height(34)
              .padding({ left: 4, right: 4 })
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .borderRadius(8)
              .backgroundColor(this.preferChannel === 'relay' ? PaseoColors.BG_SEGMENT_ACTIVE : Color.Transparent)
              .shadow(this.preferChannel === 'relay' ? { radius: 6, color: 'rgba(0,0,0,0.35)', offsetY: 1 } : { radius: 0, color: Color.Transparent })
              .animation({ duration: 180, curve: Curve.EaseOut })
              .accessibilityText(this.getChannelAccessibilityText('自建中继', this.preferChannel === 'relay', this.getRelayLatencyMs()))
              .onClick(() => {
                this.handleChannelSegmentTap('relay');
              })
            }
            .width('100%')
            .padding(2)
            .borderRadius(10)
            .backgroundColor(PaseoColors.BG_SEGMENT_TRACK)
          }
          .width('100%')
          .padding({
            left: this.getHorizontalPadding(),
            right: this.getHorizontalPadding(),
            bottom: 10
          })
        }

        // 连接错误提示条
        if (this.connError.length > 0 && this.connStatus === 'error') {
          Row({ space: 10 }) {
            Text(this.connError)
              .fontSize(PaseoType.CAPTION)
              .fontColor(PaseoColors.DANGER_TEXT)
              .layoutWeight(1)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Button('重试')
              .height(30)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(PaseoColors.DANGER_SOLID)
              .borderRadius(PaseoRadius.PILL)
              .onClick(() => {
                this.triggerRefresh();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .backgroundColor(PaseoColors.DANGER_BG)
          .margin({ bottom: 8 })
        }

        // Apple iOS UISearchBar 搜索栏（无边框系统灰圆角输入条）
        if (this.showSearchBar || this.searchQuery.length > 0) {
          Row({ space: 8 }) {
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(15)
                .fontColor([PaseoColors.TEXT_SUBTLE])

              TextInput({ placeholder: '搜索项目、会话、分支或标签', text: this.searchQuery })
                .layoutWeight(1)
                .height(38)
                .fontSize(15)
                .fontColor(PaseoColors.TEXT_PRIMARY)
                .placeholderColor(PaseoColors.TEXT_SUBTLE)
                .caretColor(PaseoColors.ACCENT)
                .backgroundColor(Color.Transparent)
                .padding({ left: 0, right: 0 })
                .onChange((val: string) => {
                  this.searchQuery = val;
                })

              if (this.searchQuery.length > 0) {
                Row() {
                  SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                    .fontSize(16)
                    .fontColor([PaseoColors.TEXT_SUBTLE])
                }
                .width(30)
                .height(30)
                .justifyContent(FlexAlign.Center)
                .onClick(() => {
                  this.searchQuery = '';
                })
              }
            }
            .layoutWeight(1)
            .height(38)
            .padding({ left: 12, right: 8 })
            .borderRadius(12)
            .backgroundColor(PaseoColors.BG_CARD)
          }
          .width('100%')
          .padding({
            left: this.getHorizontalPadding(),
            right: this.getHorizontalPadding(),
            bottom: 10
          })
        }

        // Apple iOS 无边框分类胶囊栏（选中态系统蓝 + 半透明计数徽章，未选中态系统灰无框）
        Scroll() {
          Row({ space: 8 }) {
            Row({ space: 6 }) {
              Text('工作区')
                .fontSize(14)
                .fontWeight(this.activeTab === 'workspaces' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.activeTab === 'workspaces' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              if (this.projectGroups.length > 0) {
                Text(`${this.projectGroups.length}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.activeTab === 'workspaces' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
                  .backgroundColor(this.activeTab === 'workspaces' ? PaseoColors.BADGE_ON_ACCENT : PaseoColors.BG_CARD_ELEVATED)
                  .borderRadius(PaseoRadius.PILL)
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              }
            }
            .height(34)
            .padding({ left: 14, right: 12 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.activeTab === 'workspaces' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .animation({ duration: 160, curve: Curve.EaseOut })
            .onClick(() => {
              this.activeTab = 'workspaces';
            })

            Row({ space: 6 }) {
              Text('置顶')
                .fontSize(14)
                .fontWeight(this.activeTab === 'pinned' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.activeTab === 'pinned' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              if (this.getPinnedTotalCount() > 0) {
                Text(`${this.getPinnedTotalCount()}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.activeTab === 'pinned' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
                  .backgroundColor(this.activeTab === 'pinned' ? PaseoColors.BADGE_ON_ACCENT : PaseoColors.BG_CARD_ELEVATED)
                  .borderRadius(PaseoRadius.PILL)
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              }
            }
            .height(34)
            .padding({ left: 14, right: 12 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.activeTab === 'pinned' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .animation({ duration: 160, curve: Curve.EaseOut })
            .onClick(() => {
              this.activeTab = 'pinned';
            })

            Row({ space: 6 }) {
              Text('待处理')
                .fontSize(14)
                .fontWeight(this.activeTab === 'attention' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.activeTab === 'attention' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              if (this.getAttentionAgents().length > 0) {
                Text(`${this.getAttentionAgents().length}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(PaseoColors.WARNING_CHIP_TEXT)
                  .backgroundColor(PaseoColors.WARNING_CHIP_BG)
                  .borderRadius(PaseoRadius.PILL)
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              }
            }
            .height(34)
            .padding({ left: 14, right: 12 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.activeTab === 'attention' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .animation({ duration: 160, curve: Curve.EaseOut })
            .onClick(() => {
              this.activeTab = 'attention';
            })

            Row({ space: 6 }) {
              Text('运行中')
                .fontSize(14)
                .fontWeight(this.activeTab === 'running' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.activeTab === 'running' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              if (this.getRunningAgents().length > 0) {
                Text(`${this.getRunningAgents().length}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.activeTab === 'running' ? '#FFFFFF' : PaseoColors.ACCENT_TEXT)
                  .backgroundColor(this.activeTab === 'running' ? PaseoColors.BADGE_ON_ACCENT : PaseoColors.ACCENT_SOFT)
                  .borderRadius(PaseoRadius.PILL)
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              }
            }
            .height(34)
            .padding({ left: 14, right: 12 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.activeTab === 'running' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .animation({ duration: 160, curve: Curve.EaseOut })
            .onClick(() => {
              this.activeTab = 'running';
            })

            Row({ space: 6 }) {
              Text('最近标签')
                .fontSize(14)
                .fontWeight(this.activeTab === 'recent' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.activeTab === 'recent' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
            }
            .height(34)
            .padding({ left: 14, right: 14 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.activeTab === 'recent' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .animation({ duration: 160, curve: Curve.EaseOut })
            .onClick(() => {
              this.activeTab = 'recent';
            })

            Row({ space: 6 }) {
              Text('Bot')
                .fontSize(14)
                .fontWeight(this.activeTab === 'bots' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.activeTab === 'bots' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              if (this.bots.length > 0) {
                Text(`${this.bots.length}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(
                    this.getBotAttentionCount() > 0 && this.activeTab !== 'bots'
                      ? PaseoColors.WARNING_CHIP_TEXT
                      : (this.activeTab === 'bots' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
                  )
                  .backgroundColor(
                    this.getBotAttentionCount() > 0 && this.activeTab !== 'bots'
                      ? PaseoColors.WARNING_CHIP_BG
                      : (this.activeTab === 'bots' ? PaseoColors.BADGE_ON_ACCENT : PaseoColors.BG_CARD_ELEVATED)
                  )
                  .borderRadius(PaseoRadius.PILL)
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              }
            }
            .height(34)
            .padding({ left: 14, right: 12 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.activeTab === 'bots' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .animation({ duration: 160, curve: Curve.EaseOut })
            .onClick(() => {
              this.activeTab = 'bots';
              if (this.bots.length === 0 && this.connStatus === 'connected' && this.botsPluginAvailable) {
                this.refreshBotsNow();
              }
            })

            Row({ space: 6 }) {
              Text('已归档')
                .fontSize(14)
                .fontWeight(this.activeTab === 'archived' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.activeTab === 'archived' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              if (this.archivedWorkspaces.length > 0) {
                Text(`${this.archivedWorkspaces.length}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.activeTab === 'archived' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
                  .backgroundColor(this.activeTab === 'archived' ? PaseoColors.BADGE_ON_ACCENT : PaseoColors.BG_CARD_ELEVATED)
                  .borderRadius(PaseoRadius.PILL)
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              }
            }
            .height(34)
            .padding({ left: 14, right: 12 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.activeTab === 'archived' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .animation({ duration: 160, curve: Curve.EaseOut })
            .onClick(() => {
              this.activeTab = 'archived';
              if (this.archivedWorkspaces.length === 0 && this.connStatus === 'connected' && this.archivedWorkspacesSupported) {
                this.refreshArchivedWorkspaces(false);
              }
            })

            Row({ space: 6 }) {
              Text('AGY账号')
                .fontSize(14)
                .fontWeight(this.activeTab === 'agy_accounts' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.activeTab === 'agy_accounts' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              if (this.agyActiveAccountNumber > 0 || this.agyAccountsCount > 0) {
                Text(this.agyActiveAccountNumber > 0 ? `#${this.agyActiveAccountNumber}` : `${this.agyAccountsCount}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.activeTab === 'agy_accounts' ? '#FFFFFF' : PaseoColors.TEAL_TEXT)
                  .backgroundColor(this.activeTab === 'agy_accounts' ? PaseoColors.BADGE_ON_ACCENT : PaseoColors.TEAL_BG)
                  .borderRadius(PaseoRadius.PILL)
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              }
            }
            .height(34)
            .padding({ left: 14, right: 12 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.activeTab === 'agy_accounts' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .animation({ duration: 160, curve: Curve.EaseOut })
            .onClick(() => {
              this.activeTab = 'agy_accounts';
              if (this.connStatus === 'connected' && this.agyAccountsPluginAvailable && this.agyAccountsCount === 0) {
                this.refreshAgyAccountsNow(false);
              }
            })
          }
          .padding({ left: this.getHorizontalPadding(), right: this.getHorizontalPadding() })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ bottom: 12 })

        // 已归档分类管理工具栏（支持多选、全选、批量恢复）
        if (this.activeTab === 'archived' && this.archivedWorkspacesSupported && this.archivedWorkspaces.length > 0) {
          Row({ space: 8 }) {
            Text(
              this.isArchivedMultiSelect
                ? `已选 ${this.selectedArchivedIds.length} / ${this.getFilteredArchivedWorkspaces().length} 个已归档会话`
                : `共 ${this.getFilteredArchivedWorkspaces().length}${this.archivedWorkspacesHasMore ? '+' : ''} 个已归档会话 · 长按可多选`
            )
              .fontSize(11)
              .fontColor(PaseoColors.TEXT_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (this.isArchivedMultiSelect) {
              Text(this.isAllFilteredArchivedSelected() ? '取消全选' : '全选')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.ACCENT_TEXT)
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(PaseoColors.ACCENT_SOFT)
                .onClick(() => {
                  this.toggleSelectAllArchived();
                })

              Text('完成')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(PaseoRadius.SM)
                .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                .onClick(() => {
                  this.exitArchivedMultiSelect();
                })
            } else {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.checkmark_square_on_square'))
                  .fontSize(13)
                  .fontColor([PaseoColors.ACCENT_TEXT])
                Text('多选恢复')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.ACCENT_TEXT)
              }
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
              .border({ width: 1, color: PaseoColors.ACCENT_BORDER })
              .onClick(() => {
                this.enterArchivedMultiSelect();
              })
            }
          }
          .width('100%')
          .padding({
            left: this.getHorizontalPadding(),
            right: this.getHorizontalPadding(),
            bottom: 8
          })
        }

        // 最近标签过滤提示条
        if (this.activeTab === 'recent') {
          Row() {
            Text(this.showClosedAgents ? '当前显示全部（含已结束历史标签）' : '已隐藏已结束历史标签')
              .fontSize(11)
              .fontColor(PaseoColors.TEXT_MUTED)
            Blank()
            Text(this.showClosedAgents ? '隐藏已结束' : '显示全部')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .padding({ left: 8, top: 2, bottom: 2 })
              .onClick(() => {
                this.showClosedAgents = !this.showClosedAgents;
              })
          }
          .width('100%')
          .padding({
            left: this.getHorizontalPadding(),
            right: this.getHorizontalPadding(),
            bottom: 8
          })
        }

        // 主体列表
        Refresh({ refreshing: $$this.isRefreshing }) {
          if (this.activeTab === 'workspaces') {
            if (this.getFilteredProjectGroups().length === 0) {
              Column({ space: 12 }) {
                if (this.connStatus === 'connecting' || this.connStatus === 'handshaking') {
                  LoadingProgress()
                    .width(34)
                    .height(34)
                    .color(PaseoColors.ACCENT)
                }
                Text(this.connStatus === 'connected' ? '暂无匹配工作区' : this.getConnectionStatusText())
                  .fontSize(PaseoType.BODY_SM)
                  .fontColor(PaseoColors.TEXT_MUTED)
                if (this.connStatus === 'connected') {
                  Button('+ 新建独立会话')
                    .height(40)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#FFFFFF')
                    .backgroundColor(PaseoColors.ACCENT_BG)
                    .borderRadius(PaseoRadius.MD)
                    .onClick(() => {
                      this.openNewSessionModal(null);
                    })
                }
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else {
              List({ space: 0 }) {
                ForEach(this.getFilteredProjectGroups(), (grp: ProjectWorkspaceGroup, index: number) => {
                  ListItem() {
                    this.projectGroupSection(grp, index, this.getFilteredProjectGroups().length)
                  }
                }, (grp: ProjectWorkspaceGroup) => grp.projectId)
              }
              .width('100%')
              .height('100%')
              .padding({
                left: this.getHorizontalPadding(),
                right: this.getHorizontalPadding()
              })
              .contentEndOffset(this.safeBottom + 20)
              .edgeEffect(EdgeEffect.Spring)
            }
          } else if (this.activeTab === 'pinned') {
            if (this.getPinnedWorkspaces().length === 0 && this.getPinnedAgents().length === 0) {
              Column({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.pin'))
                  .fontSize(28)
                  .fontColor([PaseoColors.TEXT_SUBTLE])
                Text('暂无置顶项')
                  .fontSize(PaseoType.BODY)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_SECONDARY)
                Text('点击任意会话或标签右侧的图钉图标即可置顶')
                  .fontSize(PaseoType.CAPTION)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else {
              List({ space: this.getGridColumns() === 1 ? 0 : 8 }) {
                if (this.getPinnedWorkspaces().length > 0 && this.getPinnedAgents().length > 0) {
                  ListItem() {
                    Text(`置顶会话 (${this.getPinnedWorkspaces().length})`)
                      .fontSize(PaseoType.MICRO)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(PaseoColors.TEXT_SUBTLE)
                      .padding({ left: 4, top: 2, bottom: 6 })
                      .width('100%')
                  }
                }

                ForEach(this.getPinnedWorkspaces(), (ws: WorkspaceSummary, index: number) => {
                  ListItem() {
                    this.pinnedWorkspaceItem(
                      ws,
                      index === 0,
                      index === this.getPinnedWorkspaces().length - 1,
                      this.getGridColumns() === 1
                    )
                  }
                }, (ws: WorkspaceSummary, index: number) => `pin_ws_${ws.id}_${index === 0 ? 'f' : ''}_${index === this.getPinnedWorkspaces().length - 1 ? 'l' : ''}_${ws.getDisplayName()}_${ws.title}_${ws.name}_${ws.branch}_${ws.pinnedAt}_${ws.runningCount}_${ws.pendingPermissionCount}_${ws.status}_${ws.waitingOn}_${ws.activityAt}_${ws.agentCount}_${ws.primaryAgentId}_${ws.primaryAgentTitle}`)

                if (this.getPinnedWorkspaces().length > 0 && this.getPinnedAgents().length > 0) {
                  ListItem() {
                    Text(`置顶标签 (${this.getPinnedAgents().length})`)
                      .fontSize(PaseoType.MICRO)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(PaseoColors.TEXT_SUBTLE)
                      .padding({ left: 4, top: 12, bottom: 6 })
                      .width('100%')
                  }
                }

                ForEach(this.getPinnedAgents(), (ag: AgentSummary, index: number) => {
                  ListItem() {
                    this.pinnedAgentItem(
                      ag,
                      index === 0,
                      index === this.getPinnedAgents().length - 1,
                      this.getGridColumns() === 1
                    )
                  }
                }, (ag: AgentSummary, index: number) => `pin_ag_${ag.id}_${index === 0 ? 'f' : ''}_${index === this.getPinnedAgents().length - 1 ? 'l' : ''}_${this.getAgentWorkspaceName(ag)}_${ag.title}_${ag.status}_${ag.pendingPermissions.length}_${ag.requiresAttention}_${ag.attentionReason}_${ag.waitingOn}_${ag.updatedAt}`)
              }
              .lanes(this.getGridColumns(), this.getGridColumns() === 1 ? 0 : 8)
              .width('100%')
              .height('100%')
              .padding({
                left: this.getHorizontalPadding(),
                right: this.getHorizontalPadding()
              })
              .contentEndOffset(this.safeBottom + 20)
              .edgeEffect(EdgeEffect.Spring)
            }
          } else if (this.activeTab === 'bots') {
            if (this.isLoadingBots && this.bots.length === 0) {
              Column({ space: 10 }) {
                LoadingProgress()
                  .width(32)
                  .height(32)
                  .color(PaseoColors.ACCENT)
                Text('正在加载 Bot 列表...')
                  .fontSize(PaseoType.BODY_SM)
                  .fontColor(PaseoColors.TEXT_MUTED)
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else if (!this.botsPluginAvailable) {
              Column({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
                  .fontSize(30)
                  .fontColor([PaseoColors.TEXT_SUBTLE])
                Text('当前主机未启用 Paseo Bots 插件')
                  .fontSize(PaseoType.BODY)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_SECONDARY)
                Text('在 PC 端 Paseo 安装并启用 personal-assistants 插件后下拉刷新')
                  .fontSize(PaseoType.CAPTION)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
                  .textAlign(TextAlign.Center)
                  .padding({ left: 28, right: 28 })
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else if (this.getFilteredBots().length === 0) {
              Column({ space: 10 }) {
                Text(
                  this.searchQuery.trim().length > 0
                    ? '未找到匹配的 Bot'
                    : (this.connStatus === 'connected' ? '当前暂无 Bot 机器人' : this.getConnectionStatusText())
                )
                  .fontSize(PaseoType.BODY_SM)
                  .fontColor(PaseoColors.TEXT_MUTED)
                if (this.connStatus === 'connected' && this.searchQuery.trim().length === 0) {
                  Button('刷新 Bot 列表')
                    .height(38)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#FFFFFF')
                    .backgroundColor(PaseoColors.ACCENT_BG)
                    .borderRadius(PaseoRadius.MD)
                    .onClick(() => {
                      this.refreshBotsNow();
                    })
                }
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else {
              List({ space: 10 }) {
                ForEach(
                  this.getFilteredBots(),
                  (bot: BotSummary) => {
                    ListItem() {
                      this.botCard(bot)
                    }
                  },
                  (bot: BotSummary) => bot.getRenderKey(this.getLinkedAgentForBot(bot))
                )
              }
              .lanes(this.getGridColumns(), 10)
              .width('100%')
              .height('100%')
              .padding({
                left: this.getHorizontalPadding(),
                right: this.getHorizontalPadding()
              })
              .contentEndOffset(this.safeBottom + 20)
              .edgeEffect(EdgeEffect.Spring)
            }
          } else if (this.activeTab === 'archived') {
            if (this.isLoadingArchived && this.archivedWorkspaces.length === 0) {
              Column({ space: 10 }) {
                LoadingProgress()
                  .width(32)
                  .height(32)
                  .color(PaseoColors.ACCENT)
                Text('正在加载已归档会话...')
                  .fontSize(PaseoType.BODY_SM)
                  .fontColor(PaseoColors.TEXT_MUTED)
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else if (!this.archivedWorkspacesSupported) {
              Column({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.archivebox'))
                  .fontSize(30)
                  .fontColor([PaseoColors.TEXT_SUBTLE])
                Text('当前主机版本暂不支持已归档列表')
                  .fontSize(PaseoType.BODY)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_SECONDARY)
                Text('请升级 PC 端 Paseo Daemon 到最新版本后下拉刷新')
                  .fontSize(PaseoType.CAPTION)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
                  .textAlign(TextAlign.Center)
                  .padding({ left: 28, right: 28 })
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else if (this.getFilteredArchivedWorkspaces().length === 0) {
              Column({ space: 10 }) {
                SymbolGlyph($r('sys.symbol.archivebox'))
                  .fontSize(28)
                  .fontColor([PaseoColors.TEXT_SUBTLE])
                Text(
                  this.searchQuery.trim().length > 0
                    ? '未找到匹配的已归档会话'
                    : (this.connStatus === 'connected' ? '当前暂无已归档会话' : this.getConnectionStatusText())
                )
                  .fontSize(PaseoType.BODY_SM)
                  .fontColor(PaseoColors.TEXT_MUTED)
                if (this.connStatus === 'connected' && this.searchQuery.trim().length === 0) {
                  Button('刷新已归档列表')
                    .height(38)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#FFFFFF')
                    .backgroundColor(PaseoColors.ACCENT_BG)
                    .borderRadius(PaseoRadius.MD)
                    .onClick(() => {
                      this.refreshArchivedWorkspaces(false);
                    })
                }
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else {
              List({ space: 10 }) {
                ForEach(
                  this.getFilteredArchivedWorkspaces(),
                  (item: ArchivedWorkspaceSummary) => {
                    ListItem() {
                      this.archivedWorkspaceCard(item)
                    }
                  },
                  (item: ArchivedWorkspaceSummary) =>
                    `arc_${item.workspaceId}_${item.archivedAt}_${this.isArchivedMultiSelect}_${this.isArchivedSelected(item.workspaceId)}_${this.isArchivedRestoring(item.workspaceId)}`
                )

                if (this.archivedWorkspacesHasMore && this.searchQuery.trim().length === 0) {
                  ListItem() {
                    Row({ space: 8 }) {
                      if (this.isLoadingMoreArchived) {
                        LoadingProgress()
                          .width(16)
                          .height(16)
                          .color(PaseoColors.ACCENT)
                        Text('正在加载更多...')
                          .fontSize(13)
                          .fontColor(PaseoColors.TEXT_MUTED)
                      } else {
                        Text('加载更多已归档会话')
                          .fontSize(13)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(PaseoColors.ACCENT_TEXT)
                      }
                    }
                    .width('100%')
                    .height(42)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(PaseoRadius.MD)
                    .backgroundColor(PaseoColors.BG_CARD)
                    .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
                    .onClick(() => {
                      this.refreshArchivedWorkspaces(true);
                    })
                  }
                }
              }
              .lanes(this.getGridColumns(), 10)
              .width('100%')
              .height('100%')
              .padding({
                left: this.getHorizontalPadding(),
                right: this.getHorizontalPadding()
              })
              .contentEndOffset(this.safeBottom + (this.isArchivedMultiSelect ? 88 : 20))
              .edgeEffect(EdgeEffect.Spring)
            }
          } else if (this.activeTab === 'agy_accounts') {
            AgyAccountsTabPanel({
              payloadVersion: this.agyAccountsPayloadVersion,
              pluginAvailable: this.agyAccountsPluginAvailable,
              isInitialLoading: this.isLoadingAgyAccounts,
              connStatus: this.connStatus,
              connStatusText: this.getConnectionStatusText(),
              searchQuery: this.searchQuery,
              horizontalPadding: this.getHorizontalPadding(),
              safeBottom: this.safeBottom,
              gridColumns: this.getGridColumns(),
              defaultWorkspaceCwd: this.getDefaultWorkspaceCwdForHostTerminal(),
              defaultWorkspaceId: this.getDefaultWorkspaceIdForHostTerminal(),
              externalRefreshSeq: this.agyExternalRefreshSeq,
              onToast: (msg: string) => {
                this.showToast(msg);
              },
              onRefreshFinished: () => {
                this.isRefreshing = false;
              }
            })
          } else {
            if ((this.activeTab === 'attention'
              ? this.getAttentionAgents()
              : (this.activeTab === 'running' ? this.getRunningAgents() : this.getRecentAgents())).length === 0) {
              Column({ space: 10 }) {
                Text(
                  this.activeTab === 'attention'
                    ? '当前没有待审批或出错任务'
                    : (this.activeTab === 'running' ? '当前没有运行中的任务' : '暂无活跃标签')
                )
                  .fontSize(PaseoType.BODY_SM)
                  .fontColor(PaseoColors.TEXT_MUTED)
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
            } else {
              List({ space: 10 }) {
                ForEach(
                  this.activeTab === 'attention'
                    ? this.getAttentionAgents()
                    : (this.activeTab === 'running' ? this.getRunningAgents() : this.getRecentAgents()),
                  (ag: AgentSummary) => {
                    ListItem() {
                      this.agentCard(ag)
                    }
                  },
                  (ag: AgentSummary) => `${ag.id}_${this.getAgentWorkspaceName(ag)}_${this.getAgentBranchLabel(ag)}_${ag.title}_${ag.status}_${ag.pendingPermissions.length}_${ag.requiresAttention}_${ag.attentionReason}_${ag.waitingOn}_${this.isAgentPinned(ag.id)}_${ag.updatedAt}`
                )
              }
              .lanes(this.getGridColumns(), 10)
              .width('100%')
              .height('100%')
              .padding({
                left: this.getHorizontalPadding(),
                right: this.getHorizontalPadding()
              })
              .contentEndOffset(this.safeBottom + 20)
              .edgeEffect(EdgeEffect.Spring)
            }
          }
        }
        .onRefreshing(() => {
          this.triggerRefresh();
        })
        .layoutWeight(1)
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .backgroundColor(PaseoColors.BG_CANVAS)
      .bindSheet($$this.showActiveSheet, this.activeHomeSheetBuilder(), {
        detents: [SheetSize.LARGE],
        preferType: this.breakpoint === 'sm' ? SheetType.BOTTOM : SheetType.CENTER,
        scrollSizeMode: ScrollSizeMode.CONTINUOUS,
        backgroundColor: PaseoColors.BG_SURFACE,
        dragBar: true,
        showClose: false,
        onDisappear: () => {
          this.showActiveSheet = false;
        }
      })

      if (this.archiveUndoWorkspaceId.length > 0 || this.archiveUndoAgentId.length > 0) {
        Row({ space: 10 }) {
          SymbolGlyph(this.archiveUndoWorkspaceId.length > 0 ? $r('sys.symbol.archivebox_fill') : $r('sys.symbol.xmark_circle_fill'))
            .fontSize(18)
            .fontColor([PaseoColors.ACCENT])

          Text(this.archiveUndoWorkspaceId.length > 0
            ? `已归档「${this.archiveUndoTitle}」`
            : `已关闭标签「${this.archiveUndoTitle}」`)
            .fontSize(PaseoType.BODY_SM)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text('撤销')
            .fontSize(PaseoType.BODY_SM)
            .fontWeight(FontWeight.Bold)
            .fontColor(PaseoColors.ACCENT)
            .padding({ left: 10, right: 4, top: 6, bottom: 6 })
            .onClick(() => {
              this.undoLastArchive();
            })
        }
        .width('92%')
        .constraintSize({ maxWidth: 480 })
        .margin({ bottom: this.safeBottom + 12 })
        .padding({ left: 16, right: 14, top: 12, bottom: 12 })
        .borderRadius(PaseoRadius.LG)
        .backgroundColor(PaseoColors.BG_GLASS)
        .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
        .border({ width: 0.5, color: PaseoColors.BORDER_STRONG })
        .shadow({ radius: 22, color: 'rgba(0,0,0,0.48)', offsetY: 6 })
      }
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .hideTitleBar(true)
    .hideToolBar(true)
    .mode(NavigationMode.Stack)
    .navDestination(this.pageMap)

    if (this.activeTab === 'archived' && this.isArchivedMultiSelect && this.pathStack.size() === 0) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(`已选择 ${this.selectedArchivedIds.length} 个会话`)
            .fontSize(PaseoType.BODY_SM)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_PRIMARY)
          Text(this.selectedArchivedIds.length > 0 ? '将还原至工作区并恢复历史标签' : '请点选需要恢复的已归档会话')
            .fontSize(11)
            .fontColor(PaseoColors.TEXT_MUTED)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('取消')
          .height(38)
          .fontSize(13)
          .fontColor(PaseoColors.TEXT_SECONDARY)
          .backgroundColor(PaseoColors.BG_CARD)
          .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
          .borderRadius(PaseoRadius.MD)
          .enabled(!this.isBatchRestoringArchived)
          .onClick(() => {
            this.exitArchivedMultiSelect();
          })

        Button(
          this.isBatchRestoringArchived
            ? '恢复中...'
            : `批量恢复 (${this.selectedArchivedIds.length})`
        )
          .height(38)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(
            this.selectedArchivedIds.length > 0 && !this.isBatchRestoringArchived
              ? PaseoColors.ACCENT_BG
              : PaseoColors.BG_COMPOSER_DISABLED
          )
          .borderRadius(PaseoRadius.MD)
          .enabled(this.selectedArchivedIds.length > 0 && !this.isBatchRestoringArchived)
          .onClick(() => {
            this.restoreSelectedArchivedWorkspaces();
          })
      }
      .width('94%')
      .constraintSize({ maxWidth: 520 })
      .margin({ bottom: this.safeBottom + 12 })
      .padding({ left: 16, right: 14, top: 12, bottom: 12 })
      .borderRadius(PaseoRadius.LG)
      .backgroundColor(PaseoColors.BG_GLASS)
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
      .border({ width: 0.5, color: PaseoColors.BORDER_STRONG })
      .shadow({ radius: 22, color: 'rgba(0,0,0,0.52)', offsetY: 6 })
    }

    // 全应用可拖动贴边会话悬浮球（替代原顶部应用内灵动岛）
    FloatingSessionOrbOverlay({
      agents: this.agents,
      bots: this.bots,
      workspaces: this.workspaces,
      currentViewingAgentId: this.currentViewingAgentId,
      orbEnabled: this.floatingOrbEnabled,
      expanded: $isFloatingOrbExpanded,
      onSelectAgent: (agentId: string, title: string, focusPermission: boolean) => {
        this.navigateFromDynamicIsland(agentId, title, focusPermission);
      },
      onSelectBot: (bot: BotSummary) => {
        this.openBotItem(bot);
      },
      onPersistPosition: (pos: FloatingOrbPosition) => {
        if (this.abilityContext) {
          NativeProfileStore.saveFloatingOrbPosition(this.abilityContext, pos);
        }
      }
    })
      .position({ x: 0, y: 0 })
      .width('100%')
      .height('100%')
      .hitTestBehavior(this.isFloatingOrbExpanded ? HitTestMode.Default : HitTestMode.None)
      .zIndex(950)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_CANVAS)
  }
}
