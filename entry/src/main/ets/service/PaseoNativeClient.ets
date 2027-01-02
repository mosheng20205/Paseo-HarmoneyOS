import { http, webSocket } from '@kit.NetworkKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NoiseNkClientSession } from '../crypto/NoiseNkChannel';
import { decodeBase64, encodeBase64, utf8Decode, utf8Encode, concatBytes } from '../crypto/NoiseCrypto';
import { extractShortChineseSessionTitle, isGenericWorkspaceName } from './SessionTitleExtractor';
import {
  AgentMetricItem,
  AgentModeItem,
  AgentOptionChoiceItem,
  AgentOptionControlItem,
  AgentSlashCommandItem,
  AgentSummary,
  AgentUsageSnapshot,
  AGY_ACCOUNTS_PLUGIN_ID,
  AGY_DEFAULT_REFRESH_INTERVAL_MINUTES,
  AgyAccountItem,
  AgyAccountMutationResult,
  AgyAccountsDisplaySettings,
  AgyAccountsPayload,
  AgyLoginCommandResult,
  AgyQuotaDisplayMode,
  AgyQuotaPoolItem,
  AgyQuotaWindowItem,
  AgyRunningInstanceItem,
  AgySwitchJobStatus,
  AgySwitchStartResult,
  AgySwitchStatus,
  ArchivedWorkspaceAgentItem,
  ArchivedWorkspaceSummary,
  BOT_DELEGATION_ATTACHMENT_TYPE,
  BOT_DELEGATION_LABEL_PREFIX,
  BOT_METADATA_KEY,
  BotDelegationTarget,
  BotSummary,
  DEFAULT_BOT_COLOR,
  DELEGATION_BOT_KEY,
  DELEGATION_SELECTION_KEY,
  DraftOptionEntry,
  getStateBucketPriority,
  NativeHostProfile,
  NativeProfileStore,
  normalizeStateBucket,
  PendingComposerAttachment,
  PermissionActionOption,
  PermissionRequestItem,
  PERSONAL_ASSISTANTS_PLUGIN_ID,
  PlanStepItem,
  ProjectWorkspaceGroup,
  ProviderModelInfo,
  ProviderSnapshotItem,
  SessionIsolationMode,
  SessionStateBucket,
  TEAM_METADATA_KEY,
  ThinkingOptionItem,
  TimelineImageItem,
  TimelineMessageItem,
  UploadedFileRecord,
  WorkspaceFileSuggestion,
  WorkspaceSummary
} from '../model/PaseoModels';
import { NotificationAlertKind, NotificationService } from './NotificationService';
import { DynamicIslandLiveSync, IslandLiveSessionItem } from './LiveViewService';
import { LanTcpWebSocket } from './LanTcpWebSocket';
import {
  detectNetworkRoute,
  NetworkRouteSnapshot,
  shouldSkipLanOnNetwork
} from './NetworkRouteHelper';
import {
  CreationTaskPhase,
  isAgentNotFoundErrorMessage,
  isCreationTaskAgentReady,
  resolveCreationProgressTransition
} from './CreationProgressHelper';

export { CreationTaskPhase } from './CreationProgressHelper';

const DOMAIN = 0x0000;
const TAG = 'PaseoNativeClient';
const APP_VERSION = '0.23.0-ohos-native';
const LAN_DIRECT_TIMEOUT_MS = 2800;
const LAN_AUTO_RACE_TIMEOUT_MS = 1200;
const AUTO_LAN_HEADSTART_MS = 180;
const RELAY_CONNECT_TIMEOUT_MS = 6500;
const LAN_PROBE_TIMEOUT_MS = 750;
const RELAY_PROBE_TIMEOUT_MS = 1800;
const HEARTBEAT_INTERVAL_MS = 10000;
const AUTO_SWITCH_COOLDOWN_MS = 18000;
const CHANNEL_WS_FAIL_BACKOFF_MS = 45000;
const FOREGROUND_PING_THRESHOLD_MS = 1500;
const FOREGROUND_PING_TIMEOUT_MS = 1000;
const NETWORK_LIVENESS_TIMEOUT_MS = 900;
const RPC_TIMEOUT_MS = 25000;
const FILE_UPLOAD_CHUNK_BYTES = 48 * 1024;
const OPCODE_FILE_BEGIN = 0x10;
const OPCODE_FILE_CHUNK = 0x11;
const OPCODE_FILE_END = 0x12;

export type NativeConnectionStatus =
  | 'disconnected'
  | 'connecting'
  | 'handshaking'
  | 'connected'
  | 'error';

export interface NativeConnectionState {
  status: NativeConnectionStatus;
  activeChannel: string; // 'direct' | 'relay' | ''
  endpointLabel: string;
  serverId: string;
  serverVersion: string;
  errorMessage: string;
}

export interface ChannelLatencySnapshot {
  activeMs: number;
  directMs: number;
  relayMs: number;
  probing: boolean;
  updatedAt: number;
}

export interface WorkspaceArchiveResult {
  workspaceId: string;
  archivedAt: string;
  error: string;
  warnings: Array<string>;
  canceled: boolean;
  removedDirectory: boolean;
  directoryLeftBehindReason: string;
}

export interface ProjectRemoveBlockedWorkspace {
  workspaceId: string;
  warnings: Array<string>;
}

export interface ProjectRemoveResult {
  projectId: string;
  accepted: boolean;
  error: string;
  removedWorkspaceIds: Array<string>;
  blocked: Array<ProjectRemoveBlockedWorkspace>;
}

export interface BatchRestoreFailure {
  workspaceId: string;
  error: string;
}

export interface BatchRestoreResult {
  succeededIds: Array<string>;
  failedItems: Array<BatchRestoreFailure>;
}

export interface TimelineFetchResult {
  agent: AgentSummary | null;
  entries: Array<TimelineMessageItem>;
  hasOlder: boolean;
  startCursorEpoch: string;
  startCursorSeq: number;
  epoch: string;
}

export interface TimelineStreamUpdate {
  agentId: string;
  eventType: string;
  item: TimelineMessageItem | null;
  permissionRequest: PermissionRequestItem | null;
  resolvedPermissionId: string;
  errorMessage: string;
  newModeId: string;
  newModes: Array<AgentModeItem>;
  newModelId: string;
  newThinkingOptionId: string;
  hasNewThinkingOption: boolean;
  usage: AgentUsageSnapshot | null;
  metrics: Array<AgentMetricItem>;
  seq: number;
  seqStart: number;
  epoch: string;
  timestamp: string;
  turnId: string;
}

export interface ForkContextResult {
  agentId: string;
  attachmentTitle: string;
  attachmentText: string;
  mimeType: string;
  itemCount: number;
  boundaryMessageId: string;
  boundaryEpoch: string;
  boundarySeq: number;
}

export interface AgentTokenRateCache {
  tokensPerSecond: number;
  exact: boolean;
  updatedAt: number;
}

export interface AgentObservatoryRate {
  rate: number;
  arrival: boolean;
}

export interface PaseoClientListener {
  onConnectionStateChanged?: (state: NativeConnectionState) => void;
  onLatencyChanged?: (latency: ChannelLatencySnapshot) => void;
  onWorkspacesChanged?: (workspaces: Array<WorkspaceSummary>) => void;
  onArchivedWorkspacesChanged?: (
    archived: Array<ArchivedWorkspaceSummary>,
    hasMore: boolean,
    supported: boolean
  ) => void;
  onAgentsChanged?: (agents: Array<AgentSummary>) => void;
  onBotsChanged?: (bots: Array<BotSummary>, pluginAvailable: boolean) => void;
  onAgyAccountsChanged?: (payload: AgyAccountsPayload | null, pluginAvailable: boolean) => void;
  onProvidersChanged?: (providers: Array<ProviderSnapshotItem>) => void;
  onTimelineStream?: (update: TimelineStreamUpdate) => void;
  onPermissionRequested?: (agentId: string, req: PermissionRequestItem) => void;
  onPermissionResolved?: (agentId: string, requestId: string) => void;
  onCreationTaskUpdated?: (task: CreationTaskSnapshot) => void;
}

export interface DaemonReadFileResult {
  bytes: Uint8Array;
  mime: string;
  size: number;
  revision: string;
}

export interface CreateSessionResult {
  workspaceId: string;
  workspaceName: string;
  agentId: string;
}

export class CreationTaskSnapshot {
  taskId: string = '';
  kind: 'workspace' | 'agent' = 'workspace';
  phase: CreationTaskPhase = 'starting';
  statusLabel: string = '正在创建会话...';
  workspaceId: string = '';
  workspaceName: string = '';
  agentId: string = '';
  plannedAgentId: string = '';
  projectId: string = '';
  projectRootPath: string = '';
  isolation: SessionIsolationMode = 'directory';
  provider: string = '';
  modelId: string = '';
  modeId: string = '';
  thinkingOptionId: string = '';
  providerOptionEntries: Array<DraftOptionEntry> = [];
  initialPrompt: string = '';
  title: string = '';
  errorMessage: string = '';
  idempotencyKey: string = '';
  targetWorkspace: WorkspaceSummary | null = null;
  initialAttachments: Array<PendingComposerAttachment> = [];

  public isAgentReady(): boolean {
    return isCreationTaskAgentReady(this.phase, this.agentId);
  }

  public clone(): CreationTaskSnapshot {
    const c = new CreationTaskSnapshot();
    c.taskId = this.taskId;
    c.kind = this.kind;
    c.phase = this.phase;
    c.statusLabel = this.statusLabel;
    c.workspaceId = this.workspaceId;
    c.workspaceName = this.workspaceName;
    c.agentId = this.agentId;
    c.plannedAgentId = this.plannedAgentId;
    c.projectId = this.projectId;
    c.projectRootPath = this.projectRootPath;
    c.isolation = this.isolation;
    c.provider = this.provider;
    c.modelId = this.modelId;
    c.modeId = this.modeId;
    c.thinkingOptionId = this.thinkingOptionId;
    for (let i = 0; i < this.providerOptionEntries.length; i++) {
      c.providerOptionEntries.push(this.providerOptionEntries[i].clone());
    }
    c.initialPrompt = this.initialPrompt;
    c.title = this.title;
    c.errorMessage = this.errorMessage;
    c.idempotencyKey = this.idempotencyKey;
    c.targetWorkspace = this.targetWorkspace;
    for (let i = 0; i < this.initialAttachments.length; i++) {
      c.initialAttachments.push(this.initialAttachments[i]);
    }
    return c;
  }
}

interface PendingRpc {
  requestId: string;
  expectedType: string;
  resolve: (payload: Record<string, Object>) => void;
  reject: (err: Error) => void;
  timerId: number;
}

interface PendingFileRead {
  requestId: string;
  cwd: string;
  path: string;
  maxBytes: number;
  resolve: (result: DaemonReadFileResult) => void;
  reject: (err: Error) => void;
  timerId: number;
}

interface ActiveBinaryFileDownload {
  requestId: string;
  mime: string;
  size: number;
  encoding: string;
  revision: string;
  maxBytes: number;
  chunks: Array<Uint8Array>;
  receivedBytes: number;
}

interface PendingConnectionWaiter {
  resolve: () => void;
  reject: (err: Error) => void;
  timerId: number;
}

class RaceAttempt {
  channel: 'direct' | 'relay';
  endpointLabel: string;
  wsUrl: string;
  lanTcpWs: LanTcpWebSocket | null = null;
  ws: webSocket.WebSocket | null = null;
  noiseSession: NoiseNkClientSession | null = null;
  wsSendChain: Promise<void> = Promise.resolve();
  relayHelloRetryTimer: number = -1;
  connectTimeoutTimer: number = -1;
  startedAt: number = 0;
  helloSentAt: number = 0;
  promoted: boolean = false;
  closed: boolean = false;
  failed: boolean = false;
  errorMessage: string = '';

  constructor(channel: 'direct' | 'relay', endpointLabel: string, wsUrl: string) {
    this.channel = channel;
    this.endpointLabel = endpointLabel;
    this.wsUrl = wsUrl;
    this.startedAt = Date.now();
  }

  public clearTimers(): void {
    if (this.relayHelloRetryTimer >= 0) {
      clearInterval(this.relayHelloRetryTimer);
      this.relayHelloRetryTimer = -1;
    }
    if (this.connectTimeoutTimer >= 0) {
      clearTimeout(this.connectTimeoutTimer);
      this.connectTimeoutTimer = -1;
    }
  }

  public closeTransport(): void {
    this.closed = true;
    this.clearTimers();
    if (this.promoted) {
      return;
    }
    if (this.noiseSession) {
      try {
        this.noiseSession.close();
      } catch (_e) {
        // ignore
      }
      this.noiseSession = null;
    }
    if (this.lanTcpWs) {
      const targetLan = this.lanTcpWs;
      this.lanTcpWs = null;
      try {
        targetLan.close();
      } catch (_e) {
        // ignore
      }
    }
    if (this.ws) {
      const targetWs = this.ws;
      this.ws = null;
      try {
        targetWs.off('open');
        targetWs.off('message');
        targetWs.off('close');
        targetWs.off('error');
        targetWs.close().catch(() => {});
      } catch (_e) {
        // ignore
      }
    }
  }
}

class JsonHelper {
  public static asRecord(val: Object | undefined | null): Record<string, Object> | null {
    if (val !== null && val !== undefined && typeof val === 'object' && !Array.isArray(val)) {
      return val as Record<string, Object>;
    }
    return null;
  }

  public static asArray(val: Object | undefined | null): Array<Object> {
    if (val !== null && val !== undefined && Array.isArray(val)) {
      return val as Array<Object>;
    }
    return [];
  }

  public static str(rec: Record<string, Object> | null, key: string, fallback: string = ''): string {
    if (!rec) {
      return fallback;
    }
    const v = rec[key];
    return typeof v === 'string' ? v : fallback;
  }

  public static num(rec: Record<string, Object> | null, key: string, fallback: number = 0): number {
    if (!rec) {
      return fallback;
    }
    const v = rec[key];
    return typeof v === 'number' ? v : fallback;
  }

  public static bool(rec: Record<string, Object> | null, key: string, fallback: boolean = false): boolean {
    if (!rec) {
      return fallback;
    }
    const v = rec[key];
    return typeof v === 'boolean' ? v : fallback;
  }
}

export class PaseoNativeClient {
  private static instance: PaseoNativeClient | null = null;

  public static getInstance(): PaseoNativeClient {
    if (!PaseoNativeClient.instance) {
      PaseoNativeClient.instance = new PaseoNativeClient();
    }
    return PaseoNativeClient.instance;
  }

  private context: common.UIAbilityContext | null = null;
  private profile: NativeHostProfile | null = null;
  private ws: webSocket.WebSocket | null = null;
  private lanTcpWs: LanTcpWebSocket | null = null;
  private noiseSession: NoiseNkClientSession | null = null;
  private wsSendChain: Promise<void> = Promise.resolve();
  private usingRelay: boolean = false;
  private lastKnownServerId: string = '';
  private connectionWaiters: Array<PendingConnectionWaiter> = [];
  private pendingAutoTitleWorkspaceIds: Set<string> = new Set<string>();
  private autoNamedWorkspaceIds: Set<string> = new Set<string>();
  private inFlightAutoTitles: Map<string, string> = new Map<string, string>();
  private generation: number = 0;
  private seqCounter: number = 1;
  private clientId: string = `ohos_native_${Date.now()}`;

  private connState: NativeConnectionState = {
    status: 'disconnected',
    activeChannel: '',
    endpointLabel: '',
    serverId: '',
    serverVersion: '',
    errorMessage: ''
  };

  private listeners: Set<PaseoClientListener> = new Set<PaseoClientListener>();
  private pendingRpcs: Map<string, PendingRpc> = new Map<string, PendingRpc>();
  private pendingFileReads: Map<string, PendingFileRead> = new Map<string, PendingFileRead>();
  private activeFileDownloads: Map<string, ActiveBinaryFileDownload> = new Map<string, ActiveBinaryFileDownload>();
  private notifiedPermissionIds: Set<string> = new Set<string>();
  private workspacesMap: Map<string, WorkspaceSummary> = new Map<string, WorkspaceSummary>();
  private archivedWorkspaceSnapshots: Map<string, WorkspaceSummary> = new Map<string, WorkspaceSummary>();
  private archivedWorkspacesCache: Array<ArchivedWorkspaceSummary> = [];
  private archivedWorkspacesHasMore: boolean = false;
  private archivedWorkspacesSupported: boolean = true;
  private archivedWorkspacesQuery: string = '';
  private pendingUndoWorkspaceIds: Set<string> = new Set<string>();
  private emptyProjectsMap: Map<string, ProjectWorkspaceGroup> = new Map<string, ProjectWorkspaceGroup>();
  private agentsMap: Map<string, AgentSummary> = new Map<string, AgentSummary>();
  private botsCache: Array<BotSummary> = [];
  private botsPluginAvailable: boolean = true;
  private hasHydratedBotsOnce: boolean = false;
  private runningAgentIds: Set<string> = new Set<string>();
  private lastAgentAlertAt: Map<string, number> = new Map<string, number>();
  private notifiedBotUnreadIds: Set<string> = new Set<string>();
  private agyAccountsCache: AgyAccountsPayload | null = null;
  private agyAccountsPluginAvailable: boolean = true;
  private observatoryRpcAvailable: boolean = true;
  private observatoryRetryAfterMs: number = 0;
  private serverSupportsProviderOptionControls: boolean = false;
  private serverSupportsAgentConfigApply: boolean = false;
  private serverSupportsBackgroundWorkspaces: boolean = false;
  private serverSupportsUnarchiveAgent: boolean = false;
  private botChangeSubId: string = '';
  private botRefreshTimer: number = -1;
  private agentTokenRates: Map<string, AgentTokenRateCache> = new Map<string, AgentTokenRateCache>();
  private providersCache: Array<ProviderSnapshotItem> = [];
  private creationTasks: Map<string, CreationTaskSnapshot> = new Map<string, CreationTaskSnapshot>();
  private creationKeyToTaskId: Map<string, string> = new Map<string, string>();
  private creationReadyWaiters: Map<string, Array<() => void>> = new Map<string, Array<() => void>>();
  private recentlyCreatedAgentAt: Map<string, number> = new Map<string, number>();
  private clearingAttentionIds: Set<string> = new Set<string>();

  private activeSubscribedAgentId: string = '';
  private heartbeatTimer: number = -1;
  private reconnectTimer: number = -1;
  private raceRelayTimer: number = -1;
  private livenessCheckTimer: number = -1;
  private directoryEmitTimer: number = -1;
  private raceAttempts: Array<RaceAttempt> = [];
  private raceHasPendingRelayLaunch: boolean = false;
  private raceWinnerPromoted: boolean = false;
  private connectedNetSignature: string = '';
  private lastKnownNetSignature: string = '';
  private lastNetworkEventAt: number = 0;
  private lastForegroundResumeAt: number = 0;
  private lastWinningChannelByNetSig: Map<string, string> = new Map<string, string>();
  private reconnectAttempt: number = 0;
  private manualDisconnect: boolean = false;
  private lastInboundAt: number = 0;
  private authRejected: boolean = false;
  private activeLatencyMs: number = -1;
  private directLatencyMs: number = -1;
  private relayLatencyMs: number = -1;
  private isProbingLatency: boolean = false;
  private latencyUpdatedAt: number = 0;
  private pendingPingSentAt: number = 0;
  private helloSentAt: number = 0;
  private probeSeq: number = 0;
  private lastAutoSwitchAt: number = 0;
  private lastDirectWsFailAt: number = 0;
  private lastRelayWsFailAt: number = 0;
  private heartbeatTickCount: number = 0;
  private lanSlowerStreak: number = 0;

  public attachContext(ctx: common.UIAbilityContext): void {
    this.context = ctx;
    // 开发测试签名暂不启用系统实况窗：
    // DynamicIslandLiveSync.attachContext(ctx);
  }

  public getContext(): common.UIAbilityContext | null {
    return this.context;
  }

  public addListener(listener: PaseoClientListener): void {
    this.listeners.add(listener);
  }

  public removeListener(listener: PaseoClientListener): void {
    this.listeners.delete(listener);
  }

  public getConnectionState(): NativeConnectionState {
    return {
      status: this.connState.status,
      activeChannel: this.connState.activeChannel,
      endpointLabel: this.connState.endpointLabel,
      serverId: this.connState.serverId,
      serverVersion: this.connState.serverVersion,
      errorMessage: this.connState.errorMessage
    };
  }

  public getChannelLatency(): ChannelLatencySnapshot {
    return {
      activeMs: this.activeLatencyMs,
      directMs: this.directLatencyMs,
      relayMs: this.relayLatencyMs,
      probing: this.isProbingLatency,
      updatedAt: this.latencyUpdatedAt
    };
  }

  public probeAllChannelLatencies(): void {
    const prof = this.profile;
    if (!prof) {
      return;
    }
    if (this.connState.status === 'connected') {
      this.sendPingProbe(true);
    }
    if (this.isProbingLatency) {
      return;
    }
    this.probeInactiveChannels(prof);
  }

  public getActiveProfile(): NativeHostProfile | null {
    return this.profile;
  }

  public getCachedWorkspaces(): Array<WorkspaceSummary> {
    return this.buildSortedWorkspaces();
  }

  public getCachedProjectGroups(): Array<ProjectWorkspaceGroup> {
    return this.buildProjectGroups();
  }

  public getCachedAgents(): Array<AgentSummary> {
    return this.buildSortedAgents();
  }

  public getCachedProviders(): Array<ProviderSnapshotItem> {
    return this.providersCache;
  }

  public getCachedAgentById(agentId: string): AgentSummary | null {
    return this.agentsMap.get(agentId) ?? null;
  }

  public getCachedTokenRate(agentId: string): AgentTokenRateCache | null {
    return this.agentTokenRates.get(agentId) ?? null;
  }

  public setCachedTokenRate(agentId: string, tokensPerSecond: number, exact: boolean): void {
    if (agentId.length === 0 || tokensPerSecond <= 0) {
      return;
    }
    this.agentTokenRates.set(agentId, {
      tokensPerSecond: tokensPerSecond,
      exact: exact,
      updatedAt: Date.now()
    });
  }

  /**
   * 可选调用 agent-observatory 插件的 observatory.tokens.live RPC 获取当前会话最近 2 分钟的平均输出速率（tok/s）。
   * arrival=true 表示该来源按整轮记录统计（到达速率，如 dsh/gemini/grok），同样返回供界面标注。
   * 若主机未安装该插件或当前会话未进入速率榜则返回 null。
   */
  public async fetchAgentObservatoryLiveRate(agentId: string): Promise<AgentObservatoryRate | null> {
    if (agentId.length === 0 || this.connState.status !== 'connected') {
      return null;
    }
    if (!this.observatoryRpcAvailable || Date.now() < this.observatoryRetryAfterMs) {
      return null;
    }
    try {
      const reqId = this.nextRequestId('obsv');
      const inputObj: Record<string, Object> = {
        'windowMinutes': 30,
        'utcOffsetMinutes': -new Date().getTimezoneOffset(),
        'detail': 'agents'
      };
      const reqObj: Record<string, Object> = {
        'type': 'plugin.rpc.invoke.request',
        'requestId': reqId,
        'pluginId': 'agent-observatory',
        'method': 'observatory.tokens.live',
        'input': inputObj
      };
      const payload = await this.sendRpc(reqId, 'plugin.rpc.invoke.response', reqObj, 6000);
      const payloadErr = JsonHelper.str(payload, 'error');
      if (payloadErr.length > 0) {
        this.handleObservatoryRpcError(payloadErr);
        return null;
      }
      const outputRec = JsonHelper.asRecord(payload['output']);
      if (!outputRec) {
        return null;
      }
      const outErr = JsonHelper.str(outputRec, 'error');
      if (outErr.length > 0) {
        this.handleObservatoryRpcError(outErr);
        return null;
      }
      this.observatoryRetryAfterMs = 0;
      const agentsArr = JsonHelper.asArray(outputRec['agents']);
      for (let i = 0; i < agentsArr.length; i++) {
        const aRec = JsonHelper.asRecord(agentsArr[i]);
        if (!aRec) {
          continue;
        }
        const aId = JsonHelper.str(aRec, 'agentId');
        if (aId.length > 0 && aId === agentId) {
          const isArrival = JsonHelper.bool(aRec, 'arrival', false);
          const rate = JsonHelper.num(aRec, 'outputPerSec', 0);
          if (rate > 0 && isFinite(rate)) {
            this.setCachedTokenRate(agentId, rate, !isArrival);
            return { rate: rate, arrival: isArrival } as AgentObservatoryRate;
          }
          break;
        }
      }
      return null;
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      this.handleObservatoryRpcError(msg);
      return null;
    }
  }

  private handleObservatoryRpcError(msg: string): void {
    if (
      msg.indexOf('not available') >= 0 ||
      msg.indexOf('not installed') >= 0 ||
      msg.indexOf('does not contribute') >= 0 ||
      msg.indexOf('disabled') >= 0 ||
      msg.indexOf('not found') >= 0 ||
      msg.indexOf('UNKNOWN_PLUGIN') >= 0 ||
      msg.indexOf('PLUGIN_NOT_FOUND') >= 0
    ) {
      // 插件未安装/未启用/无此 RPC：当前连接内永久禁用，避免每几秒刷 rpc_error
      this.observatoryRpcAvailable = false;
      return;
    }
    this.observatoryRetryAfterMs = Date.now() + 60000;
  }

  public getCachedWorkspaceById(workspaceId: string): WorkspaceSummary | null {
    if (workspaceId.length === 0) {
      return null;
    }
    return this.workspacesMap.get(workspaceId) ?? null;
  }

  public isWorkspacePendingUndo(workspaceId: string): boolean {
    return workspaceId.length > 0 && this.pendingUndoWorkspaceIds.has(workspaceId);
  }

  public getPrimaryAgentForWorkspace(workspaceId: string): AgentSummary | null {
    if (workspaceId.length === 0) {
      return null;
    }
    const ags: Array<AgentSummary> = [];
    this.agentsMap.forEach((ag: AgentSummary) => {
      if (ag.workspaceId === workspaceId && ag.archivedAt.length === 0 && !ag.background) {
        ags.push(ag);
      }
    });
    if (ags.length === 0) {
      return null;
    }
    ags.sort((a: AgentSummary, b: AgentSummary) => {
      if (a.providerUnavailable !== b.providerUnavailable) {
        return a.providerUnavailable ? 1 : -1;
      }
      const pa = getStateBucketPriority(a.deriveStateBucket());
      const pb = getStateBucketPriority(b.deriveStateBucket());
      if (pa !== pb) {
        return pa - pb;
      }
      const closedA = a.status === 'closed' ? 1 : 0;
      const closedB = b.status === 'closed' ? 1 : 0;
      if (closedA !== closedB) {
        return closedA - closedB;
      }
      return (Date.parse(b.updatedAt || b.createdAt) || 0) - (Date.parse(a.updatedAt || a.createdAt) || 0);
    });
    return ags[0];
  }

  public findBotForAgent(agent: AgentSummary | null): BotSummary | null {
    if (!agent) {
      return null;
    }
    const ownerBotId = agent.getOwnerBotId();
    for (let i = 0; i < this.botsCache.length; i++) {
      const bot = this.botsCache[i];
      if (bot.isArchived()) {
        continue;
      }
      if (!bot.isTeam && ownerBotId.length > 0 && bot.id === ownerBotId) {
        return bot;
      }
      if (bot.isTeam && agent.teamId.length > 0 && bot.id === agent.teamId) {
        return bot;
      }
      if (agent.id.length > 0 && (bot.agentId === agent.id || bot.unreadAgentId === agent.id)) {
        return bot;
      }
    }
    return null;
  }

  public findBotByAgentId(agentId: string): BotSummary | null {
    if (agentId.length === 0) {
      return null;
    }
    const cached = this.agentsMap.get(agentId) ?? null;
    if (cached) {
      const matched = this.findBotForAgent(cached);
      if (matched) {
        return matched;
      }
    }
    for (let i = 0; i < this.botsCache.length; i++) {
      const bot = this.botsCache[i];
      if (!bot.isArchived() && (bot.agentId === agentId || bot.unreadAgentId === agentId)) {
        return bot;
      }
    }
    return null;
  }

  public markBotViewedForAgent(agentId: string): void {
    if (agentId.trim().length === 0 || this.connState.status !== 'connected') {
      return;
    }
    const bot = this.findBotByAgentId(agentId);
    if (!bot || !bot.hasUnread()) {
      return;
    }
    const unreadId = bot.unreadId;
    this.notifiedBotUnreadIds.add(unreadId);
    bot.unreadId = '';
    bot.unreadFailed = false;
    bot.unreadPermission = false;
    bot.unreadAgentId = '';
    this.emitBotsChanged();

    if (bot.isTeam) {
      const readInput: Record<string, Object> = {
        'op': 'read',
        'main': agentId,
        'id': unreadId
      };
      if (bot.hostId.length > 0 && bot.hostId !== this.connState.serverId) {
        readInput['hostId'] = bot.hostId;
      }
      this.invokePluginRpc(PERSONAL_ASSISTANTS_PLUGIN_ID, 'teams', readInput, 6000)
        .then(() => {
          this.scheduleBotsRefresh();
        })
        .catch(() => {});
      return;
    }

    const viewedInput: Record<string, Object> = {
      'op': 'viewed',
      'id': bot.id,
      'agentId': agentId,
      'resultId': unreadId
    };
    if (bot.hostId.length > 0 && bot.hostId !== this.connState.serverId) {
      viewedInput['hostId'] = bot.hostId;
    }
    this.invokePluginRpc(PERSONAL_ASSISTANTS_PLUGIN_ID, 'assistants', viewedInput, 6000)
      .then(() => {
        this.scheduleBotsRefresh();
      })
      .catch(() => {});
  }

  public async stopTeamSession(mainAgentId: string, hostId: string = ''): Promise<void> {
    if (mainAgentId.trim().length === 0) {
      return;
    }
    const stopInput: Record<string, Object> = {
      'op': 'stop',
      'main': mainAgentId
    };
    if (hostId.length > 0 && hostId !== this.connState.serverId) {
      stopInput['hostId'] = hostId;
    }
    await this.invokePluginRpc(PERSONAL_ASSISTANTS_PLUGIN_ID, 'teams', stopInput, 10000);
    this.scheduleBotsRefresh();
  }

  public getAgentSessionDisplayName(agent: AgentSummary | null): string {
    if (!agent) {
      return 'Paseo 会话';
    }
    const bot = this.findBotForAgent(agent);
    if (bot && bot.name.trim().length > 0) {
      return bot.name.trim();
    }
    if (agent.workspaceId.length > 0) {
      const ws = this.workspacesMap.get(agent.workspaceId);
      if (ws) {
        const wsName = ws.getDisplayName().trim();
        if (wsName.length > 0) {
          return wsName;
        }
      }
    }
    return agent.getDisplayTitle();
  }

  public getAgentsForWorkspace(workspaceId: string): Array<AgentSummary> {
    const out: Array<AgentSummary> = [];
    if (workspaceId.length === 0) {
      return out;
    }
    this.agentsMap.forEach((ag: AgentSummary) => {
      if (ag.workspaceId === workspaceId && ag.archivedAt.length === 0 && !ag.background) {
        out.push(ag);
      }
    });
    // 按创建时间升序排列，保证会话内多标签页位置稳定（新建标签出现在右侧）
    out.sort((a: AgentSummary, b: AgentSummary) => {
      const ta = Date.parse(a.createdAt || a.updatedAt) || 0;
      const tb = Date.parse(b.createdAt || b.updatedAt) || 0;
      if (ta !== tb) {
        return ta - tb;
      }
      return a.id.localeCompare(b.id);
    });
    return out;
  }

  public preconnectFromAbility(ctx: common.UIAbilityContext): void {
    this.attachContext(ctx);
    try {
      const profiles = NativeProfileStore.loadProfiles(ctx);
      const activeId = NativeProfileStore.loadActiveProfileId(ctx);
      let active: NativeHostProfile | null = null;
      for (let i = 0; i < profiles.length; i++) {
        if (profiles[i].id === activeId) {
          active = profiles[i];
          break;
        }
      }
      if (!active && profiles.length > 0) {
        active = profiles[0];
      }
      if (active) {
        hilog.info(DOMAIN, TAG, 'Cold-start preconnect triggered for profile: %{public}s', active.name);
        this.ensureConnected(active);
      }
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      hilog.warn(DOMAIN, TAG, 'preconnectFromAbility warning: %{public}s', msg);
    }
  }

  public ensureConnected(profile: NativeHostProfile): void {
    if (
      !this.manualDisconnect &&
      this.profile !== null &&
      this.isSameConnectionTarget(this.profile, profile) &&
      (
        this.connState.status === 'connected' ||
        this.connState.status === 'connecting' ||
        this.connState.status === 'handshaking'
      )
    ) {
      return;
    }
    this.connect(profile);
  }

  private isSameConnectionTarget(a: NativeHostProfile, b: NativeHostProfile): boolean {
    return (
      a.id === b.id &&
      a.lanEndpoint === b.lanEndpoint &&
      a.lanUseTls === b.lanUseTls &&
      a.relayEndpoint === b.relayEndpoint &&
      a.relayUseTls === b.relayUseTls &&
      a.serverId === b.serverId &&
      a.daemonPublicKeyB64 === b.daemonPublicKeyB64 &&
      a.password === b.password &&
      a.preferChannel === b.preferChannel
    );
  }

  public connect(profile: NativeHostProfile): void {
    const sameProfile = this.profile !== null && this.profile.id === profile.id;
    this.profile = profile.clone();
    this.manualDisconnect = false;
    this.authRejected = false;
    this.reconnectAttempt = 0;
    this.pendingPingSentAt = 0;
    this.helloSentAt = 0;
    this.probeSeq += 1;
    this.activeLatencyMs = -1;
    if (!sameProfile) {
      this.lastKnownServerId = profile.serverId.trim();
      this.directLatencyMs = -1;
      this.relayLatencyMs = -1;
      this.latencyUpdatedAt = 0;
      this.lastAutoSwitchAt = 0;
      this.lastDirectWsFailAt = 0;
      this.lastRelayWsFailAt = 0;
      this.lastWinningChannelByNetSig.clear();
      this.botsCache = [];
      this.botsPluginAvailable = true;
      this.hasHydratedBotsOnce = false;
      this.runningAgentIds.clear();
      this.lastAgentAlertAt.clear();
      this.notifiedBotUnreadIds.clear();
      this.emitBotsChanged();
      this.agyAccountsCache = null;
      this.agyAccountsPluginAvailable = true;
      this.emitAgyAccountsChanged();
      this.archivedWorkspacesCache = [];
      this.archivedWorkspacesHasMore = false;
      this.archivedWorkspacesSupported = true;
      this.archivedWorkspacesQuery = '';
      this.emitArchivedWorkspacesChanged();
      this.workspacesMap.clear();
      this.agentsMap.clear();
      this.emptyProjectsMap.clear();
      this.archivedWorkspaceSnapshots.clear();
      this.pendingUndoWorkspaceIds.clear();
      this.pendingAutoTitleWorkspaceIds.clear();
      this.autoNamedWorkspaceIds.clear();
      this.inFlightAutoTitles.clear();
      this.emitAllDirectoryChanged();
    }
    this.botChangeSubId = '';
    this.observatoryRpcAvailable = true;
    this.observatoryRetryAfterMs = 0;
    this.serverSupportsProviderOptionControls = false;
    this.serverSupportsAgentConfigApply = false;
    this.serverSupportsBackgroundWorkspaces = false;
    this.serverSupportsUnarchiveAgent = false;
    this.isProbingLatency = false;
    this.emitLatencyChanged();
    this.clearReconnectTimer();

    this.startConnectionAttempt();
  }

  public disconnect(): void {
    this.manualDisconnect = true;
    this.pendingPingSentAt = 0;
    this.helloSentAt = 0;
    this.probeSeq += 1;
    this.activeLatencyMs = -1;
    this.isProbingLatency = false;
    this.emitLatencyChanged();
    this.clearAllTimers();
    this.closeAllRaceAttempts();
    this.closeCurrentSocket();
    this.rejectAllPendingRpcs('连接已断开');
    this.rejectAllConnectionWaiters('连接已断开');
    this.updateState('disconnected', '', '', '', '', '');
  }

  public getStableServerId(): string {
    if (this.connState.serverId.trim().length > 0) {
      return this.connState.serverId.trim();
    }
    if (this.lastKnownServerId.trim().length > 0) {
      return this.lastKnownServerId.trim();
    }
    if (this.profile && this.profile.serverId.trim().length > 0) {
      return this.profile.serverId.trim();
    }
    return 'local';
  }

  public waitForConnection(timeoutMs: number = 12000): Promise<void> {
    if (this.connState.status === 'connected') {
      return Promise.resolve();
    }
    if (this.manualDisconnect || this.authRejected || !this.profile) {
      return Promise.reject(new Error('尚未连接到 Paseo 主机'));
    }
    const safeTimeout = timeoutMs > 0 ? timeoutMs : 12000;
    return new Promise<void>((resolve, reject) => {
      const waiter: PendingConnectionWaiter = {
        resolve: resolve,
        reject: reject,
        timerId: -1
      };
      waiter.timerId = setTimeout(() => {
        const idx = this.connectionWaiters.indexOf(waiter);
        if (idx >= 0) {
          this.connectionWaiters.splice(idx, 1);
        }
        reject(new Error('等待中继重连超时'));
      }, safeTimeout);
      this.connectionWaiters.push(waiter);
    });
  }

  private resolveAllConnectionWaiters(): void {
    if (this.connectionWaiters.length === 0) {
      return;
    }
    const list = this.connectionWaiters;
    this.connectionWaiters = [];
    for (let i = 0; i < list.length; i++) {
      clearTimeout(list[i].timerId);
      list[i].resolve();
    }
  }

  private rejectAllConnectionWaiters(reason: string): void {
    if (this.connectionWaiters.length === 0) {
      return;
    }
    const list = this.connectionWaiters;
    this.connectionWaiters = [];
    const err = new Error(reason);
    for (let i = 0; i < list.length; i++) {
      clearTimeout(list[i].timerId);
      list[i].reject(err);
    }
  }

  public switchChannel(mode: 'direct' | 'relay' | 'auto'): void {
    if (!this.profile) {
      return;
    }
    this.profile.preferChannel = mode;
    this.lastDirectWsFailAt = 0;
    this.lastRelayWsFailAt = 0;
    this.connect(this.profile);
  }

  public handleForegroundResume(bgDurationMs: number): void {
    if (this.manualDisconnect || !this.profile) {
      return;
    }
    const now = Date.now();
    if (now - this.lastForegroundResumeAt < 400) {
      return;
    }
    this.lastForegroundResumeAt = now;

    const netSnap = detectNetworkRoute();
    const netChanged = netSnap.netId > 0 &&
      this.connectedNetSignature.length > 0 &&
      netSnap.signature !== this.connectedNetSignature;

    if (this.connState.status !== 'connected') {
      if (this.connState.status === 'connecting' || this.connState.status === 'handshaking') {
        if (netChanged) {
          hilog.info(DOMAIN, TAG, 'Foreground resume detected net change during connecting -> restarting');
          this.handleNetworkChanged(netSnap);
        }
        return;
      }
      this.startConnectionAttempt();
      return;
    }

    if (netChanged) {
      hilog.info(
        DOMAIN,
        TAG,
        'Foreground resume detected network change (%{public}s -> %{public}s)',
        this.connectedNetSignature,
        netSnap.signature
      );
      this.handleNetworkChanged(netSnap);
      return;
    }

    if (bgDurationMs >= FOREGROUND_PING_THRESHOLD_MS) {
      this.scheduleLivenessCheck(FOREGROUND_PING_TIMEOUT_MS, 'Foreground ping probe timed out');
    }
  }

  public handleNetworkChanged(explicitSnap?: NetworkRouteSnapshot): void {
    if (this.manualDisconnect || !this.profile) {
      return;
    }
    const netSnap = explicitSnap ? explicitSnap : detectNetworkRoute();
    const now = Date.now();
    if (netSnap.signature === this.lastKnownNetSignature && (now - this.lastNetworkEventAt) < 350) {
      return;
    }
    const signatureChanged = netSnap.signature !== this.lastKnownNetSignature;
    this.lastKnownNetSignature = netSnap.signature;
    this.lastNetworkEventAt = now;

    if (signatureChanged) {
      // 网络发生实质切换，清零之前网络的失败退避，让新网络立即进入最佳通道
      this.lastDirectWsFailAt = 0;
      this.lastRelayWsFailAt = 0;
    }

    const lanEndpoint = this.profile.lanEndpoint.trim();
    const hasRelay = this.hasRelayConfig(this.profile);
    const skipLan = shouldSkipLanOnNetwork(lanEndpoint, netSnap);

    hilog.info(
      DOMAIN,
      TAG,
      'Network changed (sig=%{public}s, status=%{public}s, usingRelay=%{public}s, skipLan=%{public}s)',
      netSnap.signature,
      this.connState.status,
      String(this.usingRelay),
      String(skipLan)
    );

    if (netSnap.netId === 0) {
      // Wi-Fi 断开与蜂窝接管之间常存在数百毫秒的无默认网络空窗（sig=0:unknown），
      // 不在空窗期盲目发起注定失败的局域网竞速，等待紧随其后的 netAvailable（127:cell）立即建连。
      if (this.connState.status === 'connected' && !this.usingRelay) {
        this.scheduleLivenessCheck(NETWORK_LIVENESS_TIMEOUT_MS, 'LAN lost default route');
      }
      return;
    }

    if (this.connState.status !== 'connected') {
      this.startConnectionAttempt();
      return;
    }

    // 场景 1：当前在局域网直连，切换到纯蜂窝（5G） -> 0ms 立即直切中继，不等旧 socket 超时
    if (!this.usingRelay) {
      if (skipLan && hasRelay && this.profile.preferChannel === 'auto') {
        hilog.info(DOMAIN, TAG, 'Switched Wi-Fi -> Cellular while on LAN; switching to Relay immediately');
        this.directLatencyMs = -2;
        this.latencyUpdatedAt = now;
        this.emitLatencyChanged();
        this.startConnectionAttempt('relay');
        return;
      }
      // Wi-Fi 间切换：快速探活，不通则立即走 Happy Eyeballs 重连
      this.scheduleLivenessCheck(NETWORK_LIVENESS_TIMEOUT_MS, 'LAN liveness check failed after network change');
      return;
    }

    // 场景 2：当前在中继连接，切回 Wi-Fi / 有线 / VPN（自动模式）
    // 保持现有中继不断开的同时，立即并行做 750ms LAN TCP 快速探测 + 中继 900ms 探活：
    // - 回到家 Wi-Fi：LAN 15~40ms 探测成功 -> 立刻无缝切回局域网
    // - 外部 Wi-Fi 且原中继连接存活：零断流继续使用中继
    // - 外部 Wi-Fi 且底层路由变化导致原中继断流：900ms 内触发重连
    if (this.profile.preferChannel === 'auto' && !skipLan && lanEndpoint.length > 0) {
      this.connectedNetSignature = netSnap.signature;
      this.scheduleLivenessCheck(NETWORK_LIVENESS_TIMEOUT_MS, 'Relay liveness check failed after network change');
      this.probeInactiveChannels(this.profile);
      return;
    }

    // 场景 3：在中继下蜂窝基站/网络句柄变化 -> 快速探活，无损则保持
    this.connectedNetSignature = netSnap.signature;
    this.scheduleLivenessCheck(NETWORK_LIVENESS_TIMEOUT_MS, 'Relay liveness check failed after network change');
  }

  private scheduleLivenessCheck(timeoutMs: number, reason: string): void {
    this.clearLivenessCheckTimer();
    const probeAt = Date.now();
    this.sendPingProbe(true);
    this.livenessCheckTimer = setTimeout(() => {
      this.livenessCheckTimer = -1;
      if (
        !this.manualDisconnect &&
        this.connState.status === 'connected' &&
        this.lastInboundAt < probeAt &&
        this.profile
      ) {
        hilog.warn(DOMAIN, TAG, '%{public}s, reconnecting...', reason);
        this.startConnectionAttempt();
      }
    }, timeoutMs);
  }

  private hasRelayConfig(profile: NativeHostProfile): boolean {
    return (
      profile.relayEndpoint.trim().length > 0 &&
      profile.serverId.trim().length > 0 &&
      profile.daemonPublicKeyB64.trim().length > 0
    );
  }

  private startConnectionAttempt(forceChannel?: 'direct' | 'relay'): void {
    if (!this.profile) {
      return;
    }
    this.clearAllTimers();
    this.closeAllRaceAttempts();
    this.closeCurrentSocket();
    if (this.pendingRpcs.size > 0 || this.pendingFileReads.size > 0) {
      this.rejectAllPendingRpcs('正在切换通道');
    }
    this.generation += 1;
    const myGen = this.generation;
    this.raceWinnerPromoted = false;
    this.raceHasPendingRelayLaunch = false;

    const netSnap = detectNetworkRoute();
    this.lastKnownNetSignature = netSnap.signature;

    const lanEndpoint = this.profile.lanEndpoint.trim();
    const hasLan = lanEndpoint.length > 0;
    const hasRelay = this.hasRelayConfig(this.profile);
    const skipLanOnNet = shouldSkipLanOnNetwork(lanEndpoint, netSnap);
    const effectiveMode = forceChannel ? forceChannel : this.profile.preferChannel;

    if (effectiveMode === 'relay') {
      if (!hasRelay) {
        this.updateState('error', 'relay', '', '', '', '未配置自建中继地址或 Daemon 公钥');
        return;
      }
      this.launchRaceAttempt(myGen, 'relay', RELAY_CONNECT_TIMEOUT_MS, true);
      return;
    }

    if (effectiveMode === 'direct') {
      if (!hasLan) {
        this.updateState('error', 'direct', '', '', '', '未配置直连地址');
        return;
      }
      this.launchRaceAttempt(myGen, 'direct', LAN_DIRECT_TIMEOUT_MS, true);
      return;
    }

    // auto 模式：智能网络感知 + Happy Eyeballs 并行竞速
    if (!hasLan && !hasRelay) {
      this.updateState('error', 'direct', '', '', '', '未配置局域网或自建中继地址');
      return;
    }
    if (!hasRelay) {
      this.launchRaceAttempt(myGen, 'direct', LAN_DIRECT_TIMEOUT_MS, true);
      return;
    }
    if (!hasLan || skipLanOnNet) {
      if (hasLan && skipLanOnNet) {
        hilog.info(
          DOMAIN,
          TAG,
          'Cellular-only route (%{public}s): skipping private LAN %{public}s -> direct Relay 0ms',
          netSnap.signature,
          lanEndpoint
        );
        this.directLatencyMs = -2;
        this.latencyUpdatedAt = Date.now();
        this.emitLatencyChanged();
      }
      this.launchRaceAttempt(myGen, 'relay', RELAY_CONNECT_TIMEOUT_MS, true);
      return;
    }

    // Wi-Fi / 以太网 / VPN / 未知网络，且同时配置了局域网与中继
    const cachedWinner = this.lastWinningChannelByNetSig.get(netSnap.signature) ?? '';
    const lanInBackoff = this.lastDirectWsFailAt > 0 &&
      (Date.now() - this.lastDirectWsFailAt) < CHANNEL_WS_FAIL_BACKOFF_MS;

    if (cachedWinner === 'relay' || lanInBackoff) {
      // 该 Wi-Fi 已知外部网络或局域网刚失败：0ms 同时并行拉起中继 + 局域网竞速，谁先握手成功用谁
      hilog.info(
        DOMAIN,
        TAG,
        'Auto simultaneous race (net=%{public}s, cachedWinner=%{public}s, lanInBackoff=%{public}s)',
        netSnap.signature,
        cachedWinner,
        String(lanInBackoff)
      );
      this.launchRaceAttempt(myGen, 'relay', RELAY_CONNECT_TIMEOUT_MS, true);
      this.launchRaceAttempt(myGen, 'direct', LAN_AUTO_RACE_TIMEOUT_MS, false);
      return;
    }

    // 默认 Wi-Fi Happy Eyeballs：
    // t=0ms 立即发起局域网连接（家中局域网通常 15~60ms 内完成 server_info，不会惊动中继）；
    // 若 180ms 内未完成（或局域网提前报错），立即并行拉起自建中继竞速！
    hilog.info(
      DOMAIN,
      TAG,
      'Auto Happy-Eyeballs race (net=%{public}s, headstart=%{public}dms)',
      netSnap.signature,
      AUTO_LAN_HEADSTART_MS
    );
    this.launchRaceAttempt(myGen, 'direct', LAN_AUTO_RACE_TIMEOUT_MS, true);
    this.raceHasPendingRelayLaunch = true;
    this.raceRelayTimer = setTimeout(() => {
      this.raceRelayTimer = -1;
      if (this.generation !== myGen || this.raceWinnerPromoted || this.manualDisconnect || !this.profile) {
        return;
      }
      this.raceHasPendingRelayLaunch = false;
      hilog.info(
        DOMAIN,
        TAG,
        'LAN did not finish within %{public}dms; starting Relay in parallel (gen=%{public}d)',
        AUTO_LAN_HEADSTART_MS,
        myGen
      );
      this.launchRaceAttempt(myGen, 'relay', RELAY_CONNECT_TIMEOUT_MS, false);
    }, AUTO_LAN_HEADSTART_MS);
  }

  private launchRaceAttempt(
    myGen: number,
    channel: 'direct' | 'relay',
    timeoutMs: number,
    updateUiState: boolean
  ): void {
    if (!this.profile || this.generation !== myGen || this.raceWinnerPromoted) {
      return;
    }
    const useRelay = channel === 'relay';
    let wsUrl = '';
    let endpointLabel = '';
    let noise: NoiseNkClientSession | null = null;

    if (useRelay) {
      if (!this.hasRelayConfig(this.profile)) {
        return;
      }
      const scheme = this.profile.relayUseTls ? 'wss' : 'ws';
      const sid = encodeURIComponent(this.profile.serverId.trim());
      wsUrl = `${scheme}://${this.profile.relayEndpoint.trim()}/ws?serverId=${sid}&role=client&v=2`;
      endpointLabel = this.profile.relayEndpoint.trim();
      try {
        noise = new NoiseNkClientSession(this.profile.daemonPublicKeyB64);
      } catch (e) {
        const msg = e instanceof Error ? e.message : 'E2EE 公钥初始化失败';
        const failedAttempt = new RaceAttempt('relay', endpointLabel, wsUrl);
        this.raceAttempts.push(failedAttempt);
        this.handleRaceAttemptFailure(myGen, failedAttempt, msg);
        return;
      }
    } else {
      const lanEp = this.profile.lanEndpoint.trim();
      if (lanEp.length === 0) {
        return;
      }
      const scheme = this.profile.lanUseTls ? 'wss' : 'ws';
      wsUrl = `${scheme}://${lanEp}/ws`;
      endpointLabel = lanEp;
    }

    const attempt = new RaceAttempt(channel, endpointLabel, wsUrl);
    attempt.noiseSession = noise;
    this.raceAttempts.push(attempt);

    if (updateUiState) {
      this.usingRelay = useRelay;
      this.updateState('connecting', channel, endpointLabel, '', '', '');
    }
    hilog.info(DOMAIN, TAG, 'Launching attempt (gen=%{public}d, ch=%{public}s, timeout=%{public}dms): %{public}s',
      myGen, channel, timeoutMs, wsUrl);

    attempt.connectTimeoutTimer = setTimeout(() => {
      attempt.connectTimeoutTimer = -1;
      if (this.generation !== myGen || attempt.promoted || attempt.closed || this.raceWinnerPromoted) {
        return;
      }
      const timeoutMsg = useRelay
        ? `自建中继连接超时 (${timeoutMs}ms)`
        : `局域网直连超时 (${timeoutMs}ms)`;
      this.handleRaceAttemptFailure(myGen, attempt, timeoutMsg);
    }, timeoutMs);

    if (!useRelay && !this.profile.lanUseTls) {
      const lanWs = new LanTcpWebSocket({
        onOpen: () => {
          if (this.generation !== myGen || attempt.closed) {
            return;
          }
          this.lastInboundAt = Date.now();
          if (!this.raceWinnerPromoted && this.connState.status === 'connecting') {
            this.updateState('handshaking', 'direct', endpointLabel, '', '', '');
          }
          this.sendAttemptDaemonHello(attempt);
        },
        onMessage: (value: string | ArrayBuffer) => {
          if (this.generation !== myGen) {
            return;
          }
          this.lastInboundAt = Date.now();
          if (attempt.promoted) {
            this.handleRawInbound(myGen, value);
          } else if (!attempt.closed && !this.raceWinnerPromoted) {
            this.handleRaceAttemptInbound(myGen, attempt, value);
          }
        },
        onClose: (code: number, reason: string) => {
          if (this.generation !== myGen) {
            return;
          }
          const msg = reason.length > 0 ? reason : `连接已关闭 (${code})`;
          if (attempt.promoted) {
            this.handleSocketFailure(myGen, msg);
          } else if (!attempt.closed) {
            this.handleRaceAttemptFailure(myGen, attempt, msg);
          }
        },
        onError: (code: number, message: string) => {
          if (this.generation !== myGen) {
            return;
          }
          const msg = message.length > 0
            ? message
            : `局域网直连失败 (${code})，请检查同局域网或防火墙放行 6767`;
          if (attempt.promoted) {
            hilog.warn(DOMAIN, TAG, 'Active LAN TCP WS error (gen=%{public}d, code=%{public}d): %{public}s', myGen, code, msg);
            this.handleSocketFailure(myGen, msg);
          } else if (!attempt.closed) {
            hilog.info(DOMAIN, TAG, 'Race LAN TCP WS failed (gen=%{public}d, code=%{public}d): %{public}s', myGen, code, msg);
            this.handleRaceAttemptFailure(myGen, attempt, msg);
          }
        }
      });
      attempt.lanTcpWs = lanWs;
      lanWs.connect(endpointLabel, '/ws', timeoutMs);
      return;
    }

    const sock = webSocket.createWebSocket();
    attempt.ws = sock;

    sock.on('open', (err: BusinessError, _value: Object) => {
      if (this.generation !== myGen || attempt.closed) {
        return;
      }
      if (err) {
        this.handleRaceAttemptFailure(myGen, attempt, err.message);
        return;
      }
      this.lastInboundAt = Date.now();
      if (!this.raceWinnerPromoted && this.connState.status === 'connecting') {
        this.updateState('handshaking', channel, endpointLabel, '', '', '');
      }
      if (useRelay) {
        this.startAttemptRelayNoiseHandshake(myGen, attempt);
      } else {
        this.sendAttemptDaemonHello(attempt);
      }
    });

    sock.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
      if (this.generation !== myGen || err) {
        return;
      }
      this.lastInboundAt = Date.now();
      if (attempt.promoted) {
        this.handleRawInbound(myGen, value);
      } else if (!attempt.closed && !this.raceWinnerPromoted) {
        this.handleRaceAttemptInbound(myGen, attempt, value);
      }
    });

    sock.on('close', (err: BusinessError, closeResult: webSocket.CloseResult) => {
      if (this.generation !== myGen) {
        return;
      }
      const code = closeResult ? closeResult.code : 0;
      const reason = closeResult && closeResult.reason ? closeResult.reason : (err ? err.message : '');
      const msg = reason.length > 0 ? reason : `连接已关闭 (${code})`;
      if (attempt.promoted) {
        this.handleSocketFailure(myGen, msg);
      } else if (!attempt.closed) {
        this.handleRaceAttemptFailure(myGen, attempt, msg);
      }
    });

    sock.on('error', (err: BusinessError) => {
      if (this.generation !== myGen) {
        return;
      }
      const codeStr = err && err.code !== undefined ? `${err.code}` : 'unknown';
      const msg = err && err.message && err.message.length > 0
        ? err.message
        : (useRelay ? `中继连接失败 (${codeStr})` : `局域网直连失败 (${codeStr})，请检查同局域网或防火墙放行 6767`);
      if (attempt.promoted) {
        hilog.warn(DOMAIN, TAG, 'Active WS error (gen=%{public}d, code=%{public}s): %{public}s', myGen, codeStr, msg);
        this.handleSocketFailure(myGen, msg);
      } else if (!attempt.closed) {
        hilog.info(DOMAIN, TAG, 'Race WS failed (gen=%{public}d, ch=%{public}s, code=%{public}s): %{public}s',
          myGen, channel, codeStr, msg);
        this.handleRaceAttemptFailure(myGen, attempt, msg);
      }
    });

    let opts: webSocket.WebSocketRequestOptions;
    if (useRelay) {
      const relayHeaders: Record<string, string> = {
        'Origin': 'https://app.paseo.sh'
      };
      opts = wsUrl.startsWith('wss://')
        ? { header: relayHeaders, skipServerCertVerification: true }
        : { header: relayHeaders };
    } else {
      opts = wsUrl.startsWith('wss://')
        ? { skipServerCertVerification: true, proxy: 'no-proxy' }
        : { proxy: 'no-proxy' };
    }
    sock.connect(wsUrl, opts, (err: BusinessError, _ok: boolean) => {
      if (this.generation !== myGen || attempt.closed) {
        return;
      }
      if (err) {
        this.handleRaceAttemptFailure(myGen, attempt, err.message);
      }
    });
  }

  private startAttemptRelayNoiseHandshake(myGen: number, attempt: RaceAttempt): void {
    if (!attempt.noiseSession || !attempt.ws || attempt.closed) {
      return;
    }
    const sendHello = () => {
      if (
        this.generation !== myGen ||
        attempt.closed ||
        this.raceWinnerPromoted ||
        !attempt.noiseSession ||
        attempt.noiseSession.isReady() ||
        !attempt.ws
      ) {
        if (attempt.relayHelloRetryTimer >= 0) {
          clearInterval(attempt.relayHelloRetryTimer);
          attempt.relayHelloRetryTimer = -1;
        }
        return;
      }
      try {
        const helloText = attempt.noiseSession.getOrBuildHelloJson();
        attempt.ws.send(helloText).catch((err: BusinessError) => {
          hilog.warn(DOMAIN, TAG, 'send e2ee_hello failed: %{public}s', err.message);
        });
      } catch (e) {
        const msg = e instanceof Error ? e.message : 'Noise 握手初始化失败';
        this.handleRaceAttemptFailure(myGen, attempt, msg);
      }
    };
    sendHello();
    attempt.relayHelloRetryTimer = setInterval(() => {
      sendHello();
    }, 700);
  }

  private sendAttemptDaemonHello(attempt: RaceAttempt): void {
    if (attempt.closed) {
      return;
    }
    const helloJson = this.buildDaemonHelloJson();
    attempt.helloSentAt = Date.now();
    this.helloSentAt = attempt.helloSentAt;

    if (attempt.channel === 'direct' && attempt.lanTcpWs) {
      attempt.lanTcpWs.sendText(helloJson).catch((err: Error) => {
        hilog.warn(DOMAIN, TAG, 'send LAN attempt hello failed: %{public}s', err.message);
      });
      return;
    }
    if (!attempt.ws) {
      return;
    }
    if (attempt.channel === 'relay') {
      if (!attempt.noiseSession || !attempt.noiseSession.isReady()) {
        return;
      }
      const targetWs = attempt.ws;
      const targetNoise = attempt.noiseSession;
      const sendTask = attempt.wsSendChain.then(async () => {
        if (attempt.closed && !attempt.promoted) {
          return;
        }
        if (!targetNoise.isReady()) {
          return;
        }
        const record = targetNoise.encryptTextFrame(helloJson);
        if (targetNoise.usesBinaryCiphertext()) {
          const buf: ArrayBuffer = record.buffer.slice(record.byteOffset, record.byteOffset + record.byteLength);
          await targetWs.send(buf);
        } else {
          await targetWs.send(encodeBase64(record));
        }
      });
      attempt.wsSendChain = sendTask.catch((err: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'send encrypted attempt hello failed: %{public}s', err.message ?? String(err));
      });
      return;
    }
    attempt.ws.send(helloJson).catch((err: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'send plain attempt hello failed: %{public}s', err.message);
    });
  }

  private handleRaceAttemptInbound(myGen: number, attempt: RaceAttempt, value: string | ArrayBuffer): void {
    if (this.generation !== myGen || attempt.closed || this.raceWinnerPromoted) {
      return;
    }
    if (attempt.channel === 'relay') {
      if (!attempt.noiseSession) {
        return;
      }
      if (!attempt.noiseSession.isReady()) {
        if (typeof value !== 'string') {
          return;
        }
        try {
          const obj = JSON.parse(value) as Record<string, Object>;
          if (JsonHelper.str(obj, 'type') !== 'e2ee_ready') {
            return;
          }
          const prot = JsonHelper.asRecord(obj['protected']);
          if (!prot) {
            this.handleRaceAttemptFailure(myGen, attempt, '服务端仅支持旧版非保护中继协议');
            return;
          }
          const msg2B64 = JsonHelper.str(prot, 'message');
          if (msg2B64.length === 0) {
            this.handleRaceAttemptFailure(myGen, attempt, '中继握手响应缺少 protected.message');
            return;
          }
          attempt.noiseSession.acceptReadyMessageB64(msg2B64);
          if (attempt.relayHelloRetryTimer >= 0) {
            clearInterval(attempt.relayHelloRetryTimer);
            attempt.relayHelloRetryTimer = -1;
          }
          this.sendAttemptDaemonHello(attempt);
        } catch (e) {
          const msg = e instanceof Error ? e.message : 'E2EE 握手失败';
          this.handleRaceAttemptFailure(myGen, attempt, msg);
        }
        return;
      }

      try {
        let recordBytes: Uint8Array;
        if (typeof value === 'string') {
          recordBytes = decodeBase64(value);
        } else {
          recordBytes = new Uint8Array(value);
        }
        const decoded = attempt.noiseSession.decryptRecord(recordBytes);
        if (!decoded.isBinary && decoded.text.length > 0) {
          this.handleRaceAttemptJson(myGen, attempt, decoded.text);
        }
      } catch (e) {
        const msg = e instanceof Error ? e.message : 'E2EE 记录解密失败';
        this.handleRaceAttemptFailure(myGen, attempt, msg);
      }
      return;
    }

    if (typeof value === 'string') {
      this.handleRaceAttemptJson(myGen, attempt, value);
    } else {
      const bytes = new Uint8Array(value);
      if (bytes.byteLength > 0 && bytes[0] === 0x7b) {
        this.handleRaceAttemptJson(myGen, attempt, utf8Decode(bytes));
      }
    }
  }

  private handleRaceAttemptJson(myGen: number, attempt: RaceAttempt, text: string): void {
    if (this.generation !== myGen || attempt.closed || this.raceWinnerPromoted) {
      return;
    }
    let root: Record<string, Object> | null = null;
    try {
      root = JsonHelper.asRecord(JSON.parse(text) as Object);
    } catch (_e) {
      return;
    }
    if (!root) {
      return;
    }
    const envType = JsonHelper.str(root, 'type');
    if (envType === 'hello.rejected') {
      this.authRejected = true;
      const reason = JsonHelper.str(root, 'reason', 'connection_refused');
      const detail = JsonHelper.str(root, 'message', reason === 'incorrect_password' ? '访问密码错误' : reason);
      this.clearAllTimers();
      this.closeAllRaceAttempts();
      this.closeCurrentSocket();
      this.rejectAllPendingRpcs(detail);
      this.updateState('error', attempt.channel, attempt.endpointLabel, '', '', detail);
      return;
    }
    if (envType !== 'session') {
      return;
    }
    const msg = JsonHelper.asRecord(root['message']);
    if (!msg) {
      return;
    }
    const msgType = JsonHelper.str(msg, 'type');
    const payload = JsonHelper.asRecord(msg['payload']);
    if (msgType === 'status' && payload && JsonHelper.str(payload, 'status') === 'server_info') {
      this.promoteWinningAttempt(myGen, attempt, payload);
    }
  }

  private promoteWinningAttempt(myGen: number, winner: RaceAttempt, serverInfoPayload: Record<string, Object>): void {
    if (this.generation !== myGen || this.raceWinnerPromoted || winner.closed) {
      return;
    }
    this.raceWinnerPromoted = true;
    winner.promoted = true;
    winner.clearTimers();
    this.clearRaceRelayTimer();
    this.raceHasPendingRelayLaunch = false;

    for (let i = 0; i < this.raceAttempts.length; i++) {
      const item = this.raceAttempts[i];
      if (item !== winner) {
        item.closeTransport();
      }
    }
    this.raceAttempts = [];

    this.usingRelay = winner.channel === 'relay';
    this.lanTcpWs = winner.lanTcpWs;
    this.ws = winner.ws;
    this.noiseSession = winner.noiseSession;
    this.wsSendChain = winner.wsSendChain;
    winner.lanTcpWs = null;
    winner.ws = null;
    winner.noiseSession = null;
    winner.wsSendChain = Promise.resolve();

    const now = Date.now();
    this.lastInboundAt = now;
    const totalMs = Math.max(1, now - winner.startedAt);
    const helloRttMs = winner.helloSentAt > 0 ? Math.max(1, now - winner.helloSentAt) : -1;

    const netSnap = detectNetworkRoute();
    this.connectedNetSignature = netSnap.signature;
    this.lastKnownNetSignature = netSnap.signature;
    if (netSnap.signature.length > 0 && !netSnap.signature.endsWith(':unknown')) {
      this.lastWinningChannelByNetSig.set(netSnap.signature, winner.channel);
    }

    if (this.usingRelay) {
      this.lastRelayWsFailAt = 0;
      if (helloRttMs > 0) {
        this.activeLatencyMs = helloRttMs;
        this.relayLatencyMs = helloRttMs;
        this.latencyUpdatedAt = now;
        this.emitLatencyChanged();
      }
    } else {
      this.lastDirectWsFailAt = 0;
      if (helloRttMs > 0) {
        this.activeLatencyMs = helloRttMs;
        this.directLatencyMs = helloRttMs;
        this.latencyUpdatedAt = now;
        this.emitLatencyChanged();
      }
    }

    hilog.info(
      DOMAIN,
      TAG,
      'Connected via %{public}s (%{public}s) in %{public}dms (hello=%{public}dms, net=%{public}s)',
      winner.channel,
      winner.endpointLabel,
      totalMs,
      helloRttMs,
      netSnap.signature
    );

    this.onConnectedServerInfo(winner.endpointLabel, serverInfoPayload);
  }

  private onConnectedServerInfo(endpointLabel: string, payload: Record<string, Object>): void {
    const serverId = JsonHelper.str(payload, 'serverId');
    if (serverId.trim().length > 0) {
      this.lastKnownServerId = serverId.trim();
    }
    const version = JsonHelper.str(payload, 'version');
    const featuresRec = JsonHelper.asRecord(payload['features']);
    this.serverSupportsProviderOptionControls = JsonHelper.bool(featuresRec, 'providerOptionControls', false);
    this.serverSupportsAgentConfigApply = JsonHelper.bool(featuresRec, 'agentConfigApply', false);
    this.serverSupportsBackgroundWorkspaces = JsonHelper.bool(featuresRec, 'backgroundWorkspaces', false);
    this.serverSupportsUnarchiveAgent = JsonHelper.bool(featuresRec, 'unarchiveAgent', false);
    this.reconnectAttempt = 0;
    this.helloSentAt = 0;
    this.startHeartbeat();
    this.updateState(
      'connected',
      this.usingRelay ? 'relay' : 'direct',
      endpointLabel,
      serverId,
      version,
      ''
    );
    this.resolveAllConnectionWaiters();
    this.lanSlowerStreak = 0;
    this.sendPingProbe(true);
    this.bootstrapSubscriptions();
    if (this.profile) {
      this.probeInactiveChannels(this.profile);
    }
  }

  private handleRaceAttemptFailure(myGen: number, attempt: RaceAttempt, errorMsg: string): void {
    if (this.generation !== myGen || attempt.closed || attempt.promoted || this.raceWinnerPromoted) {
      return;
    }
    attempt.failed = true;
    attempt.errorMessage = errorMsg;
    attempt.closeTransport();

    const now = Date.now();
    if (attempt.channel === 'relay') {
      this.lastRelayWsFailAt = now;
      this.relayLatencyMs = -2;
    } else {
      this.lastDirectWsFailAt = now;
      this.directLatencyMs = -2;
    }
    this.latencyUpdatedAt = now;
    this.emitLatencyChanged();

    if (this.manualDisconnect || this.authRejected) {
      return;
    }

    // 局域网提前失败且中继尚未启动 -> 立刻取消领先窗口等待，0ms 拉起中继！
    if (attempt.channel === 'direct' && this.raceHasPendingRelayLaunch && this.profile && this.hasRelayConfig(this.profile)) {
      this.clearRaceRelayTimer();
      this.raceHasPendingRelayLaunch = false;
      hilog.info(DOMAIN, TAG, 'LAN failed early (%{public}s); launching Relay immediately', errorMsg);
      this.launchRaceAttempt(myGen, 'relay', RELAY_CONNECT_TIMEOUT_MS, true);
      return;
    }

    // 检查是否还有仍在竞速中的其他通道
    let hasSurvivingAttempt = false;
    for (let i = 0; i < this.raceAttempts.length; i++) {
      const other = this.raceAttempts[i];
      if (!other.closed && !other.failed) {
        hasSurvivingAttempt = true;
        if (this.connState.status === 'connecting' && this.connState.activeChannel === attempt.channel) {
          this.usingRelay = other.channel === 'relay';
          this.updateState('connecting', other.channel, other.endpointLabel, '', '', '');
        }
        break;
      }
    }
    if (hasSurvivingAttempt || this.raceHasPendingRelayLaunch) {
      return;
    }

    // 所有候选通道均已失败
    this.clearAllTimers();
    this.closeAllRaceAttempts();
    this.rejectAllPendingRpcs(errorMsg);
    this.updateState('error', attempt.channel, attempt.endpointLabel, '', '', errorMsg);
    this.scheduleReconnect();
  }

  private handleRawInbound(myGen: number, value: string | ArrayBuffer): void {
    if (this.usingRelay) {
      if (!this.noiseSession || !this.noiseSession.isReady()) {
        return;
      }

      try {
        let recordBytes: Uint8Array;
        if (typeof value === 'string') {
          recordBytes = decodeBase64(value);
        } else {
          recordBytes = new Uint8Array(value);
        }
        const decoded = this.noiseSession.decryptRecord(recordBytes);
        if (decoded.isBinary && decoded.binary.byteLength > 0) {
          this.handleInboundBinaryFrame(decoded.binary);
        } else if (!decoded.isBinary && decoded.text.length > 0) {
          this.handleDaemonJsonText(myGen, decoded.text);
        }
      } catch (e) {
        const msg = e instanceof Error ? e.message : 'E2EE 记录解密失败';
        this.handleSocketFailure(myGen, msg);
      }
      return;
    }

    if (typeof value === 'string') {
      this.handleDaemonJsonText(myGen, value);
    } else {
      const bytes = new Uint8Array(value);
      if (bytes.byteLength === 0) {
        return;
      }
      const op = bytes[0];
      if (op === OPCODE_FILE_BEGIN || op === OPCODE_FILE_CHUNK || op === OPCODE_FILE_END) {
        this.handleInboundBinaryFrame(bytes);
      } else if (op === 0x7b) {
        this.handleDaemonJsonText(myGen, utf8Decode(bytes));
      }
    }
  }

  private handleInboundBinaryFrame(bytes: Uint8Array): void {
    if (bytes.byteLength < 2) {
      return;
    }
    const opcode = bytes[0];
    if (opcode !== OPCODE_FILE_BEGIN && opcode !== OPCODE_FILE_CHUNK && opcode !== OPCODE_FILE_END) {
      return;
    }
    const reqIdLen = bytes[1];
    if (reqIdLen === 0 || reqIdLen > bytes.byteLength - 2) {
      return;
    }
    const reqId = utf8Decode(bytes.subarray(2, 2 + reqIdLen));
    const body = bytes.subarray(2 + reqIdLen);

    if (opcode === OPCODE_FILE_BEGIN) {
      const pending = this.pendingFileReads.get(reqId);
      if (!pending || body.byteLength < 2) {
        return;
      }
      const metaLen = ((body[0] << 8) | body[1]) & 0xffff;
      if (metaLen !== body.byteLength - 2) {
        return;
      }
      let metaRec: Record<string, Object> | null = null;
      try {
        metaRec = JsonHelper.asRecord(JSON.parse(utf8Decode(body.subarray(2))) as Object);
      } catch (_e) {
        metaRec = null;
      }
      if (!metaRec) {
        return;
      }
      const mime = JsonHelper.str(metaRec, 'mime', 'application/octet-stream');
      const size = JsonHelper.num(metaRec, 'size', 0);
      const encoding = JsonHelper.str(metaRec, 'encoding', 'binary');
      const revision = JsonHelper.str(metaRec, 'revision');
      if (pending.maxBytes > 0 && size > pending.maxBytes) {
        clearTimeout(pending.timerId);
        this.pendingFileReads.delete(reqId);
        this.activeFileDownloads.delete(reqId);
        pending.reject(new Error('文件过大，无法显示'));
        return;
      }
      this.activeFileDownloads.set(reqId, {
        requestId: reqId,
        mime: mime,
        size: size,
        encoding: encoding,
        revision: revision,
        maxBytes: pending.maxBytes,
        chunks: [],
        receivedBytes: 0
      });
      return;
    }

    const download = this.activeFileDownloads.get(reqId);
    if (!download) {
      return;
    }

    if (opcode === OPCODE_FILE_CHUNK) {
      const nextReceived = download.receivedBytes + body.byteLength;
      if (nextReceived > download.size || (download.maxBytes > 0 && nextReceived > download.maxBytes)) {
        this.activeFileDownloads.delete(reqId);
        const pending = this.pendingFileReads.get(reqId);
        if (pending) {
          clearTimeout(pending.timerId);
          this.pendingFileReads.delete(reqId);
          pending.reject(new Error('文件分片超出声明大小'));
        }
        return;
      }
      const copy = new Uint8Array(body.byteLength);
      copy.set(body);
      download.chunks.push(copy);
      download.receivedBytes = nextReceived;
      return;
    }

    // OPCODE_FILE_END
    this.activeFileDownloads.delete(reqId);
    const pending = this.pendingFileReads.get(reqId);
    if (!pending) {
      return;
    }
    clearTimeout(pending.timerId);
    this.pendingFileReads.delete(reqId);
    if (download.receivedBytes !== download.size) {
      pending.reject(new Error(`文件下载不完整 (${download.receivedBytes}/${download.size})`));
      return;
    }
    const merged = download.chunks.length === 1 ? download.chunks[0] : concatBytes(download.chunks);
    pending.resolve({
      bytes: merged,
      mime: download.mime,
      size: download.size,
      revision: download.revision
    });
  }

  private buildDaemonHelloJson(): string {
    const pwd = this.profile ? this.profile.password.trim() : '';
    const clientInfoObj: Record<string, Object> = {
      'name': 'Paseo HarmonyOS Native',
      'platform': 'unknown',
      'osName': 'HarmonyOS'
    };
    const capsObj: Record<string, Object> = {
      'all_providers': true,
      'background_agents': true,
      'timeline_notifications': true,
      'plugin_timeline_items': true,
      'timeline_provider_switches': true,
      'projectless_workspaces': true
    };
    const helloObj: Record<string, Object> = {
      'type': 'hello',
      'clientId': this.clientId,
      'clientType': 'mobile',
      'protocolVersion': 1,
      'capabilities': capsObj,
      'appVersion': APP_VERSION,
      'clientInfo': clientInfoObj
    };
    if (pwd.length > 0) {
      const authObj: Record<string, Object> = {
        'kind': 'password',
        'password': pwd
      };
      helloObj['auth'] = authObj;
    }
    return JSON.stringify(helloObj);
  }

  /**
   * 严格串行化中继加密发送队列：
   * 保证 Noise NK 加密与 OpenHarmony webSocket.send() 按完全一致的 FIFO 顺序执行，
   * 避免并发 ws.send 经底层线程池乱序到达 Daemon 触发 Noise AEAD 认证失败（1011 断连）。
   */
  private enqueueRelaySend(isBinary: boolean, text: string, binaryBytes: Uint8Array | null): Promise<void> {
    const targetWs = this.ws;
    const targetNoise = this.noiseSession;
    const targetGen = this.generation;
    if (!targetWs) {
      return Promise.reject(new Error('WebSocket 未连接'));
    }
    if (!targetNoise || !targetNoise.isReady()) {
      return Promise.reject(new Error('E2EE 通道尚未就绪'));
    }
    const task = this.wsSendChain.then(async () => {
      if (this.generation !== targetGen || this.ws !== targetWs || this.noiseSession !== targetNoise) {
        throw new Error('中继连接已切换');
      }
      if (!targetNoise.isReady()) {
        throw new Error('E2EE 通道已关闭');
      }
      const record = isBinary
        ? targetNoise.encryptBinaryFrame(binaryBytes ? binaryBytes : new Uint8Array(0))
        : targetNoise.encryptTextFrame(text);
      if (targetNoise.usesBinaryCiphertext()) {
        const buf: ArrayBuffer = record.buffer.slice(record.byteOffset, record.byteOffset + record.byteLength);
        await targetWs.send(buf);
      } else {
        await targetWs.send(encodeBase64(record));
      }
    });
    this.wsSendChain = task.catch(() => {});
    return task;
  }

  private sendRawJson(jsonText: string): void {
    if (!this.usingRelay && this.lanTcpWs) {
      this.lanTcpWs.sendText(jsonText).catch((err: Error) => {
        hilog.warn(DOMAIN, TAG, 'send LAN plain json failed: %{public}s', err.message);
      });
      return;
    }
    if (!this.ws) {
      throw new Error('WebSocket 未连接');
    }
    if (this.usingRelay) {
      if (!this.noiseSession || !this.noiseSession.isReady()) {
        throw new Error('E2EE 通道尚未就绪');
      }
      this.enqueueRelaySend(false, jsonText, null).catch((err: Error) => {
        hilog.warn(DOMAIN, TAG, 'send encrypted relay json failed: %{public}s', err.message);
      });
      return;
    }
    const targetWs = this.ws;
    const targetGen = this.generation;
    const task = this.wsSendChain.then(async () => {
      if (this.generation !== targetGen || this.ws !== targetWs) {
        return;
      }
      await targetWs.send(jsonText);
    });
    this.wsSendChain = task.catch((err: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'send plain json failed: %{public}s', err.message ?? String(err));
    });
  }

  private async sendBinaryFrame(frameBytes: Uint8Array): Promise<void> {
    if (!this.usingRelay && this.lanTcpWs) {
      await this.lanTcpWs.sendBinary(frameBytes);
      return;
    }
    if (!this.ws) {
      throw new Error('WebSocket 未连接');
    }
    if (this.usingRelay) {
      await this.enqueueRelaySend(true, '', frameBytes);
      return;
    }
    const targetWs = this.ws;
    const targetGen = this.generation;
    const plainBuf: ArrayBuffer = frameBytes.buffer.slice(
      frameBytes.byteOffset,
      frameBytes.byteOffset + frameBytes.byteLength
    );
    const task = this.wsSendChain.then(async () => {
      if (this.generation !== targetGen || this.ws !== targetWs) {
        throw new Error('WebSocket 已切换');
      }
      await targetWs.send(plainBuf);
    });
    this.wsSendChain = task.catch(() => {});
    await task;
  }

  private sendSessionPayload(messageObj: Record<string, Object>): void {
    const envelope: Record<string, Object> = {
      'type': 'session',
      'message': messageObj
    };
    this.sendRawJson(JSON.stringify(envelope));
  }

  private nextRequestId(prefix: string): string {
    const id = `${prefix}_${Date.now()}_${this.seqCounter}`;
    this.seqCounter += 1;
    return id;
  }

  private sendRpc(
    requestId: string,
    expectedType: string,
    messageObj: Record<string, Object>,
    timeoutMs: number = RPC_TIMEOUT_MS
  ): Promise<Record<string, Object>> {
    return new Promise<Record<string, Object>>((resolve, reject) => {
      if (this.connState.status !== 'connected') {
        reject(new Error('尚未连接到 Paseo 主机'));
        return;
      }
      const timerId = setTimeout(() => {
        if (this.pendingRpcs.has(requestId)) {
          this.pendingRpcs.delete(requestId);
          reject(new Error(`请求超时 (${expectedType})`));
        }
      }, timeoutMs);

      this.pendingRpcs.set(requestId, {
        requestId: requestId,
        expectedType: expectedType,
        resolve: resolve,
        reject: reject,
        timerId: timerId
      });

      try {
        this.sendSessionPayload(messageObj);
      } catch (e) {
        clearTimeout(timerId);
        this.pendingRpcs.delete(requestId);
        reject(e instanceof Error ? e : new Error('发送失败'));
      }
    });
  }

  private handleDaemonJsonText(myGen: number, text: string): void {
    if (this.generation !== myGen) {
      return;
    }
    let root: Record<string, Object> | null = null;
    try {
      root = JsonHelper.asRecord(JSON.parse(text) as Object);
    } catch (_e) {
      return;
    }
    if (!root) {
      return;
    }
    const envType = JsonHelper.str(root, 'type');
    if (envType === 'pong') {
      if (this.pendingPingSentAt > 0) {
        const rtt = Math.max(1, Date.now() - this.pendingPingSentAt);
        this.pendingPingSentAt = 0;
        this.recordActiveLatency(rtt);
      }
      return;
    }
    if (envType === 'hello.rejected') {
      this.authRejected = true;
      const reason = JsonHelper.str(root, 'reason', 'connection_refused');
      const detail = JsonHelper.str(root, 'message', reason === 'incorrect_password' ? '访问密码错误' : reason);
      this.clearAllTimers();
      this.closeCurrentSocket();
      this.rejectAllPendingRpcs(detail);
      this.rejectAllConnectionWaiters(detail);
      this.updateState('error', this.connState.activeChannel, this.connState.endpointLabel, '', '', detail);
      return;
    }
    if (envType !== 'session') {
      return;
    }

    const msg = JsonHelper.asRecord(root['message']);
    if (!msg) {
      return;
    }
    const msgType = JsonHelper.str(msg, 'type');
    const payload = JsonHelper.asRecord(msg['payload']);

    if (msgType === 'status' && payload && JsonHelper.str(payload, 'status') === 'server_info') {
      this.onConnectedServerInfo(this.connState.endpointLabel, payload);
      return;
    }

    if (payload) {
      const reqId = JsonHelper.str(payload, 'requestId');
      if (reqId.length > 0 && this.pendingFileReads.has(reqId)) {
        const fileWaiter = this.pendingFileReads.get(reqId);
        if (fileWaiter && (msgType === 'file_explorer_response' || msgType === 'rpc_error')) {
          clearTimeout(fileWaiter.timerId);
          this.pendingFileReads.delete(reqId);
          this.activeFileDownloads.delete(reqId);
          const errStr = JsonHelper.str(payload, 'error');
          if (errStr.length > 0 || msgType === 'rpc_error') {
            fileWaiter.reject(new Error(errStr.length > 0 ? errStr : '读取文件失败'));
            return;
          }
          const fileRec = JsonHelper.asRecord(payload['file']);
          if (!fileRec) {
            fileWaiter.reject(new Error('服务端未返回文件内容'));
            return;
          }
          const encoding = JsonHelper.str(fileRec, 'encoding');
          const content = JsonHelper.str(fileRec, 'content');
          const mime = JsonHelper.str(fileRec, 'mimeType', 'application/octet-stream');
          const revision = JsonHelper.str(fileRec, 'revision');
          if (encoding === 'base64' && content.length > 0) {
            try {
              const decodedBytes = decodeBase64(content);
              fileWaiter.resolve({
                bytes: decodedBytes,
                mime: mime,
                size: decodedBytes.byteLength,
                revision: revision
              });
            } catch (_e) {
              fileWaiter.reject(new Error('文件内容 Base64 解码失败'));
            }
          } else if (encoding === 'utf-8') {
            const textBytes = utf8Encode(content);
            fileWaiter.resolve({
              bytes: textBytes,
              mime: mime,
              size: textBytes.byteLength,
              revision: revision
            });
          } else {
            fileWaiter.reject(new Error('文件编码不支持'));
          }
          return;
        }
      }

      if (reqId.length > 0 && this.pendingRpcs.has(reqId)) {
        const waiter = this.pendingRpcs.get(reqId);
        if (waiter) {
          if (msgType === 'rpc_error') {
            clearTimeout(waiter.timerId);
            this.pendingRpcs.delete(reqId);
            waiter.reject(new Error(JsonHelper.str(payload, 'error', 'RPC 调用失败')));
            return;
          }
          if (
            waiter.expectedType === 'agent_created_status' &&
            msgType === 'status'
          ) {
            const statusVal = JsonHelper.str(payload, 'status');
            if (statusVal === 'agent_created' || statusVal === 'agent_create_failed') {
              clearTimeout(waiter.timerId);
              this.pendingRpcs.delete(reqId);
              waiter.resolve(payload);
              return;
            }
          }
          if (msgType === waiter.expectedType) {
            clearTimeout(waiter.timerId);
            this.pendingRpcs.delete(reqId);
            waiter.resolve(payload);
            return;
          }
        }
      }
    }

    if (msgType === 'workspace.create.update' && payload) {
      this.handleCreationProgressUpdate(payload);
      return;
    }
    if (msgType === 'agent.create.update' && payload) {
      this.handleCreationProgressUpdate(payload);
      return;
    }
    if (msgType === 'workspace_update' && payload) {
      this.handleWorkspaceUpdate(payload);
      return;
    }
    if (msgType === 'agent_update' && payload) {
      this.handleAgentUpdate(payload);
      return;
    }
    if (msgType === 'agent_deleted' && payload) {
      const agentId = JsonHelper.str(payload, 'agentId');
      this.runningAgentIds.delete(agentId);
      if (agentId.length > 0 && this.agentsMap.has(agentId)) {
        this.agentsMap.delete(agentId);
        this.scheduleDirectoryChanged();
      }
      return;
    }
    if (msgType === 'agent_archived' && payload) {
      const agentId = JsonHelper.str(payload, 'agentId');
      const archivedAt = JsonHelper.str(payload, 'archivedAt');
      if (agentId.length > 0) {
        this.applyAgentArchivedLocally(agentId, archivedAt.length > 0 ? archivedAt : new Date().toISOString(), false);
      }
      return;
    }
    if (msgType === 'providers_snapshot_update' && payload) {
      this.applyProvidersSnapshotPayload(payload);
      return;
    }
    if (msgType === 'agent_permission_request' && payload) {
      this.handlePermissionRequestPush(payload);
      return;
    }
    if (msgType === 'agent_permission_resolved' && payload) {
      this.handlePermissionResolvedPush(payload);
      return;
    }
    if (msgType === 'agent_stream' && payload) {
      this.handleAgentStreamPush(payload);
      return;
    }
    if (msgType === 'plugin.rpc.event' && payload) {
      const subId = JsonHelper.str(payload, 'subscriptionId');
      if (subId.length > 0 && subId === this.botChangeSubId) {
        this.scheduleBotsRefresh();
      }
      return;
    }
    if (msgType === 'plugin.rpc.closed' && payload) {
      const subId = JsonHelper.str(payload, 'subscriptionId');
      if (subId.length > 0 && subId === this.botChangeSubId) {
        this.botChangeSubId = '';
      }
      return;
    }
  }

  private bootstrapSubscriptions(): void {
    this.refreshWorkspacesAndAgents(true).catch((err: Error) => {
      hilog.warn(DOMAIN, TAG, 'bootstrapSubscriptions warning: %{public}s', err.message);
    });
    this.fetchProvidersSnapshot().catch((err: Error) => {
      hilog.warn(DOMAIN, TAG, 'fetchProvidersSnapshot warning: %{public}s', err.message);
    });
    this.subscribeBotChanges().catch(() => {});
    if (this.activeSubscribedAgentId.length > 0) {
      this.setTimelineSubscription([this.activeSubscribedAgentId]).catch(() => {});
    }
  }

  public async refreshWorkspacesAndAgents(subscribe: boolean = true): Promise<void> {
    await Promise.all([
      this.fetchWorkspaces(subscribe, false),
      this.fetchAgents(subscribe, false),
      this.fetchBots(),
      this.fetchAgyAccounts(false).catch(() => null),
      this.fetchArchivedWorkspaces(this.archivedWorkspacesQuery, false).catch(() => [])
    ]);
    this.emitAllDirectoryChanged();
  }

  public getCachedArchivedWorkspaces(): Array<ArchivedWorkspaceSummary> {
    const out: Array<ArchivedWorkspaceSummary> = [];
    for (let i = 0; i < this.archivedWorkspacesCache.length; i++) {
      out.push(this.archivedWorkspacesCache[i].clone());
    }
    return out;
  }

  public hasMoreArchivedWorkspaces(): boolean {
    return this.archivedWorkspacesHasMore;
  }

  public isArchivedWorkspacesSupported(): boolean {
    return this.archivedWorkspacesSupported;
  }

  private parseArchivedWorkspace(rec: Record<string, Object>): ArchivedWorkspaceSummary {
    const item = new ArchivedWorkspaceSummary();
    item.workspaceId = JsonHelper.str(rec, 'workspaceId');
    item.projectId = JsonHelper.str(rec, 'projectId');
    item.projectName = JsonHelper.str(rec, 'projectName');
    item.name = JsonHelper.str(rec, 'name');
    item.branch = JsonHelper.str(rec, 'branch');
    item.archivedAt = JsonHelper.str(rec, 'archivedAt');
    const rawAgents = JsonHelper.asArray(rec['agents']);
    for (let i = 0; i < rawAgents.length; i++) {
      const aRec = JsonHelper.asRecord(rawAgents[i]);
      if (!aRec) {
        continue;
      }
      const aId = JsonHelper.str(aRec, 'id');
      if (aId.length > 0) {
        item.agents.push(new ArchivedWorkspaceAgentItem(
          aId,
          JsonHelper.str(aRec, 'title'),
          JsonHelper.str(aRec, 'provider')
        ));
      }
    }
    return item;
  }

  /**
   * 拉取主机上的已归档会话列表（走 Paseo 官方 workspace.archive.list.request 协议，支持搜索与分页）
   */
  public async fetchArchivedWorkspaces(
    query: string = '',
    loadMore: boolean = false
  ): Promise<Array<ArchivedWorkspaceSummary>> {
    if (this.connState.status !== 'connected') {
      return this.getCachedArchivedWorkspaces();
    }
    const normalizedQuery = query.trim();
    const isAppend = loadMore && normalizedQuery === this.archivedWorkspacesQuery && this.archivedWorkspacesCache.length > 0;
    const reqId = this.nextRequestId('wsarclist');
    const reqObj: Record<string, Object> = {
      'type': 'workspace.archive.list.request',
      'requestId': reqId,
      'limit': 50,
      'includeBackground': false
    };
    if (normalizedQuery.length > 0) {
      reqObj['query'] = normalizedQuery;
    }
    if (isAppend) {
      const last = this.archivedWorkspacesCache[this.archivedWorkspacesCache.length - 1];
      const cursorObj: Record<string, Object> = {
        'archivedAt': last.archivedAt,
        'workspaceId': last.workspaceId
      };
      reqObj['before'] = cursorObj;
    }
    try {
      const payload = await this.sendRpc(reqId, 'workspace.archive.list.response', reqObj, 15000);
      const rawList = JsonHelper.asArray(payload['workspaces']);
      const fetched: Array<ArchivedWorkspaceSummary> = [];
      for (let i = 0; i < rawList.length; i++) {
        const rec = JsonHelper.asRecord(rawList[i]);
        if (!rec) {
          continue;
        }
        const parsed = this.parseArchivedWorkspace(rec);
        if (parsed.workspaceId.length > 0) {
          fetched.push(parsed);
        }
      }
      const hasMore = JsonHelper.bool(payload, 'hasMore', false);
      this.archivedWorkspacesSupported = true;
      this.archivedWorkspacesQuery = normalizedQuery;
      if (isAppend) {
        const seen: Set<string> = new Set<string>();
        const merged: Array<ArchivedWorkspaceSummary> = [];
        for (let i = 0; i < this.archivedWorkspacesCache.length; i++) {
          const cur = this.archivedWorkspacesCache[i];
          if (!seen.has(cur.workspaceId)) {
            seen.add(cur.workspaceId);
            merged.push(cur);
          }
        }
        let added = 0;
        for (let i = 0; i < fetched.length; i++) {
          const next = fetched[i];
          if (!seen.has(next.workspaceId)) {
            seen.add(next.workspaceId);
            merged.push(next);
            added += 1;
          }
        }
        this.archivedWorkspacesCache = merged;
        this.archivedWorkspacesHasMore = added > 0 && hasMore;
      } else {
        this.archivedWorkspacesCache = fetched;
        this.archivedWorkspacesHasMore = hasMore;
      }
      this.emitArchivedWorkspacesChanged();
      return this.getCachedArchivedWorkspaces();
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      hilog.warn(DOMAIN, TAG, 'fetchArchivedWorkspaces warning: %{public}s', msg);
      if (
        msg.indexOf('Unknown') >= 0 ||
        msg.indexOf('Unsupported') >= 0 ||
        msg.indexOf('not supported') >= 0
      ) {
        this.archivedWorkspacesSupported = false;
        this.archivedWorkspacesHasMore = false;
        this.emitArchivedWorkspacesChanged();
      }
      throw e instanceof Error ? e : new Error(msg);
    }
  }

  private removeFromArchivedCache(workspaceId: string): void {
    let changed = false;
    const kept: Array<ArchivedWorkspaceSummary> = [];
    for (let i = 0; i < this.archivedWorkspacesCache.length; i++) {
      if (this.archivedWorkspacesCache[i].workspaceId === workspaceId) {
        changed = true;
      } else {
        kept.push(this.archivedWorkspacesCache[i]);
      }
    }
    if (changed) {
      this.archivedWorkspacesCache = kept;
      this.emitArchivedWorkspacesChanged();
    }
  }

  private async sendRestoreWorkspaceRpc(workspaceId: string): Promise<void> {
    const reqId = this.nextRequestId('wsrec');
    const reqObj: Record<string, Object> = {
      'type': 'workspace.recovery.restore.request',
      'workspaceId': workspaceId,
      'requestId': reqId
    };
    try {
      const payload = await this.sendRpc(reqId, 'workspace.recovery.restore.response', reqObj, 180000);
      if (!JsonHelper.bool(payload, 'accepted', false)) {
        throw new Error(JsonHelper.str(payload, 'error', '恢复会话失败'));
      }
      return;
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      // 兼容旧版 Daemon：若不支持 workspace.recovery.restore.request，降级走 workspace.archive.undo.request
      if (msg.indexOf('Unknown') >= 0 || msg.indexOf('Unsupported') >= 0 || msg.indexOf('not supported') >= 0) {
        const fallbackId = this.nextRequestId('wsunarc');
        const fallbackObj: Record<string, Object> = {
          'type': 'workspace.archive.undo.request',
          'workspaceId': workspaceId,
          'requestId': fallbackId
        };
        const fbPayload = await this.sendRpc(fallbackId, 'workspace.archive.undo.response', fallbackObj, 180000);
        if (!JsonHelper.bool(fbPayload, 'accepted', false)) {
          throw new Error(JsonHelper.str(fbPayload, 'error', '恢复会话失败'));
        }
        return;
      }
      throw e instanceof Error ? e : new Error(msg);
    }
  }

  /**
   * 恢复单个已归档会话（走 Paseo 官方 workspace.recovery.restore.request 协议）
   */
  public async restoreArchivedWorkspace(workspaceId: string): Promise<void> {
    if (workspaceId.trim().length === 0) {
      throw new Error('无效的会话 ID');
    }
    await this.sendRestoreWorkspaceRpc(workspaceId);
    this.archivedWorkspaceSnapshots.delete(workspaceId);
    this.removeFromArchivedCache(workspaceId);
    try {
      await Promise.all([
        this.fetchWorkspaces(false),
        this.fetchAgents(false)
      ]);
      this.emitAllDirectoryChanged();
    } catch (_syncErr) {
      // 后台对账失败不阻断已确认的恢复
    }
  }

  /**
   * 批量恢复多个已归档会话（串行执行避免宿主 Git Worktree 锁竞争，结束后统一对账工作区列表）
   */
  public async restoreArchivedWorkspacesBatch(workspaceIds: Array<string>): Promise<BatchRestoreResult> {
    const succeededIds: Array<string> = [];
    const failedItems: Array<BatchRestoreFailure> = [];
    const deduped: Array<string> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < workspaceIds.length; i++) {
      const id = workspaceIds[i].trim();
      if (id.length > 0 && !seen.has(id)) {
        seen.add(id);
        deduped.push(id);
      }
    }

    for (let i = 0; i < deduped.length; i++) {
      const wsId = deduped[i];
      try {
        await this.sendRestoreWorkspaceRpc(wsId);
        succeededIds.push(wsId);
        this.archivedWorkspaceSnapshots.delete(wsId);
        this.removeFromArchivedCache(wsId);
      } catch (e) {
        const msg = e instanceof Error ? e.message : '恢复失败';
        failedItems.push({ workspaceId: wsId, error: msg });
      }
    }

    if (succeededIds.length > 0) {
      try {
        await Promise.all([
          this.fetchWorkspaces(false),
          this.fetchAgents(false)
        ]);
        this.emitAllDirectoryChanged();
      } catch (_syncErr) {
        // ignore
      }
    }
    return {
      succeededIds: succeededIds,
      failedItems: failedItems
    };
  }

  public getCachedBots(): Array<BotSummary> {
    const out: Array<BotSummary> = [];
    for (let i = 0; i < this.botsCache.length; i++) {
      out.push(this.botsCache[i].clone());
    }
    return out;
  }

  public isBotsPluginAvailable(): boolean {
    return this.botsPluginAvailable;
  }

  public getCachedAgyAccounts(): AgyAccountsPayload | null {
    return this.agyAccountsCache ? this.agyAccountsCache.clone() : null;
  }

  public isAgyAccountsPluginAvailable(): boolean {
    return this.agyAccountsPluginAvailable;
  }

  private async invokePluginRpcRaw(
    pluginId: string,
    method: string,
    inputObj: Record<string, Object>,
    timeoutMs: number = 15000
  ): Promise<Record<string, Object>> {
    const reqId = this.nextRequestId('plg');
    const reqObj: Record<string, Object> = {
      'type': 'plugin.rpc.invoke.request',
      'requestId': reqId,
      'pluginId': pluginId,
      'method': method,
      'input': inputObj
    };
    const payload = await this.sendRpc(reqId, 'plugin.rpc.invoke.response', reqObj, timeoutMs);
    const rpcErr = JsonHelper.str(payload, 'error');
    if (rpcErr.length > 0) {
      throw new Error(rpcErr);
    }
    const outputRec = JsonHelper.asRecord(payload['output']);
    return outputRec ? outputRec : {};
  }

  private isPluginUnavailableError(msg: string): boolean {
    return msg.indexOf('not installed') >= 0 ||
      msg.indexOf('not found') >= 0 ||
      msg.indexOf('UNKNOWN_PLUGIN') >= 0 ||
      msg.indexOf('PLUGIN_NOT_FOUND') >= 0 ||
      msg.indexOf('disabled') >= 0;
  }

  private parseAgyAccountsPayload(rec: Record<string, Object>): AgyAccountsPayload {
    const out = new AgyAccountsPayload();
    out.available = JsonHelper.bool(rec, 'available', true);
    out.installHint = JsonHelper.str(rec, 'installHint');
    out.error = JsonHelper.str(rec, 'error');
    out.backend = JsonHelper.str(rec, 'backend');
    const activeNumRaw = rec['activeNumber'];
    if (typeof activeNumRaw === 'number' && Number.isFinite(activeNumRaw)) {
      out.hasActiveNumber = true;
      out.activeNumber = Math.floor(activeNumRaw);
    }
    out.fetchedAt = JsonHelper.str(rec, 'fetchedAt');
    out.refreshedAt = JsonHelper.str(rec, 'refreshedAt');

    const rawAccounts = JsonHelper.asArray(rec['accounts']);
    for (let i = 0; i < rawAccounts.length; i++) {
      const aRec = JsonHelper.asRecord(rawAccounts[i]);
      if (!aRec) {
        continue;
      }
      const acc = new AgyAccountItem();
      acc.accountNumber = Math.floor(JsonHelper.num(aRec, 'number', 0));
      acc.email = JsonHelper.str(aRec, 'email');
      acc.alias = JsonHelper.str(aRec, 'alias');
      acc.active = JsonHelper.bool(aRec, 'active', false);
      acc.disabled = JsonHelper.bool(aRec, 'disabled', false);
      acc.quarantined = JsonHelper.bool(aRec, 'quarantined', false);
      acc.quarantineReason = JsonHelper.str(aRec, 'quarantineReason');
      acc.usageStatus = JsonHelper.str(aRec, 'usageStatus', 'unknown');
      acc.usageError = JsonHelper.str(aRec, 'usageError');
      acc.planLabel = JsonHelper.str(aRec, 'planLabel');
      acc.checkedAt = JsonHelper.str(aRec, 'checkedAt');

      const rawPools = JsonHelper.asArray(aRec['pools']);
      for (let p = 0; p < rawPools.length; p++) {
        const pRec = JsonHelper.asRecord(rawPools[p]);
        if (!pRec) {
          continue;
        }
        const pool = new AgyQuotaPoolItem();
        pool.id = JsonHelper.str(pRec, 'id');
        pool.label = JsonHelper.str(pRec, 'label', pool.id);
        const rawWindows = JsonHelper.asArray(pRec['windows']);
        for (let w = 0; w < rawWindows.length; w++) {
          const wRec = JsonHelper.asRecord(rawWindows[w]);
          if (!wRec) {
            continue;
          }
          const win = new AgyQuotaWindowItem();
          win.id = JsonHelper.str(wRec, 'id');
          win.label = JsonHelper.str(wRec, 'label', win.id);
          const usedRaw = wRec['usedPct'];
          if (typeof usedRaw === 'number' && Number.isFinite(usedRaw)) {
            win.hasUsedPct = true;
            win.usedPct = usedRaw;
          }
          const remRaw = wRec['remainingPct'];
          if (typeof remRaw === 'number' && Number.isFinite(remRaw)) {
            win.hasRemainingPct = true;
            win.remainingPct = remRaw;
          }
          win.resetsAt = JsonHelper.str(wRec, 'resetsAt');
          win.disabled = JsonHelper.bool(wRec, 'disabled', false);
          pool.windows.push(win);
        }
        acc.pools.push(pool);
      }
      out.accounts.push(acc);
    }

    const rawInstances = JsonHelper.asArray(rec['runningInstances']);
    for (let i = 0; i < rawInstances.length; i++) {
      const iRec = JsonHelper.asRecord(rawInstances[i]);
      if (!iRec) {
        continue;
      }
      const inst = new AgyRunningInstanceItem();
      inst.pid = Math.floor(JsonHelper.num(iRec, 'pid', 0));
      inst.mode = JsonHelper.str(iRec, 'mode');
      inst.cwd = JsonHelper.str(iRec, 'cwd');
      const instNumRaw = iRec['accountNumber'];
      if (typeof instNumRaw === 'number' && Number.isFinite(instNumRaw)) {
        inst.hasAccountNumber = true;
        inst.accountNumber = Math.floor(instNumRaw);
      }
      out.runningInstances.push(inst);
    }

    return out;
  }

  /**
   * 通过电脑主机 Paseo Daemon 的 agy-accounts 插件读取账号及额度。
   * 所有网络与 Clash 节点选择均在电脑主机端完成，鸿蒙端不直接访问外网。
   */
  public async fetchAgyAccounts(refresh: boolean = false): Promise<AgyAccountsPayload | null> {
    if (this.connState.status !== 'connected') {
      return this.getCachedAgyAccounts();
    }
    try {
      const inputObj: Record<string, Object> = refresh ? { 'refresh': true } : {};
      const outRec = await this.invokePluginRpcRaw(
        AGY_ACCOUNTS_PLUGIN_ID,
        'agy.accounts.list',
        inputObj,
        refresh ? 65000 : 18000
      );
      const parsed = this.parseAgyAccountsPayload(outRec);
      this.agyAccountsCache = parsed;
      this.agyAccountsPluginAvailable = true;
      this.emitAgyAccountsChanged();
      return parsed.clone();
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      hilog.warn(DOMAIN, TAG, 'fetchAgyAccounts error: %{public}s', msg);
      if (this.isPluginUnavailableError(msg)) {
        this.agyAccountsPluginAvailable = false;
        this.agyAccountsCache = null;
        this.emitAgyAccountsChanged();
        return null;
      }
      if (refresh) {
        throw new Error(msg);
      }
      return this.getCachedAgyAccounts();
    }
  }

  public async startAgyAccountSwitch(accountNumber: number): Promise<AgySwitchStartResult> {
    const inputObj: Record<string, Object> = { 'number': accountNumber };
    const outRec = await this.invokePluginRpcRaw(
      AGY_ACCOUNTS_PLUGIN_ID,
      'agy.accounts.switch',
      inputObj,
      20000
    );
    const res = new AgySwitchStartResult();
    res.ok = JsonHelper.bool(outRec, 'ok', false);
    res.started = JsonHelper.bool(outRec, 'started', false);
    res.message = JsonHelper.str(outRec, 'message');
    return res;
  }

  public async getAgySwitchStatus(): Promise<AgySwitchStatus> {
    const emptyInput: Record<string, Object> = {};
    const outRec = await this.invokePluginRpcRaw(
      AGY_ACCOUNTS_PLUGIN_ID,
      'agy.accounts.switch-status',
      emptyInput,
      8000
    );
    const st = new AgySwitchStatus();
    const rawStatus = JsonHelper.str(outRec, 'status', 'idle');
    if (rawStatus === 'running' || rawStatus === 'success' || rawStatus === 'error') {
      st.status = rawStatus as AgySwitchJobStatus;
    } else {
      st.status = 'idle';
    }
    const numRaw = outRec['number'];
    if (typeof numRaw === 'number' && Number.isFinite(numRaw)) {
      st.hasNumber = true;
      st.accountNumber = Math.floor(numRaw);
    }
    st.stage = JsonHelper.str(outRec, 'stage');
    st.message = JsonHelper.str(outRec, 'message');
    st.updatedAt = JsonHelper.str(outRec, 'updatedAt');
    return st;
  }

  public async getAgyLoginCommand(): Promise<AgyLoginCommandResult> {
    const emptyInput: Record<string, Object> = {};
    const outRec = await this.invokePluginRpcRaw(
      AGY_ACCOUNTS_PLUGIN_ID,
      'agy.accounts.login-command',
      emptyInput,
      25000
    );
    const res = new AgyLoginCommandResult();
    res.ok = JsonHelper.bool(outRec, 'ok', false);
    res.command = JsonHelper.str(outRec, 'command');
    const rawArgs = JsonHelper.asArray(outRec['args']);
    for (let i = 0; i < rawArgs.length; i++) {
      if (typeof rawArgs[i] === 'string') {
        res.args.push(rawArgs[i] as string);
      }
    }
    res.message = JsonHelper.str(outRec, 'message');
    res.node = JsonHelper.str(outRec, 'node');
    return res;
  }

  public async addAgyAccount(
    slot: number = 0,
    expectedEmail: string = '',
    hasRestoreActive: boolean = false,
    restoreActive: number = 0
  ): Promise<AgyAccountMutationResult> {
    const inputObj: Record<string, Object> = {};
    if (slot > 0) {
      inputObj['slot'] = slot;
    }
    if (expectedEmail.trim().length > 0) {
      inputObj['expectedEmail'] = expectedEmail.trim();
    }
    if (hasRestoreActive && restoreActive > 0) {
      inputObj['restoreActive'] = restoreActive;
    }
    const outRec = await this.invokePluginRpcRaw(
      AGY_ACCOUNTS_PLUGIN_ID,
      'agy.accounts.add',
      inputObj,
      130000
    );
    const res = new AgyAccountMutationResult();
    res.ok = JsonHelper.bool(outRec, 'ok', false);
    res.message = JsonHelper.str(outRec, 'message');
    const payloadRec = JsonHelper.asRecord(outRec['payload']);
    if (payloadRec) {
      const parsed = this.parseAgyAccountsPayload(payloadRec);
      res.payload = parsed;
      this.agyAccountsCache = parsed;
      this.agyAccountsPluginAvailable = true;
      this.emitAgyAccountsChanged();
    }
    return res;
  }

  public async removeAgyAccount(accountNumber: number): Promise<AgyAccountMutationResult> {
    const inputObj: Record<string, Object> = { 'number': accountNumber };
    const outRec = await this.invokePluginRpcRaw(
      AGY_ACCOUNTS_PLUGIN_ID,
      'agy.accounts.remove',
      inputObj,
      25000
    );
    const res = new AgyAccountMutationResult();
    res.ok = JsonHelper.bool(outRec, 'ok', false);
    res.message = JsonHelper.str(outRec, 'message');
    const payloadRec = JsonHelper.asRecord(outRec['payload']);
    if (payloadRec) {
      const parsed = this.parseAgyAccountsPayload(payloadRec);
      res.payload = parsed;
      this.agyAccountsCache = parsed;
      this.agyAccountsPluginAvailable = true;
      this.emitAgyAccountsChanged();
    }
    return res;
  }

  public async readAgyDisplaySettings(): Promise<AgyAccountsDisplaySettings> {
    const out = new AgyAccountsDisplaySettings();
    if (this.connState.status !== 'connected') {
      return out;
    }
    try {
      const emptyInput: Record<string, Object> = {};
      const outRec = await this.invokePluginRpcRaw(
        AGY_ACCOUNTS_PLUGIN_ID,
        'settings.display.read',
        emptyInput,
        10000
      );
      const status = JsonHelper.str(outRec, 'status');
      out.revision = JsonHelper.str(outRec, 'revision');
      if (status === 'ready') {
        const vals = JsonHelper.asRecord(outRec['values']);
        const modeRaw = JsonHelper.str(vals, 'displayMode', 'used');
        out.displayMode = modeRaw === 'remaining' ? 'remaining' : 'used';
        const intervalRaw = vals ? vals['refreshIntervalMinutes'] : undefined;
        if (typeof intervalRaw === 'number' && Number.isFinite(intervalRaw)) {
          out.refreshIntervalMinutes = Math.max(0, Math.floor(intervalRaw));
        } else {
          out.refreshIntervalMinutes = AGY_DEFAULT_REFRESH_INTERVAL_MINUTES;
        }
        out.ready = true;
      }
    } catch (_e) {
      // 插件未启用或旧版本宿主时保留默认设置
    }
    return out;
  }

  public async writeAgyDisplaySettings(
    revision: string,
    displayMode: AgyQuotaDisplayMode,
    refreshIntervalMinutes: number
  ): Promise<AgyAccountsDisplaySettings> {
    let activeRevision = revision;
    if (activeRevision.length === 0) {
      const current = await this.readAgyDisplaySettings();
      activeRevision = current.revision;
    }
    const attemptWrite = async (rev: string): Promise<Record<string, Object>> => {
      const valuesObj: Record<string, Object> = {
        'displayMode': displayMode,
        'refreshIntervalMinutes': Math.max(0, Math.floor(refreshIntervalMinutes))
      };
      const inputObj: Record<string, Object> = {
        'revision': rev,
        'values': valuesObj
      };
      return await this.invokePluginRpcRaw(
        AGY_ACCOUNTS_PLUGIN_ID,
        'settings.display.write',
        inputObj,
        10000
      );
    };

    let outRec = await attemptWrite(activeRevision);
    if (JsonHelper.str(outRec, 'status') === 'conflict') {
      const fresh = await this.readAgyDisplaySettings();
      if (fresh.revision.length > 0) {
        outRec = await attemptWrite(fresh.revision);
      }
    }

    const res = new AgyAccountsDisplaySettings();
    res.displayMode = displayMode;
    res.refreshIntervalMinutes = Math.max(0, Math.floor(refreshIntervalMinutes));
    const status = JsonHelper.str(outRec, 'status');
    if (status === 'saved') {
      res.revision = JsonHelper.str(outRec, 'revision');
      const vals = JsonHelper.asRecord(outRec['values']);
      if (vals) {
        const modeRaw = JsonHelper.str(vals, 'displayMode', displayMode);
        res.displayMode = modeRaw === 'remaining' ? 'remaining' : 'used';
        const intervalRaw = vals['refreshIntervalMinutes'];
        if (typeof intervalRaw === 'number' && Number.isFinite(intervalRaw)) {
          res.refreshIntervalMinutes = Math.max(0, Math.floor(intervalRaw));
        }
      }
      res.ready = true;
      return res;
    }
    throw new Error(JsonHelper.str(outRec, 'error', '保存插件设置失败'));
  }

  /**
   * 在电脑主机创建终端（用于 agy login 经主机 Clash 节点完成 OAuth 授权）
   */
  public async createHostTerminal(
    cwd: string,
    name: string,
    command: string,
    args: Array<string>,
    workspaceId: string = ''
  ): Promise<string> {
    const reqId = this.nextRequestId('term');
    const reqObj: Record<string, Object> = {
      'type': 'create_terminal_request',
      'requestId': reqId,
      'cwd': cwd,
      'name': name,
      'command': command,
      'args': args
    };
    if (workspaceId.trim().length > 0) {
      reqObj['workspaceId'] = workspaceId.trim();
    }
    const payload = await this.sendRpc(reqId, 'create_terminal_response', reqObj, 20000);
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    const termRec = JsonHelper.asRecord(payload['terminal']);
    const termId = JsonHelper.str(termRec, 'id');
    if (termId.length === 0) {
      throw new Error('主机未能创建登录终端');
    }
    return termId;
  }

  /**
   * 抓取电脑主机终端输出行（用于轮询 agy login 授权状态）
   */
  public async captureHostTerminal(terminalId: string, stripAnsi: boolean = true): Promise<Array<string>> {
    const reqId = this.nextRequestId('tcap');
    const reqObj: Record<string, Object> = {
      'type': 'capture_terminal_request',
      'requestId': reqId,
      'terminalId': terminalId,
      'stripAnsi': stripAnsi
    };
    const payload = await this.sendRpc(reqId, 'capture_terminal_response', reqObj, 10000);
    const rawLines = JsonHelper.asArray(payload['lines']);
    const lines: Array<string> = [];
    for (let i = 0; i < rawLines.length; i++) {
      if (typeof rawLines[i] === 'string') {
        lines.push(rawLines[i] as string);
      }
    }
    return lines;
  }

  private async invokePluginRpc(
    pluginId: string,
    method: string,
    inputObj: Record<string, Object>,
    timeoutMs: number = 12000
  ): Promise<Record<string, Object>> {
    const reqId = this.nextRequestId('plg');
    const reqObj: Record<string, Object> = {
      'type': 'plugin.rpc.invoke.request',
      'requestId': reqId,
      'pluginId': pluginId,
      'method': method,
      'input': inputObj
    };
    const payload = await this.sendRpc(reqId, 'plugin.rpc.invoke.response', reqObj, timeoutMs);
    const rpcErr = JsonHelper.str(payload, 'error');
    if (rpcErr.length > 0) {
      throw new Error(rpcErr);
    }
    const outputRec = JsonHelper.asRecord(payload['output']);
    if (!outputRec) {
      return {};
    }
    const outErr = JsonHelper.str(outputRec, 'error');
    if (outErr.length > 0) {
      throw new Error(outErr);
    }
    return outputRec;
  }

  private async subscribeBotChanges(): Promise<void> {
    if (this.connState.status !== 'connected') {
      return;
    }
    try {
      const reqId = this.nextRequestId('bsub');
      const emptyInput: Record<string, Object> = {};
      const reqObj: Record<string, Object> = {
        'type': 'plugin.rpc.subscribe.request',
        'requestId': reqId,
        'pluginId': PERSONAL_ASSISTANTS_PLUGIN_ID,
        'method': 'assistant-changes',
        'input': emptyInput
      };
      const payload = await this.sendRpc(reqId, 'plugin.rpc.subscribe.response', reqObj, 8000);
      const subId = JsonHelper.str(payload, 'subscriptionId');
      if (subId.length > 0) {
        this.botChangeSubId = subId;
      }
    } catch (_e) {
      // 主机未安装 personal-assistants 插件时静默忽略
    }
  }

  private scheduleBotsRefresh(): void {
    if (this.botRefreshTimer >= 0) {
      return;
    }
    this.botRefreshTimer = setTimeout(() => {
      this.botRefreshTimer = -1;
      if (this.connState.status === 'connected') {
        this.fetchBots().catch(() => {});
      }
    }, 250);
  }

  private parseBotSummary(rec: Record<string, Object>, fallbackHostId: string): BotSummary {
    const bot = new BotSummary();
    bot.id = JsonHelper.str(rec, 'id');
    bot.name = JsonHelper.str(rec, 'name', bot.id);
    bot.role = JsonHelper.str(rec, 'role');
    bot.delegationNote = JsonHelper.str(rec, 'delegationNote');
    bot.color = JsonHelper.str(rec, 'color', DEFAULT_BOT_COLOR);
    bot.portrait = JsonHelper.str(rec, 'portrait', 'bean');
    bot.primary = JsonHelper.bool(rec, 'primary', false);
    bot.agentId = JsonHelper.str(rec, 'agentId');
    bot.hostId = JsonHelper.str(rec, 'hostId', fallbackHostId);
    bot.hostLabel = JsonHelper.str(rec, 'hostLabel');
    bot.running = JsonHelper.bool(rec, 'running', false);
    bot.waiting = JsonHelper.bool(rec, 'waiting', false);
    bot.offline = JsonHelper.bool(rec, 'offline', false);
    bot.archivedAt = JsonHelper.str(rec, 'archivedAt');
    bot.isTeam = false;
    const unreadRec = JsonHelper.asRecord(rec['unread']);
    if (unreadRec) {
      bot.unreadId = JsonHelper.str(unreadRec, 'id');
      bot.unreadFailed = JsonHelper.bool(unreadRec, 'failed', false);
      bot.unreadPermission = JsonHelper.bool(unreadRec, 'permission', false);
      bot.unreadAgentId = JsonHelper.str(unreadRec, 'agentId');
    }
    return bot;
  }

  /**
   * 拉取 Windows/PC Paseo 宿主 personal-assistants 插件中的 Bot 与 Team 列表
   */
  public async fetchBots(): Promise<Array<BotSummary>> {
    if (this.connState.status !== 'connected') {
      return this.getCachedBots();
    }
    try {
      const listInput: Record<string, Object> = { 'op': 'list' };
      const outputRec = await this.invokePluginRpc(PERSONAL_ASSISTANTS_PLUGIN_ID, 'assistants', listInput, 10000);
      const rawBots = JsonHelper.asArray(outputRec['bots']);
      const fallbackHostId = this.connState.serverId;
      const botById: Map<string, BotSummary> = new Map<string, BotSummary>();
      const activeBots: Array<BotSummary> = [];

      for (let i = 0; i < rawBots.length; i++) {
        const rec = JsonHelper.asRecord(rawBots[i]);
        if (!rec) {
          continue;
        }
        const parsed = this.parseBotSummary(rec, fallbackHostId);
        if (parsed.id.length === 0) {
          continue;
        }
        botById.set(parsed.id, parsed);
        if (!parsed.isArchived()) {
          activeBots.push(parsed);
        }
      }

      // 同步拉取 Teams（可选，支持多 Bot 协作团队直接进入聊天）
      const activeTeams: Array<BotSummary> = [];
      const seenTeamIds: Set<string> = new Set<string>();
      try {
        const teamInput: Record<string, Object> = { 'op': 'list' };
        const teamOutput = await this.invokePluginRpc(PERSONAL_ASSISTANTS_PLUGIN_ID, 'teams', teamInput, 8000);
        const rawSessions = JsonHelper.asArray(teamOutput['sessions']);
        const sessionByTeamId: Map<string, Record<string, Object>> = new Map<string, Record<string, Object>>();
        for (let i = 0; i < rawSessions.length; i++) {
          const sRec = JsonHelper.asRecord(rawSessions[i]);
          if (sRec) {
            const tid = JsonHelper.str(sRec, 'team');
            if (tid.length > 0) {
              sessionByTeamId.set(tid, sRec);
            }
          }
        }
        const rawTeams = JsonHelper.asArray(teamOutput['teams']);
        for (let i = 0; i < rawTeams.length; i++) {
          const tRec = JsonHelper.asRecord(rawTeams[i]);
          if (!tRec) {
            continue;
          }
          const tId = JsonHelper.str(tRec, 'id');
          const archivedAt = JsonHelper.str(tRec, 'archivedAt');
          if (tId.length === 0 || archivedAt.length > 0 || seenTeamIds.has(tId)) {
            continue;
          }
          seenTeamIds.add(tId);
          const team = new BotSummary();
          team.id = tId;
          team.name = JsonHelper.str(tRec, 'name', 'Bot 团队');
          team.role = JsonHelper.str(tRec, 'instructions');
          team.color = '#6366F1';
          team.agentId = JsonHelper.str(tRec, 'agentId');
          team.hostId = fallbackHostId;
          team.isTeam = true;
          const rawMembers = JsonHelper.asArray(tRec['members']);
          for (let m = 0; m < rawMembers.length; m++) {
            const mId = typeof rawMembers[m] === 'string' ? (rawMembers[m] as string) : '';
            if (mId.length > 0) {
              team.memberIds.push(mId);
              const memberBot = botById.get(mId);
              if (memberBot && memberBot.name.length > 0) {
                team.memberNames.push(memberBot.name);
              }
            }
          }
          const sess = sessionByTeamId.get(tId);
          if (sess) {
            team.running = JsonHelper.bool(sess, 'running', false);
            const mainId = JsonHelper.str(sess, 'main');
            if (mainId.length > 0) {
              team.agentId = mainId;
            }
            const unreadStr = JsonHelper.str(sess, 'unread');
            if (unreadStr.length > 0) {
              team.unreadId = unreadStr;
            }
            const approvalsRec = JsonHelper.asRecord(sess['approvals']);
            if (approvalsRec && Object.keys(approvalsRec).length > 0) {
              team.waiting = true;
            }
          }
          activeTeams.push(team);
        }
      } catch (_teamErr) {
        // 降级读取 assistants.list 返回的 teamPreviews
        const previews = JsonHelper.asArray(outputRec['teamPreviews']);
        for (let i = 0; i < previews.length; i++) {
          const tRec = JsonHelper.asRecord(previews[i]);
          if (!tRec) {
            continue;
          }
          const tId = JsonHelper.str(tRec, 'id');
          const archivedAt = JsonHelper.str(tRec, 'archivedAt');
          if (tId.length === 0 || archivedAt.length > 0 || seenTeamIds.has(tId)) {
            continue;
          }
          seenTeamIds.add(tId);
          const team = new BotSummary();
          team.id = tId;
          team.name = JsonHelper.str(tRec, 'name', 'Bot 团队');
          team.color = '#6366F1';
          team.agentId = JsonHelper.str(tRec, 'agentId');
          team.hostId = JsonHelper.str(tRec, 'hostId', fallbackHostId);
          team.isTeam = true;
          const rawMembers = JsonHelper.asArray(tRec['members']);
          for (let m = 0; m < rawMembers.length; m++) {
            const mId = typeof rawMembers[m] === 'string' ? (rawMembers[m] as string) : '';
            if (mId.length > 0) {
              team.memberIds.push(mId);
              const memberBot = botById.get(mId);
              if (memberBot && memberBot.name.length > 0) {
                team.memberNames.push(memberBot.name);
              }
            }
          }
          activeTeams.push(team);
        }
      }

      // 主 Bot 置前，其余个人 Bot 次之，团队置于后方
      activeBots.sort((a: BotSummary, b: BotSummary) => {
        if (a.primary !== b.primary) {
          return a.primary ? -1 : 1;
        }
        return a.name.localeCompare(b.name);
      });
      activeTeams.sort((a: BotSummary, b: BotSummary) => a.name.localeCompare(b.name));

      const prevBotsByKey = new Map<string, BotSummary>();
      for (let i = 0; i < this.botsCache.length; i++) {
        const prevBot = this.botsCache[i];
        prevBotsByKey.set(`${prevBot.isTeam ? 'team' : 'bot'}:${prevBot.hostId}:${prevBot.id}`, prevBot);
      }

      const merged: Array<BotSummary> = [];
      for (let i = 0; i < activeBots.length; i++) {
        merged.push(activeBots[i]);
      }
      for (let i = 0; i < activeTeams.length; i++) {
        merged.push(activeTeams[i]);
      }
      const hadHydratedBots = this.hasHydratedBotsOnce;
      this.botsCache = merged;
      this.botsPluginAvailable = true;
      this.hasHydratedBotsOnce = true;

      if (hadHydratedBots && this.context) {
        this.notifyBotStateTransitions(prevBotsByKey, merged);
      } else {
        for (let i = 0; i < merged.length; i++) {
          if (merged[i].hasUnread()) {
            this.notifiedBotUnreadIds.add(merged[i].unreadId);
          }
        }
      }

      this.emitBotsChanged();
      return this.getCachedBots();
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      hilog.warn(DOMAIN, TAG, 'fetchBots unavailable: %{public}s', msg);
      if (
        msg.indexOf('not installed') >= 0 ||
        msg.indexOf('not found') >= 0 ||
        msg.indexOf('UNKNOWN_PLUGIN') >= 0 ||
        msg.indexOf('PLUGIN_NOT_FOUND') >= 0 ||
        msg.indexOf('disabled') >= 0
      ) {
        this.botsPluginAvailable = false;
        this.botsCache = [];
        this.emitBotsChanged();
      }
      return this.getCachedBots();
    }
  }

  /**
   * 打开指定 Bot 或 Team 的主对话会话，返回可直接进入 NativeChatPage 的 agentId
   */
  public async openBotChat(bot: BotSummary): Promise<string> {
    if (bot.isTeam) {
      const inputObj: Record<string, Object> = {
        'op': 'open',
        'id': bot.id
      };
      if (bot.hostId.length > 0 && bot.hostId !== this.connState.serverId) {
        inputObj['hostId'] = bot.hostId;
      }
      const outRec = await this.invokePluginRpc(PERSONAL_ASSISTANTS_PLUGIN_ID, 'teams', inputObj, 15000);
      const mainId = JsonHelper.str(outRec, 'main', bot.agentId);
      if (mainId.length === 0) {
        throw new Error('未能打开该团队的会话');
      }
      this.scheduleBotsRefresh();
      return mainId;
    }

    const inputObj: Record<string, Object> = {
      'op': 'open',
      'id': bot.id
    };
    if (bot.hostId.length > 0 && bot.hostId !== this.connState.serverId) {
      inputObj['hostId'] = bot.hostId;
    }
    const outRec = await this.invokePluginRpc(PERSONAL_ASSISTANTS_PLUGIN_ID, 'assistants', inputObj, 15000);
    const agentRec = JsonHelper.asRecord(outRec['agent']);
    const mainAgentId = JsonHelper.str(agentRec, 'id', bot.agentId);
    if (mainAgentId.length === 0) {
      throw new Error('未能打开该 Bot 的会话');
    }

    // 与 PC 侧栏一致：若存在待审批/待确认子会话，优先打开对应会话
    let targetAgentId = mainAgentId;
    const waitingIds = JsonHelper.asArray(outRec['waitingAgentIds']);
    for (let i = 0; i < waitingIds.length; i++) {
      const wid = typeof waitingIds[i] === 'string' ? (waitingIds[i] as string) : '';
      if (wid.length > 0 && this.agentsMap.has(wid)) {
        targetAgentId = wid;
        break;
      }
    }
    if (targetAgentId === mainAgentId && bot.unreadAgentId.length > 0 && this.agentsMap.has(bot.unreadAgentId)) {
      targetAgentId = bot.unreadAgentId;
    }

    if (bot.hasUnread()) {
      const viewedInput: Record<string, Object> = {
        'op': 'viewed',
        'id': bot.id,
        'agentId': targetAgentId,
        'resultId': bot.unreadId
      };
      if (bot.hostId.length > 0 && bot.hostId !== this.connState.serverId) {
        viewedInput['hostId'] = bot.hostId;
      }
      this.invokePluginRpc(PERSONAL_ASSISTANTS_PLUGIN_ID, 'assistants', viewedInput, 6000)
        .then(() => {
          this.scheduleBotsRefresh();
        })
        .catch(() => {});
    } else if (mainAgentId !== bot.agentId) {
      this.scheduleBotsRefresh();
    }
    return targetAgentId;
  }

  /**
   * 查询聊天输入框「+ -> 添加 Bot」可选的本地 Bot 委派目标
   */
  public async searchBotDelegationTargets(query: string = ''): Promise<Array<BotDelegationTarget>> {
    if (this.connState.status !== 'connected') {
      return [];
    }
    const inputObj: Record<string, Object> = { 'query': query };
    const outRec = await this.invokePluginRpc(PERSONAL_ASSISTANTS_PLUGIN_ID, 'bot-delegation-targets', inputObj, 8000);
    const itemsArr = JsonHelper.asArray(outRec['items']);
    const colorMap: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < this.botsCache.length; i++) {
      const b = this.botsCache[i];
      if (!b.isTeam && b.id.length > 0) {
        colorMap.set(b.id, b.getAccentColor());
      }
    }
    const out: Array<BotDelegationTarget> = [];
    for (let i = 0; i < itemsArr.length; i++) {
      const rec = JsonHelper.asRecord(itemsArr[i]);
      if (!rec) {
        continue;
      }
      const id = JsonHelper.str(rec, 'id');
      const title = JsonHelper.str(rec, 'title');
      if (id.length === 0 || title.length === 0) {
        continue;
      }
      const subtitle = JsonHelper.str(rec, 'subtitle');
      const url = JsonHelper.str(rec, 'url', `paseo-bot:${id}`);
      const text = JsonHelper.str(rec, 'text');
      const identifier = JsonHelper.str(rec, 'identifier');
      const resourceType = JsonHelper.str(rec, 'resourceType', BOT_DELEGATION_ATTACHMENT_TYPE);
      const color = colorMap.get(id) ?? DEFAULT_BOT_COLOR;
      out.push(new BotDelegationTarget(id, title, subtitle, url, text, identifier, resourceType, color));
    }
    return out;
  }

  /**
   * 同步写入 Agent 的 Bot 委派目标元数据（对齐 PC SyncDelegationAttachment，防改名/同名误委派）
   */
  public async setBotDelegationSelection(agentId: string, botId: string, botName: string): Promise<void> {
    if (agentId.length === 0 || botId.length === 0 || botName.length === 0) {
      return;
    }
    const reqId = this.nextRequestId('ameta');
    const selectionObj: Record<string, Object> = {
      'id': botId,
      'name': botName
    };
    const patchObj: Record<string, Object> = {};
    patchObj[DELEGATION_SELECTION_KEY] = selectionObj;
    const reqObj: Record<string, Object> = {
      'type': 'agent.metadata.update.request',
      'requestId': reqId,
      'agentId': agentId,
      'patch': patchObj
    };
    const payload = await this.sendRpc(reqId, 'agent.metadata.update.response', reqObj, 10000);
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
  }

  public async fetchWorkspaces(subscribe: boolean = true, emit: boolean = true): Promise<Array<WorkspaceSummary>> {
    const reqId = this.nextRequestId('ws');
    const sortRule: Record<string, Object> = {
      'key': 'activity_at',
      'direction': 'desc'
    };
    const pageObj: Record<string, Object> = { 'limit': 150 };
    const reqObj: Record<string, Object> = {
      'type': 'fetch_workspaces_request',
      'requestId': reqId,
      'sort': [sortRule],
      'page': pageObj
    };
    if (subscribe) {
      reqObj['subscribe'] = new Object();
    }
    const payload = await this.sendRpc(reqId, 'fetch_workspaces_response', reqObj);
    const entries = JsonHelper.asArray(payload['entries']);
    const pendingUndoSnapshots: Array<WorkspaceSummary> = [];
    this.pendingUndoWorkspaceIds.forEach((id: string) => {
      const cur = this.workspacesMap.get(id);
      if (cur) {
        pendingUndoSnapshots.push(cur.clone());
      }
    });
    this.workspacesMap.clear();
    for (let i = 0; i < entries.length; i++) {
      const rec = JsonHelper.asRecord(entries[i]);
      if (rec) {
        const ws = this.parseWorkspace(rec);
        if (ws.id.length > 0) {
          this.workspacesMap.set(ws.id, ws);
        }
      }
    }
    for (let i = 0; i < pendingUndoSnapshots.length; i++) {
      const p = pendingUndoSnapshots[i];
      const existing = this.workspacesMap.get(p.id);
      if (!existing || existing.archivedAt.trim().length > 0) {
        this.workspacesMap.set(p.id, p);
      }
    }
    this.emptyProjectsMap.clear();
    const emptyProjects = JsonHelper.asArray(payload['emptyProjects']);
    for (let i = 0; i < emptyProjects.length; i++) {
      const pRec = JsonHelper.asRecord(emptyProjects[i]);
      if (pRec) {
        const pid = JsonHelper.str(pRec, 'projectId');
        const pName = JsonHelper.str(pRec, 'projectDisplayName', JsonHelper.str(pRec, 'projectCustomName'));
        const pRoot = JsonHelper.str(pRec, 'projectRootPath');
        const pKind = JsonHelper.str(pRec, 'projectKind');
        if (pid.length > 0) {
          this.emptyProjectsMap.set(pid, new ProjectWorkspaceGroup(pid, pName, pRoot, pKind));
        }
      }
    }
    const sorted = this.buildSortedWorkspaces();
    if (emit) {
      this.emitWorkspacesChanged(sorted);
    }
    return sorted;
  }

  public async fetchAgents(subscribe: boolean = true, emit: boolean = true): Promise<Array<AgentSummary>> {
    const reqId = this.nextRequestId('ag');
    const sortRule: Record<string, Object> = {
      'key': 'updated_at',
      'direction': 'desc'
    };
    const pageObj: Record<string, Object> = { 'limit': 200 };
    const reqObj: Record<string, Object> = {
      'type': 'fetch_agents_request',
      'requestId': reqId,
      'scope': 'active',
      'sort': [sortRule],
      'page': pageObj
    };
    if (this.serverSupportsBackgroundWorkspaces) {
      reqObj['includeBackground'] = true;
    }
    if (subscribe) {
      reqObj['subscribe'] = new Object();
    }
    const payload = await this.sendRpc(reqId, 'fetch_agents_response', reqObj);
    const entries = JsonHelper.asArray(payload['entries']);
    this.agentsMap.clear();
    this.runningAgentIds.clear();
    for (let i = 0; i < entries.length; i++) {
      const entryRec = JsonHelper.asRecord(entries[i]);
      if (!entryRec) {
        continue;
      }
      const agentRec = JsonHelper.asRecord(entryRec['agent']);
      const projectRec = JsonHelper.asRecord(entryRec['project']);
      if (agentRec) {
        const agent = this.parseAgent(agentRec, projectRec);
        if (agent.id.length > 0) {
          this.agentsMap.set(agent.id, agent);
          if (!agent.background && (agent.status === 'running' || agent.status === 'initializing')) {
            this.runningAgentIds.add(agent.id);
          }
        }
      }
    }
    const sorted = this.buildSortedAgents();
    if (emit) {
      this.emitAgentsChanged(sorted);
    }
    return sorted;
  }

  public async fetchProvidersSnapshot(): Promise<Array<ProviderSnapshotItem>> {
    const reqId = this.nextRequestId('prov');
    const reqObj: Record<string, Object> = {
      'type': 'get_providers_snapshot_request',
      'requestId': reqId
    };
    const payload = await this.sendRpc(reqId, 'get_providers_snapshot_response', reqObj);
    return this.applyProvidersSnapshotPayload(payload);
  }

  private applyProvidersSnapshotPayload(payload: Record<string, Object>): Array<ProviderSnapshotItem> {
    const entries = JsonHelper.asArray(payload['entries']);
    const list: Array<ProviderSnapshotItem> = [];
    for (let i = 0; i < entries.length; i++) {
      const rec = JsonHelper.asRecord(entries[i]);
      if (!rec) {
        continue;
      }
      const providerId = JsonHelper.str(rec, 'provider');
      if (providerId.length === 0) {
        continue;
      }
      const enabled = JsonHelper.bool(rec, 'enabled', true);
      const status = JsonHelper.str(rec, 'status', 'ready');
      if (!enabled || status === 'unavailable') {
        continue;
      }
      const item = new ProviderSnapshotItem(
        providerId,
        JsonHelper.str(rec, 'label', providerId),
        status,
        enabled,
        JsonHelper.str(rec, 'defaultModeId')
      );

      const rawModels = JsonHelper.asArray(rec['models']);
      for (let m = 0; m < rawModels.length; m++) {
        const mRec = JsonHelper.asRecord(rawModels[m]);
        if (mRec) {
          const mId = JsonHelper.str(mRec, 'id');
          if (mId.length > 0 && JsonHelper.bool(mRec, 'isSelectable', true)) {
            const rawAliases = JsonHelper.asArray(mRec['aliases']);
            const aliases: Array<string> = [];
            for (let a = 0; a < rawAliases.length; a++) {
              const av = rawAliases[a];
              if (typeof av === 'string' && av.trim().length > 0) {
                aliases.push(av.trim());
              }
            }
            const rawThinking = JsonHelper.asArray(mRec['thinkingOptions']);
            const thinkingOpts: Array<ThinkingOptionItem> = [];
            for (let t = 0; t < rawThinking.length; t++) {
              const tRec = JsonHelper.asRecord(rawThinking[t]);
              if (tRec) {
                const tId = JsonHelper.str(tRec, 'id');
                if (tId.length > 0) {
                  thinkingOpts.push(new ThinkingOptionItem(
                    tId,
                    JsonHelper.str(tRec, 'label', tId),
                    JsonHelper.str(tRec, 'description'),
                    JsonHelper.bool(tRec, 'isDefault', false)
                  ));
                }
              }
            }
            const defaultThinkingId = JsonHelper.str(mRec, 'defaultThinkingOptionId');
            item.models.push(new ProviderModelInfo(
              mId,
              JsonHelper.str(mRec, 'label', mId),
              JsonHelper.bool(mRec, 'isDefault', false),
              aliases,
              thinkingOpts,
              defaultThinkingId
            ));
          }
        }
      }

      const rawModes = JsonHelper.asArray(rec['modes']);
      for (let k = 0; k < rawModes.length; k++) {
        const modeRec = JsonHelper.asRecord(rawModes[k]);
        if (modeRec) {
          const modeId = JsonHelper.str(modeRec, 'id');
          if (modeId.length > 0) {
            item.modes.push(new AgentModeItem(
              modeId,
              JsonHelper.str(modeRec, 'label', modeId),
              JsonHelper.str(modeRec, 'description'),
              JsonHelper.str(modeRec, 'colorTier')
            ));
          }
        }
      }
      list.push(item);
    }
    this.providersCache = list;
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onProvidersChanged) {
        l.onProvidersChanged(list);
      }
    });
    return list;
  }

  public async setWorkspacePinned(workspaceId: string, pinned: boolean): Promise<string> {
    const reqId = this.nextRequestId('pin');
    const reqObj: Record<string, Object> = {
      'type': 'workspace.pin.set.request',
      'workspaceId': workspaceId,
      'pinned': pinned,
      'requestId': reqId
    };
    const payload = await this.sendRpc(reqId, 'workspace.pin.set.response', reqObj);
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    const pinnedAt = JsonHelper.str(payload, 'pinnedAt');
    const ws = this.workspacesMap.get(workspaceId);
    if (ws) {
      const nextWs = ws.clone();
      nextWs.pinnedAt = pinned ? (pinnedAt.length > 0 ? pinnedAt : new Date().toISOString()) : '';
      this.workspacesMap.set(workspaceId, nextWs);
      this.emitAllDirectoryChanged();
    }
    return pinnedAt;
  }

  /**
   * 归档会话（Workspace）：走 Paseo 官方 archive_workspace_request 协议。
   * 默认非强制模式先经 Daemon 安全检查；若存在风险（如未提交改动）会返回 warnings，
   * 由调用方二次确认后传入 force=true 再次归档。
   */
  public async archiveWorkspace(workspaceId: string, force: boolean = false): Promise<WorkspaceArchiveResult> {
    if (workspaceId.trim().length === 0) {
      throw new Error('无效的会话 ID');
    }
    this.pendingUndoWorkspaceIds.delete(workspaceId);
    // 在请求前保存快照：服务端会先推 workspace_update(remove) 再回响应，响应回来时再读 Map 已经拿不到该行
    const prevBeforeArchive = this.workspacesMap.get(workspaceId);
    const reqId = this.nextRequestId('wsarc');
    const reqObj: Record<string, Object> = {
      'type': 'archive_workspace_request',
      'workspaceId': workspaceId,
      'requestId': reqId
    };
    if (force) {
      reqObj['force'] = true;
    }
    // 归档可能等待 worktree 队列与目录清理，给足超时时间
    const payload = await this.sendRpc(reqId, 'archive_workspace_response', reqObj, 180000);
    const warnings: Array<string> = [];
    const rawWarnings = JsonHelper.asArray(payload['warnings']);
    for (let i = 0; i < rawWarnings.length; i++) {
      const wRec = JsonHelper.asRecord(rawWarnings[i]);
      const msg = wRec ? JsonHelper.str(wRec, 'message') : '';
      if (msg.length > 0) {
        warnings.push(msg);
      }
    }
    const archivedAt = JsonHelper.str(payload, 'archivedAt');
    const errorText = JsonHelper.str(payload, 'error');
    const canceled = JsonHelper.bool(payload, 'canceled', false);
    const dirLeft = JsonHelper.asRecord(payload['directoryLeftBehind']);
    const dirLeftReason = dirLeft ? JsonHelper.str(dirLeft, 'reason') : '';

    const result: WorkspaceArchiveResult = {
      workspaceId: workspaceId,
      archivedAt: archivedAt,
      error: errorText,
      warnings: warnings,
      canceled: canceled,
      removedDirectory: JsonHelper.bool(payload, 'removedDirectory', false),
      directoryLeftBehindReason: dirLeftReason
    };

    const succeeded = archivedAt.length > 0 || (!canceled && errorText.length === 0 && warnings.length === 0);
    if (succeeded) {
      if (prevBeforeArchive) {
        this.archivedWorkspaceSnapshots.set(workspaceId, prevBeforeArchive.clone());
      }
      this.workspacesMap.delete(workspaceId);
      this.emitAllDirectoryChanged();
      this.fetchArchivedWorkspaces(this.archivedWorkspacesQuery, false).catch(() => {});
    }
    return result;
  }

  /**
   * 移除项目：走 Paseo 官方 project.remove.request 协议（Daemon v0.1.97+）。
   * Daemon 会归档该项目下全部活跃会话并从项目列表中移除该项目，不会删除磁盘上的项目目录。
   * 非强制模式下若存在风险会话（未提交改动 / 插件拦截等）会返回 blocked，由调用方确认后 force=true 重试。
   */
  public async removeProject(projectId: string, force: boolean = false): Promise<ProjectRemoveResult> {
    if (projectId.trim().length === 0) {
      throw new Error('无效的项目 ID');
    }
    const reqId = this.nextRequestId('prjrm');
    const reqObj: Record<string, Object> = {
      'type': 'project.remove.request',
      'projectId': projectId,
      'requestId': reqId
    };
    if (force) {
      reqObj['force'] = true;
    }
    // 移除项目会逐个归档会话并可能执行 teardown，给足超时时间
    const payload = await this.sendRpc(reqId, 'project.remove.response', reqObj, 300000);
    const removedIds: Array<string> = [];
    const rawRemoved = JsonHelper.asArray(payload['removedWorkspaceIds']);
    for (let i = 0; i < rawRemoved.length; i++) {
      const id = typeof rawRemoved[i] === 'string' ? rawRemoved[i] as string : '';
      if (id.length > 0) {
        removedIds.push(id);
      }
    }
    const blocked: Array<ProjectRemoveBlockedWorkspace> = [];
    const rawBlocked = JsonHelper.asArray(payload['blocked']);
    for (let i = 0; i < rawBlocked.length; i++) {
      const bRec = JsonHelper.asRecord(rawBlocked[i]);
      if (!bRec) {
        continue;
      }
      const warnings: Array<string> = [];
      const rawWarnings = JsonHelper.asArray(bRec['warnings']);
      for (let j = 0; j < rawWarnings.length; j++) {
        const wRec = JsonHelper.asRecord(rawWarnings[j]);
        const msg = wRec ? JsonHelper.str(wRec, 'message') : '';
        if (msg.length > 0) {
          warnings.push(msg);
        }
      }
      blocked.push({ workspaceId: JsonHelper.str(bRec, 'workspaceId'), warnings: warnings });
    }
    const result: ProjectRemoveResult = {
      projectId: projectId,
      accepted: JsonHelper.bool(payload, 'accepted', false),
      error: JsonHelper.str(payload, 'error'),
      removedWorkspaceIds: removedIds,
      blocked: blocked
    };

    // 部分会话可能在被拦截前已归档，无论成败都先把已移除的会话从本地缓存剔除
    for (let i = 0; i < removedIds.length; i++) {
      this.workspacesMap.delete(removedIds[i]);
    }
    if (result.accepted) {
      const staleIds: Array<string> = [];
      this.workspacesMap.forEach((ws: WorkspaceSummary, wsId: string) => {
        if (ws.projectId === projectId) {
          staleIds.push(wsId);
        }
      });
      for (let i = 0; i < staleIds.length; i++) {
        this.workspacesMap.delete(staleIds[i]);
      }
      this.emptyProjectsMap.delete(projectId);
    }
    if (result.accepted || removedIds.length > 0) {
      this.emitAllDirectoryChanged();
      this.fetchArchivedWorkspaces(this.archivedWorkspacesQuery, false).catch(() => {});
      // 后台与服务端对账，确保项目列表与 PC 端一致
      this.fetchWorkspaces(false, true).catch(() => {});
    }
    return result;
  }

  /**
   * 撤销归档会话：走 workspace.archive.undo.request（取消进行中的归档，或恢复已归档会话及其标签）
   */
  public async undoArchiveWorkspace(workspaceId: string): Promise<void> {
    // 立即乐观恢复：先把快照放回列表（带滑入动画），并用 pendingUndo 标记屏蔽撤销完成前的旧归档推送
    const snapshot = this.archivedWorkspaceSnapshots.get(workspaceId);
    this.pendingUndoWorkspaceIds.add(workspaceId);
    if (snapshot) {
      this.workspacesMap.set(workspaceId, snapshot.clone());
      this.emitAllDirectoryChanged();
    }

    try {
      const reqId = this.nextRequestId('wsunarc');
      const reqObj: Record<string, Object> = {
        'type': 'workspace.archive.undo.request',
        'workspaceId': workspaceId,
        'requestId': reqId
      };
      const payload = await this.sendRpc(reqId, 'workspace.archive.undo.response', reqObj, 180000);
      if (!JsonHelper.bool(payload, 'accepted', false)) {
        throw new Error(JsonHelper.str(payload, 'error', '撤销归档失败'));
      }
      this.archivedWorkspaceSnapshots.delete(workspaceId);
      this.removeFromArchivedCache(workspaceId);
      // 服务端确认后再后台对账；对账请求失败不影响已恢复的行展示
      try {
        await Promise.all([
          this.fetchWorkspaces(false, false),
          this.fetchAgents(false, false)
        ]);
        this.emitAllDirectoryChanged();
      } catch (_syncErr) {
      }
    } catch (err) {
      // 撤销真正失败时回滚刚乐观恢复的行
      if (snapshot) {
        this.workspacesMap.delete(workspaceId);
        this.emitAllDirectoryChanged();
      }
      throw err instanceof Error ? err : new Error('撤销归档失败');
    } finally {
      this.pendingUndoWorkspaceIds.delete(workspaceId);
    }
  }

  /**
   * 重命名会话（Workspace）：走 Paseo 官方 workspace.title.set.request 协议
   * 传空字符串会清除自定义标题并恢复自动派生名称。
   */
  public async renameWorkspace(workspaceId: string, newTitle: string): Promise<string> {
    if (workspaceId.trim().length === 0) {
      throw new Error('无效的会话 ID');
    }
    const existingBefore = this.workspacesMap.get(workspaceId);
    const prevCustomTitle = existingBefore ? existingBefore.title.trim() : '';
    const reqId = this.nextRequestId('wsren');
    const trimmed = newTitle.trim();
    const reqObj: Record<string, Object> = {
      'type': 'workspace.title.set.request',
      'workspaceId': workspaceId,
      'title': trimmed,
      'requestId': reqId
    };
    const payload = await this.sendRpc(reqId, 'workspace.title.set.response', reqObj);
    if (!JsonHelper.bool(payload, 'accepted', true)) {
      throw new Error(JsonHelper.str(payload, 'error', '重命名会话失败'));
    }
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    const resolvedTitle = trimmed.length === 0 ? '' : JsonHelper.str(payload, 'title', trimmed).trim();
    if (resolvedTitle.length > 0) {
      this.autoNamedWorkspaceIds.add(workspaceId);
      this.pendingAutoTitleWorkspaceIds.delete(workspaceId);
    } else {
      this.inFlightAutoTitles.delete(workspaceId);
    }
    const ws = this.workspacesMap.get(workspaceId);
    if (ws) {
      const nextWs = ws.clone();
      if (resolvedTitle.length > 0) {
        nextWs.title = resolvedTitle;
        nextWs.name = resolvedTitle;
      } else {
        nextWs.title = '';
        if (nextWs.name.trim().length === 0 || (prevCustomTitle.length > 0 && nextWs.name.trim() === prevCustomTitle)) {
          nextWs.name = nextWs.branch.length > 0 ? nextWs.branch : nextWs.projectDisplayName;
        }
      }
      this.workspacesMap.set(workspaceId, nextWs);
      this.emitAllDirectoryChanged();
      return nextWs.getDisplayName();
    }
    return resolvedTitle;
  }

  /**
   * 重命名标签/Agent 会话：走 Paseo 官方 update_agent_request 协议
   */
  public async renameAgent(agentId: string, newName: string): Promise<string> {
    if (agentId.trim().length === 0) {
      throw new Error('无效的标签 ID');
    }
    const trimmed = newName.trim();
    if (trimmed.length === 0) {
      throw new Error('名称不能为空');
    }
    const reqId = this.nextRequestId('agren');
    const reqObj: Record<string, Object> = {
      'type': 'update_agent_request',
      'agentId': agentId,
      'name': trimmed,
      'requestId': reqId
    };
    const payload = await this.sendRpc(reqId, 'update_agent_response', reqObj);
    if (!JsonHelper.bool(payload, 'accepted', true)) {
      throw new Error(JsonHelper.str(payload, 'error', '重命名失败'));
    }
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    const ag = this.agentsMap.get(agentId);
    if (ag) {
      const nextAg = ag.clone();
      nextAg.title = trimmed;
      this.agentsMap.set(agentId, nextAg);
      this.emitAllDirectoryChanged();
    }
    return trimmed;
  }

  public isUnarchiveAgentSupported(): boolean {
    return this.serverSupportsUnarchiveAgent;
  }

  private applyAgentArchivedLocally(agentId: string, archivedAt: string, immediateEmit: boolean): void {
    this.runningAgentIds.delete(agentId);
    if (this.activeSubscribedAgentId === agentId) {
      this.activeSubscribedAgentId = '';
    }
    const existing = this.agentsMap.get(agentId);
    if (existing) {
      const nextAg = existing.clone();
      nextAg.archivedAt = archivedAt;
      nextAg.requiresAttention = false;
      nextAg.attentionReason = '';
      nextAg.pendingPermissions = [];
      if (nextAg.status === 'running' || nextAg.status === 'initializing') {
        nextAg.status = 'closed';
      }
      this.agentsMap.set(agentId, nextAg);
      if (immediateEmit) {
        this.emitAllDirectoryChanged();
      } else {
        this.scheduleDirectoryChanged();
      }
    }
  }

  /**
   * 关闭/归档指定标签（Agent Tab）：走 Paseo 官方 archive_agent_request 协议。
   */
  public async archiveAgent(agentId: string): Promise<string> {
    if (agentId.trim().length === 0) {
      throw new Error('无效的标签 ID');
    }
    const reqId = this.nextRequestId('agarc');
    const reqObj: Record<string, Object> = {
      'type': 'archive_agent_request',
      'agentId': agentId,
      'requestId': reqId
    };
    const payload = await this.sendRpc(reqId, 'agent_archived', reqObj, 60000);
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    const archivedAt = JsonHelper.str(payload, 'archivedAt');
    const resolvedArchivedAt = archivedAt.length > 0 ? archivedAt : new Date().toISOString();
    this.applyAgentArchivedLocally(agentId, resolvedArchivedAt, true);
    return resolvedArchivedAt;
  }

  /**
   * 撤销关闭标签（恢复已归档的 Agent Tab）：走 Paseo 官方 agent.unarchive.request 协议（Daemon v0.23.0+）。
   */
  public async unarchiveAgent(agentId: string): Promise<void> {
    if (agentId.trim().length === 0) {
      throw new Error('无效的标签 ID');
    }
    if (!this.serverSupportsUnarchiveAgent) {
      throw new Error('当前主机版本暂不支持撤销关闭标签');
    }
    const reqId = this.nextRequestId('agunarc');
    const reqObj: Record<string, Object> = {
      'type': 'agent.unarchive.request',
      'agentId': agentId,
      'requestId': reqId
    };
    const payload = await this.sendRpc(reqId, 'agent.unarchive.response', reqObj, 60000);
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    const existing = this.agentsMap.get(agentId);
    if (existing) {
      const nextAg = existing.clone();
      nextAg.archivedAt = '';
      this.agentsMap.set(agentId, nextAg);
      this.emitAllDirectoryChanged();
    }
    try {
      await Promise.all([
        this.fetchAgents(false, false),
        this.fetchWorkspaces(false, false)
      ]);
      this.emitAllDirectoryChanged();
    } catch (_syncErr) {
    }
  }

  /**
   * 清除指定标签（Agent）的待处理提醒状态（走 Paseo 官方 clear_agent_attention 协议）。
   * 若存在未审批的权限请求（permission），则保留待处理状态直至用户完成审批。
   */
  public clearAgentAttentionIfNeeded(agentId: string): void {
    if (agentId.trim().length === 0 || this.connState.status !== 'connected') {
      return;
    }
    this.markBotViewedForAgent(agentId);
    const existing = this.agentsMap.get(agentId);
    if (!existing) {
      return;
    }
    if (!existing.requiresAttention || existing.pendingPermissions.length > 0 || existing.attentionReason === 'permission') {
      return;
    }
    if (this.clearingAttentionIds.has(agentId)) {
      return;
    }
    this.clearAgentAttention(agentId).catch((err: Error) => {
      hilog.warn(DOMAIN, TAG, 'clearAgentAttention warning: %{public}s', err.message);
    });
  }

  public async clearAgentAttention(agentId: string): Promise<void> {
    if (agentId.trim().length === 0) {
      return;
    }
    if (this.clearingAttentionIds.has(agentId)) {
      return;
    }
    this.clearingAttentionIds.add(agentId);

    const prev = this.agentsMap.get(agentId);
    if (prev && prev.requiresAttention && prev.pendingPermissions.length === 0 && prev.attentionReason !== 'permission') {
      const nextAg = prev.clone();
      nextAg.requiresAttention = false;
      nextAg.attentionReason = '';
      this.agentsMap.set(agentId, nextAg);
      this.emitAllDirectoryChanged();
    }

    try {
      const reqId = this.nextRequestId('clratt');
      const reqObj: Record<string, Object> = {
        'type': 'clear_agent_attention',
        'agentId': agentId,
        'requestId': reqId
      };
      const payload = await this.sendRpc(reqId, 'clear_agent_attention_response', reqObj, 15000);
      const agentsArr = JsonHelper.asArray(payload['agents']);
      if (agentsArr.length > 0) {
        for (let i = 0; i < agentsArr.length; i++) {
          const agRec = JsonHelper.asRecord(agentsArr[i]);
          if (agRec) {
            const parsed = this.parseAgent(agRec, null);
            if (parsed.id.length > 0) {
              const cached = this.agentsMap.get(parsed.id);
              if (cached && parsed.projectName.length === 0) {
                parsed.projectName = cached.projectName;
              }
              this.agentsMap.set(parsed.id, parsed);
            }
          }
        }
        this.scheduleDirectoryChanged();
      }
    } finally {
      this.clearingAttentionIds.delete(agentId);
    }
  }

  /**
   * 标为已读（清除整个工作区下所有可清除的未读提醒，走 Paseo 官方 workspace.clear_attention.request 协议，
   * 若旧版守护进程不支持则自动回退到逐个 Agent 调用 clear_agent_attention）。
   */
  public async clearWorkspaceAttention(workspaceId: string): Promise<void> {
    if (workspaceId.trim().length === 0) {
      return;
    }
    const ws = this.workspacesMap.get(workspaceId);
    if (ws) {
      const nextWs = ws.clone();
      if (nextWs.serverStatus === 'attention' || nextWs.serverStatus === 'failed') {
        nextWs.serverStatus = 'done';
      }
      if (nextWs.status === 'attention' || nextWs.status === 'failed') {
        nextWs.status = 'done';
      }
      this.workspacesMap.set(workspaceId, nextWs);
    }

    const clearableAgentIds: Array<string> = [];
    this.agentsMap.forEach((ag: AgentSummary, agId: string) => {
      if (
        ag.workspaceId === workspaceId &&
        ag.requiresAttention &&
        ag.pendingPermissions.length === 0 &&
        ag.attentionReason !== 'permission'
      ) {
        clearableAgentIds.push(agId);
        const nextAg = ag.clone();
        nextAg.requiresAttention = false;
        nextAg.attentionReason = '';
        this.agentsMap.set(agId, nextAg);
      }
    });
    this.emitAllDirectoryChanged();

    try {
      const reqId = this.nextRequestId('wclr');
      const reqObj: Record<string, Object> = {
        'type': 'workspace.clear_attention.request',
        'workspaceId': workspaceId,
        'requestId': reqId
      };
      const payload = await this.sendRpc(reqId, 'workspace.clear_attention.response', reqObj, 15000);
      if (!JsonHelper.bool(payload, 'success', true)) {
        throw new Error(JsonHelper.str(payload, 'error', '标记已读失败'));
      }
    } catch (err) {
      if (clearableAgentIds.length > 0) {
        for (let i = 0; i < clearableAgentIds.length; i++) {
          await this.clearAgentAttention(clearableAgentIds[i]).catch(() => {});
        }
        return;
      }
      const message = err instanceof Error ? err.message : String(err);
      hilog.warn(DOMAIN, TAG, 'clearWorkspaceAttention warning: %{public}s', message);
      throw new Error(message);
    }
  }

  /**
   * 标为未读（走 Paseo 官方 workspace.mark_unread.request 协议，将已完成且已读的会话切回绿色未读态）。
   */
  public async markWorkspaceUnread(workspaceId: string): Promise<void> {
    if (workspaceId.trim().length === 0) {
      return;
    }
    const prevWs = this.workspacesMap.get(workspaceId);
    const prevWsClone = prevWs ? prevWs.clone() : null;
    const prevPrimaryId = prevWs ? prevWs.primaryAgentId : '';
    const prevPrimaryAgent = prevPrimaryId.length > 0 ? this.agentsMap.get(prevPrimaryId) : undefined;
    const prevPrimaryClone = prevPrimaryAgent ? prevPrimaryAgent.clone() : null;

    if (prevWs) {
      const nextWs = prevWs.clone();
      nextWs.serverStatus = 'attention';
      nextWs.status = 'attention';
      this.workspacesMap.set(workspaceId, nextWs);
    }
    if (prevPrimaryAgent && prevPrimaryAgent.status !== 'running' && prevPrimaryAgent.pendingPermissions.length === 0) {
      const nextAg = prevPrimaryAgent.clone();
      nextAg.requiresAttention = true;
      nextAg.attentionReason = 'finished';
      this.agentsMap.set(prevPrimaryId, nextAg);
    }
    this.emitAllDirectoryChanged();

    try {
      const reqId = this.nextRequestId('wunrd');
      const reqObj: Record<string, Object> = {
        'type': 'workspace.mark_unread.request',
        'workspaceId': workspaceId,
        'requestId': reqId
      };
      const payload = await this.sendRpc(reqId, 'workspace.mark_unread.response', reqObj, 15000);
      if (!JsonHelper.bool(payload, 'success', true)) {
        throw new Error(JsonHelper.str(payload, 'error', '标记未读失败'));
      }
    } catch (err) {
      if (prevWsClone) {
        this.workspacesMap.set(workspaceId, prevWsClone);
      }
      if (prevPrimaryClone && prevPrimaryId.length > 0) {
        this.agentsMap.set(prevPrimaryId, prevPrimaryClone);
      }
      this.emitAllDirectoryChanged();
      const message = err instanceof Error ? err.message : String(err);
      hilog.warn(DOMAIN, TAG, 'markWorkspaceUnread warning: %{public}s', message);
      throw new Error(message);
    }
  }

  public async setAgentMode(agentId: string, modeId: string, expectedProvider: string = ''): Promise<void> {
    const reqId = this.nextRequestId('mode');
    const reqObj: Record<string, Object> = {
      'type': 'set_agent_mode_request',
      'agentId': agentId,
      'modeId': modeId,
      'requestId': reqId
    };
    if (expectedProvider.length > 0) {
      reqObj['expectedProvider'] = expectedProvider;
    }
    const payload = await this.sendRpc(reqId, 'set_agent_mode_response', reqObj);
    if (!JsonHelper.bool(payload, 'accepted', true)) {
      throw new Error(JsonHelper.str(payload, 'error', '切换权限模式失败'));
    }
    const ag = this.agentsMap.get(agentId);
    if (ag) {
      ag.currentModeId = modeId;
      this.emitAgentsChanged();
    }
  }

  public async setAgentModel(agentId: string, modelId: string, expectedProvider: string = ''): Promise<void> {
    const reqId = this.nextRequestId('model');
    const reqObj: Record<string, Object> = {
      'type': 'set_agent_model_request',
      'agentId': agentId,
      'modelId': modelId,
      'requestId': reqId
    };
    if (expectedProvider.length > 0) {
      reqObj['expectedProvider'] = expectedProvider;
    }
    const payload = await this.sendRpc(reqId, 'set_agent_model_response', reqObj);
    if (!JsonHelper.bool(payload, 'accepted', true)) {
      throw new Error(JsonHelper.str(payload, 'error', '切换模型失败'));
    }
    const ag = this.agentsMap.get(agentId);
    if (ag) {
      ag.model = modelId;
      this.emitAgentsChanged();
    }
  }

  public async setAgentThinkingOption(
    agentId: string,
    thinkingOptionId: string,
    expectedProvider: string = ''
  ): Promise<string> {
    const reqId = this.nextRequestId('think');
    const reqObj: Record<string, Object> = {
      'type': 'set_agent_thinking_request',
      'agentId': agentId,
      'thinkingOptionId': thinkingOptionId,
      'requestId': reqId
    };
    if (expectedProvider.length > 0) {
      reqObj['expectedProvider'] = expectedProvider;
    }
    const payload = await this.sendRpc(reqId, 'set_agent_thinking_response', reqObj);
    if (!JsonHelper.bool(payload, 'accepted', true)) {
      throw new Error(JsonHelper.str(payload, 'error', '切换思考模式失败'));
    }
    const ag = this.agentsMap.get(agentId);
    if (ag) {
      ag.thinkingOptionId = thinkingOptionId;
      ag.effectiveThinkingOptionId = thinkingOptionId;
      ag.runtimeThinkingOptionId = thinkingOptionId;
      this.emitAgentsChanged();
    }
    const noticeRec = JsonHelper.asRecord(payload['notice']);
    return JsonHelper.str(noticeRec, 'message');
  }

  public async setAgentOptionToggle(
    agentId: string,
    key: string,
    value: boolean,
    expectedProvider: string = ''
  ): Promise<string> {
    let payload: Record<string, Object>;
    if (this.serverSupportsProviderOptionControls && this.serverSupportsAgentConfigApply) {
      const reqId = this.nextRequestId('opt');
      const optionsPatch: Record<string, Object> = {};
      optionsPatch[key] = value;
      const configObj: Record<string, Object> = {
        'options': optionsPatch
      };
      const reqObj: Record<string, Object> = {
        'type': 'agent.config.apply.request',
        'agentId': agentId,
        'config': configObj,
        'requestId': reqId
      };
      if (expectedProvider.length > 0) {
        reqObj['expectedProvider'] = expectedProvider;
      }
      payload = await this.sendRpc(reqId, 'agent.config.apply.response', reqObj);
    } else {
      const reqId = this.nextRequestId('feat');
      const reqObj: Record<string, Object> = {
        'type': 'set_agent_feature_request',
        'agentId': agentId,
        'featureId': key,
        'value': value,
        'requestId': reqId
      };
      if (expectedProvider.length > 0) {
        reqObj['expectedProvider'] = expectedProvider;
      }
      payload = await this.sendRpc(reqId, 'set_agent_feature_response', reqObj);
    }
    if (!JsonHelper.bool(payload, 'accepted', true)) {
      throw new Error(JsonHelper.str(payload, 'error', '更新选项失败'));
    }
    const ag = this.agentsMap.get(agentId);
    if (ag) {
      const ctrl = ag.getControlByKey(key);
      if (ctrl) {
        ctrl.boolValue = value;
        ctrl.hasExplicitValue = true;
      }
      this.emitAgentsChanged();
    }
    const noticeRec = JsonHelper.asRecord(payload['notice']);
    return JsonHelper.str(noticeRec, 'message');
  }

  public async setAgentOptionSelect(
    agentId: string,
    key: string,
    value: string,
    expectedProvider: string = ''
  ): Promise<string> {
    let payload: Record<string, Object>;
    if (this.serverSupportsProviderOptionControls && this.serverSupportsAgentConfigApply) {
      const reqId = this.nextRequestId('opt');
      const optionsPatch: Record<string, Object> = {};
      optionsPatch[key] = value;
      const configObj: Record<string, Object> = {
        'options': optionsPatch
      };
      const reqObj: Record<string, Object> = {
        'type': 'agent.config.apply.request',
        'agentId': agentId,
        'config': configObj,
        'requestId': reqId
      };
      if (expectedProvider.length > 0) {
        reqObj['expectedProvider'] = expectedProvider;
      }
      payload = await this.sendRpc(reqId, 'agent.config.apply.response', reqObj);
    } else {
      const reqId = this.nextRequestId('feat');
      const reqObj: Record<string, Object> = {
        'type': 'set_agent_feature_request',
        'agentId': agentId,
        'featureId': key,
        'value': value,
        'requestId': reqId
      };
      if (expectedProvider.length > 0) {
        reqObj['expectedProvider'] = expectedProvider;
      }
      payload = await this.sendRpc(reqId, 'set_agent_feature_response', reqObj);
    }
    if (!JsonHelper.bool(payload, 'accepted', true)) {
      throw new Error(JsonHelper.str(payload, 'error', '更新选项失败'));
    }
    const ag = this.agentsMap.get(agentId);
    if (ag) {
      const ctrl = ag.getControlByKey(key);
      if (ctrl) {
        ctrl.strValue = value;
        ctrl.hasExplicitValue = true;
      }
      this.emitAgentsChanged();
    }
    const noticeRec = JsonHelper.asRecord(payload['notice']);
    return JsonHelper.str(noticeRec, 'message');
  }

  public async fetchDraftControls(
    provider: string,
    cwd: string,
    modeId: string = '',
    modelId: string = '',
    thinkingOptionId: string = '',
    optionEntries: Array<DraftOptionEntry> = []
  ): Promise<Array<AgentOptionControlItem>> {
    if (provider.trim().length === 0 || this.connState.status !== 'connected') {
      return [];
    }
    const draftConfig: Record<string, Object> = {
      'provider': provider,
      'cwd': cwd
    };
    if (modeId.length > 0) {
      draftConfig['modeId'] = modeId;
    }
    if (modelId.length > 0) {
      draftConfig['model'] = modelId;
    }
    if (thinkingOptionId.length > 0) {
      draftConfig['thinkingOptionId'] = thinkingOptionId;
    }
    const optsObj = this.buildProviderOptionsRecord(optionEntries);
    if (optsObj) {
      if (this.serverSupportsProviderOptionControls) {
        draftConfig['providerOptions'] = optsObj;
      } else {
        draftConfig['featureValues'] = optsObj;
      }
    }

    if (this.serverSupportsProviderOptionControls) {
      const reqId = this.nextRequestId('pctl');
      const reqObj: Record<string, Object> = {
        'type': 'provider.controls.list.request',
        'draftConfig': draftConfig,
        'requestId': reqId
      };
      const payload = await this.sendRpc(reqId, 'provider.controls.list.response', reqObj, 15000);
      const errText = JsonHelper.str(payload, 'error');
      if (errText.length > 0) {
        throw new Error(errText);
      }
      return this.parseOptionControls(payload['controls'], payload['options'], null);
    }

    const reqId = this.nextRequestId('pfeat');
    const reqObj: Record<string, Object> = {
      'type': 'list_provider_features_request',
      'draftConfig': draftConfig,
      'requestId': reqId
    };
    const payload = await this.sendRpc(reqId, 'list_provider_features_response', reqObj, 15000);
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    return this.parseOptionControls(null, null, payload['features']);
  }

  private buildProviderOptionsRecord(entries: Array<DraftOptionEntry>): Record<string, Object> | null {
    if (entries.length === 0) {
      return null;
    }
    const out: Record<string, Object> = {};
    let count = 0;
    for (let i = 0; i < entries.length; i++) {
      const entry = entries[i];
      if (!entry || entry.key.trim().length === 0) {
        continue;
      }
      if (entry.valueType === 'string') {
        out[entry.key] = entry.strValue;
      } else {
        out[entry.key] = entry.boolValue;
      }
      count += 1;
    }
    return count > 0 ? out : null;
  }

  public async switchAgentProvider(
    agentId: string,
    provider: string,
    modelId: string = '',
    modeId: string = ''
  ): Promise<AgentSummary | null> {
    const reqId = this.nextRequestId('swp');
    const reqObj: Record<string, Object> = {
      'type': 'agent.provider.switch.request',
      'requestId': reqId,
      'agentId': agentId,
      'provider': provider,
      'activeTurnBehavior': 'reject'
    };
    if (modelId.length > 0) {
      reqObj['model'] = modelId;
    }
    if (modeId.length > 0) {
      reqObj['modeId'] = modeId;
    }
    const payload = await this.sendRpc(reqId, 'agent.provider.switch.response', reqObj, 30000);
    if (!JsonHelper.bool(payload, 'accepted', true)) {
      throw new Error(JsonHelper.str(payload, 'error', '切换 Agent 供应商失败'));
    }
    const agRec = JsonHelper.asRecord(payload['agent']);
    if (agRec) {
      const parsed = this.parseAgent(agRec, null);
      const prev = this.agentsMap.get(parsed.id);
      if (prev && parsed.projectName.length === 0) {
        parsed.projectName = prev.projectName;
      }
      this.agentsMap.set(parsed.id, parsed);
      this.emitAllDirectoryChanged();
      return parsed;
    }
    return null;
  }

  /**
   * 通过 Paseo 官方二进制分片协议上传任意文档/图片到 Daemon，返回 UploadedFileRecord
   */
  public async uploadFile(
    fileName: string,
    mimeType: string,
    bytes: Uint8Array,
    isImage: boolean
  ): Promise<UploadedFileRecord> {
    const reqId = this.nextRequestId('upl');
    const modifiedAt = new Date().toISOString();
    const reqObj: Record<string, Object> = {
      'type': 'file.upload.request',
      'requestId': reqId,
      'fileName': fileName,
      'mimeType': mimeType,
      'size': bytes.byteLength,
      'modifiedAt': modifiedAt
    };

    const responsePromise = this.sendRpc(reqId, 'file.upload.response', reqObj, 60000);

    // 1. FileBegin (0x10)
    const metaObj: Record<string, Object> = {
      'mime': mimeType,
      'size': bytes.byteLength,
      'encoding': 'binary',
      'modifiedAt': modifiedAt,
      'fileName': fileName
    };
    const metaBytes = utf8Encode(JSON.stringify(metaObj));
    const reqIdBytes = utf8Encode(reqId);
    const beginFrame = new Uint8Array(4 + reqIdBytes.byteLength + metaBytes.byteLength);
    beginFrame[0] = OPCODE_FILE_BEGIN;
    beginFrame[1] = reqIdBytes.byteLength;
    beginFrame.set(reqIdBytes, 2);
    beginFrame[2 + reqIdBytes.byteLength] = (metaBytes.byteLength >>> 8) & 0xff;
    beginFrame[3 + reqIdBytes.byteLength] = metaBytes.byteLength & 0xff;
    beginFrame.set(metaBytes, 4 + reqIdBytes.byteLength);
    await this.sendBinaryFrame(beginFrame);

    // 2. FileChunk (0x11)
    for (let offset = 0; offset < bytes.byteLength; offset += FILE_UPLOAD_CHUNK_BYTES) {
      const end = Math.min(bytes.byteLength, offset + FILE_UPLOAD_CHUNK_BYTES);
      const slice = bytes.subarray(offset, end);
      const chunkFrame = new Uint8Array(2 + reqIdBytes.byteLength + slice.byteLength);
      chunkFrame[0] = OPCODE_FILE_CHUNK;
      chunkFrame[1] = reqIdBytes.byteLength;
      chunkFrame.set(reqIdBytes, 2);
      chunkFrame.set(slice, 2 + reqIdBytes.byteLength);
      await this.sendBinaryFrame(chunkFrame);
    }

    // 3. FileEnd (0x12)
    const endFrame = new Uint8Array(2 + reqIdBytes.byteLength);
    endFrame[0] = OPCODE_FILE_END;
    endFrame[1] = reqIdBytes.byteLength;
    endFrame.set(reqIdBytes, 2);
    await this.sendBinaryFrame(endFrame);

    const payload = await responsePromise;
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    const fileRec = JsonHelper.asRecord(payload['file']);
    if (!fileRec) {
      throw new Error('服务端未返回上传文件元数据');
    }
    return new UploadedFileRecord(
      JsonHelper.str(fileRec, 'id'),
      JsonHelper.str(fileRec, 'fileName', fileName),
      JsonHelper.str(fileRec, 'mimeType', mimeType),
      JsonHelper.num(fileRec, 'size', bytes.byteLength),
      JsonHelper.str(fileRec, 'path'),
      isImage
    );
  }

  /**
   * 获取指定 Agent 可用的 /commands 与 /skills（走 Paseo 官方 list_commands_request 协议）
   */
  public async fetchAgentCommands(
    agentId: string,
    provider: string = '',
    cwd: string = '',
    model: string = '',
    modeId: string = ''
  ): Promise<Array<AgentSlashCommandItem>> {
    const reqId = this.nextRequestId('cmd');
    const reqObj: Record<string, Object> = {
      'type': 'list_commands_request',
      'requestId': reqId,
      'agentId': agentId
    };
    if (provider.length > 0 && cwd.length > 0) {
      const draftObj: Record<string, Object> = {
        'provider': provider,
        'cwd': cwd
      };
      if (model.length > 0) {
        draftObj['model'] = model;
      }
      if (modeId.length > 0) {
        draftObj['modeId'] = modeId;
      }
      reqObj['draftConfig'] = draftObj;
    }
    const payload = await this.sendRpc(reqId, 'list_commands_response', reqObj, 20000);
    const rawList = JsonHelper.asArray(payload['commands']);
    const out: Array<AgentSlashCommandItem> = [];
    const seen = new Set<string>();
    for (let i = 0; i < rawList.length; i++) {
      const rec = JsonHelper.asRecord(rawList[i]);
      if (!rec) {
        continue;
      }
      const name = JsonHelper.str(rec, 'name').trim();
      if (name.length === 0) {
        continue;
      }
      const kind = JsonHelper.str(rec, 'kind', 'command') === 'skill' ? 'skill' : 'command';
      const dedupeKey = `${kind}:${name.toLowerCase()}`;
      if (seen.has(dedupeKey)) {
        continue;
      }
      seen.add(dedupeKey);
      out.push(new AgentSlashCommandItem(
        name,
        JsonHelper.str(rec, 'description'),
        JsonHelper.str(rec, 'argumentHint'),
        kind
      ));
    }
    return out;
  }

  /**
   * 模糊搜索当前工作区文件与目录（走 Paseo 官方 directory_suggestions_request 协议，供 @files 自动补全）
   */
  public async searchWorkspaceFiles(
    cwd: string,
    query: string,
    limit: number = 30
  ): Promise<Array<WorkspaceFileSuggestion>> {
    if (cwd.trim().length === 0) {
      return [];
    }
    const reqId = this.nextRequestId('fsug');
    const reqObj: Record<string, Object> = {
      'type': 'directory_suggestions_request',
      'requestId': reqId,
      'cwd': cwd,
      'query': query,
      'includeFiles': true,
      'includeDirectories': true,
      'matchMode': 'fuzzy',
      'limit': limit
    };
    const payload = await this.sendRpc(reqId, 'directory_suggestions_response', reqObj, 15000);
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    const rawEntries = JsonHelper.asArray(payload['entries']);
    const out: Array<WorkspaceFileSuggestion> = [];
    for (let i = 0; i < rawEntries.length; i++) {
      const rec = JsonHelper.asRecord(rawEntries[i]);
      if (!rec) {
        continue;
      }
      const p = JsonHelper.str(rec, 'path').trim();
      if (p.length === 0) {
        continue;
      }
      const k = JsonHelper.str(rec, 'kind', 'file') === 'directory' ? 'directory' : 'file';
      out.push(new WorkspaceFileSuggestion(p, k));
    }
    if (out.length === 0) {
      const dirs = JsonHelper.asArray(payload['directories']);
      for (let i = 0; i < dirs.length; i++) {
        const d = typeof dirs[i] === 'string' ? (dirs[i] as string).trim() : '';
        if (d.length > 0) {
          out.push(new WorkspaceFileSuggestion(d, 'directory'));
        }
      }
    }
    return out;
  }

  public async fetchAgentTimeline(
    agentId: string,
    limit: number = 40,
    beforeEpoch: string = '',
    beforeSeq: number = -1
  ): Promise<TimelineFetchResult> {
    const reqId = this.nextRequestId('tl');
    const reqObj: Record<string, Object> = {
      'type': 'fetch_agent_timeline_request',
      'requestId': reqId,
      'agentId': agentId,
      'direction': beforeSeq >= 0 && beforeEpoch.length > 0 ? 'before' : 'tail',
      'projection': 'projected',
      'limit': limit
    };
    if (beforeSeq >= 0 && beforeEpoch.length > 0) {
      const cursorObj: Record<string, Object> = {
        'epoch': beforeEpoch,
        'seq': beforeSeq
      };
      reqObj['cursor'] = cursorObj;
    }
    const payload = await this.sendRpc(reqId, 'fetch_agent_timeline_response', reqObj);
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }

    const agentRec = JsonHelper.asRecord(payload['agent']);
    const parsedAgent = agentRec ? this.parseAgent(agentRec, null) : null;
    if (parsedAgent) {
      const existing = this.agentsMap.get(parsedAgent.id);
      if (existing && parsedAgent.projectName.length === 0) {
        parsedAgent.projectName = existing.projectName;
      }
      this.agentsMap.set(parsedAgent.id, parsedAgent);
      if (!parsedAgent.background && (parsedAgent.status === 'running' || parsedAgent.status === 'initializing')) {
        this.runningAgentIds.add(parsedAgent.id);
      }
      this.emitAgentsChanged();
    }

    const rawEntries = JsonHelper.asArray(payload['entries']);
    const startCursor = JsonHelper.asRecord(payload['startCursor']);
    const payloadEpoch = JsonHelper.str(payload, 'epoch', JsonHelper.str(startCursor, 'epoch'));
    const items: Array<TimelineMessageItem> = [];
    for (let i = 0; i < rawEntries.length; i++) {
      const entryRec = JsonHelper.asRecord(rawEntries[i]);
      if (!entryRec) {
        continue;
      }
      const seqStart = JsonHelper.num(entryRec, 'seqStart', i);
      const seqEnd = JsonHelper.num(entryRec, 'seqEnd', seqStart);
      const ts = JsonHelper.str(entryRec, 'timestamp');
      const turnId = JsonHelper.str(entryRec, 'turnId');
      const itemRec = JsonHelper.asRecord(entryRec['item']);
      if (itemRec) {
        const parsedItem = this.parseTimelineItem(itemRec, seqStart, seqEnd, ts, payloadEpoch, turnId);
        if (parsedItem) {
          items.push(parsedItem);
        }
      }
    }

    return {
      agent: parsedAgent,
      entries: items,
      hasOlder: JsonHelper.bool(payload, 'hasOlder', false),
      startCursorEpoch: JsonHelper.str(startCursor, 'epoch', payloadEpoch),
      startCursorSeq: JsonHelper.num(startCursor, 'seq', -1),
      epoch: payloadEpoch
    };
  }

  /**
   * 调用 Paseo 协议 agent.fork_context.request 获取指定轮次（或截至当前）的会话分叉上下文附件
   */
  public async buildAgentForkContext(
    agentId: string,
    boundaryEpoch: string = '',
    boundarySeq: number = -1,
    boundaryMessageId: string = ''
  ): Promise<ForkContextResult> {
    const requestOnce = async (useCursor: boolean): Promise<Record<string, Object>> => {
      const reqId = this.nextRequestId('fork');
      const reqObj: Record<string, Object> = {
        'type': 'agent.fork_context.request',
        'requestId': reqId,
        'agentId': agentId
      };
      if (useCursor && boundaryEpoch.length > 0 && boundarySeq >= 0) {
        const cursorObj: Record<string, Object> = {
          'epoch': boundaryEpoch,
          'seq': boundarySeq
        };
        reqObj['boundaryCursor'] = cursorObj;
      }
      if (boundaryMessageId.length > 0) {
        reqObj['boundaryMessageId'] = boundaryMessageId;
      }
      return await this.sendRpc(reqId, 'agent.fork_context.response', reqObj, 20000);
    };

    let payload: Record<string, Object>;
    const canUseCursor = boundaryEpoch.length > 0 && boundarySeq >= 0;
    try {
      payload = await requestOnce(canUseCursor);
      const firstErr = JsonHelper.str(payload, 'error');
      if (firstErr.length > 0 && canUseCursor && boundaryMessageId.length > 0) {
        payload = await requestOnce(false);
      }
    } catch (e) {
      if (canUseCursor && boundaryMessageId.length > 0) {
        payload = await requestOnce(false);
      } else {
        throw e instanceof Error ? e : new Error('获取分叉上下文失败');
      }
    }

    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }
    const attRec = JsonHelper.asRecord(payload['attachment']);
    if (!attRec) {
      throw new Error('当前会话暂无可分叉的上下文内容');
    }
    const attText = JsonHelper.str(attRec, 'text');
    if (attText.length === 0) {
      throw new Error('分叉上下文内容为空');
    }
    const attTitle = JsonHelper.str(attRec, 'title');
    const mimeType = JsonHelper.str(attRec, 'mimeType', 'text/plain');
    const itemCount = JsonHelper.num(payload, 'itemCount', 0);
    const respBoundaryMsgId = JsonHelper.str(payload, 'boundaryMessageId');
    const respCursor = JsonHelper.asRecord(payload['boundaryCursor']);
    return {
      agentId: JsonHelper.str(payload, 'agentId', agentId),
      attachmentTitle: attTitle,
      attachmentText: attText,
      mimeType: mimeType,
      itemCount: itemCount,
      boundaryMessageId: respBoundaryMsgId,
      boundaryEpoch: JsonHelper.str(respCursor, 'epoch', boundaryEpoch),
      boundarySeq: JsonHelper.num(respCursor, 'seq', boundarySeq)
    };
  }

  public async setTimelineSubscription(agentIds: Array<string>): Promise<void> {
    this.activeSubscribedAgentId = agentIds.length > 0 ? agentIds[0] : '';
    if (this.connState.status !== 'connected') {
      return;
    }
    const reqId = this.nextRequestId('sub');
    const reqObj: Record<string, Object> = {
      'type': 'agent.timeline.set_subscription.request',
      'requestId': reqId,
      'agentIds': agentIds
    };
    await this.sendRpc(reqId, 'agent.timeline.set_subscription.response', reqObj);
  }

  public async sendAgentMessage(
    agentId: string,
    text: string,
    attachments: Array<PendingComposerAttachment> = []
  ): Promise<void> {
    const uploadedAttachments: Array<Record<string, Object>> = [];
    const inlineImages: Array<Record<string, Object>> = [];

    for (let i = 0; i < attachments.length; i++) {
      const att = attachments[i];
      if (att.kind === 'bot_delegation' && att.botId.length > 0) {
        const displayTitle = att.contextTitle.length > 0 ? att.contextTitle : `@${att.botName}`;
        const delText = att.contextText.length > 0
          ? att.contextText
          : `${BOT_DELEGATION_LABEL_PREFIX} @${att.botName}.bot`;
        try {
          await this.setBotDelegationSelection(agentId, att.botId, att.botName);
        } catch (_metaErr) {
          // 即使旧版本宿主不支持 metadata 写入，仍通过文本附件携带委派目标
        }
        const extRec: Record<string, Object> = {
          'provider': PERSONAL_ASSISTANTS_PLUGIN_ID,
          'providerLabel': 'Bot',
          'resourceType': att.resourceType.length > 0 ? att.resourceType : BOT_DELEGATION_ATTACHMENT_TYPE,
          'id': att.botId,
          'identifier': '',
          'title': displayTitle,
          'url': att.externalUrl.length > 0 ? att.externalUrl : `paseo-bot:${att.botId}`
        };
        const botAtt: Record<string, Object> = {
          'type': 'text',
          'mimeType': 'text/plain',
          'title': ` ${displayTitle}`,
          'text': delText,
          'externalResource': extRec
        };
        uploadedAttachments.push(botAtt);
      } else if (att.kind === 'chat_history' && att.contextText.length > 0) {
        const textAtt: Record<string, Object> = {
          'type': 'text',
          'mimeType': 'text/plain',
          'contextKind': 'chat_history',
          'text': att.contextText
        };
        if (att.contextTitle.length > 0) {
          textAtt['title'] = att.contextTitle;
        }
        uploadedAttachments.push(textAtt);
      } else if (att.isImage && att.base64Data.length > 0 && att.bytes.byteLength <= 4 * 1024 * 1024) {
        const imgObj: Record<string, Object> = {
          'data': att.base64Data,
          'mimeType': att.mimeType
        };
        inlineImages.push(imgObj);
      } else if (att.bytes.byteLength > 0) {
        const uploaded = await this.uploadFile(att.fileName, att.mimeType, att.bytes, att.isImage);
        const attObj: Record<string, Object> = {
          'type': 'uploaded_file',
          'id': uploaded.id,
          'fileName': uploaded.fileName,
          'mimeType': uploaded.mimeType,
          'size': uploaded.size,
          'path': uploaded.path
        };
        if (uploaded.isImage) {
          attObj['role'] = 'image';
        }
        uploadedAttachments.push(attObj);
      }
    }

    // 若目标 agentId 仍在后台创建初始化中，先等待其就绪后再发，避免服务端返回 Agent not found
    const pendingTask = this.findActiveCreationTaskForAgentId(agentId);
    if (pendingTask && !pendingTask.isAgentReady()) {
      await this.waitForCreationAgentReady(pendingTask.taskId, 30000);
      const afterWait = this.creationTasks.get(pendingTask.taskId);
      if (afterWait && afterWait.phase === 'failed') {
        throw new Error(afterWait.errorMessage.length > 0 ? afterWait.errorMessage : '会话创建失败');
      }
    }

    const clientMsgId = `ohos_msg_${Date.now()}_${this.seqCounter++}`;
    const maxAttempts = 4;
    for (let attempt = 0; attempt < maxAttempts; attempt++) {
      const reqId = this.nextRequestId('msg');
      const reqObj: Record<string, Object> = {
        'type': 'send_agent_message_request',
        'requestId': reqId,
        'agentId': agentId,
        'text': text,
        'messageId': clientMsgId
      };
      if (inlineImages.length > 0) {
        reqObj['images'] = inlineImages;
      }
      if (uploadedAttachments.length > 0) {
        reqObj['attachments'] = uploadedAttachments;
      }
      const payload = await this.sendRpc(reqId, 'send_agent_message_response', reqObj, 35000);
      if (JsonHelper.bool(payload, 'accepted', true)) {
        this.maybeAutoNameWorkspaceFromFirstMessage(agentId, text, attachments);
        return;
      }
      const errMsg = JsonHelper.str(payload, 'error', '发送消息被拒绝');
      if (attempt < maxAttempts - 1 && isAgentNotFoundErrorMessage(errMsg) && this.shouldRetryNotFoundForAgent(agentId)) {
        const activeCreation = this.findActiveCreationTaskForAgentId(agentId);
        if (activeCreation && !activeCreation.isAgentReady()) {
          await this.waitForCreationAgentReady(activeCreation.taskId, 30000);
          const refreshed = this.creationTasks.get(activeCreation.taskId);
          if (refreshed && refreshed.phase === 'failed') {
            throw new Error(refreshed.errorMessage.length > 0 ? refreshed.errorMessage : errMsg);
          }
        } else {
          await this.delayMs(500 * (attempt + 1));
        }
        continue;
      }
      throw new Error(errMsg);
    }
  }

  private delayMs(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }

  private shouldRetryNotFoundForAgent(agentId: string): boolean {
    if (agentId.length === 0) {
      return false;
    }
    const active = this.findActiveCreationTaskForAgentId(agentId);
    if (active) {
      return true;
    }
    const createdAt = this.recentlyCreatedAgentAt.get(agentId) ?? 0;
    return createdAt > 0 && (Date.now() - createdAt) < 15000;
  }

  private extractAutoTitleFromAttachments(
    text: string,
    attachments: Array<PendingComposerAttachment>
  ): string {
    let hasFork = false;
    let hasImage = false;
    let firstFileName = '';
    for (let i = 0; i < attachments.length; i++) {
      const att = attachments[i];
      if (att.isForkContext()) {
        hasFork = true;
      } else if (att.isImage) {
        hasImage = true;
      } else if (firstFileName.length === 0 && att.fileName.trim().length > 0) {
        firstFileName = att.fileName.trim();
      }
    }
    return extractShortChineseSessionTitle(text, 12, hasFork, hasImage, firstFileName);
  }

  private maybeAutoNameWorkspaceFromFirstMessage(
    agentId: string,
    text: string,
    attachments: Array<PendingComposerAttachment>
  ): void {
    const agent = this.agentsMap.get(agentId);
    if (!agent || agent.workspaceId.length === 0) {
      return;
    }
    const ws = this.workspacesMap.get(agent.workspaceId);
    if (!ws || ws.title.trim().length > 0) {
      return;
    }
    if (this.autoNamedWorkspaceIds.has(ws.id) || this.inFlightAutoTitles.has(ws.id)) {
      return;
    }
    const isEligible = this.pendingAutoTitleWorkspaceIds.has(ws.id) ||
      isGenericWorkspaceName(ws.name, ws.branch);
    if (!isEligible) {
      return;
    }
    const autoTitle = this.extractAutoTitleFromAttachments(text, attachments);
    if (autoTitle.length === 0) {
      return;
    }
    const targetWsId = ws.id;
    this.autoNamedWorkspaceIds.add(targetWsId);
    this.pendingAutoTitleWorkspaceIds.delete(targetWsId);
    this.inFlightAutoTitles.set(targetWsId, autoTitle);

    const optimistic = ws.clone();
    optimistic.title = autoTitle;
    optimistic.name = autoTitle;
    this.workspacesMap.set(targetWsId, optimistic);
    this.emitAllDirectoryChanged();

    this.renameWorkspace(targetWsId, autoTitle)
      .then(() => {
        this.inFlightAutoTitles.delete(targetWsId);
      })
      .catch((err: Error) => {
        this.inFlightAutoTitles.delete(targetWsId);
        hilog.warn(DOMAIN, TAG, 'auto-name workspace failed: %{public}s', err.message);
      });
  }

  public async cancelAgent(agentId: string): Promise<void> {
    const reqId = this.nextRequestId('cancel');
    const reqObj: Record<string, Object> = {
      'type': 'cancel_agent_request',
      'requestId': reqId,
      'agentId': agentId
    };
    await this.sendRpc(reqId, 'cancel_agent_response', reqObj);
  }

  public respondToPermission(
    agentId: string,
    permissionRequestId: string,
    behavior: 'allow' | 'deny',
    selectedActionId: string = ''
  ): void {
    const respObj: Record<string, Object> = {
      'behavior': behavior
    };
    if (selectedActionId.length > 0) {
      respObj['selectedActionId'] = selectedActionId;
    }
    const reqObj: Record<string, Object> = {
      'type': 'agent_permission_response',
      'agentId': agentId,
      'requestId': permissionRequestId,
      'response': respObj
    };
    this.sendSessionPayload(reqObj);
  }

  /**
   * 通过 Paseo 官方 file_explorer_request 协议从 Daemon 读取文件字节
   * 优先走二进制分片通道（0x10/0x11/0x12），兼容旧版 JSON base64 回退
   */
  public async readFile(
    cwd: string,
    filePath: string,
    maxBytes: number = 16 * 1024 * 1024,
    timeoutMs: number = 30000
  ): Promise<DaemonReadFileResult> {
    if (this.connState.status !== 'connected') {
      const waitBudget = Math.min(12000, Math.max(3000, Math.floor(timeoutMs / 2)));
      await this.waitForConnection(waitBudget);
    }
    return new Promise<DaemonReadFileResult>((resolve, reject) => {
      if (this.connState.status !== 'connected') {
        reject(new Error('尚未连接到 Paseo 主机'));
        return;
      }
      const reqId = this.nextRequestId('fr');
      const timerId = setTimeout(() => {
        if (this.pendingFileReads.has(reqId)) {
          this.pendingFileReads.delete(reqId);
          this.activeFileDownloads.delete(reqId);
          hilog.warn(DOMAIN, TAG, 'readFile timeout (reqId=%{public}s, relay=%{public}s, path=%{public}s)',
            reqId, String(this.usingRelay), filePath);
          reject(new Error('拉取图片超时'));
        }
      }, timeoutMs);

      this.pendingFileReads.set(reqId, {
        requestId: reqId,
        cwd: cwd,
        path: filePath,
        maxBytes: maxBytes,
        resolve: resolve,
        reject: reject,
        timerId: timerId
      });

      const reqObj: Record<string, Object> = {
        'type': 'file_explorer_request',
        'requestId': reqId,
        'cwd': cwd,
        'path': filePath,
        'mode': 'file',
        'acceptBinary': true,
        'maxBytes': maxBytes
      };

      try {
        this.sendSessionPayload(reqObj);
      } catch (e) {
        clearTimeout(timerId);
        this.pendingFileReads.delete(reqId);
        this.activeFileDownloads.delete(reqId);
        reject(e instanceof Error ? e : new Error('发送读取文件请求失败'));
      }
    });
  }

  public getCreationTask(taskId: string): CreationTaskSnapshot | null {
    const t = this.creationTasks.get(taskId);
    return t ? t.clone() : null;
  }

  public findActiveCreationTaskForWorkspace(workspaceId: string): CreationTaskSnapshot | null {
    if (workspaceId.length === 0) {
      return null;
    }
    let matched: CreationTaskSnapshot | null = null;
    this.creationTasks.forEach((task: CreationTaskSnapshot) => {
      if (task.workspaceId === workspaceId && task.phase !== 'completed' && task.phase !== 'failed') {
        matched = task.clone();
      }
    });
    return matched;
  }

  private findActiveCreationTaskForAgentId(agentId: string): CreationTaskSnapshot | null {
    if (agentId.length === 0) {
      return null;
    }
    let matched: CreationTaskSnapshot | null = null;
    this.creationTasks.forEach((task: CreationTaskSnapshot) => {
      if (task.phase === 'failed' || task.phase === 'completed') {
        return;
      }
      if (task.agentId === agentId || task.plannedAgentId === agentId) {
        matched = task;
      }
    });
    return matched;
  }

  private waitForCreationAgentReady(taskId: string, timeoutMs: number): Promise<void> {
    const existing = this.creationTasks.get(taskId);
    if (!existing || existing.isAgentReady() || existing.phase === 'failed') {
      return Promise.resolve();
    }
    return new Promise<void>((resolve) => {
      let settled = false;
      const done = () => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timerId);
        resolve();
      };
      const timerId = setTimeout(() => {
        done();
      }, timeoutMs);
      let list = this.creationReadyWaiters.get(taskId);
      if (!list) {
        list = [];
        this.creationReadyWaiters.set(taskId, list);
      }
      list.push(done);
    });
  }

  private flushCreationWaiters(taskId: string): void {
    const list = this.creationReadyWaiters.get(taskId);
    if (!list || list.length === 0) {
      return;
    }
    this.creationReadyWaiters.delete(taskId);
    for (let i = 0; i < list.length; i++) {
      try {
        list[i]();
      } catch (_e) {
        // ignore
      }
    }
  }

  public startWorkspaceSessionCreation(
    projectId: string,
    projectRootPath: string,
    isolation: SessionIsolationMode,
    sessionTitle: string,
    provider: string,
    modelId: string,
    modeId: string,
    initialPrompt: string,
    initialAttachments: Array<PendingComposerAttachment> = [],
    thinkingOptionId: string = '',
    providerOptionEntries: Array<DraftOptionEntry> = []
  ): CreationTaskSnapshot {
    const task = new CreationTaskSnapshot();
    task.taskId = this.nextRequestId('task_ws');
    task.kind = 'workspace';
    task.phase = 'starting';
    task.statusLabel = isolation === 'worktree' ? '正在创建 Git Worktree 工作区…' : '正在创建独立工作区…';
    task.projectId = projectId;
    task.projectRootPath = projectRootPath;
    task.isolation = isolation;
    task.provider = provider;
    task.modelId = modelId;
    task.modeId = modeId;
    task.thinkingOptionId = thinkingOptionId;
    for (let i = 0; i < providerOptionEntries.length; i++) {
      task.providerOptionEntries.push(providerOptionEntries[i].clone());
    }
    task.initialPrompt = initialPrompt.trim();
    task.title = sessionTitle.trim();
    for (let i = 0; i < initialAttachments.length; i++) {
      task.initialAttachments.push(initialAttachments[i]);
    }
    const autoPreviewTitle = task.title.length > 0
      ? task.title
      : this.extractAutoTitleFromAttachments(task.initialPrompt, task.initialAttachments);
    task.workspaceName = autoPreviewTitle.length > 0 ? autoPreviewTitle : '新会话';
    task.idempotencyKey = `ohos_ws_${Date.now()}_${this.seqCounter++}`;

    this.creationTasks.set(task.taskId, task);
    this.creationKeyToTaskId.set(task.idempotencyKey, task.taskId);
    this.emitCreationTaskUpdated(task);
    this.runWorkspaceSessionCreationTask(task);
    return task.clone();
  }

  public startAgentTabCreation(
    workspace: WorkspaceSummary,
    provider: string,
    modelId: string,
    modeId: string,
    initialPrompt: string,
    tabTitle: string = '',
    initialAttachments: Array<PendingComposerAttachment> = [],
    thinkingOptionId: string = '',
    providerOptionEntries: Array<DraftOptionEntry> = []
  ): CreationTaskSnapshot {
    const task = new CreationTaskSnapshot();
    task.taskId = this.nextRequestId('task_ag');
    task.kind = 'agent';
    task.phase = 'creating_agent';
    task.statusLabel = '正在启动新标签 Agent…';
    task.workspaceId = workspace.id;
    task.workspaceName = tabTitle.trim().length > 0 ? tabTitle.trim() : workspace.getDisplayName();
    task.provider = provider;
    task.modelId = modelId;
    task.modeId = modeId;
    task.thinkingOptionId = thinkingOptionId;
    for (let i = 0; i < providerOptionEntries.length; i++) {
      task.providerOptionEntries.push(providerOptionEntries[i].clone());
    }
    task.initialPrompt = initialPrompt.trim();
    task.title = tabTitle.trim();
    task.targetWorkspace = workspace;
    for (let i = 0; i < initialAttachments.length; i++) {
      task.initialAttachments.push(initialAttachments[i]);
    }
    task.idempotencyKey = `ohos_ag_${Date.now()}_${this.seqCounter++}`;

    this.creationTasks.set(task.taskId, task);
    this.creationKeyToTaskId.set(task.idempotencyKey, task.taskId);
    this.emitCreationTaskUpdated(task);
    this.runAgentTabCreationTask(task);
    return task.clone();
  }

  public retryCreationTask(taskId: string): CreationTaskSnapshot | null {
    const existing = this.creationTasks.get(taskId);
    if (!existing || (existing.phase !== 'failed' && existing.agentId.length > 0)) {
      return existing ? existing.clone() : null;
    }
    if (existing.idempotencyKey.length > 0) {
      this.creationKeyToTaskId.delete(existing.idempotencyKey);
    }
    existing.errorMessage = '';
    existing.agentId = '';
    existing.plannedAgentId = '';
    existing.idempotencyKey = `ohos_retry_${Date.now()}_${this.seqCounter++}`;
    this.creationKeyToTaskId.set(existing.idempotencyKey, existing.taskId);
    if (existing.kind === 'workspace') {
      existing.phase = 'starting';
      existing.statusLabel = existing.isolation === 'worktree' ? '正在重新创建 Git Worktree…' : '正在重新创建独立会话…';
      this.emitCreationTaskUpdated(existing);
      this.runWorkspaceSessionCreationTask(existing);
    } else if (existing.targetWorkspace) {
      existing.phase = 'creating_agent';
      existing.statusLabel = '正在重新启动新标签 Agent…';
      this.emitCreationTaskUpdated(existing);
      this.runAgentTabCreationTask(existing);
    }
    return existing.clone();
  }

  private runWorkspaceSessionCreationTask(task: CreationTaskSnapshot): void {
    this.createWorkspaceSession(
      task.projectId,
      task.projectRootPath,
      task.isolation,
      task.title,
      task.provider,
      task.modelId,
      task.modeId,
      task.initialPrompt,
      task.idempotencyKey,
      task.initialAttachments,
      task.thinkingOptionId,
      task.providerOptionEntries
    )
      .then((res: CreateSessionResult) => {
        if (res.workspaceId.length > 0) {
          task.workspaceId = res.workspaceId;
        }
        if (res.workspaceName.length > 0) {
          task.workspaceName = res.workspaceName;
        }
        if (res.agentId.length > 0) {
          task.agentId = res.agentId;
        }
        task.phase = 'completed';
        task.statusLabel = '会话已就绪';
        task.errorMessage = '';
        this.emitCreationTaskUpdated(task);
      })
      .catch((err: Error) => {
        task.phase = 'failed';
        task.errorMessage = err.message.length > 0 ? err.message : '新建会话失败';
        task.statusLabel = '创建失败';
        this.emitCreationTaskUpdated(task);
      });
  }

  private runAgentTabCreationTask(task: CreationTaskSnapshot): void {
    const ws = task.targetWorkspace;
    if (!ws) {
      task.phase = 'failed';
      task.errorMessage = '缺少目标工作区信息';
      task.statusLabel = '创建失败';
      this.emitCreationTaskUpdated(task);
      return;
    }
    this.createAgentInWorkspace(
      ws,
      task.provider,
      task.modelId,
      task.modeId,
      task.initialPrompt,
      task.title,
      task.initialAttachments,
      task.thinkingOptionId,
      task.providerOptionEntries
    )
      .then((newAgentId: string) => {
        task.agentId = newAgentId;
        task.phase = 'completed';
        task.statusLabel = '标签已就绪';
        task.errorMessage = '';
        this.emitCreationTaskUpdated(task);
      })
      .catch((err: Error) => {
        task.phase = 'failed';
        task.errorMessage = err.message.length > 0 ? err.message : '新建标签失败';
        task.statusLabel = '创建失败';
        this.emitCreationTaskUpdated(task);
      });
  }

  private handleCreationProgressUpdate(payload: Record<string, Object>): void {
    const key = JsonHelper.str(payload, 'idempotencyKey');
    const wsRec = JsonHelper.asRecord(payload['workspace']);
    let parsedWs: WorkspaceSummary | null = null;
    let dirChanged = false;
    if (wsRec) {
      parsedWs = this.parseWorkspace(wsRec);
      if (parsedWs.id.length > 0) {
        this.workspacesMap.set(parsedWs.id, parsedWs);
        dirChanged = true;
      }
    }
    const agRec = JsonHelper.asRecord(payload['agent']);
    let parsedAgent: AgentSummary | null = null;
    if (agRec) {
      parsedAgent = this.parseAgent(agRec, null);
      if (parsedAgent.id.length > 0) {
        if (parsedWs && parsedAgent.projectName.length === 0) {
          parsedAgent.projectName = parsedWs.projectDisplayName.length > 0
            ? parsedWs.projectDisplayName
            : parsedWs.name;
        }
        this.agentsMap.set(parsedAgent.id, parsedAgent);
        dirChanged = true;
      }
    }
    if (dirChanged) {
      this.scheduleDirectoryChanged();
    }

    if (key.length === 0) {
      return;
    }
    const taskId = this.creationKeyToTaskId.get(key);
    if (!taskId) {
      return;
    }
    const task = this.creationTasks.get(taskId);
    if (!task || task.phase === 'completed' || task.phase === 'failed') {
      return;
    }

    const rawPhase = JsonHelper.str(payload, 'phase');
    const wsId = JsonHelper.str(payload, 'workspaceId', parsedWs ? parsedWs.id : '');
    const agId = JsonHelper.str(payload, 'agentId', parsedAgent ? parsedAgent.id : '');
    const errText = JsonHelper.str(payload, 'error');

    if (wsId.length > 0) {
      task.workspaceId = wsId;
    }
    if (parsedWs && parsedWs.getDisplayName().length > 0) {
      task.workspaceName = parsedWs.getDisplayName();
    }

    const transition = resolveCreationProgressTransition({
      rawPhase: rawPhase,
      kind: task.kind,
      isolation: task.isolation,
      hasWorkspaceSnapshot: parsedWs !== null,
      hasAgentSnapshot: parsedAgent !== null,
      workspaceId: wsId,
      agentId: agId,
      errorMessage: errText
    });

    if (transition.plannedAgentId.length > 0) {
      task.plannedAgentId = transition.plannedAgentId;
    }
    if (transition.agentReady && transition.readyAgentId.length > 0) {
      task.agentId = transition.readyAgentId;
    }
    task.phase = transition.phase;
    task.statusLabel = transition.statusLabel;
    task.errorMessage = transition.errorMessage;
    this.emitCreationTaskUpdated(task);
  }

  private emitCreationTaskUpdated(task: CreationTaskSnapshot): void {
    if (task.isAgentReady()) {
      this.recentlyCreatedAgentAt.set(task.agentId, Date.now());
      this.flushCreationWaiters(task.taskId);
    } else if (task.phase === 'failed') {
      this.flushCreationWaiters(task.taskId);
    }
    const snap = task.clone();
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onCreationTaskUpdated) {
        l.onCreationTaskUpdated(snap);
      }
    });
  }

  /**
   * 新建独立会话（创建全新 Workspace + 初始 Agent 标签）：
   * 走 Paseo 官方 workspace.create.request 协议，开启 subscribe 以实时接收创建阶段推送。
   */
  private buildWireTextAttachments(attachments: Array<PendingComposerAttachment>): Array<Record<string, Object>> {
    const out: Array<Record<string, Object>> = [];
    for (let i = 0; i < attachments.length; i++) {
      const att = attachments[i];
      if (att.kind === 'bot_delegation' && att.botId.length > 0) {
        const displayTitle = att.contextTitle.length > 0 ? att.contextTitle : `@${att.botName}`;
        const delText = att.contextText.length > 0
          ? att.contextText
          : `${BOT_DELEGATION_LABEL_PREFIX} @${att.botName}.bot`;
        const extRec: Record<string, Object> = {
          'provider': PERSONAL_ASSISTANTS_PLUGIN_ID,
          'providerLabel': 'Bot',
          'resourceType': att.resourceType.length > 0 ? att.resourceType : BOT_DELEGATION_ATTACHMENT_TYPE,
          'id': att.botId,
          'identifier': '',
          'title': displayTitle,
          'url': att.externalUrl.length > 0 ? att.externalUrl : `paseo-bot:${att.botId}`
        };
        const botAtt: Record<string, Object> = {
          'type': 'text',
          'mimeType': 'text/plain',
          'title': ` ${displayTitle}`,
          'text': delText,
          'externalResource': extRec
        };
        out.push(botAtt);
      } else if (att.kind === 'chat_history' && att.contextText.length > 0) {
        const textAtt: Record<string, Object> = {
          'type': 'text',
          'mimeType': 'text/plain',
          'contextKind': 'chat_history',
          'text': att.contextText
        };
        if (att.contextTitle.length > 0) {
          textAtt['title'] = att.contextTitle;
        }
        out.push(textAtt);
      }
    }
    return out;
  }

  public async createWorkspaceSession(
    projectId: string,
    projectRootPath: string,
    isolation: SessionIsolationMode,
    sessionTitle: string,
    provider: string,
    modelId: string,
    modeId: string,
    initialPrompt: string,
    providedIdempotencyKey: string = '',
    initialAttachments: Array<PendingComposerAttachment> = [],
    thinkingOptionId: string = '',
    providerOptionEntries: Array<DraftOptionEntry> = []
  ): Promise<CreateSessionResult> {
    const reqId = this.nextRequestId('wsc');
    const idempotencyKey = providedIdempotencyKey.length > 0
      ? providedIdempotencyKey
      : `ohos_ws_${Date.now()}_${this.seqCounter++}`;
    const trimmedPrompt = initialPrompt.trim();
    const trimmedTitle = sessionTitle.trim();
    const autoExtractedTitle = trimmedTitle.length === 0
      ? this.extractAutoTitleFromAttachments(trimmedPrompt, initialAttachments)
      : '';
    const effectiveTitle = trimmedTitle.length > 0 ? trimmedTitle : autoExtractedTitle;
    const hasRealProject = projectId.length > 0 &&
      !projectId.startsWith('name:') &&
      projectId !== 'ungrouped';

    const effectiveIsolation: SessionIsolationMode =
      projectRootPath.trim().length === 0 ? 'managed_directory' : isolation;

    const sourceObj: Record<string, Object> = {};
    if (effectiveIsolation === 'managed_directory') {
      sourceObj['kind'] = 'managed_directory';
    } else if (effectiveIsolation === 'worktree') {
      sourceObj['kind'] = 'worktree';
      sourceObj['cwd'] = projectRootPath;
      if (hasRealProject) {
        sourceObj['projectId'] = projectId;
      }
    } else {
      sourceObj['kind'] = 'directory';
      sourceObj['path'] = projectRootPath;
      if (hasRealProject) {
        sourceObj['projectId'] = projectId;
      }
    }

    const agentConfig: Record<string, Object> = {
      'provider': provider,
      'cwd': effectiveIsolation === 'managed_directory' ? '' : projectRootPath
    };
    if (modelId.length > 0) {
      agentConfig['model'] = modelId;
    }
    if (modeId.length > 0) {
      agentConfig['modeId'] = modeId;
    }
    if (thinkingOptionId.length > 0) {
      agentConfig['thinkingOptionId'] = thinkingOptionId;
    }
    const optsObj = this.buildProviderOptionsRecord(providerOptionEntries);
    if (optsObj) {
      agentConfig['providerOptions'] = optsObj;
      if (!this.serverSupportsProviderOptionControls) {
        agentConfig['featureValues'] = optsObj;
      }
    }

    const agentObj: Record<string, Object> = {
      'config': agentConfig,
      'labels': new Object()
    };
    const wireTextAttachments = this.buildWireTextAttachments(initialAttachments);
    if (trimmedPrompt.length > 0) {
      agentObj['initialPrompt'] = trimmedPrompt;
      if (wireTextAttachments.length > 0) {
        agentObj['attachments'] = wireTextAttachments;
      }
    }

    const reqObj: Record<string, Object> = {
      'type': 'workspace.create.request',
      'requestId': reqId,
      'idempotencyKey': idempotencyKey,
      'subscribe': true,
      'source': sourceObj,
      'agent': agentObj
    };
    if (effectiveTitle.length > 0) {
      reqObj['title'] = effectiveTitle;
    }
    if (trimmedPrompt.length > 0) {
      const ctxObj: Record<string, Object> = {
        'prompt': trimmedPrompt
      };
      reqObj['firstAgentContext'] = ctxObj;
    }

    const payload = await this.sendRpc(reqId, 'workspace.create.response', reqObj, 60000);
    const errText = JsonHelper.str(payload, 'error');
    if (errText.length > 0) {
      throw new Error(errText);
    }

    const wsRec = JsonHelper.asRecord(payload['workspace']);
    let createdWs: WorkspaceSummary | null = null;
    if (wsRec) {
      createdWs = this.parseWorkspace(wsRec);
      if (createdWs.id.length > 0) {
        if (effectiveTitle.length > 0) {
          if (createdWs.title.trim().length === 0) {
            createdWs.title = effectiveTitle;
            createdWs.name = effectiveTitle;
          }
          this.autoNamedWorkspaceIds.add(createdWs.id);
        } else if (createdWs.title.trim().length === 0) {
          this.pendingAutoTitleWorkspaceIds.add(createdWs.id);
        }
        this.workspacesMap.set(createdWs.id, createdWs);
      }
    }

    let createdAgentId = '';
    const agRec = JsonHelper.asRecord(payload['agent']);
    if (agRec) {
      const parsedAgent = this.parseAgent(agRec, null);
      if (parsedAgent.id.length > 0) {
        if (createdWs && parsedAgent.projectName.length === 0) {
          parsedAgent.projectName = createdWs.projectDisplayName.length > 0
            ? createdWs.projectDisplayName
            : createdWs.name;
        }
        this.agentsMap.set(parsedAgent.id, parsedAgent);
        createdAgentId = parsedAgent.id;
      }
    }

    // 兼容旧版 Daemon：若 workspace.create.response 未同时返回初始 Agent，则紧接着在该新会话工作区创建首标签
    if (createdAgentId.length === 0 && createdWs && createdWs.id.length > 0) {
      createdAgentId = await this.createAgentInWorkspace(
        createdWs,
        provider,
        modelId,
        modeId,
        trimmedPrompt,
        '',
        initialAttachments,
        thinkingOptionId,
        providerOptionEntries
      );
    }

    this.scheduleDirectoryChanged();
    return {
      workspaceId: createdWs ? createdWs.id : '',
      workspaceName: createdWs ? createdWs.getDisplayName() : (effectiveTitle.length > 0 ? effectiveTitle : '新会话'),
      agentId: createdAgentId
    };
  }

  /**
   * 在已有会话（Workspace）中新建标签（Agent Tab）
   */
  public async createAgentInWorkspace(
    workspace: WorkspaceSummary,
    provider: string,
    modelId: string,
    modeId: string,
    initialPrompt: string,
    tabTitle: string = '',
    initialAttachments: Array<PendingComposerAttachment> = [],
    thinkingOptionId: string = '',
    providerOptionEntries: Array<DraftOptionEntry> = []
  ): Promise<string> {
    const reqId = this.nextRequestId('create');
    const configObj: Record<string, Object> = {
      'provider': provider,
      'cwd': workspace.workspaceDirectory
    };
    if (modelId.length > 0) {
      configObj['model'] = modelId;
    }
    if (modeId.length > 0) {
      configObj['modeId'] = modeId;
    }
    if (thinkingOptionId.length > 0) {
      configObj['thinkingOptionId'] = thinkingOptionId;
    }
    const optsObj = this.buildProviderOptionsRecord(providerOptionEntries);
    if (optsObj) {
      configObj['providerOptions'] = optsObj;
      if (!this.serverSupportsProviderOptionControls) {
        configObj['featureValues'] = optsObj;
      }
    }
    const trimmedTitle = tabTitle.trim();
    if (trimmedTitle.length > 0) {
      configObj['title'] = trimmedTitle;
    }
    const reqObj: Record<string, Object> = {
      'type': 'create_agent_request',
      'requestId': reqId,
      'config': configObj,
      'labels': new Object()
    };
    const trimmedPrompt = initialPrompt.trim();
    const wireTextAttachments = this.buildWireTextAttachments(initialAttachments);
    if (trimmedPrompt.length > 0) {
      reqObj['initialPrompt'] = trimmedPrompt;
      if (wireTextAttachments.length > 0) {
        reqObj['attachments'] = wireTextAttachments;
      }
    }
    if (workspace.id.length > 0) {
      reqObj['workspaceId'] = workspace.id;
    }
    const payload = await this.sendRpc(reqId, 'agent_created_status', reqObj, 60000);
    const statusVal = JsonHelper.str(payload, 'status');
    const errText = JsonHelper.str(payload, 'error');
    if (statusVal === 'agent_create_failed' || errText.length > 0) {
      throw new Error(errText.length > 0 ? errText : '新建标签失败');
    }
    const agentRec = JsonHelper.asRecord(payload['agent']);
    if (agentRec) {
      const parsed = this.parseAgent(agentRec, null);
      if (parsed.id.length > 0) {
        if (parsed.projectName.length === 0) {
          parsed.projectName = workspace.projectDisplayName.length > 0
            ? workspace.projectDisplayName
            : workspace.name;
        }
        this.agentsMap.set(parsed.id, parsed);
        this.scheduleDirectoryChanged();
        return parsed.id;
      }
    }
    return JsonHelper.str(payload, 'agentId');
  }

  private handleWorkspaceUpdate(payload: Record<string, Object>): void {
    const kind = JsonHelper.str(payload, 'kind');
    if (kind === 'upsert') {
      const wsRec = JsonHelper.asRecord(payload['workspace']);
      if (wsRec) {
        const ws = this.parseWorkspace(wsRec);
        if (ws.id.length > 0) {
          // 撤销进行期间忽略服务端尚未恢复完成时发出的归档态 upsert
          if (this.pendingUndoWorkspaceIds.has(ws.id) && ws.archivedAt.trim().length > 0) {
            return;
          }
          this.workspacesMap.set(ws.id, ws);
          this.scheduleDirectoryChanged();
        }
      }
    } else if (kind === 'remove') {
      const id = JsonHelper.str(payload, 'id');
      if (id.length > 0 && this.pendingUndoWorkspaceIds.has(id)) {
        return;
      }
      if (id.length > 0 && this.workspacesMap.has(id)) {
        this.workspacesMap.delete(id);
        this.scheduleDirectoryChanged();
      }
    }
  }

  private notifyBotStateTransitions(
    prevBotsByKey: Map<string, BotSummary>,
    nextBots: Array<BotSummary>
  ): void {
    if (!this.context) {
      return;
    }
    const inForeground = AppStorage.get<boolean>('paseo_in_foreground') ?? true;
    const now = Date.now();
    for (let i = 0; i < nextBots.length; i++) {
      const bot = nextBots[i];
      if (bot.offline || bot.isArchived()) {
        continue;
      }
      const key = `${bot.isTeam ? 'team' : 'bot'}:${bot.hostId}:${bot.id}`;
      const prev = prevBotsByKey.get(key);
      const targetAgentId = bot.unreadAgentId.length > 0 ? bot.unreadAgentId : bot.agentId;
      const isViewingThisBot = inForeground && targetAgentId.length > 0 && this.activeSubscribedAgentId === targetAgentId;

      const botFinishedRun = prev !== undefined && prev.running && !bot.running;
      const botNewUnread = bot.hasUnread() &&
        (!prev || prev.unreadId !== bot.unreadId) &&
        !this.notifiedBotUnreadIds.has(bot.unreadId);
      const botNewWaiting = bot.waiting && (!prev || !prev.waiting);

      if (!botFinishedRun && !botNewUnread && !botNewWaiting) {
        continue;
      }
      if (bot.hasUnread()) {
        this.notifiedBotUnreadIds.add(bot.unreadId);
      }
      if (isViewingThisBot) {
        continue;
      }
      const dedupKey = targetAgentId.length > 0 ? targetAgentId : key;
      const lastAlertAt = this.lastAgentAlertAt.get(dedupKey) ?? 0;
      if (now - lastAlertAt < 6000) {
        continue;
      }
      this.lastAgentAlertAt.set(dedupKey, now);

      let alertKind: NotificationAlertKind = 'completed';
      let bodyText = 'Bot 任务已完成，点击直达会话查看结果';
      let tagText = '任务完成';
      if (bot.waiting || bot.unreadPermission) {
        alertKind = 'permission';
        bodyText = 'Bot 等待审批确认，点击直达处理';
        tagText = '审批授权';
      } else if (bot.unreadFailed) {
        alertKind = 'error';
        bodyText = 'Bot 任务执行出错，点击直达会话查看';
        tagText = '执行出错';
      }
      const displayTitle = bot.name.trim().length > 0 ? bot.name.trim() : 'Paseo Bot';
      NotificationService.publishAgentAlert(
        this.context,
        alertKind === 'permission'
          ? `${displayTitle} · 需要审批授权`
          : (alertKind === 'error' ? `${displayTitle} · 执行出错` : `${displayTitle} · 任务已完成`),
        bodyText,
        tagText,
        {
          agentId: targetAgentId,
          title: displayTitle,
          alertKind: alertKind
        }
      );
    }
  }

  private handleAgentUpdate(payload: Record<string, Object>): void {
    const kind = JsonHelper.str(payload, 'kind');
    if (kind === 'upsert') {
      const agentRec = JsonHelper.asRecord(payload['agent']);
      const projectRec = JsonHelper.asRecord(payload['project']);
      if (agentRec) {
        const agent = this.parseAgent(agentRec, projectRec);
        if (agent.id.length > 0) {
          const prev = this.agentsMap.get(agent.id);
          if (prev && agent.projectName.length === 0) {
            agent.projectName = prev.projectName;
          }
          const wasRunning = (prev !== undefined && (prev.status === 'running' || prev.status === 'initializing')) ||
            this.runningAgentIds.has(agent.id);
          if (!agent.background && agent.archivedAt.length === 0 && (agent.status === 'running' || agent.status === 'initializing')) {
            this.runningAgentIds.add(agent.id);
          } else {
            this.runningAgentIds.delete(agent.id);
          }
          this.agentsMap.set(agent.id, agent);
          this.scheduleDirectoryChanged();
          if (agent.background || agent.archivedAt.length > 0) {
            return;
          }
          const inForeground = AppStorage.get<boolean>('paseo_in_foreground') ?? true;
          const isViewingThisAgent = inForeground && this.activeSubscribedAgentId === agent.id;
          const finishedFromRun = wasRunning && (agent.status === 'idle' || agent.status === 'error');
          const newlyNeedsAttention = agent.requiresAttention && (!prev || !prev.requiresAttention);

          if (!isViewingThisAgent && this.context && (finishedFromRun || newlyNeedsAttention)) {
            let alertKind: NotificationAlertKind = 'completed';
            let bodyText = '任务已完成，点击直达会话查看结果';
            let tagText = '任务完成';

            if (agent.attentionReason === 'permission' || agent.pendingPermissions.length > 0) {
              alertKind = 'permission';
              bodyText = '等待权限审批授权，点击直达审批页面';
              tagText = '审批授权';
              const latestPermId = agent.pendingPermissions.length > 0
                ? agent.pendingPermissions[agent.pendingPermissions.length - 1].id
                : '';
              if (latestPermId.length > 0 && this.notifiedPermissionIds.has(latestPermId)) {
                return;
              }
            } else if (agent.status === 'error' || agent.attentionReason === 'error') {
              alertKind = 'error';
              bodyText = agent.lastError.length > 0 ? agent.lastError : '任务执行出错，点击直达会话查看';
              tagText = '执行出错';
            }

            const now = Date.now();
            const lastAlertAt = this.lastAgentAlertAt.get(agent.id) ?? 0;
            if (alertKind !== 'permission' && now - lastAlertAt < 4000) {
              return;
            }
            this.lastAgentAlertAt.set(agent.id, now);
            const matchedBot = this.findBotForAgent(agent);
            if (matchedBot && matchedBot.hasUnread()) {
              this.notifiedBotUnreadIds.add(matchedBot.unreadId);
            }

            const displayTitle = this.getAgentSessionDisplayName(agent);
            const tabTitle = agent.getDisplayTitle().trim();
            if (alertKind === 'completed' && tabTitle.length > 0 && tabTitle !== displayTitle) {
              bodyText = `${tabTitle} · 已完成，点击直达会话查看结果`;
            }
            NotificationService.publishAgentAlert(
              this.context,
              alertKind === 'permission'
                ? `${displayTitle} · 需要审批授权`
                : (alertKind === 'error' ? `${displayTitle} · 执行出错` : `${displayTitle} · 任务已完成`),
              bodyText,
              tagText,
              {
                agentId: agent.id,
                title: displayTitle,
                alertKind: alertKind
              }
            );
          }
        }
      }
    } else if (kind === 'remove') {
      const agentId = JsonHelper.str(payload, 'agentId');
      this.runningAgentIds.delete(agentId);
      if (agentId.length > 0 && this.agentsMap.has(agentId)) {
        this.agentsMap.delete(agentId);
        this.scheduleDirectoryChanged();
      }
    }
  }

  private handlePermissionRequestPush(payload: Record<string, Object>): void {
    const agentId = JsonHelper.str(payload, 'agentId');
    const reqRec = JsonHelper.asRecord(payload['request']);
    if (agentId.length === 0 || !reqRec) {
      return;
    }
    const perm = this.parsePermission(agentId, reqRec);
    const existingAgent = this.agentsMap.get(agentId);
    if (existingAgent) {
      let exists = false;
      for (let i = 0; i < existingAgent.pendingPermissions.length; i++) {
        if (existingAgent.pendingPermissions[i].id === perm.id) {
          existingAgent.pendingPermissions[i] = perm;
          exists = true;
          break;
        }
      }
      if (!exists) {
        existingAgent.pendingPermissions.push(perm);
      }
      existingAgent.requiresAttention = true;
      existingAgent.attentionReason = 'permission';
      this.emitAllDirectoryChanged();
    }
    if (this.context) {
      const inForeground = AppStorage.get<boolean>('paseo_in_foreground') ?? true;
      const isViewingThisAgent = inForeground && this.activeSubscribedAgentId === agentId;
      if (!isViewingThisAgent && !this.notifiedPermissionIds.has(perm.id)) {
        this.notifiedPermissionIds.add(perm.id);
        const title = this.getAgentSessionDisplayName(existingAgent ?? null);
        const permSummary = perm.title.length > 0 ? perm.title : perm.name;
        NotificationService.publishAgentAlert(
          this.context,
          `${title} · 需要审批授权`,
          `请求执行：${permSummary}（点击直达审批）`,
          '审批授权',
          {
            agentId: agentId,
            title: title,
            alertKind: 'permission',
            permissionId: perm.id
          }
        );
      }
    }
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onPermissionRequested) {
        l.onPermissionRequested(agentId, perm);
      }
    });
  }

  private handlePermissionResolvedPush(payload: Record<string, Object>): void {
    const agentId = JsonHelper.str(payload, 'agentId');
    const requestId = JsonHelper.str(payload, 'requestId');
    if (agentId.length === 0 || requestId.length === 0) {
      return;
    }
    this.notifiedPermissionIds.delete(requestId);
    const existingAgent = this.agentsMap.get(agentId);
    if (existingAgent) {
      const kept: Array<PermissionRequestItem> = [];
      for (let i = 0; i < existingAgent.pendingPermissions.length; i++) {
        if (existingAgent.pendingPermissions[i].id !== requestId) {
          kept.push(existingAgent.pendingPermissions[i]);
        }
      }
      const nextAg = existingAgent.clone();
      nextAg.pendingPermissions = kept;
      if (kept.length === 0 && nextAg.attentionReason === 'permission') {
        nextAg.requiresAttention = false;
        nextAg.attentionReason = '';
      }
      this.agentsMap.set(agentId, nextAg);
      this.emitAllDirectoryChanged();
    }
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onPermissionResolved) {
        l.onPermissionResolved(agentId, requestId);
      }
    });
  }

  private handleAgentStreamPush(payload: Record<string, Object>): void {
    const agentId = JsonHelper.str(payload, 'agentId');
    const eventRec = JsonHelper.asRecord(payload['event']);
    if (agentId.length === 0 || !eventRec) {
      return;
    }
    const eventType = JsonHelper.str(eventRec, 'type');
    const seq = JsonHelper.num(payload, 'seq', 0);
    const seqStart = JsonHelper.num(payload, 'seqStart', seq);
    const epoch = JsonHelper.str(payload, 'epoch');
    const ts = JsonHelper.str(payload, 'timestamp');
    const turnId = JsonHelper.str(eventRec, 'turnId');

    let item: TimelineMessageItem | null = null;
    let permReq: PermissionRequestItem | null = null;
    let resolvedPermId = '';
    let errorMessage = '';
    let newModeId = '';
    const newModes: Array<AgentModeItem> = [];
    let newModelId = '';
    let newThinkingOptionId = '';
    let hasNewThinkingOption = false;
    let usage: AgentUsageSnapshot | null = null;
    let metrics: Array<AgentMetricItem> = [];

    if (eventType === 'turn_started') {
      const ag = this.agentsMap.get(agentId);
      if (ag && !ag.background) {
        this.runningAgentIds.add(agentId);
        if (ag.status !== 'running') {
          const nextAg = ag.clone();
          nextAg.status = 'running';
          if (ts.length > 0) {
            nextAg.updatedAt = ts;
          }
          this.agentsMap.set(agentId, nextAg);
          this.scheduleDirectoryChanged();
        }
      }
    } else if (eventType === 'timeline') {
      const itemRec = JsonHelper.asRecord(eventRec['item']);
      if (itemRec) {
        item = this.parseTimelineItem(itemRec, seqStart, seq, ts, epoch, turnId);
      }
      metrics = this.parseMetrics(eventRec['turnMetrics']);
      if (item && item.kind === 'tool' && item.status === 'running') {
        const ag = this.agentsMap.get(agentId);
        if (ag && !ag.background && ag.status !== 'running') {
          this.runningAgentIds.add(agentId);
          const nextAg = ag.clone();
          nextAg.status = 'running';
          if (ts.length > 0) {
            nextAg.updatedAt = ts;
          }
          this.agentsMap.set(agentId, nextAg);
          this.scheduleDirectoryChanged();
        }
      }
    } else if (eventType === 'usage_updated') {
      usage = this.parseUsage(eventRec['usage']);
      const ag = this.agentsMap.get(agentId);
      if (ag && usage) {
        ag.lastUsage = usage.clone();
      }
    } else if (eventType === 'turn_completed' || eventType === 'turn_canceled') {
      usage = eventType === 'turn_completed' ? this.parseUsage(eventRec['usage']) : null;
      metrics = eventType === 'turn_completed' ? this.parseMetrics(eventRec['metrics']) : [];
      const ag = this.agentsMap.get(agentId);
      if (ag) {
        const nextAg = ag.clone();
        if (usage) {
          nextAg.lastUsage = usage.clone();
        }
        if (metrics.length > 0) {
          nextAg.sessionMetrics = metrics;
        }
        const statusChanged = nextAg.status === 'running' || nextAg.status === 'initializing';
        if (statusChanged) {
          nextAg.status = 'idle';
          if (ts.length > 0) {
            nextAg.updatedAt = ts;
          }
        }
        this.agentsMap.set(agentId, nextAg);
        if (statusChanged) {
          this.scheduleDirectoryChanged();
        }
        if (eventType === 'turn_completed' && !nextAg.background && this.context) {
          const inForeground = AppStorage.get<boolean>('paseo_in_foreground') ?? true;
          const isViewingThisAgent = inForeground && this.activeSubscribedAgentId === agentId;
          const now = Date.now();
          const lastAlertAt = this.lastAgentAlertAt.get(agentId) ?? 0;
          if (!isViewingThisAgent && (statusChanged || this.runningAgentIds.has(agentId)) && now - lastAlertAt >= 4000) {
            this.lastAgentAlertAt.set(agentId, now);
            this.runningAgentIds.delete(agentId);
            const displayTitle = this.getAgentSessionDisplayName(nextAg);
            NotificationService.publishAgentAlert(
              this.context,
              `${displayTitle} · 任务已完成`,
              '任务已完成，点击直达会话查看结果',
              '任务完成',
              {
                agentId: agentId,
                title: displayTitle,
                alertKind: 'completed'
              }
            );
          }
        }
      }
    } else if (eventType === 'permission_requested') {
      const reqRec = JsonHelper.asRecord(eventRec['request']);
      if (reqRec) {
        permReq = this.parsePermission(agentId, reqRec);
      }
    } else if (eventType === 'permission_resolved') {
      resolvedPermId = JsonHelper.str(eventRec, 'requestId');
    } else if (eventType === 'turn_failed') {
      errorMessage = JsonHelper.str(eventRec, 'error', '执行失败');
      const ag = this.agentsMap.get(agentId);
      if (ag) {
        const nextAg = ag.clone();
        const statusChanged = nextAg.status === 'running' || nextAg.status === 'initializing';
        nextAg.status = 'error';
        nextAg.lastError = errorMessage;
        if (ts.length > 0) {
          nextAg.updatedAt = ts;
        }
        this.agentsMap.set(agentId, nextAg);
        this.scheduleDirectoryChanged();
        if (!nextAg.background && this.context) {
          const inForeground = AppStorage.get<boolean>('paseo_in_foreground') ?? true;
          const isViewingThisAgent = inForeground && this.activeSubscribedAgentId === agentId;
          const now = Date.now();
          const lastAlertAt = this.lastAgentAlertAt.get(agentId) ?? 0;
          if (!isViewingThisAgent && (statusChanged || this.runningAgentIds.has(agentId)) && now - lastAlertAt >= 4000) {
            this.lastAgentAlertAt.set(agentId, now);
            this.runningAgentIds.delete(agentId);
            const displayTitle = this.getAgentSessionDisplayName(nextAg);
            NotificationService.publishAgentAlert(
              this.context,
              `${displayTitle} · 执行出错`,
              errorMessage,
              '执行出错',
              {
                agentId: agentId,
                title: displayTitle,
                alertKind: 'error'
              }
            );
          }
        }
      }
    } else if (eventType === 'mode_changed') {
      newModeId = JsonHelper.str(eventRec, 'currentModeId');
      const rawModes = JsonHelper.asArray(eventRec['availableModes']);
      for (let i = 0; i < rawModes.length; i++) {
        const mRec = JsonHelper.asRecord(rawModes[i]);
        if (mRec) {
          const mId = JsonHelper.str(mRec, 'id');
          if (mId.length > 0) {
            newModes.push(new AgentModeItem(
              mId,
              JsonHelper.str(mRec, 'label', mId),
              JsonHelper.str(mRec, 'description'),
              JsonHelper.str(mRec, 'colorTier')
            ));
          }
        }
      }
      const ag = this.agentsMap.get(agentId);
      if (ag) {
        if (newModeId.length > 0) {
          ag.currentModeId = newModeId;
        }
        if (newModes.length > 0) {
          ag.availableModes = newModes;
        }
        this.emitAgentsChanged();
      }
    } else if (eventType === 'model_changed') {
      const rt = JsonHelper.asRecord(eventRec['runtimeInfo']);
      newModelId = JsonHelper.str(rt, 'model');
      const rtThinking = JsonHelper.str(rt, 'thinkingOptionId');
      const ag = this.agentsMap.get(agentId);
      if (ag) {
        let changed = false;
        if (newModelId.length > 0) {
          ag.model = newModelId;
          ag.runtimeModelId = newModelId;
          changed = true;
        }
        if (rt && rt['thinkingOptionId'] !== undefined) {
          newThinkingOptionId = rtThinking;
          hasNewThinkingOption = true;
          ag.runtimeThinkingOptionId = rtThinking;
          ag.effectiveThinkingOptionId = rtThinking;
          changed = true;
        }
        if (changed) {
          this.emitAgentsChanged();
        }
      }
    } else if (eventType === 'thinking_option_changed') {
      newThinkingOptionId = JsonHelper.str(eventRec, 'thinkingOptionId');
      hasNewThinkingOption = true;
      const ag = this.agentsMap.get(agentId);
      if (ag) {
        ag.thinkingOptionId = newThinkingOptionId;
        ag.effectiveThinkingOptionId = newThinkingOptionId;
        ag.runtimeThinkingOptionId = newThinkingOptionId;
        this.emitAgentsChanged();
      }
    }

    const update: TimelineStreamUpdate = {
      agentId: agentId,
      eventType: eventType,
      item: item,
      permissionRequest: permReq,
      resolvedPermissionId: resolvedPermId,
      errorMessage: errorMessage,
      newModeId: newModeId,
      newModes: newModes,
      newModelId: newModelId,
      newThinkingOptionId: newThinkingOptionId,
      hasNewThinkingOption: hasNewThinkingOption,
      usage: usage,
      metrics: metrics,
      seq: seq,
      seqStart: seqStart,
      epoch: epoch,
      timestamp: ts,
      turnId: turnId
    };
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onTimelineStream) {
        l.onTimelineStream(update);
      }
    });
  }

  private parseWorkspace(rec: Record<string, Object>): WorkspaceSummary {
    const ws = new WorkspaceSummary();
    ws.id = JsonHelper.str(rec, 'id');
    ws.projectId = JsonHelper.str(rec, 'projectId');
    ws.name = JsonHelper.str(rec, 'name');
    ws.title = JsonHelper.str(rec, 'title');
    ws.projectDisplayName = JsonHelper.str(rec, 'projectDisplayName');
    ws.projectRootPath = JsonHelper.str(rec, 'projectRootPath');
    ws.projectKind = JsonHelper.str(rec, 'projectKind');
    ws.workspaceKind = JsonHelper.str(rec, 'workspaceKind');
    ws.branch = JsonHelper.str(rec, 'branch');
    ws.status = JsonHelper.str(rec, 'status', 'done');
    ws.serverStatus = ws.status;
    ws.workspaceDirectory = JsonHelper.str(rec, 'workspaceDirectory', ws.projectRootPath);
    if (ws.projectRootPath.length === 0) {
      ws.projectRootPath = ws.workspaceDirectory;
    }
    ws.activityAt = JsonHelper.str(rec, 'activityAt', JsonHelper.str(rec, 'updatedAt'));
    ws.updatedAt = JsonHelper.str(rec, 'updatedAt', ws.activityAt);
    ws.pinnedAt = JsonHelper.str(rec, 'pinnedAt');
    ws.archivedAt = JsonHelper.str(rec, 'archivedAt');
    ws.waitingOn = JsonHelper.num(rec, 'waitingOn', 0);
    if (ws.id.length > 0) {
      const prev = this.workspacesMap.get(ws.id);
      if (prev) {
        ws.primaryAgentRawTitle = prev.primaryAgentRawTitle;
      }
      if (ws.title.trim().length === 0) {
        const inFlight = this.inFlightAutoTitles.get(ws.id);
        if (inFlight && inFlight.length > 0) {
          ws.title = inFlight;
          ws.name = inFlight;
        }
      }
    }
    return ws;
  }

  private parseAgent(rec: Record<string, Object>, projectRec: Record<string, Object> | null): AgentSummary {
    const ag = new AgentSummary();
    ag.id = JsonHelper.str(rec, 'id');
    ag.title = JsonHelper.str(rec, 'title');
    ag.provider = JsonHelper.str(rec, 'provider');
    ag.model = JsonHelper.str(rec, 'model');
    ag.status = JsonHelper.str(rec, 'status', 'idle');
    ag.workspaceId = JsonHelper.str(rec, 'workspaceId');
    ag.cwd = JsonHelper.str(rec, 'cwd');
    ag.createdAt = JsonHelper.str(rec, 'createdAt');
    ag.updatedAt = JsonHelper.str(rec, 'updatedAt', ag.createdAt);
    ag.requiresAttention = JsonHelper.bool(rec, 'requiresAttention', false);
    ag.attentionReason = JsonHelper.str(rec, 'attentionReason');
    ag.lastError = JsonHelper.str(rec, 'lastError');
    ag.currentModeId = JsonHelper.str(rec, 'currentModeId');
    ag.archivedAt = JsonHelper.str(rec, 'archivedAt');
    ag.background = JsonHelper.bool(rec, 'background', false);
    ag.providerUnavailable = JsonHelper.bool(rec, 'providerUnavailable', false);
    const rawWaitingOn = JsonHelper.num(rec, 'waitingOn', -1);
    if (rawWaitingOn >= 0) {
      ag.waitingOn = rawWaitingOn;
    } else {
      const bgRec = JsonHelper.asRecord(rec['backgroundWork']);
      if (bgRec) {
        const bgRunning = JsonHelper.num(bgRec, 'runningCount', -1);
        ag.waitingOn = bgRunning >= 0 ? bgRunning : JsonHelper.num(bgRec, 'count', 0);
      } else {
        ag.waitingOn = 0;
      }
    }

    if (projectRec) {
      ag.projectName = JsonHelper.str(projectRec, 'projectDisplayName', JsonHelper.str(projectRec, 'projectName'));
    }
    if (ag.projectName.length === 0 && ag.workspaceId.length > 0) {
      const ws = this.workspacesMap.get(ag.workspaceId);
      if (ws) {
        ag.projectName = ws.projectDisplayName.length > 0 ? ws.projectDisplayName : ws.name;
      }
    }

    const modesArr = JsonHelper.asArray(rec['availableModes']);
    for (let i = 0; i < modesArr.length; i++) {
      const mRec = JsonHelper.asRecord(modesArr[i]);
      if (mRec) {
        const mId = JsonHelper.str(mRec, 'id');
        if (mId.length > 0) {
          ag.availableModes.push(new AgentModeItem(
            mId,
            JsonHelper.str(mRec, 'label', mId),
            JsonHelper.str(mRec, 'description'),
            JsonHelper.str(mRec, 'colorTier')
          ));
        }
      }
    }

    const permsArr = JsonHelper.asArray(rec['pendingPermissions']);
    for (let i = 0; i < permsArr.length; i++) {
      const pRec = JsonHelper.asRecord(permsArr[i]);
      if (pRec) {
        ag.pendingPermissions.push(this.parsePermission(ag.id, pRec));
      }
    }
    ag.lastUsage = this.parseUsage(rec['lastUsage']);
    ag.sessionMetrics = this.parseMetrics(rec['sessionMetrics']);
    ag.thinkingOptionId = JsonHelper.str(rec, 'thinkingOptionId');
    ag.effectiveThinkingOptionId = JsonHelper.str(rec, 'effectiveThinkingOptionId');
    const rtRec = JsonHelper.asRecord(rec['runtimeInfo']);
    if (rtRec) {
      ag.runtimeThinkingOptionId = JsonHelper.str(rtRec, 'thinkingOptionId');
      ag.runtimeModelId = JsonHelper.str(rtRec, 'model');
    }
    ag.controls = this.parseOptionControls(rec['controls'], rec['options'], rec['features']);
    const metaRec = JsonHelper.asRecord(rec['metadata']);
    if (metaRec) {
      ag.botId = JsonHelper.str(metaRec, BOT_METADATA_KEY);
      ag.delegatedBotId = JsonHelper.str(metaRec, DELEGATION_BOT_KEY);
      ag.teamId = JsonHelper.str(metaRec, TEAM_METADATA_KEY);
    }
    return ag;
  }

  private parseOptionControls(
    rawControlsVal: Object | undefined | null,
    rawOptionsVal: Object | undefined | null,
    rawFeaturesVal: Object | undefined | null
  ): Array<AgentOptionControlItem> {
    const out: Array<AgentOptionControlItem> = [];
    const controlsArr = JsonHelper.asArray(rawControlsVal);
    const optionsRec = JsonHelper.asRecord(rawOptionsVal);

    if (controlsArr.length > 0) {
      for (let i = 0; i < controlsArr.length; i++) {
        const cRec = JsonHelper.asRecord(controlsArr[i]);
        if (!cRec) {
          continue;
        }
        const key = JsonHelper.str(cRec, 'key');
        const cType = JsonHelper.str(cRec, 'type');
        if (key.length === 0 || (cType !== 'toggle' && cType !== 'select')) {
          continue;
        }
        const ctrl = new AgentOptionControlItem(
          key,
          cType,
          JsonHelper.str(cRec, 'label', key),
          JsonHelper.str(cRec, 'description'),
          JsonHelper.str(cRec, 'tooltip'),
          JsonHelper.str(cRec, 'icon')
        );
        if (cType === 'toggle') {
          ctrl.defaultBool = JsonHelper.bool(cRec, 'defaultValue', false);
          if (optionsRec && typeof optionsRec[key] === 'boolean') {
            ctrl.boolValue = optionsRec[key] as boolean;
            ctrl.hasExplicitValue = true;
          } else {
            ctrl.boolValue = ctrl.defaultBool;
          }
        } else {
          ctrl.defaultStr = JsonHelper.str(cRec, 'defaultValue');
          const rawChoices = JsonHelper.asArray(cRec['choices']);
          for (let j = 0; j < rawChoices.length; j++) {
            const chRec = JsonHelper.asRecord(rawChoices[j]);
            if (chRec) {
              const chVal = JsonHelper.str(chRec, 'value');
              if (chVal.length > 0) {
                ctrl.choices.push(new AgentOptionChoiceItem(
                  chVal,
                  JsonHelper.str(chRec, 'label', chVal),
                  JsonHelper.str(chRec, 'description'),
                  chVal === ctrl.defaultStr
                ));
              }
            }
          }
          if (optionsRec && typeof optionsRec[key] === 'string') {
            ctrl.strValue = optionsRec[key] as string;
            ctrl.hasExplicitValue = true;
          } else {
            ctrl.strValue = ctrl.defaultStr;
          }
        }
        out.push(ctrl);
      }
      return out;
    }

    // 兼容旧版 Daemon：从 features 数组重建 controls
    const featuresArr = JsonHelper.asArray(rawFeaturesVal);
    for (let i = 0; i < featuresArr.length; i++) {
      const fRec = JsonHelper.asRecord(featuresArr[i]);
      if (!fRec) {
        continue;
      }
      const fId = JsonHelper.str(fRec, 'id');
      const fType = JsonHelper.str(fRec, 'type');
      if (fId.length === 0 || (fType !== 'toggle' && fType !== 'select')) {
        continue;
      }
      const ctrl = new AgentOptionControlItem(
        fId,
        fType,
        JsonHelper.str(fRec, 'label', fId),
        JsonHelper.str(fRec, 'description'),
        JsonHelper.str(fRec, 'tooltip'),
        JsonHelper.str(fRec, 'icon')
      );
      if (fType === 'toggle') {
        const val = JsonHelper.bool(fRec, 'value', false);
        ctrl.boolValue = val;
        ctrl.defaultBool = false;
        ctrl.hasExplicitValue = true;
      } else {
        const val = JsonHelper.str(fRec, 'value');
        ctrl.strValue = val;
        ctrl.hasExplicitValue = val.length > 0;
        const rawOpts = JsonHelper.asArray(fRec['options']);
        for (let j = 0; j < rawOpts.length; j++) {
          const oRec = JsonHelper.asRecord(rawOpts[j]);
          if (oRec) {
            const oId = JsonHelper.str(oRec, 'id');
            const isDef = JsonHelper.bool(oRec, 'isDefault', false);
            if (isDef && ctrl.defaultStr.length === 0) {
              ctrl.defaultStr = oId;
            }
            if (oId.length > 0) {
              ctrl.choices.push(new AgentOptionChoiceItem(
                oId,
                JsonHelper.str(oRec, 'label', oId),
                JsonHelper.str(oRec, 'description'),
                isDef
              ));
            }
          }
        }
      }
      out.push(ctrl);
    }
    return out;
  }

  private parseUsage(raw: Object | undefined | null): AgentUsageSnapshot | null {
    const rec = JsonHelper.asRecord(raw);
    if (!rec) {
      return null;
    }
    const u = new AgentUsageSnapshot();
    u.inputTokens = JsonHelper.num(rec, 'inputTokens', 0);
    u.cachedInputTokens = JsonHelper.num(rec, 'cachedInputTokens', 0);
    u.outputTokens = JsonHelper.num(rec, 'outputTokens', 0);
    u.contextWindowUsedTokens = JsonHelper.num(rec, 'contextWindowUsedTokens', 0);
    u.contextWindowMaxTokens = JsonHelper.num(rec, 'contextWindowMaxTokens', 0);
    u.totalCostUsd = JsonHelper.num(rec, 'totalCostUsd', 0);
    return u.hasData() ? u : null;
  }

  private parseMetrics(raw: Object | undefined | null): Array<AgentMetricItem> {
    const arr = JsonHelper.asArray(raw);
    const out: Array<AgentMetricItem> = [];
    for (let i = 0; i < arr.length; i++) {
      const mRec = JsonHelper.asRecord(arr[i]);
      if (!mRec) {
        continue;
      }
      const label = JsonHelper.str(mRec, 'label').trim();
      const val = JsonHelper.str(mRec, 'value').trim();
      if (label.length > 0 && val.length > 0) {
        out.push(new AgentMetricItem(label, val, JsonHelper.str(mRec, 'tone', 'default')));
      }
    }
    return out;
  }

  private extractPlanStepsFromToolCall(toolName: string, rec: Record<string, Object>): Array<PlanStepItem> {
    const norm = toolName.trim().replace(/[.\s-]+/g, '_').toLowerCase();
    if (norm === 'exitplanmode' || norm === 'exit_plan_mode') {
      return [];
    }
    const detailRec = JsonHelper.asRecord(rec['detail']);
    const candidates: Array<Record<string, Object>> = [];
    if (detailRec) {
      const dInput = JsonHelper.asRecord(detailRec['input']);
      if (dInput) {
        candidates.push(dInput);
      }
      candidates.push(detailRec);
    }
    const topInput = JsonHelper.asRecord(rec['input']);
    if (topInput) {
      candidates.push(topInput);
    }

    const keys: Array<string> = ['steps', 'todos', 'plan', 'entries'];
    for (let c = 0; c < candidates.length; c++) {
      const src = candidates[c];
      for (let k = 0; k < keys.length; k++) {
        const rawArr = JsonHelper.asArray(src[keys[k]]);
        if (rawArr.length === 0) {
          continue;
        }
        const out: Array<PlanStepItem> = [];
        let hasStatusField = false;
        for (let i = 0; i < rawArr.length; i++) {
          const entry = JsonHelper.asRecord(rawArr[i]);
          if (!entry) {
            continue;
          }
          const rawStatus = JsonHelper.str(entry, 'status').toLowerCase();
          const hasCompletedBool = typeof entry['completed'] === 'boolean';
          if (rawStatus.length > 0 || hasCompletedBool) {
            hasStatusField = true;
          }
          const isDone = JsonHelper.bool(entry, 'completed', false) ||
            rawStatus === 'completed' ||
            rawStatus === 'done';
          const isProg = !isDone && (rawStatus === 'in_progress' || rawStatus === 'running');
          const status = isDone ? 'completed' : (isProg ? 'in_progress' : 'pending');
          const text = JsonHelper.str(entry, 'title') ||
            JsonHelper.str(entry, 'content') ||
            JsonHelper.str(entry, 'step') ||
            JsonHelper.str(entry, 'text');
          const activeForm = JsonHelper.str(entry, 'activeForm');
          const trimmed = text.trim();
          if (trimmed.length > 0) {
            out.push(new PlanStepItem(
              JsonHelper.str(entry, 'id', `step_${i}`),
              trimmed,
              status,
              activeForm
            ));
          }
        }
        if (out.length > 0 && hasStatusField) {
          return out;
        }
      }
    }
    return [];
  }

  private parsePermission(agentId: string, rec: Record<string, Object>): PermissionRequestItem {
    const id = JsonHelper.str(rec, 'id');
    const provider = JsonHelper.str(rec, 'provider');
    const name = JsonHelper.str(rec, 'name');
    const kind = JsonHelper.str(rec, 'kind', 'tool');
    const title = JsonHelper.str(rec, 'title', name);
    const description = JsonHelper.str(rec, 'description');

    let preview = '';
    const detailRec = JsonHelper.asRecord(rec['detail']);
    if (detailRec) {
      const dType = JsonHelper.str(detailRec, 'type');
      if (dType === 'shell') {
        preview = JsonHelper.str(detailRec, 'command');
      } else if (dType === 'read' || dType === 'edit' || dType === 'write') {
        preview = JsonHelper.str(detailRec, 'filePath');
      } else if (dType === 'plan') {
        preview = JsonHelper.str(detailRec, 'text');
      } else if (dType === 'plain_text') {
        preview = JsonHelper.str(detailRec, 'text');
      }
    }
    if (preview.length === 0) {
      const inputRec = JsonHelper.asRecord(rec['input']);
      if (inputRec) {
        try {
          preview = JSON.stringify(inputRec);
        } catch (_e) {
          preview = '';
        }
      }
    }
    if (preview.length > 360) {
      preview = `${preview.substring(0, 360)}...`;
    }

    const actions: Array<PermissionActionOption> = [];
    const rawActions = JsonHelper.asArray(rec['actions']);
    for (let i = 0; i < rawActions.length; i++) {
      const aRec = JsonHelper.asRecord(rawActions[i]);
      if (aRec) {
        const aId = JsonHelper.str(aRec, 'id');
        const label = JsonHelper.str(aRec, 'label', aId);
        const behavior = JsonHelper.str(aRec, 'behavior', 'allow');
        const variant = JsonHelper.str(aRec, 'variant', behavior === 'deny' ? 'danger' : 'primary');
        actions.push(new PermissionActionOption(aId, label, behavior, variant));
      }
    }
    return new PermissionRequestItem(id, agentId, provider, name, kind, title, description, preview, actions);
  }

  private isDeliveredPromptToolName(name: string): boolean {
    return name === 'heartbeat' ||
      name === 'agent_message' ||
      name === 'agent_finished' ||
      name === 'agent_errored' ||
      name === 'agent_needs_permission' ||
      name === 'agent_closed';
  }

  private parseTimelineItem(
    rec: Record<string, Object>,
    seqStart: number,
    seqEnd: number,
    timestamp: string,
    epoch: string = '',
    turnId: string = ''
  ): TimelineMessageItem | null {
    const parsed = this.parseTimelineItemBody(rec, seqStart, seqEnd, timestamp, epoch);
    if (!parsed) {
      return null;
    }
    const t = JsonHelper.str(rec, 'type');
    parsed.turnId = turnId;
    parsed.isTurnTrigger =
      t === 'user_message' ||
      t === 'provider_switch' ||
      (t === 'tool_call' && this.isDeliveredPromptToolName(JsonHelper.str(rec, 'name')));
    return parsed;
  }

  private parseTimelineItemBody(
    rec: Record<string, Object>,
    seqStart: number,
    seqEnd: number,
    timestamp: string,
    epoch: string = ''
  ): TimelineMessageItem | null {
    const t = JsonHelper.str(rec, 'type');
    if (t === 'user_message') {
      const text = JsonHelper.str(rec, 'text');
      const rawImgs = JsonHelper.asArray(rec['images']);
      const parsedImages: Array<TimelineImageItem> = [];
      const seenKeys: Set<string> = new Set<string>();
      let hasForkContext = false;
      for (let i = 0; i < rawImgs.length; i++) {
        const imgRec = JsonHelper.asRecord(rawImgs[i]);
        if (!imgRec) {
          continue;
        }
        const imgId = JsonHelper.str(imgRec, 'id', `img_${seqStart}_${i}`);
        const fileName = JsonHelper.str(imgRec, 'fileName', `image_${i + 1}.png`);
        const mimeType = JsonHelper.str(imgRec, 'mimeType', 'image/png');
        const size = JsonHelper.num(imgRec, 'size', 0);
        const imgPath = JsonHelper.str(imgRec, 'path');
        if (imgPath.length > 0) {
          const dedupeKey = `${imgId}|${imgPath}`;
          if (!seenKeys.has(dedupeKey)) {
            seenKeys.add(dedupeKey);
            parsedImages.push(new TimelineImageItem(imgId, fileName, mimeType, size, imgPath, ''));
          }
        }
      }
      const rawAtts = JsonHelper.asArray(rec['attachments']);
      const delegatedBotLabels: Array<string> = [];
      for (let i = 0; i < rawAtts.length; i++) {
        const attRec = JsonHelper.asRecord(rawAtts[i]);
        if (!attRec) {
          continue;
        }
        const attType = JsonHelper.str(attRec, 'type');
        if (attType === 'text' && JsonHelper.str(attRec, 'contextKind') === 'chat_history') {
          hasForkContext = true;
          continue;
        }
        if (attType === 'text') {
          const extRec = JsonHelper.asRecord(attRec['externalResource']);
          if (
            extRec &&
            (JsonHelper.str(extRec, 'resourceType') === BOT_DELEGATION_ATTACHMENT_TYPE ||
              JsonHelper.str(extRec, 'provider') === PERSONAL_ASSISTANTS_PLUGIN_ID)
          ) {
            const botTitle = JsonHelper.str(extRec, 'title').trim();
            if (botTitle.length > 0 && delegatedBotLabels.indexOf(botTitle) < 0) {
              delegatedBotLabels.push(botTitle);
            }
          }
          continue;
        }
        if (attType !== 'uploaded_file') {
          continue;
        }
        const mimeType = JsonHelper.str(attRec, 'mimeType');
        const role = JsonHelper.str(attRec, 'role');
        if (role !== 'image' && !mimeType.startsWith('image/')) {
          continue;
        }
        const imgId = JsonHelper.str(attRec, 'id', `att_${seqStart}_${i}`);
        const fileName = JsonHelper.str(attRec, 'fileName', `image_${i + 1}.png`);
        const size = JsonHelper.num(attRec, 'size', 0);
        const imgPath = JsonHelper.str(attRec, 'path');
        if (imgPath.length > 0) {
          const dedupeKey = `${imgId}|${imgPath}`;
          if (!seenKeys.has(dedupeKey)) {
            seenKeys.add(dedupeKey);
            parsedImages.push(new TimelineImageItem(imgId, fileName, mimeType, size, imgPath, ''));
          }
        }
      }
      const subtitleParts: Array<string> = [];
      if (delegatedBotLabels.length > 0) {
        subtitleParts.push(`委派给 ${delegatedBotLabels.join('、')}`);
      }
      if (hasForkContext) {
        subtitleParts.push('附带分叉上下文');
      }
      if (parsedImages.length > 0) {
        subtitleParts.push(`附带 ${parsedImages.length} 张图片`);
      } else if (rawImgs.length > 0) {
        subtitleParts.push(`附带 ${rawImgs.length} 张图片`);
      }
      const subtitle = subtitleParts.join(' · ');
      return new TimelineMessageItem(
        `u_${seqStart}`,
        seqStart,
        seqEnd,
        'user',
        text,
        '你',
        subtitle,
        '',
        '',
        '',
        timestamp,
        parsedImages,
        [],
        JsonHelper.str(rec, 'messageId'),
        epoch
      );
    }
    if (t === 'assistant_message') {
      return new TimelineMessageItem(
        `a_${seqStart}`,
        seqStart,
        seqEnd,
        'assistant',
        JsonHelper.str(rec, 'text'),
        'Agent',
        '',
        '',
        '',
        '',
        timestamp,
        [],
        [],
        JsonHelper.str(rec, 'messageId'),
        epoch
      );
    }
    if (t === 'reasoning') {
      const text = JsonHelper.str(rec, 'text');
      if (text.trim().length === 0) {
        return null;
      }
      return new TimelineMessageItem(
        `r_${seqStart}`,
        seqStart,
        seqEnd,
        'reasoning',
        text,
        '思考过程',
        `${text.length} 字`,
        text,
        '',
        '',
        timestamp
      );
    }
    if (t === 'tool_call') {
      const name = JsonHelper.str(rec, 'name', 'tool');
      const callId = JsonHelper.str(rec, 'callId', `c_${seqStart}`);
      const status = JsonHelper.str(rec, 'status', 'completed');
      const extractedPlanSteps = this.extractPlanStepsFromToolCall(name, rec);
      if (extractedPlanSteps.length > 0) {
        const planLines: Array<string> = [];
        let doneCount = 0;
        for (let i = 0; i < extractedPlanSteps.length; i++) {
          const st = extractedPlanSteps[i];
          if (st.isCompleted()) {
            doneCount += 1;
          }
          const prefix = st.isCompleted() ? '✓ ' : (st.isInProgress() ? '◐ ' : '○ ');
          planLines.push(`${prefix}${st.getDisplayText()}`);
        }
        return new TimelineMessageItem(
          `todo_${seqStart}`,
          seqStart,
          seqEnd,
          'todo',
          planLines.join('\n'),
          '计划',
          `${doneCount}/${extractedPlanSteps.length}`,
          '',
          status,
          callId,
          timestamp,
          [],
          extractedPlanSteps
        );
      }
      const detailRec = JsonHelper.asRecord(rec['detail']);
      let summary = '';
      let fullDetail = '';
      let toolType = '';
      let toolTarget = '';
      if (detailRec) {
        const dType = JsonHelper.str(detailRec, 'type');
        toolType = dType;
        if (dType === 'shell') {
          summary = JsonHelper.str(detailRec, 'command');
          toolTarget = summary;
          const out = JsonHelper.str(detailRec, 'output');
          fullDetail = out.length > 0 ? `$ ${summary}\n\n${out}` : `$ ${summary}`;
        } else if (dType === 'read' || dType === 'edit' || dType === 'write') {
          summary = JsonHelper.str(detailRec, 'filePath');
          toolTarget = summary;
          const diff = JsonHelper.str(detailRec, 'unifiedDiff');
          const content = JsonHelper.str(detailRec, 'content');
          fullDetail = diff.length > 0 ? diff : (content.length > 0 ? content : summary);
        } else if (dType === 'search') {
          summary = JsonHelper.str(detailRec, 'query');
          toolTarget = summary;
          fullDetail = JsonHelper.str(detailRec, 'content', summary);
        } else if (dType === 'fetch') {
          summary = JsonHelper.str(detailRec, 'url');
          toolTarget = summary;
          fullDetail = JsonHelper.str(detailRec, 'result', summary);
        } else if (dType === 'plain_text') {
          summary = JsonHelper.str(detailRec, 'label', name);
          fullDetail = JsonHelper.str(detailRec, 'text');
        } else if (dType === 'plan') {
          summary = '执行计划';
          fullDetail = JsonHelper.str(detailRec, 'text');
        } else {
          try {
            fullDetail = JSON.stringify(detailRec);
            summary = fullDetail.length > 80 ? `${fullDetail.substring(0, 80)}...` : fullDetail;
          } catch (_e) {
            summary = name;
          }
        }
      }
      if (fullDetail.length > 4000) {
        fullDetail = `${fullDetail.substring(0, 4000)}\n...(已截断，完整内容请切至 Web 查看)`;
      }
      return new TimelineMessageItem(
        `t_${callId}_${seqStart}`,
        seqStart,
        seqEnd,
        'tool',
        summary,
        name,
        status,
        fullDetail,
        status,
        callId,
        timestamp,
        [],
        [],
        '',
        '',
        '',
        '',
        false,
        toolType,
        toolTarget
      );
    }
    if (t === 'todo') {
      const todoArr = JsonHelper.asArray(rec['items']);
      const lines: Array<string> = [];
      const steps: Array<PlanStepItem> = [];
      let doneCount = 0;
      for (let i = 0; i < todoArr.length; i++) {
        const item = JsonHelper.asRecord(todoArr[i]);
        if (item) {
          const rawStatus = JsonHelper.str(item, 'status').toLowerCase();
          const done = JsonHelper.bool(item, 'completed', false) || rawStatus === 'completed' || rawStatus === 'done';
          const inProg = !done && rawStatus === 'in_progress';
          const status = done ? 'completed' : (inProg ? 'in_progress' : 'pending');
          const text = JsonHelper.str(item, 'text').trim();
          const activeForm = JsonHelper.str(item, 'activeForm');
          if (text.length > 0) {
            if (done) {
              doneCount += 1;
            }
            const step = new PlanStepItem(JsonHelper.str(item, 'id', `todo_${i}`), text, status, activeForm);
            steps.push(step);
            const prefix = done ? '✓ ' : (inProg ? '◐ ' : '○ ');
            lines.push(`${prefix}${step.getDisplayText()}`);
          }
        }
      }
      if (steps.length === 0) {
        return null;
      }
      return new TimelineMessageItem(
        `todo_${seqStart}`,
        seqStart,
        seqEnd,
        'todo',
        lines.join('\n'),
        '计划',
        `${doneCount}/${steps.length}`,
        '',
        '',
        '',
        timestamp,
        [],
        steps
      );
    }
    if (t === 'error') {
      return new TimelineMessageItem(
        `e_${seqStart}`,
        seqStart,
        seqEnd,
        'error',
        JsonHelper.str(rec, 'message', '发生错误'),
        '错误',
        '',
        '',
        'failed',
        '',
        timestamp
      );
    }
    if (t === 'notification') {
      return new TimelineMessageItem(
        `n_${seqStart}`,
        seqStart,
        seqEnd,
        'notification',
        JsonHelper.str(rec, 'message'),
        JsonHelper.str(rec, 'level', 'info'),
        '',
        '',
        '',
        '',
        timestamp
      );
    }
    if (t === 'provider_switch') {
      const fromP = JsonHelper.str(rec, 'fromProvider');
      const toP = JsonHelper.str(rec, 'toProvider');
      return new TimelineMessageItem(
        `sw_${seqStart}`,
        seqStart,
        seqEnd,
        'system',
        `已切换模型供应商：${fromP} → ${toP}`,
        '切换供应商',
        '',
        '',
        '',
        '',
        timestamp
      );
    }
    if (t === 'plugin') {
      const pKind = JsonHelper.str(rec, 'kind');
      const dataRec = JsonHelper.asRecord(rec['data']);
      if (pKind === 'prompt-suggestion' && dataRec) {
        const status = JsonHelper.str(dataRec, 'status');
        const suggestionText = JsonHelper.str(dataRec, 'text').trim();
        const rowId = JsonHelper.str(rec, 'id', `ps_${seqStart}`);
        if (status === 'ready' && suggestionText.length > 0) {
          return new TimelineMessageItem(
            `ps_${rowId}`,
            seqStart,
            seqEnd,
            'prompt_suggestion',
            suggestionText,
            '提示词建议',
            '',
            '',
            'ready',
            '',
            timestamp,
            [],
            [],
            rowId,
            epoch
          );
        }
        if (status === 'dismissed') {
          return new TimelineMessageItem(
            `ps_${rowId}`,
            seqStart,
            seqEnd,
            'prompt_suggestion',
            '',
            '提示词建议',
            '',
            '',
            'dismissed',
            '',
            timestamp,
            [],
            [],
            rowId,
            epoch
          );
        }
      }
      if (pKind === 'bot-delegation-started' && dataRec) {
        const targetName = JsonHelper.str(dataRec, 'name', 'Bot');
        const runAgentId = JsonHelper.str(dataRec, 'agentId');
        return new TimelineMessageItem(
          `bdel_${seqStart}_${JsonHelper.str(rec, 'id')}`,
          seqStart,
          seqEnd,
          'bot_delegation',
          `已委派给 ${targetName}`,
          'Bot 委派',
          runAgentId.length > 0 ? '查看运行' : '',
          '',
          'running',
          '',
          timestamp,
          [],
          [],
          JsonHelper.str(rec, 'id'),
          epoch,
          runAgentId
        );
      }
      if (pKind === 'bot-schedule-result' && dataRec) {
        const taskName = JsonHelper.str(dataRec, 'name');
        const bodyText = JsonHelper.str(dataRec, 'text');
        const state = JsonHelper.str(dataRec, 'state', 'completed');
        const runAgentId = JsonHelper.str(dataRec, 'runAgentId');
        const stateLabel = state === 'failed'
          ? '执行失败'
          : (state === 'permission' ? '需要审批' : '后台任务结果');
        return new TimelineMessageItem(
          `bsr_${seqStart}_${JsonHelper.str(rec, 'id')}`,
          seqStart,
          seqEnd,
          'bot_delegation',
          bodyText.length > 0 ? bodyText : (taskName.length > 0 ? taskName : stateLabel),
          taskName.length > 0 ? `${taskName} · ${stateLabel}` : stateLabel,
          runAgentId.length > 0 ? '查看运行' : '',
          '',
          state,
          '',
          timestamp,
          [],
          [],
          JsonHelper.str(rec, 'id'),
          epoch,
          runAgentId
        );
      }
      return null;
    }
    if (t === 'compaction') {
      return new TimelineMessageItem(
        `cp_${seqStart}`,
        seqStart,
        seqEnd,
        'system',
        '上下文已自动压缩',
        '上下文压缩',
        '',
        '',
        '',
        '',
        timestamp
      );
    }
    return null;
  }

  private buildSortedWorkspaces(): Array<WorkspaceSummary> {
    const wsAgentsMap = new Map<string, Array<AgentSummary>>();
    this.agentsMap.forEach((ag: AgentSummary) => {
      if (ag.workspaceId.length > 0 && ag.archivedAt.length === 0 && !ag.background) {
        let arr = wsAgentsMap.get(ag.workspaceId);
        if (!arr) {
          arr = [];
          wsAgentsMap.set(ag.workspaceId, arr);
        }
        arr.push(ag);
      }
    });

    const list: Array<WorkspaceSummary> = [];
    this.workspacesMap.forEach((ws: WorkspaceSummary) => {
      if (ws.archivedAt.trim().length > 0) {
        return;
      }
      const ags = wsAgentsMap.get(ws.id) ?? [];
      // 乐观撤销进行中且服务端尚未恢复该工作区的标签前，保留快照中的标签摘要与状态，避免被清零
      if (ags.length === 0 && this.pendingUndoWorkspaceIds.has(ws.id)) {
        list.push(ws);
        return;
      }
      ags.sort((a: AgentSummary, b: AgentSummary) => {
        if (a.providerUnavailable !== b.providerUnavailable) {
          return a.providerUnavailable ? 1 : -1;
        }
        const pa = getStateBucketPriority(a.deriveStateBucket());
        const pb = getStateBucketPriority(b.deriveStateBucket());
        if (pa !== pb) {
          return pa - pb;
        }
        const closedA = a.status === 'closed' ? 1 : 0;
        const closedB = b.status === 'closed' ? 1 : 0;
        if (closedA !== closedB) {
          return closedA - closedB;
        }
        return (Date.parse(b.updatedAt || b.createdAt) || 0) - (Date.parse(a.updatedAt || a.createdAt) || 0);
      });
      let running = 0;
      let perms = 0;
      let bestBucket: SessionStateBucket = ags.length > 0 ? 'done' : normalizeStateBucket(ws.serverStatus);
      let bestRank = getStateBucketPriority(bestBucket);
      for (let i = 0; i < ags.length; i++) {
        if (ags[i].status === 'running') {
          running += 1;
        }
        perms += ags[i].pendingPermissions.length;
        const b = ags[i].deriveStateBucket();
        const r = getStateBucketPriority(b);
        if (r < bestRank) {
          bestRank = r;
          bestBucket = b;
        }
      }
      if (ws.waitingOn > 0 && bestRank > getStateBucketPriority('waiting')) {
        bestBucket = 'waiting';
      }
      ws.status = bestBucket;
      ws.agentCount = ags.length;
      ws.runningCount = running;
      ws.pendingPermissionCount = perms;
      ws.primaryAgentId = ags.length > 0 ? ags[0].id : '';
      ws.primaryAgentTitle = ags.length > 0 ? ags[0].getDisplayTitle() : '';
      let rawPrimaryTitle = '';
      for (let i = 0; i < ags.length; i++) {
        if (ags[i].title.trim().length > 0) {
          rawPrimaryTitle = ags[i].title.trim();
          break;
        }
      }
      ws.primaryAgentRawTitle = rawPrimaryTitle;
      ws.primaryProvider = ags.length > 0 ? ags[0].provider : '';
      list.push(ws);
    });

    list.sort((a: WorkspaceSummary, b: WorkspaceSummary) => {
      // 1. 置顶工作区最优先（与 Paseo 桌面端同步）
      const pinA = a.isPinned() ? 1 : 0;
      const pinB = b.isPinned() ? 1 : 0;
      if (pinA !== pinB) {
        return pinB - pinA;
      }
      // 2. 待审批优先
      if (a.pendingPermissionCount !== b.pendingPermissionCount) {
        return b.pendingPermissionCount - a.pendingPermissionCount;
      }
      // 3. 运行中优先
      if (a.runningCount !== b.runningCount) {
        return b.runningCount - a.runningCount;
      }
      // 4. 按最新活跃时间倒序
      const ta = Date.parse(a.activityAt || a.updatedAt) || 0;
      const tb = Date.parse(b.activityAt || b.updatedAt) || 0;
      return tb - ta;
    });
    return list;
  }

  private buildProjectGroups(): Array<ProjectWorkspaceGroup> {
    const sortedWorkspaces = this.buildSortedWorkspaces();
    const groupMap = new Map<string, ProjectWorkspaceGroup>();

    // 先把所有空项目放进来，确保和 PC 端工作区列表完全一致
    this.emptyProjectsMap.forEach((emptyProj: ProjectWorkspaceGroup, pid: string) => {
      groupMap.set(
        pid,
        new ProjectWorkspaceGroup(emptyProj.projectId, emptyProj.projectName, emptyProj.rootPath, emptyProj.projectKind)
      );
    });

    for (let i = 0; i < sortedWorkspaces.length; i++) {
      const ws = sortedWorkspaces[i];
      const key = ws.projectId.length > 0
        ? ws.projectId
        : (ws.projectDisplayName.length > 0 ? `name:${ws.projectDisplayName}` : 'ungrouped');
      let group = groupMap.get(key);
      const preferredRoot = ws.projectRootPath.length > 0 ? ws.projectRootPath : ws.workspaceDirectory;
      if (!group) {
        const label = ws.projectDisplayName.length > 0 ? ws.projectDisplayName : '未分组';
        group = new ProjectWorkspaceGroup(key, label, preferredRoot, ws.projectKind);
        groupMap.set(key, group);
      } else {
        if (group.rootPath.length === 0 && preferredRoot.length > 0) {
          group.rootPath = preferredRoot;
        }
        if (group.projectKind.length === 0 && ws.projectKind.length > 0) {
          group.projectKind = ws.projectKind;
        }
      }
      group.workspaces.push(ws);
      group.runningCount += ws.runningCount;
      group.pendingPermissionCount += ws.pendingPermissionCount;
      if (ws.isPinned()) {
        group.pinnedCount += 1;
      }
      const ts = Date.parse(ws.activityAt || ws.updatedAt) || 0;
      if (ts > group.latestActivityTs) {
        group.latestActivityTs = ts;
      }
    }

    const groups: Array<ProjectWorkspaceGroup> = [];
    groupMap.forEach((g: ProjectWorkspaceGroup) => {
      // 组内工作区按：置顶 > 待审批 > 运行中 > 活跃时间倒序
      g.workspaces.sort((a: WorkspaceSummary, b: WorkspaceSummary) => {
        const pa = a.isPinned() ? 1 : 0;
        const pb = b.isPinned() ? 1 : 0;
        if (pa !== pb) {
          return pb - pa;
        }
        if (a.pendingPermissionCount !== b.pendingPermissionCount) {
          return b.pendingPermissionCount - a.pendingPermissionCount;
        }
        if (a.runningCount !== b.runningCount) {
          return b.runningCount - a.runningCount;
        }
        return (Date.parse(b.activityAt || b.updatedAt) || 0) - (Date.parse(a.activityAt || a.updatedAt) || 0);
      });
      groups.push(g);
    });

    // 项目排序：有待审批 > 有运行中 > 最近活跃项目在前
    groups.sort((a: ProjectWorkspaceGroup, b: ProjectWorkspaceGroup) => {
      if (a.pendingPermissionCount !== b.pendingPermissionCount) {
        return b.pendingPermissionCount - a.pendingPermissionCount;
      }
      if (a.runningCount !== b.runningCount) {
        return b.runningCount - a.runningCount;
      }
      if (a.latestActivityTs !== b.latestActivityTs) {
        return b.latestActivityTs - a.latestActivityTs;
      }
      return a.projectName.localeCompare(b.projectName);
    });
    return groups;
  }

  private buildSortedAgents(): Array<AgentSummary> {
    const list: Array<AgentSummary> = [];
    this.agentsMap.forEach((ag: AgentSummary) => {
      if (ag.archivedAt.length === 0 && !ag.background) {
        list.push(ag);
      }
    });
    // 按真实活跃优先级排序：待审批 > 运行中 > 最新活跃时间（不再被陈旧 closed 任务霸占顶部）
    list.sort((a: AgentSummary, b: AgentSummary) => {
      const pa = a.pendingPermissions.length > 0 ? 3 : (a.status === 'running' ? 2 : (a.status === 'closed' ? 0 : 1));
      const pb = b.pendingPermissions.length > 0 ? 3 : (b.status === 'running' ? 2 : (b.status === 'closed' ? 0 : 1));
      if (pa !== pb) {
        return pb - pa;
      }
      const ta = Date.parse(a.updatedAt || a.createdAt) || 0;
      const tb = Date.parse(b.updatedAt || b.createdAt) || 0;
      return tb - ta;
    });
    return list;
  }

  private handleSocketFailure(myGen: number, errorMsg: string): void {
    if (this.generation !== myGen) {
      return;
    }
    this.clearAllTimers();
    this.closeAllRaceAttempts();
    this.closeCurrentSocket();
    this.rejectAllPendingRpcs(errorMsg);

    if (this.manualDisconnect || this.authRejected) {
      return;
    }
    const now = Date.now();
    this.pendingPingSentAt = 0;
    this.helloSentAt = 0;
    this.activeLatencyMs = -1;
    const wasRelay = this.usingRelay;
    if (wasRelay) {
      this.lastRelayWsFailAt = now;
      this.relayLatencyMs = -2;
    } else {
      this.lastDirectWsFailAt = now;
      this.directLatencyMs = -2;
    }
    this.latencyUpdatedAt = now;
    this.emitLatencyChanged();

    // 自动模式下已建立连接意外断开 -> 若另一通道可用，0ms 立即快速切换（不等待重连退避）
    if (this.profile && this.profile.preferChannel === 'auto') {
      const netSnap = detectNetworkRoute();
      if (!wasRelay && this.hasRelayConfig(this.profile)) {
        hilog.info(DOMAIN, TAG, 'Active LAN dropped (%{public}s) -> immediate failover to Relay', errorMsg);
        this.startConnectionAttempt('relay');
        return;
      }
      if (
        wasRelay &&
        !shouldSkipLanOnNetwork(this.profile.lanEndpoint, netSnap) &&
        (now - this.lastDirectWsFailAt) >= CHANNEL_WS_FAIL_BACKOFF_MS
      ) {
        hilog.info(DOMAIN, TAG, 'Active Relay dropped (%{public}s) -> immediate failover race', errorMsg);
        this.startConnectionAttempt();
        return;
      }
    }

    this.updateState('error', wasRelay ? 'relay' : 'direct', this.connState.endpointLabel, '', '', errorMsg);
    this.scheduleReconnect();
  }

  private scheduleReconnect(): void {
    if (this.manualDisconnect || this.authRejected || !this.profile) {
      return;
    }
    this.clearReconnectTimer();
    const delayMs = Math.min(12000, 800 * Math.pow(2, Math.min(this.reconnectAttempt, 4)));
    this.reconnectAttempt += 1;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      if (this.manualDisconnect || !this.profile) {
        return;
      }
      this.startConnectionAttempt();
    }, delayMs);
  }

  private startHeartbeat(): void {
    this.clearHeartbeatTimer();
    this.heartbeatTickCount = 0;
    this.heartbeatTimer = setInterval(() => {
      if (this.connState.status === 'connected') {
        this.sendPingProbe(false);
        this.heartbeatTickCount += 1;
        // 自动优先模式下每 30 秒后台探测一次备用通道（纯蜂窝下会自动跳过内网探测，0 开销）
        if (this.profile && this.profile.preferChannel === 'auto' && this.heartbeatTickCount % 3 === 0 && !this.isProbingLatency) {
          this.probeInactiveChannels(this.profile);
        }
      }
    }, HEARTBEAT_INTERVAL_MS);
  }

  private sendPingProbe(force: boolean): void {
    if (this.connState.status !== 'connected' || (!this.ws && !this.lanTcpWs)) {
      return;
    }
    const now = Date.now();
    if (!force && this.pendingPingSentAt > 0 && (now - this.pendingPingSentAt) < 5000) {
      return;
    }
    try {
      this.pendingPingSentAt = now;
      this.sendRawJson('{"type":"ping"}');
    } catch (_e) {
      this.pendingPingSentAt = 0;
    }
  }

  private recordActiveLatency(rttMs: number): void {
    const safeRtt = Math.max(1, Math.round(rttMs));
    this.activeLatencyMs = safeRtt;
    if (this.usingRelay) {
      this.relayLatencyMs = safeRtt;
      this.lastRelayWsFailAt = 0;
    } else {
      this.directLatencyMs = safeRtt;
      this.lastDirectWsFailAt = 0;
    }
    this.latencyUpdatedAt = Date.now();
    this.emitLatencyChanged();
    this.maybeAutoSwitchToFasterChannel();
  }

  /**
   * 在「自动优先」模式下，根据已测得的双通道延迟自动切换到明显更低延迟的可用通道（带防抖与失败退避）
   */
  private maybeAutoSwitchToFasterChannel(): void {
    if (this.manualDisconnect || this.authRejected || !this.profile) {
      return;
    }
    if (this.profile.preferChannel !== 'auto' || this.connState.status !== 'connected') {
      return;
    }
    if (this.pendingRpcs.size > 0 || this.pendingFileReads.size > 0) {
      return;
    }
    const now = Date.now();
    if (this.lastAutoSwitchAt > 0 && (now - this.lastAutoSwitchAt) < AUTO_SWITCH_COOLDOWN_MS) {
      return;
    }

    if (this.usingRelay) {
      const netSnap = detectNetworkRoute();
      if (shouldSkipLanOnNetwork(this.profile.lanEndpoint, netSnap)) {
        return;
      }
      const hasLan = this.profile.lanEndpoint.trim().length > 0;
      const lanReady = hasLan && this.directLatencyMs > 0;
      const lanNotCoolingDown = (now - this.lastDirectWsFailAt) >= CHANNEL_WS_FAIL_BACKOFF_MS;
      const lanClearlyFaster = this.activeLatencyMs <= 0 ||
        (this.directLatencyMs + 15 < this.activeLatencyMs);
      if (lanReady && lanNotCoolingDown && lanClearlyFaster) {
        hilog.info(
          DOMAIN,
          TAG,
          'Auto-prefer switching Relay (%{public}dms) -> LAN (%{public}dms)',
          this.activeLatencyMs,
          this.directLatencyMs
        );
        this.lastAutoSwitchAt = now;
        // 切回局域网仍走 Happy Eyeballs 竞速，避免偶发局域网抖动卡死
        this.startConnectionAttempt();
      }
      return;
    }

    // 当前在局域网直连：仅当自建中继连续 2 次探测均显著更快（至少快 30ms 且低于当前 65%）才切至中继
    const hasRelay = this.hasRelayConfig(this.profile);
    const relayReady = hasRelay && this.relayLatencyMs > 0 && this.activeLatencyMs > 0;
    const relayNotCoolingDown = (now - this.lastRelayWsFailAt) >= CHANNEL_WS_FAIL_BACKOFF_MS;
    const relayClearlyFaster = (this.relayLatencyMs + 30 < this.activeLatencyMs) &&
      (this.relayLatencyMs < this.activeLatencyMs * 0.65);
    if (relayReady && relayNotCoolingDown && relayClearlyFaster) {
      this.lanSlowerStreak += 1;
      if (this.lanSlowerStreak >= 2) {
        hilog.info(
          DOMAIN,
          TAG,
          'Auto-prefer switching LAN (%{public}dms) -> Relay (%{public}dms)',
          this.activeLatencyMs,
          this.relayLatencyMs
        );
        this.lanSlowerStreak = 0;
        this.lastAutoSwitchAt = now;
        this.startConnectionAttempt('relay');
      }
    } else {
      this.lanSlowerStreak = 0;
    }
  }

  private probeInactiveChannels(profile: NativeHostProfile): void {
    const mySeq = ++this.probeSeq;
    const tasks: Array<Promise<void>> = [];
    const lanEndpoint = profile.lanEndpoint.trim();
    const relayEndpoint = profile.relayEndpoint.trim();
    const isConnected = this.connState.status === 'connected';
    const netSnap = detectNetworkRoute();
    const skipLan = shouldSkipLanOnNetwork(lanEndpoint, netSnap);

    const shouldProbeDirect = lanEndpoint.length > 0 && !skipLan && !(isConnected && !this.usingRelay);
    const shouldProbeRelay = this.hasRelayConfig(profile) && relayEndpoint.length > 0 && !(isConnected && this.usingRelay);

    if (lanEndpoint.length === 0) {
      this.directLatencyMs = -1;
    } else if (skipLan && !(isConnected && !this.usingRelay)) {
      this.directLatencyMs = -2;
    }
    if (!this.hasRelayConfig(profile) || relayEndpoint.length === 0) {
      this.relayLatencyMs = -1;
    }

    if (!shouldProbeDirect && !shouldProbeRelay) {
      this.isProbingLatency = false;
      this.latencyUpdatedAt = Date.now();
      this.emitLatencyChanged();
      return;
    }

    this.isProbingLatency = true;
    this.emitLatencyChanged();

    if (shouldProbeDirect) {
      // 局域网改用 750ms 超时的原生 TCP 探测（1 RTT，家中局域网 ~2~20ms 即可返回，不受代理干扰）
      tasks.push(
        LanTcpWebSocket.probeTcp(lanEndpoint, LAN_PROBE_TIMEOUT_MS).then((ms: number) => {
          if (this.probeSeq !== mySeq) {
            return;
          }
          if (!(this.connState.status === 'connected' && !this.usingRelay && this.activeLatencyMs > 0)) {
            this.directLatencyMs = ms;
            this.latencyUpdatedAt = Date.now();
            this.emitLatencyChanged();
          }
        })
      );
    }

    if (shouldProbeRelay) {
      tasks.push(
        this.probeHttpEndpoint(relayEndpoint, profile.relayUseTls, false, RELAY_PROBE_TIMEOUT_MS).then((ms: number) => {
          if (this.probeSeq !== mySeq) {
            return;
          }
          if (!(this.connState.status === 'connected' && this.usingRelay && this.activeLatencyMs > 0)) {
            this.relayLatencyMs = ms;
            this.latencyUpdatedAt = Date.now();
            this.emitLatencyChanged();
          }
        })
      );
    }

    Promise.all(tasks).then(() => {
      if (this.probeSeq !== mySeq) {
        return;
      }
      this.isProbingLatency = false;
      this.latencyUpdatedAt = Date.now();
      this.emitLatencyChanged();
      this.maybeAutoSwitchToFasterChannel();
    }).catch(() => {
      if (this.probeSeq !== mySeq) {
        return;
      }
      this.isProbingLatency = false;
      this.emitLatencyChanged();
    });
  }

  private async probeHttpEndpoint(
    endpoint: string,
    useTls: boolean,
    isLan: boolean,
    timeoutMs: number = RELAY_PROBE_TIMEOUT_MS
  ): Promise<number> {
    const scheme = useTls ? 'https' : 'http';
    const url = `${scheme}://${endpoint}/`;
    const req = http.createHttp();
    const startedAt = Date.now();
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        usingCache: false,
        usingProxy: isLan ? false : true,
        remoteValidation: useTls ? 'skip' : 'system'
      };
      const resp = await req.request(url, opts);
      const wallMs = Math.max(1, Date.now() - startedAt);
      const pt = resp.performanceTiming;
      if (pt) {
        const httpRtt = pt.firstReceiveTiming - pt.firstSendTiming;
        if (httpRtt > 0 && httpRtt <= wallMs + 50) {
          return Math.max(1, Math.round(httpRtt));
        }
        if (pt.tcpTiming > 0) {
          const base = pt.dnsTiming > 0 ? pt.dnsTiming : 0;
          const tcpRtt = pt.tcpTiming - base;
          if (tcpRtt > 0 && tcpRtt <= wallMs + 50) {
            return Math.max(1, Math.round(tcpRtt));
          }
        }
      }
      return wallMs;
    } catch (_e) {
      return -2;
    } finally {
      try {
        req.destroy();
      } catch (_ignore) {
        // ignore
      }
    }
  }

  private emitLatencyChanged(): void {
    const snapshot = this.getChannelLatency();
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onLatencyChanged) {
        l.onLatencyChanged(snapshot);
      }
    });
  }

  private closeAllRaceAttempts(): void {
    this.clearRaceRelayTimer();
    this.raceHasPendingRelayLaunch = false;
    const list = this.raceAttempts;
    this.raceAttempts = [];
    for (let i = 0; i < list.length; i++) {
      list[i].closeTransport();
    }
  }

  private closeCurrentSocket(): void {
    this.wsSendChain = Promise.resolve();
    if (this.noiseSession) {
      this.noiseSession.close();
      this.noiseSession = null;
    }
    if (this.lanTcpWs) {
      const lanTarget = this.lanTcpWs;
      this.lanTcpWs = null;
      try {
        lanTarget.close();
      } catch (_e) {
        // ignore
      }
    }
    if (this.ws) {
      const target = this.ws;
      this.ws = null;
      try {
        target.off('open');
        target.off('message');
        target.off('close');
        target.off('error');
        target.close().catch(() => {});
      } catch (_e) {
        // ignore
      }
    }
  }

  private rejectAllPendingRpcs(reason: string): void {
    const err = new Error(reason);
    this.pendingRpcs.forEach((waiter: PendingRpc) => {
      clearTimeout(waiter.timerId);
      waiter.reject(err);
    });
    this.pendingRpcs.clear();
    this.pendingFileReads.forEach((waiter: PendingFileRead) => {
      clearTimeout(waiter.timerId);
      waiter.reject(err);
    });
    this.pendingFileReads.clear();
    this.activeFileDownloads.clear();
    this.clearingAttentionIds.clear();
  }

  private clearHeartbeatTimer(): void {
    if (this.heartbeatTimer >= 0) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = -1;
    }
  }

  private clearReconnectTimer(): void {
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
  }

  private clearRaceRelayTimer(): void {
    if (this.raceRelayTimer >= 0) {
      clearTimeout(this.raceRelayTimer);
      this.raceRelayTimer = -1;
    }
  }

  private clearLivenessCheckTimer(): void {
    if (this.livenessCheckTimer >= 0) {
      clearTimeout(this.livenessCheckTimer);
      this.livenessCheckTimer = -1;
    }
  }

  private clearDirectoryEmitTimer(): void {
    if (this.directoryEmitTimer >= 0) {
      clearTimeout(this.directoryEmitTimer);
      this.directoryEmitTimer = -1;
    }
  }

  private clearBotRefreshTimer(): void {
    if (this.botRefreshTimer >= 0) {
      clearTimeout(this.botRefreshTimer);
      this.botRefreshTimer = -1;
    }
  }

  private clearAllTimers(): void {
    this.clearHeartbeatTimer();
    this.clearReconnectTimer();
    this.clearRaceRelayTimer();
    this.clearLivenessCheckTimer();
    this.clearDirectoryEmitTimer();
    this.clearBotRefreshTimer();
  }

  private scheduleDirectoryChanged(): void {
    if (this.directoryEmitTimer >= 0) {
      return;
    }
    this.directoryEmitTimer = setTimeout(() => {
      this.directoryEmitTimer = -1;
      this.emitAllDirectoryChanged();
    }, 45);
  }

  private updateState(
    status: NativeConnectionStatus,
    activeChannel: string,
    endpointLabel: string,
    serverId: string,
    serverVersion: string,
    errorMessage: string
  ): void {
    this.connState = {
      status: status,
      activeChannel: activeChannel,
      endpointLabel: endpointLabel,
      serverId: serverId,
      serverVersion: serverVersion,
      errorMessage: errorMessage
    };
    const snapshot = this.getConnectionState();
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onConnectionStateChanged) {
        l.onConnectionStateChanged(snapshot);
      }
    });
  }

  private emitAllDirectoryChanged(): void {
    this.emitWorkspacesChanged();
    this.emitAgentsChanged();
  }

  private emitWorkspacesChanged(list?: Array<WorkspaceSummary>): void {
    const data = list ? list : this.buildSortedWorkspaces();
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onWorkspacesChanged) {
        l.onWorkspacesChanged(data);
      }
    });
  }

  private emitAgentsChanged(list?: Array<AgentSummary>): void {
    const data = list ? list : this.buildSortedAgents();
    // 开发测试签名暂注释系统实况窗同步调用，仅保留应用内灵动岛：
    // this.syncDynamicIslandLiveViewFromAgents(data);
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onAgentsChanged) {
        l.onAgentsChanged(data);
      }
    });
  }

  public syncDynamicIslandLiveView(): void {
    // 开发测试签名暂注释系统实况窗同步调用：
    // this.syncDynamicIslandLiveViewFromAgents(this.buildSortedAgents());
  }

  private syncDynamicIslandLiveViewFromAgents(agents: Array<AgentSummary>): void {
    const activeItems: Array<IslandLiveSessionItem> = [];
    for (let i = 0; i < agents.length; i++) {
      const ag = agents[i];
      if (ag.archivedAt.length > 0 || ag.background) {
        continue;
      }
      const bucket = ag.deriveStateBucket();
      // 灵动岛与系统实况窗仅显示进行中会话（needs_input / running / waiting），已完成的不显示
      if (bucket !== 'needs_input' && bucket !== 'running' && bucket !== 'waiting') {
        continue;
      }
      activeItems.push({
        agentId: ag.id,
        title: this.getAgentSessionDisplayName(ag),
        subtitle: ag.getDisplayTitle(),
        bucket: bucket,
        provider: ag.provider,
        pendingPermissionsCount: ag.pendingPermissions.length
      });
    }
    activeItems.sort((a: IslandLiveSessionItem, b: IslandLiveSessionItem) => {
      return getStateBucketPriority(a.bucket) - getStateBucketPriority(b.bucket);
    });
    DynamicIslandLiveSync.syncActiveSessions(this.context, activeItems);
  }

  private emitArchivedWorkspacesChanged(): void {
    const data = this.getCachedArchivedWorkspaces();
    const hasMore = this.archivedWorkspacesHasMore;
    const supported = this.archivedWorkspacesSupported;
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onArchivedWorkspacesChanged) {
        l.onArchivedWorkspacesChanged(data, hasMore, supported);
      }
    });
  }

  private emitBotsChanged(): void {
    const data = this.getCachedBots();
    const available = this.botsPluginAvailable;
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onBotsChanged) {
        l.onBotsChanged(data, available);
      }
    });
  }

  private emitAgyAccountsChanged(): void {
    const data = this.getCachedAgyAccounts();
    const available = this.agyAccountsPluginAvailable;
    this.listeners.forEach((l: PaseoClientListener) => {
      if (l.onAgyAccountsChanged) {
        l.onAgyAccountsChanged(data, available);
      }
    });
  }
}
