import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { decodeBase64, utf8Decode } from '../crypto/NoiseCrypto';
import { extractShortChineseSessionTitle, isGenericWorkspaceName } from '../service/SessionTitleExtractor';

const DOMAIN = 0x0000;
const TAG = 'PaseoModels';

export const BUILTIN_SERVER_ID = 'srv_dYbiDEut--6v';
export const BUILTIN_DAEMON_PASSWORD = '462030';
export const BUILTIN_DAEMON_PUBLIC_KEY_B64 = 'p9JyM7OfNIOpPntDwaO+Yi1HPjQTJYB2erV6Q86fh1k=';
export const BUILTIN_RELAY_ENDPOINT = 'relay.lingbuilder.com:443';
export const BUILTIN_LAN_ENDPOINT = '192.168.3.14:6767';

const NATIVE_STORE_NAME = 'paseo_native_profiles_v1';
const KEY_PROFILES = 'profiles_json';
const KEY_ACTIVE_ID = 'active_profile_id';
const KEY_PINNED_AGENTS = 'pinned_agent_ids_json';
const KEY_ALWAYS_EXPAND_REASONING = 'always_expand_reasoning';
const KEY_QUICK_BOOKMARKS = 'quick_bookmarks_json';
const KEY_DEFAULT_AGENT_PREFS = 'default_agent_prefs_json';
const KEY_DYNAMIC_ISLAND_ENABLED = 'dynamic_island_enabled';
const KEY_FLOATING_ORB_ENABLED = 'floating_orb_enabled';
const KEY_FLOATING_ORB_POS = 'floating_orb_pos_json';

export const APP_STORAGE_ALWAYS_EXPAND_REASONING = 'paseo_always_expand_reasoning';
export const APP_STORAGE_QUICK_BOOKMARKS_JSON = 'paseo_quick_bookmarks_json';
export const APP_STORAGE_DEFAULT_AGENT_PREFS_JSON = 'paseo_default_agent_prefs_json';
export const APP_STORAGE_DYNAMIC_ISLAND_ENABLED = 'paseo_dynamic_island_enabled';
export const APP_STORAGE_FLOATING_ORB_ENABLED = 'paseo_floating_orb_enabled';
export const APP_STORAGE_FLOATING_ORB_POS_JSON = 'paseo_floating_orb_pos_json';
export const APP_STORAGE_FLOATING_ORB_RESET_SEQ = 'paseo_floating_orb_reset_seq';
export const APP_STORAGE_ISLAND_INSET_TOP = 'paseo_island_inset_top';
export const APP_STORAGE_OPEN_ISLAND_SEQ = 'paseo_open_island_seq';
export const APP_STORAGE_CURRENT_VIEWING_AGENT_ID = 'paseo_current_viewing_agent_id';

export const PERSONAL_ASSISTANTS_PLUGIN_ID = 'personal-assistants';
export const AGY_ACCOUNTS_PLUGIN_ID = 'agy-accounts';
export const AGY_DEFAULT_REFRESH_INTERVAL_MINUTES = 30;
export const BOT_METADATA_KEY = 'personal-assistants.bot-id';
export const DELEGATION_BOT_KEY = 'personal-assistants.delegated-bot-id';
export const DELEGATION_SELECTION_KEY = 'personal-assistants.delegation-selection';
export const TEAM_METADATA_KEY = 'personal-assistants.team';
export const BOT_DELEGATION_ATTACHMENT_TYPE = 'bot-delegation';
export const BOT_DELEGATION_LABEL_PREFIX = 'Paseo Bots delegation target:';
export const DEFAULT_BOT_COLOR = '#83CBAC';

export type TransportChannel = 'auto' | 'direct' | 'relay';
export type SessionIsolationMode = 'directory' | 'worktree' | 'managed_directory';
export type SessionStateBucket = 'needs_input' | 'failed' | 'running' | 'waiting' | 'attention' | 'done';
export type FloatingOrbEdge = 'left' | 'right';

export const DEFAULT_FLOATING_ORB_EDGE: FloatingOrbEdge = 'right';
export const DEFAULT_FLOATING_ORB_Y_RATIO: number = 0.68;

interface RawFloatingOrbPosJson {
  side?: string;
  yRatio?: number;
}

export class FloatingOrbPosition {
  side: FloatingOrbEdge = DEFAULT_FLOATING_ORB_EDGE;
  yRatio: number = DEFAULT_FLOATING_ORB_Y_RATIO;

  constructor(side: FloatingOrbEdge = DEFAULT_FLOATING_ORB_EDGE, yRatio: number = DEFAULT_FLOATING_ORB_Y_RATIO) {
    this.side = side === 'left' ? 'left' : 'right';
    this.yRatio = Math.max(0, Math.min(1, Number.isFinite(yRatio) ? yRatio : DEFAULT_FLOATING_ORB_Y_RATIO));
  }

  public toJson(): string {
    const payload: RawFloatingOrbPosJson = {
      side: this.side,
      yRatio: Math.round(this.yRatio * 1000) / 1000
    };
    return JSON.stringify(payload);
  }
}

export function normalizeStateBucket(raw: string): SessionStateBucket {
  if (raw === 'needs_input') {
    return 'needs_input';
  }
  if (raw === 'failed') {
    return 'failed';
  }
  if (raw === 'running') {
    return 'running';
  }
  if (raw === 'waiting') {
    return 'waiting';
  }
  if (raw === 'attention') {
    return 'attention';
  }
  return 'done';
}

export function getStateBucketPriority(bucket: SessionStateBucket): number {
  switch (bucket) {
    case 'needs_input':
      return 0;
    case 'failed':
      return 1;
    case 'running':
      return 2;
    case 'waiting':
      return 3;
    case 'attention':
      return 4;
    default:
      return 5;
  }
}

export class NativeHostProfile {
  id: string = '';
  name: string = '';
  serverId: string = '';
  lanEndpoint: string = '';
  lanUseTls: boolean = false;
  relayEndpoint: string = '';
  relayUseTls: boolean = true;
  daemonPublicKeyB64: string = '';
  password: string = '';
  preferChannel: TransportChannel = 'auto';

  constructor(
    id: string,
    name: string,
    serverId: string,
    lanEndpoint: string,
    lanUseTls: boolean,
    relayEndpoint: string,
    relayUseTls: boolean,
    daemonPublicKeyB64: string,
    password: string,
    preferChannel: TransportChannel = 'auto'
  ) {
    this.id = id;
    this.name = name;
    this.serverId = serverId;
    this.lanEndpoint = lanEndpoint;
    this.lanUseTls = lanUseTls;
    this.relayEndpoint = relayEndpoint;
    this.relayUseTls = relayUseTls;
    this.daemonPublicKeyB64 = daemonPublicKeyB64;
    this.password = password;
    this.preferChannel = preferChannel;
  }

  public clone(): NativeHostProfile {
    return new NativeHostProfile(
      this.id,
      this.name,
      this.serverId,
      this.lanEndpoint,
      this.lanUseTls,
      this.relayEndpoint,
      this.relayUseTls,
      this.daemonPublicKeyB64,
      this.password,
      this.preferChannel
    );
  }
}

interface RawProfileJson {
  id?: string;
  name?: string;
  serverId?: string;
  lanEndpoint?: string;
  lanUseTls?: boolean;
  relayEndpoint?: string;
  relayUseTls?: boolean;
  daemonPublicKeyB64?: string;
  password?: string;
  preferChannel?: string;
}

export class PermissionActionOption {
  id: string = '';
  label: string = '';
  behavior: string = 'allow';
  variant: string = 'primary';

  constructor(id: string, label: string, behavior: string, variant: string = 'primary') {
    this.id = id;
    this.label = label;
    this.behavior = behavior;
    this.variant = variant;
  }
}

export class PermissionRequestItem {
  id: string = '';
  agentId: string = '';
  provider: string = '';
  name: string = '';
  kind: string = 'tool';
  title: string = '';
  description: string = '';
  preview: string = '';
  actions: Array<PermissionActionOption> = [];

  constructor(
    id: string,
    agentId: string,
    provider: string,
    name: string,
    kind: string,
    title: string,
    description: string,
    preview: string,
    actions: Array<PermissionActionOption>
  ) {
    this.id = id;
    this.agentId = agentId;
    this.provider = provider;
    this.name = name;
    this.kind = kind;
    this.title = title;
    this.description = description;
    this.preview = preview;
    this.actions = actions;
  }
}

export class AgentModeItem {
  id: string = '';
  label: string = '';
  description: string = '';
  colorTier: string = '';

  constructor(id: string, label: string, description: string = '', colorTier: string = '') {
    this.id = id;
    this.label = label;
    this.description = description;
    this.colorTier = colorTier;
  }

  public getFriendlyLabel(): string {
    const low = this.id.toLowerCase();
    if (low === 'default') {
      return '需要审批';
    }
    if (low === 'bypasspermissions' || low === 'full-access' || low === 'yolo') {
      return '完全访问';
    }
    if (low === 'acceptedits' || low === 'accept-edits') {
      return '自动编辑';
    }
    if (low === 'auto' || low === 'auto-review') {
      return '自动模式';
    }
    if (low === 'plan') {
      return '计划模式';
    }
    if (low === 'dontask') {
      return '静默拒绝';
    }
    return this.label.length > 0 ? this.label : this.id;
  }
}

export class ThinkingOptionItem {
  id: string = '';
  label: string = '';
  description: string = '';
  isDefault: boolean = false;

  constructor(id: string, label: string = '', description: string = '', isDefault: boolean = false) {
    this.id = id;
    this.label = label.length > 0 ? label : id;
    this.description = description;
    this.isDefault = isDefault;
  }

  public getFriendlyLabel(): string {
    const raw = (this.label.length > 0 ? this.label : this.id).trim();
    const compact = raw.replace(/[\s_-]+/g, '').toLowerCase();
    const compactId = this.id.trim().replace(/[\s_-]+/g, '').toLowerCase();
    if (compactId === 'off' || compactId === 'none' || compactId === 'disabled' || compact === 'off' || compact === 'none') {
      return '关闭';
    }
    if (compactId === 'minimal' || compact === 'minimal') {
      return '极低';
    }
    if (compactId === 'low' || compact === 'low') {
      return '低';
    }
    if (compactId === 'medium' || compactId === 'med' || compact === 'medium') {
      return '中';
    }
    if (compactId === 'high' || compact === 'high') {
      return '高';
    }
    if (compactId === 'xhigh' || compactId === 'extrahigh' || compact === 'xhigh' || compact === 'extrahigh') {
      return '极高';
    }
    if (compactId === 'max' || compact === 'max') {
      return '最大';
    }
    if (compactId === 'adaptive' || compact === 'adaptive') {
      return '自适应';
    }
    if (compactId === 'auto' || compact === 'auto') {
      return '自动';
    }
    if (compactId === 'default' || compact === 'default') {
      return '默认';
    }
    if (raw.length > 0) {
      return raw.charAt(0).toUpperCase() + raw.slice(1);
    }
    return this.id;
  }

  public isDisabledOption(): boolean {
    const compactId = this.id.trim().replace(/[\s_-]+/g, '').toLowerCase();
    return compactId === 'off' || compactId === 'none' || compactId === 'disabled';
  }

  public clone(): ThinkingOptionItem {
    return new ThinkingOptionItem(this.id, this.label, this.description, this.isDefault);
  }
}

export function formatThinkingOptionIdLabel(optionId: string): string {
  if (optionId.trim().length === 0) {
    return '默认';
  }
  const tmp = new ThinkingOptionItem(optionId, optionId);
  return tmp.getFriendlyLabel();
}

export function getStandardThinkingPresets(): Array<ThinkingOptionItem> {
  return [
    new ThinkingOptionItem('off', 'Off'),
    new ThinkingOptionItem('low', 'Low'),
    new ThinkingOptionItem('medium', 'Medium'),
    new ThinkingOptionItem('high', 'High'),
    new ThinkingOptionItem('xhigh', 'Extra High'),
    new ThinkingOptionItem('max', 'Max')
  ];
}

function normalizeThinkingFamily(id: string): string {
  const c = id.trim().replace(/[\s_-]+/g, '').toLowerCase();
  if (c === 'off' || c === 'none' || c === 'disabled') {
    return 'off';
  }
  if (c === 'minimal') {
    return 'minimal';
  }
  if (c === 'low') {
    return 'low';
  }
  if (c === 'medium' || c === 'med') {
    return 'medium';
  }
  if (c === 'high') {
    return 'high';
  }
  if (c === 'xhigh' || c === 'extrahigh') {
    return 'xhigh';
  }
  if (c === 'max') {
    return 'max';
  }
  return c;
}

export function matchThinkingOptionForModel(
  model: ProviderModelInfo | null,
  preferredId: string
): string {
  if (!model || model.thinkingOptions.length === 0) {
    return '';
  }
  const trimmed = preferredId.trim();
  if (trimmed.length === 0) {
    return model.getDefaultThinkingId();
  }
  for (let i = 0; i < model.thinkingOptions.length; i++) {
    if (model.thinkingOptions[i].id === trimmed) {
      return model.thinkingOptions[i].id;
    }
  }
  const wantFam = normalizeThinkingFamily(trimmed);
  for (let i = 0; i < model.thinkingOptions.length; i++) {
    if (normalizeThinkingFamily(model.thinkingOptions[i].id) === wantFam) {
      return model.thinkingOptions[i].id;
    }
  }
  // 跨模型降级匹配：xhigh <-> max，minimal <-> low
  if (wantFam === 'xhigh' || wantFam === 'max') {
    const alt = wantFam === 'xhigh' ? 'max' : 'xhigh';
    for (let i = 0; i < model.thinkingOptions.length; i++) {
      if (normalizeThinkingFamily(model.thinkingOptions[i].id) === alt) {
        return model.thinkingOptions[i].id;
      }
    }
  } else if (wantFam === 'minimal') {
    for (let i = 0; i < model.thinkingOptions.length; i++) {
      if (normalizeThinkingFamily(model.thinkingOptions[i].id) === 'low') {
        return model.thinkingOptions[i].id;
      }
    }
  }
  return model.getDefaultThinkingId();
}

export class AgentOptionChoiceItem {
  value: string = '';
  label: string = '';
  description: string = '';
  isDefault: boolean = false;

  constructor(value: string, label: string = '', description: string = '', isDefault: boolean = false) {
    this.value = value;
    this.label = label.length > 0 ? label : value;
    this.description = description;
    this.isDefault = isDefault;
  }

  public clone(): AgentOptionChoiceItem {
    return new AgentOptionChoiceItem(this.value, this.label, this.description, this.isDefault);
  }
}

export class AgentOptionControlItem {
  key: string = '';
  type: string = 'toggle'; // 'toggle' | 'select'
  label: string = '';
  description: string = '';
  tooltip: string = '';
  icon: string = '';
  defaultBool: boolean = false;
  defaultStr: string = '';
  boolValue: boolean = false;
  strValue: string = '';
  hasExplicitValue: boolean = false;
  choices: Array<AgentOptionChoiceItem> = [];

  constructor(
    key: string,
    type: string,
    label: string,
    description: string = '',
    tooltip: string = '',
    icon: string = ''
  ) {
    this.key = key;
    this.type = type === 'select' ? 'select' : 'toggle';
    this.label = label.length > 0 ? label : key;
    this.description = description;
    this.tooltip = tooltip;
    this.icon = icon;
  }

  public isToggle(): boolean {
    return this.type === 'toggle';
  }

  public isSelect(): boolean {
    return this.type === 'select';
  }

  public isAutoAccept(): boolean {
    return this.key === 'auto_accept';
  }

  public getEffectiveBool(): boolean {
    return this.hasExplicitValue ? this.boolValue : this.defaultBool;
  }

  public getEffectiveStr(): string {
    if (this.hasExplicitValue && this.strValue.length > 0) {
      return this.strValue;
    }
    if (this.defaultStr.length > 0) {
      return this.defaultStr;
    }
    return this.choices.length > 0 ? this.choices[0].value : '';
  }

  public getSelectedChoiceLabel(): string {
    const val = this.getEffectiveStr();
    for (let i = 0; i < this.choices.length; i++) {
      if (this.choices[i].value === val) {
        return this.choices[i].label;
      }
    }
    return val;
  }

  public getFriendlyLabel(): string {
    if (this.key === 'auto_accept') {
      return '自动批准权限';
    }
    if (this.key === 'fast_mode') {
      return '快速模式';
    }
    if (this.key === 'plan_mode') {
      return '计划模式';
    }
    if (this.key === 'speed') {
      return '速度';
    }
    return this.label.length > 0 ? this.label : this.key;
  }

  public getFriendlySubtitle(): string {
    if (this.key === 'auto_accept') {
      return this.tooltip.length > 0 ? this.tooltip : 'Auto accept permission prompts';
    }
    if (this.description.length > 0) {
      return this.description;
    }
    if (this.tooltip.length > 0) {
      return this.tooltip;
    }
    return '';
  }

  public getShortChipLabel(): string {
    if (this.key === 'auto_accept') {
      return this.getEffectiveBool() ? '自动批准: 开' : '自动批准';
    }
    if (this.isToggle()) {
      return this.getEffectiveBool() ? `${this.getFriendlyLabel()}: 开` : this.getFriendlyLabel();
    }
    const selLabel = this.getSelectedChoiceLabel();
    return selLabel.length > 0 ? `${this.getFriendlyLabel()}: ${selLabel}` : this.getFriendlyLabel();
  }

  public isActiveHighlight(): boolean {
    if (this.isToggle()) {
      return this.getEffectiveBool();
    }
    const cur = this.getEffectiveStr();
    if (cur.length === 0) {
      return false;
    }
    return this.defaultStr.length > 0 ? cur !== this.defaultStr : true;
  }

  public clone(): AgentOptionControlItem {
    const copy = new AgentOptionControlItem(
      this.key,
      this.type,
      this.label,
      this.description,
      this.tooltip,
      this.icon
    );
    copy.defaultBool = this.defaultBool;
    copy.defaultStr = this.defaultStr;
    copy.boolValue = this.boolValue;
    copy.strValue = this.strValue;
    copy.hasExplicitValue = this.hasExplicitValue;
    for (let i = 0; i < this.choices.length; i++) {
      copy.choices.push(this.choices[i].clone());
    }
    return copy;
  }
}

export class DraftOptionEntry {
  key: string = '';
  valueType: string = 'boolean'; // 'boolean' | 'string'
  boolValue: boolean = false;
  strValue: string = '';

  constructor(key: string, valueType: string, boolValue: boolean = false, strValue: string = '') {
    this.key = key;
    this.valueType = valueType === 'string' ? 'string' : 'boolean';
    this.boolValue = boolValue;
    this.strValue = strValue;
  }

  public clone(): DraftOptionEntry {
    return new DraftOptionEntry(this.key, this.valueType, this.boolValue, this.strValue);
  }
}

export class ProviderModelInfo {
  id: string = '';
  label: string = '';
  isDefault: boolean = false;
  aliases: Array<string> = [];
  thinkingOptions: Array<ThinkingOptionItem> = [];
  defaultThinkingOptionId: string = '';

  constructor(
    id: string,
    label: string,
    isDefault: boolean = false,
    aliases: Array<string> = [],
    thinkingOptions: Array<ThinkingOptionItem> = [],
    defaultThinkingOptionId: string = ''
  ) {
    this.id = id;
    this.label = label.length > 0 ? label : id;
    this.isDefault = isDefault;
    this.aliases = aliases.slice();
    for (let i = 0; i < thinkingOptions.length; i++) {
      this.thinkingOptions.push(thinkingOptions[i].clone());
    }
    this.defaultThinkingOptionId = defaultThinkingOptionId;
    if (this.defaultThinkingOptionId.length === 0) {
      for (let i = 0; i < this.thinkingOptions.length; i++) {
        if (this.thinkingOptions[i].isDefault) {
          this.defaultThinkingOptionId = this.thinkingOptions[i].id;
          break;
        }
      }
    }
  }

  public matchesModelId(targetId: string): boolean {
    const trimmed = targetId.trim();
    if (trimmed.length === 0) {
      return false;
    }
    if (this.id === trimmed) {
      return true;
    }
    for (let i = 0; i < this.aliases.length; i++) {
      if (this.aliases[i] === trimmed) {
        return true;
      }
    }
    return false;
  }

  public getDefaultThinkingId(): string {
    if (this.defaultThinkingOptionId.length > 0) {
      return this.defaultThinkingOptionId;
    }
    for (let i = 0; i < this.thinkingOptions.length; i++) {
      if (this.thinkingOptions[i].isDefault) {
        return this.thinkingOptions[i].id;
      }
    }
    return this.thinkingOptions.length > 0 ? this.thinkingOptions[0].id : '';
  }
}

export class ProviderSnapshotItem {
  provider: string = '';
  label: string = '';
  status: string = 'ready';
  enabled: boolean = true;
  defaultModeId: string = '';
  models: Array<ProviderModelInfo> = [];
  modes: Array<AgentModeItem> = [];

  constructor(provider: string, label: string, status: string, enabled: boolean, defaultModeId: string = '') {
    this.provider = provider;
    this.label = label.length > 0 ? label : provider;
    this.status = status;
    this.enabled = enabled;
    this.defaultModeId = defaultModeId;
  }

  public findModel(modelId: string): ProviderModelInfo | null {
    const trimmed = modelId.trim();
    if (trimmed.length > 0) {
      for (let i = 0; i < this.models.length; i++) {
        if (this.models[i].id === trimmed) {
          return this.models[i];
        }
      }
      for (let i = 0; i < this.models.length; i++) {
        if (this.models[i].matchesModelId(trimmed)) {
          return this.models[i];
        }
      }
      return null;
    }
    for (let i = 0; i < this.models.length; i++) {
      if (this.models[i].isDefault) {
        return this.models[i];
      }
    }
    return this.models.length > 0 ? this.models[0] : null;
  }
}

export class AgentSlashCommandItem {
  name: string = '';
  description: string = '';
  argumentHint: string = '';
  kind: string = 'command'; // 'command' | 'skill'

  constructor(name: string, description: string = '', argumentHint: string = '', kind: string = 'command') {
    this.name = name;
    this.description = description;
    this.argumentHint = argumentHint;
    this.kind = kind === 'skill' ? 'skill' : 'command';
  }

  public isSkill(): boolean {
    return this.kind === 'skill';
  }
}

export class WorkspaceFileSuggestion {
  path: string = '';
  kind: string = 'file'; // 'file' | 'directory'

  constructor(path: string, kind: string = 'file') {
    this.path = path;
    this.kind = kind === 'directory' ? 'directory' : 'file';
  }

  public isDirectory(): boolean {
    return this.kind === 'directory';
  }

  public getBaseName(): string {
    const normalized = this.path.replace(/\\/g, '/').replace(/\/+$/, '');
    const idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  public getParentDir(): string {
    const normalized = this.path.replace(/\\/g, '/').replace(/\/+$/, '');
    const idx = normalized.lastIndexOf('/');
    return idx > 0 ? normalized.substring(0, idx) : '';
  }
}

export class UploadedFileRecord {
  id: string = '';
  fileName: string = '';
  mimeType: string = '';
  size: number = 0;
  path: string = '';
  isImage: boolean = false;

  constructor(id: string, fileName: string, mimeType: string, size: number, path: string, isImage: boolean) {
    this.id = id;
    this.fileName = fileName;
    this.mimeType = mimeType;
    this.size = size;
    this.path = path;
    this.isImage = isImage;
  }
}

export class BotDelegationTarget {
  id: string = '';
  identifier: string = '';
  title: string = '';
  botName: string = '';
  subtitle: string = '';
  url: string = '';
  text: string = '';
  resourceType: string = BOT_DELEGATION_ATTACHMENT_TYPE;
  color: string = DEFAULT_BOT_COLOR;

  constructor(
    id: string,
    title: string,
    subtitle: string,
    url: string,
    text: string,
    identifier: string = '',
    resourceType: string = BOT_DELEGATION_ATTACHMENT_TYPE,
    color: string = DEFAULT_BOT_COLOR
  ) {
    this.id = id;
    this.identifier = identifier;
    this.title = title;
    this.botName = title.startsWith('@') ? title.substring(1).trim() : title.trim();
    this.subtitle = subtitle;
    this.url = url;
    this.text = text;
    this.resourceType = resourceType.length > 0 ? resourceType : BOT_DELEGATION_ATTACHMENT_TYPE;
    this.color = /^#[0-9A-Fa-f]{6}$/.test(color) ? color : DEFAULT_BOT_COLOR;
  }

  public getBadgeLetter(): string {
    const src = this.botName.length > 0 ? this.botName : this.title;
    return src.length > 0 ? src.substring(0, 1).toUpperCase() : 'B';
  }
}

export class BotSummary {
  id: string = '';
  name: string = '';
  role: string = '';
  delegationNote: string = '';
  color: string = DEFAULT_BOT_COLOR;
  portrait: string = 'bean';
  primary: boolean = false;
  agentId: string = '';
  hostId: string = '';
  hostLabel: string = '';
  running: boolean = false;
  waiting: boolean = false;
  offline: boolean = false;
  unreadId: string = '';
  unreadFailed: boolean = false;
  unreadPermission: boolean = false;
  unreadAgentId: string = '';
  archivedAt: string = '';
  isTeam: boolean = false;
  memberIds: Array<string> = [];
  memberNames: Array<string> = [];

  public isArchived(): boolean {
    return this.archivedAt.trim().length > 0;
  }

  public hasUnread(): boolean {
    return this.unreadId.trim().length > 0;
  }

  public getBadgeLetter(): string {
    const trimmed = this.name.trim();
    if (trimmed.length === 0) {
      return this.isTeam ? 'T' : 'B';
    }
    return trimmed.substring(0, 1).toUpperCase();
  }

  public getAccentColor(): string {
    return /^#[0-9A-Fa-f]{6}$/.test(this.color) ? this.color : DEFAULT_BOT_COLOR;
  }

  public getRolePreview(): string {
    if (this.isTeam) {
      if (this.memberNames.length > 0) {
        return `团队 · ${this.memberNames.join('、')}`;
      }
      return this.memberIds.length > 0 ? `团队 · ${this.memberIds.length} 位成员` : 'Bot 团队';
    }
    if (this.delegationNote.trim().length > 0) {
      return this.delegationNote.trim();
    }
    const cleanRole = this.role.replace(/\s+/g, ' ').trim();
    if (cleanRole.length > 0) {
      return cleanRole;
    }
    return this.primary ? '主个人助手' : '个人助手 Bot';
  }

  public deriveStateBucket(linkedAgent: AgentSummary | null): SessionStateBucket {
    const agentNeedsPermission = linkedAgent !== null &&
      (linkedAgent.pendingPermissions.length > 0 || linkedAgent.attentionReason === 'permission');
    if (!this.offline && (this.waiting || this.unreadPermission || agentNeedsPermission)) {
      return 'needs_input';
    }
    const agentFailed = linkedAgent !== null &&
      !linkedAgent.background &&
      linkedAgent.requiresAttention &&
      linkedAgent.attentionReason === 'error';
    if (this.unreadFailed || agentFailed) {
      return 'failed';
    }
    const agentRunning = linkedAgent !== null &&
      (linkedAgent.status === 'running' || linkedAgent.status === 'initializing' || linkedAgent.waitingOn > 0);
    if (!this.offline && (this.running || agentRunning)) {
      return 'running';
    }
    const agentAttention = linkedAgent !== null &&
      !linkedAgent.background &&
      linkedAgent.requiresAttention &&
      linkedAgent.status !== 'closed';
    if (this.hasUnread() || agentAttention) {
      return 'attention';
    }
    return 'done';
  }

  public getRenderKey(linkedAgent: AgentSummary | null): string {
    const bucket = this.deriveStateBucket(linkedAgent);
    return `${this.isTeam ? 'team' : 'bot'}_${this.hostId}_${this.id}_${this.name}_${this.color}_${this.agentId}_${bucket}_${this.offline}_${this.unreadId}_${this.memberIds.length}`;
  }

  public clone(): BotSummary {
    const c = new BotSummary();
    c.id = this.id;
    c.name = this.name;
    c.role = this.role;
    c.delegationNote = this.delegationNote;
    c.color = this.color;
    c.portrait = this.portrait;
    c.primary = this.primary;
    c.agentId = this.agentId;
    c.hostId = this.hostId;
    c.hostLabel = this.hostLabel;
    c.running = this.running;
    c.waiting = this.waiting;
    c.offline = this.offline;
    c.unreadId = this.unreadId;
    c.unreadFailed = this.unreadFailed;
    c.unreadPermission = this.unreadPermission;
    c.unreadAgentId = this.unreadAgentId;
    c.archivedAt = this.archivedAt;
    c.isTeam = this.isTeam;
    c.memberIds = this.memberIds.slice();
    c.memberNames = this.memberNames.slice();
    return c;
  }
}

export class PendingComposerAttachment {
  id: string = '';
  uri: string = '';
  fileName: string = '';
  mimeType: string = '';
  size: number = 0;
  isImage: boolean = false;
  bytes: Uint8Array = new Uint8Array(0);
  base64Data: string = '';
  kind: string = 'file'; // 'file' | 'chat_history' | 'bot_delegation'
  contextTitle: string = '';
  contextText: string = '';
  contextItemCount: number = 0;
  botId: string = '';
  botName: string = '';
  botSubtitle: string = '';
  externalUrl: string = '';
  resourceType: string = '';
  botColor: string = DEFAULT_BOT_COLOR;

  constructor(
    id: string,
    uri: string,
    fileName: string,
    mimeType: string,
    size: number,
    isImage: boolean,
    bytes: Uint8Array,
    base64Data: string = '',
    kind: string = 'file',
    contextTitle: string = '',
    contextText: string = '',
    contextItemCount: number = 0,
    botId: string = '',
    botName: string = '',
    botSubtitle: string = '',
    externalUrl: string = '',
    resourceType: string = '',
    botColor: string = DEFAULT_BOT_COLOR
  ) {
    this.id = id;
    this.uri = uri;
    this.fileName = fileName;
    this.mimeType = mimeType;
    this.size = size;
    this.isImage = isImage;
    this.bytes = bytes;
    this.base64Data = base64Data;
    this.kind = kind;
    this.contextTitle = contextTitle;
    this.contextText = contextText;
    this.contextItemCount = contextItemCount;
    this.botId = botId;
    this.botName = botName;
    this.botSubtitle = botSubtitle;
    this.externalUrl = externalUrl;
    this.resourceType = resourceType;
    this.botColor = botColor;
  }

  public static createForkContext(
    id: string,
    title: string,
    text: string,
    itemCount: number
  ): PendingComposerAttachment {
    const displayName = title.trim().length > 0 ? title.trim() : '会话分叉上下文';
    return new PendingComposerAttachment(
      id,
      '',
      displayName,
      'text/plain',
      text.length,
      false,
      new Uint8Array(0),
      '',
      'chat_history',
      title.trim(),
      text,
      itemCount
    );
  }

  public static createBotDelegation(target: BotDelegationTarget): PendingComposerAttachment {
    const displayTitle = target.title.trim().length > 0 ? target.title.trim() : `@${target.botName}`;
    const text = target.text.trim().length > 0
      ? target.text.trim()
      : `${BOT_DELEGATION_LABEL_PREFIX} @${target.botName}.bot`;
    const url = target.url.trim().length > 0 ? target.url.trim() : `paseo-bot:${target.id}`;
    return new PendingComposerAttachment(
      `bot_del_${target.id}`,
      '',
      displayTitle,
      'text/plain',
      text.length,
      false,
      new Uint8Array(0),
      '',
      'bot_delegation',
      displayTitle,
      text,
      0,
      target.id,
      target.botName,
      target.subtitle,
      url,
      target.resourceType.length > 0 ? target.resourceType : BOT_DELEGATION_ATTACHMENT_TYPE,
      target.color
    );
  }

  public isForkContext(): boolean {
    return this.kind === 'chat_history';
  }

  public isBotDelegation(): boolean {
    return this.kind === 'bot_delegation';
  }

  public getSizeLabel(): string {
    if (this.kind === 'bot_delegation') {
      return this.botSubtitle.trim().length > 0 ? this.botSubtitle.trim() : 'Bot 委派目标';
    }
    if (this.kind === 'chat_history') {
      return this.contextItemCount > 0 ? `${this.contextItemCount} 条上下文` : '分叉上下文';
    }
    if (this.size < 1024) {
      return `${this.size} B`;
    }
    if (this.size < 1024 * 1024) {
      return `${Math.round(this.size / 102.4) / 10} KB`;
    }
    return `${Math.round(this.size / (1024 * 102.4)) / 10} MB`;
  }
}

export class PlanStepItem {
  id: string = '';
  text: string = '';
  status: string = 'pending'; // 'pending' | 'in_progress' | 'completed'
  activeForm: string = '';

  constructor(id: string, text: string, status: string = 'pending', activeForm: string = '') {
    this.id = id;
    this.text = text;
    this.status = status === 'completed' ? 'completed' : (status === 'in_progress' ? 'in_progress' : 'pending');
    this.activeForm = activeForm;
  }

  public isCompleted(): boolean {
    return this.status === 'completed';
  }

  public isInProgress(): boolean {
    return this.status === 'in_progress';
  }

  public getDisplayText(): string {
    if (this.isInProgress() && this.activeForm.trim().length > 0) {
      return this.activeForm.trim();
    }
    return this.text;
  }
}

export class AgentUsageSnapshot {
  inputTokens: number = 0;
  cachedInputTokens: number = 0;
  outputTokens: number = 0;
  contextWindowUsedTokens: number = 0;
  contextWindowMaxTokens: number = 0;
  totalCostUsd: number = 0;

  public hasData(): boolean {
    return this.inputTokens > 0 ||
      this.cachedInputTokens > 0 ||
      this.outputTokens > 0 ||
      this.contextWindowUsedTokens > 0 ||
      this.contextWindowMaxTokens > 0;
  }

  public getContextPercent(): number {
    if (this.contextWindowMaxTokens <= 0) {
      return -1;
    }
    const used = this.contextWindowUsedTokens > 0
      ? this.contextWindowUsedTokens
      : (this.inputTokens + this.cachedInputTokens);
    if (used <= 0) {
      return 0;
    }
    return Math.min(100, Math.round((used / this.contextWindowMaxTokens) * 100));
  }

  public clone(): AgentUsageSnapshot {
    const c = new AgentUsageSnapshot();
    c.inputTokens = this.inputTokens;
    c.cachedInputTokens = this.cachedInputTokens;
    c.outputTokens = this.outputTokens;
    c.contextWindowUsedTokens = this.contextWindowUsedTokens;
    c.contextWindowMaxTokens = this.contextWindowMaxTokens;
    c.totalCostUsd = this.totalCostUsd;
    return c;
  }
}

export class AgentMetricItem {
  label: string = '';
  value: string = '';
  tone: string = 'default'; // 'default' | 'ok' | 'warning' | 'danger'

  constructor(label: string, value: string, tone: string = 'default') {
    this.label = label;
    this.value = value;
    this.tone = tone;
  }
}

export class AgentSummary {
  id: string = '';
  title: string = '';
  provider: string = '';
  model: string = '';
  status: string = 'idle';
  workspaceId: string = '';
  projectName: string = '';
  cwd: string = '';
  updatedAt: string = '';
  createdAt: string = '';
  requiresAttention: boolean = false;
  attentionReason: string = '';
  lastError: string = '';
  currentModeId: string = '';
  availableModes: Array<AgentModeItem> = [];
  pendingPermissions: Array<PermissionRequestItem> = [];
  archivedAt: string = '';
  background: boolean = false;
  providerUnavailable: boolean = false;
  waitingOn: number = 0;
  lastUsage: AgentUsageSnapshot | null = null;
  sessionMetrics: Array<AgentMetricItem> = [];
  botId: string = '';
  delegatedBotId: string = '';
  teamId: string = '';
  thinkingOptionId: string = '';
  effectiveThinkingOptionId: string = '';
  runtimeThinkingOptionId: string = '';
  runtimeModelId: string = '';
  controls: Array<AgentOptionControlItem> = [];

  public getOwnerBotId(): string {
    return this.delegatedBotId.length > 0 ? this.delegatedBotId : this.botId;
  }

  public getControlByKey(key: string): AgentOptionControlItem | null {
    for (let i = 0; i < this.controls.length; i++) {
      if (this.controls[i].key === key) {
        return this.controls[i];
      }
    }
    return null;
  }

  public hasAutoAcceptControl(): boolean {
    return this.getControlByKey('auto_accept') !== null;
  }

  public isAutoAcceptEnabled(): boolean {
    const ctrl = this.getControlByKey('auto_accept');
    return ctrl !== null && ctrl.isToggle() && ctrl.getEffectiveBool();
  }

  public getResolvedThinkingOptionId(modelInfo: ProviderModelInfo | null): string {
    if (modelInfo && this.runtimeThinkingOptionId.length > 0) {
      for (let i = 0; i < modelInfo.thinkingOptions.length; i++) {
        if (modelInfo.thinkingOptions[i].id === this.runtimeThinkingOptionId) {
          return this.runtimeThinkingOptionId;
        }
      }
    }
    if (this.effectiveThinkingOptionId.length > 0 && this.effectiveThinkingOptionId !== 'default') {
      return this.effectiveThinkingOptionId;
    }
    if (this.thinkingOptionId.length > 0 && this.thinkingOptionId !== 'default') {
      return this.thinkingOptionId;
    }
    if (this.runtimeThinkingOptionId.length > 0 && this.runtimeThinkingOptionId !== 'default') {
      return this.runtimeThinkingOptionId;
    }
    return modelInfo ? modelInfo.getDefaultThinkingId() : '';
  }

  public getEffectiveThinkingOptions(modelInfo: ProviderModelInfo | null): Array<ThinkingOptionItem> {
    const out: Array<ThinkingOptionItem> = [];
    if (modelInfo) {
      for (let i = 0; i < modelInfo.thinkingOptions.length; i++) {
        out.push(modelInfo.thinkingOptions[i].clone());
      }
    }
    const resolvedId = this.getResolvedThinkingOptionId(modelInfo);
    if (out.length > 0 && resolvedId.length > 0) {
      let exists = false;
      for (let i = 0; i < out.length; i++) {
        if (out[i].id === resolvedId) {
          exists = true;
          break;
        }
      }
      if (!exists) {
        out.push(new ThinkingOptionItem(resolvedId, resolvedId));
      }
    }
    return out;
  }

  /**
   * 推导单个 Agent 的 6 态状态桶（与 Paseo 电脑端 deriveAgentStateBucket 完全对齐）
   * 优先级：needs_input > failed(未读报错) > running > waiting > attention(完成未读) > done(已完成已读)
   */
  public deriveStateBucket(): SessionStateBucket {
    if (this.pendingPermissions.length > 0 || this.attentionReason === 'permission') {
      return 'needs_input';
    }
    if (this.requiresAttention && this.attentionReason === 'error') {
      return 'failed';
    }
    if (this.status === 'running' || this.status === 'initializing') {
      return 'running';
    }
    if (this.waitingOn > 0) {
      return 'waiting';
    }
    if (this.requiresAttention && this.status !== 'closed') {
      return 'attention';
    }
    return 'done';
  }

  public getDisplayTitle(): string {
    if (this.title.trim().length > 0) {
      return this.title.trim();
    }
    if (this.projectName.trim().length > 0) {
      return this.projectName.trim();
    }
    return this.id.length > 10 ? `会话 ${this.id.substring(0, 8)}` : `会话 ${this.id}`;
  }

  public getShortPath(): string {
    if (this.cwd.length === 0) {
      return '';
    }
    const normalized = this.cwd.replace(/\\/g, '/');
    const parts = normalized.split('/');
    const nonEmpty: Array<string> = [];
    for (let i = 0; i < parts.length; i++) {
      if (parts[i].length > 0) {
        nonEmpty.push(parts[i]);
      }
    }
    if (nonEmpty.length === 0) {
      return this.cwd;
    }
    if (nonEmpty.length === 1) {
      return nonEmpty[0];
    }
    return `${nonEmpty[nonEmpty.length - 2]}/${nonEmpty[nonEmpty.length - 1]}`;
  }

  public getCurrentModeLabel(): string {
    if (this.currentModeId.length === 0) {
      return '默认权限';
    }
    for (let i = 0; i < this.availableModes.length; i++) {
      if (this.availableModes[i].id === this.currentModeId) {
        return this.availableModes[i].getFriendlyLabel();
      }
    }
    const tmp = new AgentModeItem(this.currentModeId, this.currentModeId);
    return tmp.getFriendlyLabel();
  }

  public clone(): AgentSummary {
    const copy = new AgentSummary();
    copy.id = this.id;
    copy.title = this.title;
    copy.provider = this.provider;
    copy.model = this.model;
    copy.status = this.status;
    copy.workspaceId = this.workspaceId;
    copy.projectName = this.projectName;
    copy.cwd = this.cwd;
    copy.updatedAt = this.updatedAt;
    copy.createdAt = this.createdAt;
    copy.requiresAttention = this.requiresAttention;
    copy.attentionReason = this.attentionReason;
    copy.lastError = this.lastError;
    copy.currentModeId = this.currentModeId;
    copy.availableModes = this.availableModes.slice();
    copy.pendingPermissions = this.pendingPermissions.slice();
    copy.archivedAt = this.archivedAt;
    copy.background = this.background;
    copy.providerUnavailable = this.providerUnavailable;
    copy.waitingOn = this.waitingOn;
    copy.lastUsage = this.lastUsage;
    copy.sessionMetrics = this.sessionMetrics.slice();
    copy.botId = this.botId;
    copy.delegatedBotId = this.delegatedBotId;
    copy.teamId = this.teamId;
    copy.thinkingOptionId = this.thinkingOptionId;
    copy.effectiveThinkingOptionId = this.effectiveThinkingOptionId;
    copy.runtimeThinkingOptionId = this.runtimeThinkingOptionId;
    copy.runtimeModelId = this.runtimeModelId;
    for (let i = 0; i < this.controls.length; i++) {
      copy.controls.push(this.controls[i].clone());
    }
    return copy;
  }
}

export class WorkspaceSummary {
  id: string = '';
  projectId: string = '';
  name: string = '';
  title: string = '';
  projectDisplayName: string = '';
  projectRootPath: string = '';
  projectKind: string = '';
  workspaceKind: string = '';
  branch: string = '';
  status: string = 'done';
  serverStatus: string = 'done';
  workspaceDirectory: string = '';
  activityAt: string = '';
  updatedAt: string = '';
  pinnedAt: string = '';
  archivedAt: string = '';
  waitingOn: number = 0;
  agentCount: number = 0;
  runningCount: number = 0;
  pendingPermissionCount: number = 0;
  primaryAgentId: string = '';
  primaryAgentTitle: string = '';
  primaryAgentRawTitle: string = '';
  primaryProvider: string = '';

  public isPinned(): boolean {
    return this.pinnedAt.length > 0;
  }

  public getStateBucket(): SessionStateBucket {
    if (this.pendingPermissionCount > 0) {
      return 'needs_input';
    }
    const normalized = normalizeStateBucket(this.status);
    if (normalized === 'needs_input' || normalized === 'failed') {
      return normalized;
    }
    if (this.runningCount > 0 || normalized === 'running') {
      return 'running';
    }
    if (this.waitingOn > 0 || normalized === 'waiting') {
      return 'waiting';
    }
    return normalized;
  }

  public hasClearableAttention(): boolean {
    const bucket = this.getStateBucket();
    return bucket === 'attention' || bucket === 'failed';
  }

  public canMarkUnread(): boolean {
    return this.getStateBucket() === 'done';
  }

  public isGitProject(): boolean {
    return this.projectKind === 'git' || this.branch.length > 0 || this.workspaceKind === 'worktree';
  }

  public hasExplicitTitle(): boolean {
    return this.title.trim().length > 0;
  }

  public getDisplayName(): string {
    if (this.title.trim().length > 0) {
      return this.title.trim();
    }
    if (this.name.trim().length > 0 && !isGenericWorkspaceName(this.name, this.branch)) {
      return this.name.trim();
    }
    const rawAgentTitle = this.primaryAgentRawTitle.trim();
    if (rawAgentTitle.length > 0 && !isGenericWorkspaceName(rawAgentTitle, this.branch)) {
      const extracted = extractShortChineseSessionTitle(rawAgentTitle);
      if (extracted.length > 0) {
        return extracted;
      }
      return rawAgentTitle;
    }
    return '新会话';
  }

  public clone(): WorkspaceSummary {
    const copy = new WorkspaceSummary();
    copy.id = this.id;
    copy.projectId = this.projectId;
    copy.name = this.name;
    copy.title = this.title;
    copy.projectDisplayName = this.projectDisplayName;
    copy.projectRootPath = this.projectRootPath;
    copy.projectKind = this.projectKind;
    copy.workspaceKind = this.workspaceKind;
    copy.branch = this.branch;
    copy.status = this.status;
    copy.serverStatus = this.serverStatus;
    copy.workspaceDirectory = this.workspaceDirectory;
    copy.activityAt = this.activityAt;
    copy.updatedAt = this.updatedAt;
    copy.pinnedAt = this.pinnedAt;
    copy.archivedAt = this.archivedAt;
    copy.waitingOn = this.waitingOn;
    copy.agentCount = this.agentCount;
    copy.runningCount = this.runningCount;
    copy.pendingPermissionCount = this.pendingPermissionCount;
    copy.primaryAgentId = this.primaryAgentId;
    copy.primaryAgentTitle = this.primaryAgentTitle;
    copy.primaryAgentRawTitle = this.primaryAgentRawTitle;
    copy.primaryProvider = this.primaryProvider;
    return copy;
  }
}

export class ArchivedWorkspaceAgentItem {
  id: string = '';
  title: string = '';
  provider: string = '';

  constructor(id: string, title: string = '', provider: string = '') {
    this.id = id;
    this.title = title;
    this.provider = provider;
  }

  public clone(): ArchivedWorkspaceAgentItem {
    return new ArchivedWorkspaceAgentItem(this.id, this.title, this.provider);
  }
}

export class ArchivedWorkspaceSummary {
  workspaceId: string = '';
  projectId: string = '';
  projectName: string = '';
  name: string = '';
  branch: string = '';
  archivedAt: string = '';
  agents: Array<ArchivedWorkspaceAgentItem> = [];

  public getDisplayName(): string {
    if (this.name.trim().length > 0 && !isGenericWorkspaceName(this.name, this.branch)) {
      return this.name.trim();
    }
    if (this.agents.length > 0 && this.agents[0].title.trim().length > 0) {
      const extracted = extractShortChineseSessionTitle(this.agents[0].title);
      if (extracted.length > 0) {
        return extracted;
      }
      return this.agents[0].title.trim();
    }
    return '未命名会话';
  }

  public getPrimaryAgentId(): string {
    return this.agents.length > 0 ? this.agents[0].id : '';
  }

  public getPrimaryAgentTitle(): string {
    if (this.agents.length === 0) {
      return '';
    }
    const t = this.agents[0].title.trim();
    if (t.length > 0 && t !== this.getDisplayName()) {
      return t;
    }
    return '';
  }

  public getPrimaryProvider(): string {
    return this.agents.length > 0 ? this.agents[0].provider : '';
  }

  public clone(): ArchivedWorkspaceSummary {
    const copy = new ArchivedWorkspaceSummary();
    copy.workspaceId = this.workspaceId;
    copy.projectId = this.projectId;
    copy.projectName = this.projectName;
    copy.name = this.name;
    copy.branch = this.branch;
    copy.archivedAt = this.archivedAt;
    for (let i = 0; i < this.agents.length; i++) {
      copy.agents.push(this.agents[i].clone());
    }
    return copy;
  }
}

export class ProjectWorkspaceGroup {
  projectId: string = '';
  projectName: string = '';
  rootPath: string = '';
  projectKind: string = '';
  badgeLetter: string = 'P';
  badgeColor: string = '#0A84FF';
  workspaces: Array<WorkspaceSummary> = [];
  runningCount: number = 0;
  pendingPermissionCount: number = 0;
  pinnedCount: number = 0;
  latestActivityTs: number = 0;

  constructor(projectId: string, projectName: string, rootPath: string, projectKind: string = '') {
    this.projectId = projectId;
    this.projectName = projectName.trim().length > 0 ? projectName.trim() : '未分组';
    this.rootPath = rootPath;
    this.projectKind = projectKind;
    this.badgeLetter = ProjectWorkspaceGroup.computeBadgeLetter(this.projectName);
    this.badgeColor = ProjectWorkspaceGroup.computeBadgeColor(this.projectName);
  }

  public isGitProject(): boolean {
    if (this.projectKind === 'git') {
      return true;
    }
    for (let i = 0; i < this.workspaces.length; i++) {
      if (this.workspaces[i].isGitProject()) {
        return true;
      }
    }
    return false;
  }

  public getRenderKey(expanded: boolean): string {
    const wsParts: Array<string> = [];
    for (let i = 0; i < this.workspaces.length; i++) {
      const ws = this.workspaces[i];
      wsParts.push(`${ws.id}:${ws.title}:${ws.name}:${ws.branch}:${ws.pinnedAt}:${ws.runningCount}:${ws.pendingPermissionCount}:${ws.agentCount}:${ws.status}:${ws.waitingOn}:${ws.activityAt}`);
    }
    return `${this.projectId}_${this.projectName}_${this.workspaces.length}_${this.runningCount}_${this.pendingPermissionCount}_${this.pinnedCount}_${expanded}_${wsParts.join('|')}`;
  }

  public hasRealProjectId(): boolean {
    return this.projectId.length > 0 &&
      !this.projectId.startsWith('name:') &&
      this.projectId !== 'ungrouped';
  }

  private static computeBadgeLetter(name: string): string {
    const trimmed = name.trim();
    if (trimmed.length === 0) {
      return 'P';
    }
    return trimmed.substring(0, 1).toUpperCase();
  }

  private static computeBadgeColor(name: string): string {
    const palette: Array<string> = [
      '#0A84FF',
      '#30D158',
      '#FF9F0A',
      '#FF453A',
      '#BF5AF2',
      '#5E5CE6',
      '#32ADE6',
      '#FF375F',
      '#64D2FF'
    ];
    let hash = 0;
    for (let i = 0; i < name.length; i++) {
      hash = ((hash * 31) + name.charCodeAt(i)) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }
}

export type TimelineKind =
  | 'user'
  | 'assistant'
  | 'reasoning'
  | 'tool'
  | 'todo'
  | 'bot_delegation'
  | 'prompt_suggestion'
  | 'error'
  | 'notification'
  | 'system';

export class TimelineImageItem {
  id: string = '';
  fileName: string = '';
  mimeType: string = '';
  size: number = 0;
  path: string = '';
  localUri: string = '';

  constructor(
    id: string,
    fileName: string,
    mimeType: string,
    size: number,
    path: string,
    localUri: string = ''
  ) {
    this.id = id;
    this.fileName = fileName;
    this.mimeType = mimeType;
    this.size = size;
    this.path = path;
    this.localUri = localUri;
  }
}

export class TimelineMessageItem {
  key: string = '';
  seqStart: number = 0;
  seqEnd: number = 0;
  kind: TimelineKind = 'assistant';
  text: string = '';
  title: string = '';
  subtitle: string = '';
  detailText: string = '';
  status: string = '';
  callId: string = '';
  timestamp: string = '';
  expanded: boolean = false;
  images: Array<TimelineImageItem> = [];
  todoItems: Array<PlanStepItem> = [];
  messageId: string = '';
  epoch: string = '';
  actionAgentId: string = '';
  turnId: string = '';
  isTurnTrigger: boolean = false;
  toolType: string = '';
  toolTarget: string = '';

  constructor(
    key: string,
    seqStart: number,
    seqEnd: number,
    kind: TimelineKind,
    text: string,
    title: string = '',
    subtitle: string = '',
    detailText: string = '',
    status: string = '',
    callId: string = '',
    timestamp: string = '',
    images: Array<TimelineImageItem> = [],
    todoItems: Array<PlanStepItem> = [],
    messageId: string = '',
    epoch: string = '',
    actionAgentId: string = '',
    turnId: string = '',
    isTurnTrigger: boolean = false,
    toolType: string = '',
    toolTarget: string = ''
  ) {
    this.key = key;
    this.seqStart = seqStart;
    this.seqEnd = seqEnd;
    this.kind = kind;
    this.text = text;
    this.title = title;
    this.subtitle = subtitle;
    this.detailText = detailText;
    this.status = status;
    this.callId = callId;
    this.timestamp = timestamp;
    this.images = images;
    this.todoItems = todoItems;
    this.messageId = messageId;
    this.epoch = epoch;
    this.actionAgentId = actionAgentId;
    this.turnId = turnId;
    this.isTurnTrigger = isTurnTrigger;
    this.toolType = toolType;
    this.toolTarget = toolTarget;
  }
}

export class TurnDurationInfo {
  completedAtMs: number = 0;
  durationMs: number = -1;

  constructor(completedAtMs: number, durationMs: number) {
    this.completedAtMs = completedAtMs;
    this.durationMs = durationMs;
  }
}

export interface ParsedPairingResult {
  ok: boolean;
  error: string;
  serverId: string;
  lanEndpoint: string;
  lanUseTls: boolean;
  relayEndpoint: string;
  relayUseTls: boolean;
  daemonPublicKeyB64: string;
  password: string;
  label: string;
}

interface OfferRelayPayload {
  endpoint?: string;
  useTls?: boolean;
}

interface OfferJsonPayload {
  serverId?: string;
  daemonPublicKeyB64?: string;
  relay?: OfferRelayPayload;
  password?: string;
  label?: string;
}

export class QuickBookmarkItem {
  id: string = '';
  text: string = '';

  constructor(id: string, text: string) {
    this.id = id;
    this.text = text;
  }
}

interface RawQuickBookmarkJson {
  id?: string;
  text?: string;
}

interface RawDefaultAgentPrefsJson {
  provider?: string;
  model?: string;
  mode?: string;
  thinkingOptionId?: string;
  autoAccept?: boolean;
}

/**
 * 全局默认 Agent 配置（设置页维护）：新建独立会话 / 新建标签时自动引用。
 * provider 为空字符串表示未启用自定义默认，回退到原有默认逻辑。
 * model / mode / thinkingOptionId 为空字符串表示跟随该供应商/模型自身的默认值。
 */
export class DefaultAgentPrefs {
  provider: string = '';
  model: string = '';
  mode: string = '';
  thinkingOptionId: string = '';
  autoAccept: boolean = false;

  constructor(
    provider: string = '',
    model: string = '',
    mode: string = '',
    thinkingOptionId: string = '',
    autoAccept: boolean = false
  ) {
    this.provider = provider;
    this.model = model;
    this.mode = mode;
    this.thinkingOptionId = thinkingOptionId;
    this.autoAccept = autoAccept;
  }

  public isSet(): boolean {
    return this.provider.trim().length > 0;
  }

  public clone(): DefaultAgentPrefs {
    return new DefaultAgentPrefs(
      this.provider,
      this.model,
      this.mode,
      this.thinkingOptionId,
      this.autoAccept
    );
  }
}

export interface ResolvedAgentSelection {
  provider: string;
  model: string;
  mode: string;
  thinkingOptionId: string;
  autoAccept: boolean;
}

function pickProviderFallbackModel(prov: ProviderSnapshotItem): string {
  for (let i = 0; i < prov.models.length; i++) {
    if (prov.models[i].isDefault) {
      return prov.models[i].id;
    }
  }
  return prov.models.length > 0 ? prov.models[0].id : '';
}

function pickProviderFallbackMode(prov: ProviderSnapshotItem): string {
  if (prov.defaultModeId.length > 0) {
    return prov.defaultModeId;
  }
  return prov.modes.length > 0 ? prov.modes[0].id : '';
}

/**
 * 将默认 Agent 配置解析为当前主机可用供应商列表下的具体 provider / model / mode / thinkingOptionId / autoAccept。
 * 若默认供应商在当前主机不存在，则回退到 fallbackProvider 或首个可用供应商。
 */
export function resolveDefaultAgentSelection(
  prefs: DefaultAgentPrefs,
  providers: Array<ProviderSnapshotItem>,
  fallbackProvider: string
): ResolvedAgentSelection {
  const result: ResolvedAgentSelection = {
    provider: '',
    model: '',
    mode: '',
    thinkingOptionId: '',
    autoAccept: prefs.autoAccept
  };
  const usePrefsProvider = prefs.isSet();
  let matched: ProviderSnapshotItem | null = null;
  const wantedProvider = usePrefsProvider ? prefs.provider : fallbackProvider;
  for (let i = 0; i < providers.length; i++) {
    if (providers[i].provider === wantedProvider) {
      matched = providers[i];
      break;
    }
  }
  if (!matched) {
    if (providers.length === 0) {
      result.provider = wantedProvider.length > 0 ? wantedProvider : (fallbackProvider.length > 0 ? fallbackProvider : 'claude');
      if (usePrefsProvider) {
        result.model = prefs.model;
        result.mode = prefs.mode;
        result.thinkingOptionId = prefs.thinkingOptionId;
      }
      return result;
    }
    matched = providers[0];
  }

  result.provider = matched.provider;
  const matchedPrefsProvider = usePrefsProvider && prefs.provider === matched.provider;
  const wantModel = matchedPrefsProvider ? prefs.model : '';
  if (wantModel.length > 0) {
    if (matched.models.length === 0) {
      result.model = wantModel;
    } else {
      for (let i = 0; i < matched.models.length; i++) {
        if (matched.models[i].id === wantModel) {
          result.model = wantModel;
          break;
        }
      }
    }
  }
  if (result.model.length === 0) {
    result.model = pickProviderFallbackModel(matched);
  }

  const resolvedModelObj = matched.findModel(result.model);
  if (resolvedModelObj) {
    result.thinkingOptionId = matchThinkingOptionForModel(resolvedModelObj, prefs.thinkingOptionId);
  } else if (prefs.thinkingOptionId.length > 0) {
    result.thinkingOptionId = prefs.thinkingOptionId;
  }

  const wantMode = matchedPrefsProvider ? prefs.mode : '';
  if (wantMode.length > 0) {
    if (matched.modes.length === 0) {
      result.mode = wantMode;
    } else {
      for (let i = 0; i < matched.modes.length; i++) {
        if (matched.modes[i].id === wantMode) {
          result.mode = wantMode;
          break;
        }
      }
    }
  }
  if (result.mode.length === 0) {
    result.mode = pickProviderFallbackMode(matched);
  }
  return result;
}

export class NativeProfileStore {
  public static createDefaultProfile(): NativeHostProfile {
    return new NativeHostProfile(
      'builtin-default',
      'DESKTOP-19TE7GR',
      BUILTIN_SERVER_ID,
      BUILTIN_LAN_ENDPOINT,
      false,
      BUILTIN_RELAY_ENDPOINT,
      true,
      BUILTIN_DAEMON_PUBLIC_KEY_B64,
      BUILTIN_DAEMON_PASSWORD,
      'auto'
    );
  }

  public static loadProfiles(context: common.Context): Array<NativeHostProfile> {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      const rawJson = pref.getSync(KEY_PROFILES, '') as string;
      if (!rawJson || rawJson.trim().length === 0) {
        const defaults = [NativeProfileStore.createDefaultProfile()];
        NativeProfileStore.saveProfiles(context, defaults);
        return defaults;
      }
      const parsed = JSON.parse(rawJson) as Array<RawProfileJson>;
      const list: Array<NativeHostProfile> = [];
      let hasBuiltin = false;
      for (let i = 0; i < parsed.length; i++) {
        const item = parsed[i];
        if (!item) {
          continue;
        }
        const id = item.id ? item.id : `host_${i}`;
        if (id === 'builtin-default') {
          hasBuiltin = true;
        }
        const prefer: TransportChannel =
          item.preferChannel === 'direct'
            ? 'direct'
            : (item.preferChannel === 'relay' ? 'relay' : 'auto');
        list.push(new NativeHostProfile(
          id,
          item.name ? item.name : 'Paseo 主机',
          item.serverId ? item.serverId : '',
          item.lanEndpoint ? item.lanEndpoint : '',
          item.lanUseTls === true,
          item.relayEndpoint ? item.relayEndpoint : '',
          item.relayUseTls !== false,
          item.daemonPublicKeyB64 ? item.daemonPublicKeyB64 : '',
          item.password ? item.password : '',
          prefer
        ));
      }
      if (!hasBuiltin) {
        list.unshift(NativeProfileStore.createDefaultProfile());
        NativeProfileStore.saveProfiles(context, list);
      }
      return list;
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'loadProfiles failed: %{public}s', err.message);
      return [NativeProfileStore.createDefaultProfile()];
    }
  }

  public static saveProfiles(context: common.Context, profiles: Array<NativeHostProfile>): void {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      pref.putSync(KEY_PROFILES, JSON.stringify(profiles));
      pref.flush().catch((err: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'flush profiles failed: %{public}s', err.message);
      });
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'saveProfiles failed: %{public}s', err.message);
    }
  }

  public static loadActiveProfileId(context: common.Context): string {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      return pref.getSync(KEY_ACTIVE_ID, 'builtin-default') as string;
    } catch (_e) {
      return 'builtin-default';
    }
  }

  public static saveActiveProfileId(context: common.Context, profileId: string): void {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      pref.putSync(KEY_ACTIVE_ID, profileId);
      pref.flush().catch(() => {});
    } catch (_e) {
      // ignore
    }
  }

  public static loadPinnedAgentIds(context: common.Context): Array<string> {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      const raw = pref.getSync(KEY_PINNED_AGENTS, '[]') as string;
      const arr = JSON.parse(raw) as Array<string>;
      return Array.isArray(arr) ? arr : [];
    } catch (_e) {
      return [];
    }
  }

  public static savePinnedAgentIds(context: common.Context, ids: Array<string>): void {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      pref.putSync(KEY_PINNED_AGENTS, JSON.stringify(ids));
      pref.flush().catch(() => {});
    } catch (_e) {
      // ignore
    }
  }

  public static loadAlwaysExpandReasoning(context: common.Context): boolean {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      const val = pref.getSync(KEY_ALWAYS_EXPAND_REASONING, false) as boolean;
      AppStorage.setOrCreate<boolean>(APP_STORAGE_ALWAYS_EXPAND_REASONING, val === true);
      return val === true;
    } catch (_e) {
      AppStorage.setOrCreate<boolean>(APP_STORAGE_ALWAYS_EXPAND_REASONING, false);
      return false;
    }
  }

  public static saveAlwaysExpandReasoning(context: common.Context, enabled: boolean): void {
    AppStorage.setOrCreate<boolean>(APP_STORAGE_ALWAYS_EXPAND_REASONING, enabled);
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      pref.putSync(KEY_ALWAYS_EXPAND_REASONING, enabled);
      pref.flush().catch(() => {});
    } catch (_e) {
      // ignore
    }
  }

  public static loadDynamicIslandEnabled(context: common.Context): boolean {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      const val = pref.getSync(KEY_DYNAMIC_ISLAND_ENABLED, true) as boolean;
      const enabled = val !== false;
      AppStorage.setOrCreate<boolean>(APP_STORAGE_DYNAMIC_ISLAND_ENABLED, enabled);
      return enabled;
    } catch (_e) {
      AppStorage.setOrCreate<boolean>(APP_STORAGE_DYNAMIC_ISLAND_ENABLED, true);
      return true;
    }
  }

  public static saveDynamicIslandEnabled(context: common.Context, enabled: boolean): void {
    AppStorage.setOrCreate<boolean>(APP_STORAGE_DYNAMIC_ISLAND_ENABLED, enabled);
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      pref.putSync(KEY_DYNAMIC_ISLAND_ENABLED, enabled);
      pref.flush().catch(() => {});
    } catch (_e) {
      // ignore
    }
  }

  public static loadFloatingOrbEnabled(context: common.Context): boolean {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      const val = pref.getSync(KEY_FLOATING_ORB_ENABLED, true) as boolean;
      const enabled = val !== false;
      AppStorage.setOrCreate<boolean>(APP_STORAGE_FLOATING_ORB_ENABLED, enabled);
      return enabled;
    } catch (_e) {
      AppStorage.setOrCreate<boolean>(APP_STORAGE_FLOATING_ORB_ENABLED, true);
      return true;
    }
  }

  public static saveFloatingOrbEnabled(context: common.Context, enabled: boolean): void {
    AppStorage.setOrCreate<boolean>(APP_STORAGE_FLOATING_ORB_ENABLED, enabled);
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      pref.putSync(KEY_FLOATING_ORB_ENABLED, enabled);
      pref.flush().catch(() => {});
    } catch (_e) {
      // ignore
    }
  }

  public static parseFloatingOrbPositionJson(rawJson: string): FloatingOrbPosition {
    if (!rawJson || rawJson.trim().length === 0) {
      return new FloatingOrbPosition();
    }
    try {
      const parsed = JSON.parse(rawJson) as RawFloatingOrbPosJson;
      const side: FloatingOrbEdge = parsed && parsed.side === 'left' ? 'left' : 'right';
      const ratio = parsed && typeof parsed.yRatio === 'number' ? parsed.yRatio : DEFAULT_FLOATING_ORB_Y_RATIO;
      return new FloatingOrbPosition(side, ratio);
    } catch (_e) {
      return new FloatingOrbPosition();
    }
  }

  public static loadFloatingOrbPosition(context: common.Context): FloatingOrbPosition {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      const raw = pref.getSync(KEY_FLOATING_ORB_POS, '') as string;
      const pos = NativeProfileStore.parseFloatingOrbPositionJson(typeof raw === 'string' ? raw : '');
      AppStorage.setOrCreate<string>(APP_STORAGE_FLOATING_ORB_POS_JSON, pos.toJson());
      return pos;
    } catch (_e) {
      const fallback = new FloatingOrbPosition();
      AppStorage.setOrCreate<string>(APP_STORAGE_FLOATING_ORB_POS_JSON, fallback.toJson());
      return fallback;
    }
  }

  public static saveFloatingOrbPosition(context: common.Context, pos: FloatingOrbPosition): void {
    const json = pos.toJson();
    AppStorage.setOrCreate<string>(APP_STORAGE_FLOATING_ORB_POS_JSON, json);
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      pref.putSync(KEY_FLOATING_ORB_POS, json);
      pref.flush().catch(() => {});
    } catch (_e) {
      // ignore
    }
  }

  public static resetFloatingOrbPosition(context: common.Context): FloatingOrbPosition {
    const def = new FloatingOrbPosition();
    NativeProfileStore.saveFloatingOrbPosition(context, def);
    const prevSeq = AppStorage.get<number>(APP_STORAGE_FLOATING_ORB_RESET_SEQ) ?? 0;
    AppStorage.setOrCreate<number>(APP_STORAGE_FLOATING_ORB_RESET_SEQ, prevSeq + 1);
    return def;
  }

  public static parseQuickBookmarksJson(rawJson: string): Array<QuickBookmarkItem> {
    if (!rawJson || rawJson.trim().length === 0) {
      return [];
    }
    try {
      const parsed = JSON.parse(rawJson) as Array<RawQuickBookmarkJson>;
      if (!Array.isArray(parsed)) {
        return [];
      }
      const list: Array<QuickBookmarkItem> = [];
      for (let i = 0; i < parsed.length; i++) {
        const item = parsed[i];
        if (!item || typeof item.text !== 'string') {
          continue;
        }
        const text = item.text;
        if (text.trim().length === 0) {
          continue;
        }
        const id = (typeof item.id === 'string' && item.id.trim().length > 0)
          ? item.id.trim()
          : `bm_${i}_${Date.now()}`;
        list.push(new QuickBookmarkItem(id, text));
      }
      return list;
    } catch (_e) {
      return [];
    }
  }

  public static serializeQuickBookmarks(items: Array<QuickBookmarkItem>): string {
    const out: Array<RawQuickBookmarkJson> = [];
    for (let i = 0; i < items.length; i++) {
      const item = items[i];
      if (!item || item.text.trim().length === 0) {
        continue;
      }
      out.push({
        id: item.id,
        text: item.text
      });
    }
    return JSON.stringify(out);
  }

  public static loadQuickBookmarks(context: common.Context): Array<QuickBookmarkItem> {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      const rawJson = pref.getSync(KEY_QUICK_BOOKMARKS, '[]') as string;
      const list = NativeProfileStore.parseQuickBookmarksJson(rawJson);
      AppStorage.setOrCreate<string>(
        APP_STORAGE_QUICK_BOOKMARKS_JSON,
        NativeProfileStore.serializeQuickBookmarks(list)
      );
      return list;
    } catch (_e) {
      AppStorage.setOrCreate<string>(APP_STORAGE_QUICK_BOOKMARKS_JSON, '[]');
      return [];
    }
  }

  public static saveQuickBookmarks(context: common.Context, items: Array<QuickBookmarkItem>): void {
    const json = NativeProfileStore.serializeQuickBookmarks(items);
    AppStorage.setOrCreate<string>(APP_STORAGE_QUICK_BOOKMARKS_JSON, json);
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      pref.putSync(KEY_QUICK_BOOKMARKS, json);
      pref.flush().catch(() => {});
    } catch (_e) {
      // ignore
    }
  }

  public static parseDefaultAgentPrefsJson(rawJson: string): DefaultAgentPrefs {
    if (!rawJson || rawJson.trim().length === 0) {
      return new DefaultAgentPrefs();
    }
    try {
      const parsed = JSON.parse(rawJson) as RawDefaultAgentPrefsJson;
      if (!parsed) {
        return new DefaultAgentPrefs();
      }
      return new DefaultAgentPrefs(
        typeof parsed.provider === 'string' ? parsed.provider.trim() : '',
        typeof parsed.model === 'string' ? parsed.model.trim() : '',
        typeof parsed.mode === 'string' ? parsed.mode.trim() : '',
        typeof parsed.thinkingOptionId === 'string' ? parsed.thinkingOptionId.trim() : '',
        parsed.autoAccept === true
      );
    } catch (_e) {
      return new DefaultAgentPrefs();
    }
  }

  public static serializeDefaultAgentPrefs(prefs: DefaultAgentPrefs): string {
    const raw: RawDefaultAgentPrefsJson = {
      provider: prefs.provider.trim(),
      model: prefs.model.trim(),
      mode: prefs.mode.trim(),
      thinkingOptionId: prefs.thinkingOptionId.trim(),
      autoAccept: prefs.autoAccept === true
    };
    return JSON.stringify(raw);
  }

  public static loadDefaultAgentPrefs(context: common.Context): DefaultAgentPrefs {
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      const rawJson = pref.getSync(KEY_DEFAULT_AGENT_PREFS, '') as string;
      const prefs = NativeProfileStore.parseDefaultAgentPrefsJson(rawJson);
      AppStorage.setOrCreate<string>(
        APP_STORAGE_DEFAULT_AGENT_PREFS_JSON,
        NativeProfileStore.serializeDefaultAgentPrefs(prefs)
      );
      return prefs;
    } catch (_e) {
      AppStorage.setOrCreate<string>(
        APP_STORAGE_DEFAULT_AGENT_PREFS_JSON,
        NativeProfileStore.serializeDefaultAgentPrefs(new DefaultAgentPrefs())
      );
      return new DefaultAgentPrefs();
    }
  }

  public static saveDefaultAgentPrefs(context: common.Context, prefs: DefaultAgentPrefs): void {
    const json = NativeProfileStore.serializeDefaultAgentPrefs(prefs);
    AppStorage.setOrCreate<string>(APP_STORAGE_DEFAULT_AGENT_PREFS_JSON, json);
    try {
      const pref = preferences.getPreferencesSync(context, { name: NATIVE_STORE_NAME });
      pref.putSync(KEY_DEFAULT_AGENT_PREFS, json);
      pref.flush().catch(() => {});
    } catch (_e) {
      // ignore
    }
  }

  public static parsePairingInput(rawInput: string): ParsedPairingResult {
    const empty: ParsedPairingResult = {
      ok: false,
      error: '未识别的连接格式',
      serverId: '',
      lanEndpoint: '',
      lanUseTls: false,
      relayEndpoint: '',
      relayUseTls: true,
      daemonPublicKeyB64: '',
      password: '',
      label: ''
    };
    const trimmed = rawInput.trim();
    if (trimmed.length === 0) {
      empty.error = '输入不能为空';
      return empty;
    }

    const lower = trimmed.toLowerCase();
    const offerIdx = lower.indexOf('#offer=');
    if (offerIdx >= 0) {
      try {
        let token = trimmed.substring(offerIdx + '#offer='.length);
        const ampIdx = token.indexOf('&');
        if (ampIdx >= 0) {
          token = token.substring(0, ampIdx);
        }
        const b64 = token.replace(/-/g, '+').replace(/_/g, '/');
        const padLen = (4 - (b64.length % 4)) % 4;
        const padded = b64 + '='.repeat(padLen);
        const jsonStr = utf8Decode(decodeBase64(padded));
        const offer = JSON.parse(jsonStr) as OfferJsonPayload;
        if (offer.serverId && offer.daemonPublicKeyB64 && offer.relay && offer.relay.endpoint) {
          return {
            ok: true,
            error: '',
            serverId: offer.serverId,
            lanEndpoint: '',
            lanUseTls: false,
            relayEndpoint: offer.relay.endpoint,
            relayUseTls: offer.relay.useTls !== false,
            daemonPublicKeyB64: offer.daemonPublicKeyB64,
            password: offer.password ? offer.password : '',
            label: offer.label ? offer.label : offer.serverId
          };
        }
      } catch (_e) {
        empty.error = '配对 #offer 链接解析失败';
        return empty;
      }
    }

    let targetUri = trimmed;
    const connectIdx = lower.indexOf('#connect=');
    if (connectIdx >= 0) {
      try {
        targetUri = decodeURIComponent(trimmed.substring(connectIdx + '#connect='.length));
      } catch (_e) {
        targetUri = trimmed.substring(connectIdx + '#connect='.length);
      }
    }

    if (targetUri.toLowerCase().startsWith('relay://')) {
      const rest = targetUri.substring('relay://'.length);
      const qIdx = rest.indexOf('?');
      const authorityAndPath = qIdx >= 0 ? rest.substring(0, qIdx) : rest;
      const queryStr = qIdx >= 0 ? rest.substring(qIdx + 1) : '';
      const slashIdx = authorityAndPath.indexOf('/');
      if (slashIdx > 0) {
        const endpoint = authorityAndPath.substring(0, slashIdx);
        const serverId = decodeURIComponent(authorityAndPath.substring(slashIdx + 1));
        const params = NativeProfileStore.parseQueryParams(queryStr);
        const key = params.get('key') ?? '';
        const ssl = params.get('ssl') ?? '';
        const password = params.get('password') ?? '';
        if (endpoint.length > 0 && serverId.length > 0 && key.length > 0) {
          return {
            ok: true,
            error: '',
            serverId: serverId,
            lanEndpoint: '',
            lanUseTls: false,
            relayEndpoint: endpoint,
            relayUseTls: ssl === 'true' || endpoint.endsWith(':443'),
            daemonPublicKeyB64: key,
            password: password,
            label: serverId
          };
        }
      }
      empty.error = 'relay:// 链接缺少 serverId 或 key';
      return empty;
    }

    let directRest = targetUri;
    let useTls = false;
    if (directRest.toLowerCase().startsWith('tcp://')) {
      directRest = directRest.substring(6);
    } else if (directRest.toLowerCase().startsWith('ws://')) {
      directRest = directRest.substring(5);
    } else if (directRest.toLowerCase().startsWith('wss://')) {
      directRest = directRest.substring(6);
      useTls = true;
    } else if (directRest.toLowerCase().startsWith('http://')) {
      directRest = directRest.substring(7);
    } else if (directRest.toLowerCase().startsWith('https://')) {
      directRest = directRest.substring(8);
      useTls = true;
    }
    const qIdx2 = directRest.indexOf('?');
    const queryStr2 = qIdx2 >= 0 ? directRest.substring(qIdx2 + 1) : '';
    let hostPart = qIdx2 >= 0 ? directRest.substring(0, qIdx2) : directRest;
    const slashIdx2 = hostPart.indexOf('/');
    if (slashIdx2 >= 0) {
      hostPart = hostPart.substring(0, slashIdx2);
    }
    const params2 = NativeProfileStore.parseQueryParams(queryStr2);
    if (params2.get('ssl') === 'true') {
      useTls = true;
    }
    const pwd2 = params2.get('password') ?? '';
    if (hostPart.indexOf(':') < 0) {
      hostPart = `${hostPart}:6767`;
    }
    if (hostPart.length > 0 && hostPart.indexOf(' ') < 0) {
      return {
        ok: true,
        error: '',
        serverId: '',
        lanEndpoint: hostPart,
        lanUseTls: useTls,
        relayEndpoint: '',
        relayUseTls: true,
        daemonPublicKeyB64: '',
        password: pwd2,
        label: hostPart
      };
    }

    return empty;
  }

  private static parseQueryParams(query: string): Map<string, string> {
    const map = new Map<string, string>();
    if (query.length === 0) {
      return map;
    }
    const pairs = query.split('&');
    for (let i = 0; i < pairs.length; i++) {
      const pair = pairs[i];
      const eqIdx = pair.indexOf('=');
      if (eqIdx > 0) {
        const k = pair.substring(0, eqIdx);
        const v = pair.substring(eqIdx + 1);
        try {
          map.set(decodeURIComponent(k), decodeURIComponent(v));
        } catch (_e) {
          map.set(k, v);
        }
      }
    }
    return map;
  }
}

export function formatRelativeTime(isoStr: string): string {
  if (!isoStr || isoStr.length === 0) {
    return '';
  }
  const ts = Date.parse(isoStr);
  if (Number.isNaN(ts)) {
    return '';
  }
  const diffSec = Math.max(0, Math.floor((Date.now() - ts) / 1000));
  if (diffSec < 60) {
    return '刚刚';
  }
  const diffMin = Math.floor(diffSec / 60);
  if (diffMin < 60) {
    return `${diffMin}分钟前`;
  }
  const diffHour = Math.floor(diffMin / 60);
  if (diffHour < 24) {
    return `${diffHour}小时前`;
  }
  const diffDay = Math.floor(diffHour / 24);
  if (diffDay < 30) {
    return `${diffDay}天前`;
  }
  const d = new Date(ts);
  const m = d.getMonth() + 1;
  const day = d.getDate();
  return `${m}/${day}`;
}

export function formatShortDate(isoStr: string): string {
  if (!isoStr || isoStr.length === 0) {
    return '';
  }
  const ts = Date.parse(isoStr);
  if (Number.isNaN(ts)) {
    return '';
  }
  const diffSec = Math.max(0, Math.floor((Date.now() - ts) / 1000));
  if (diffSec < 60) {
    return '刚刚';
  }
  const diffMin = Math.floor(diffSec / 60);
  if (diffMin < 60) {
    return `${diffMin}m`;
  }
  const diffHour = Math.floor(diffMin / 60);
  if (diffHour < 24) {
    return `${diffHour}h`;
  }
  const d = new Date(ts);
  const months: Array<string> = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return `${months[d.getMonth()]} ${d.getDate()}`;
}

/**
 * 格式化单轮工作时长（与 Paseo Windows/Desktop `formatDuration` 完全一致）：
 * - < 60s: 整秒（"35s"）
 * - < 60m: 分/秒（"2m" / "2m 12s"）
 * - >= 60m: 时/分（"1h" / "1h 5m"）
 */
export function formatTurnDuration(durationMs: number): string {
  if (!isFinite(durationMs) || durationMs < 0) {
    return '0s';
  }
  const totalSeconds = durationMs / 1000;
  if (totalSeconds < 60) {
    return `${Math.floor(totalSeconds)}s`;
  }
  const totalMinutes = Math.floor(totalSeconds / 60);
  if (totalMinutes < 60) {
    const seconds = Math.floor(totalSeconds) % 60;
    return seconds === 0 ? `${totalMinutes}m` : `${totalMinutes}m ${seconds}s`;
  }
  const hours = Math.floor(totalMinutes / 60);
  const remMinutes = totalMinutes % 60;
  return remMinutes === 0 ? `${hours}h` : `${hours}h ${remMinutes}m`;
}

export function formatTurnWorkedLabel(durationMs: number): string {
  return `工作了 ${formatTurnDuration(durationMs)}`;
}

export function formatTurnCompletedTimestamp(timestampMs: number): string {
  if (!isFinite(timestampMs) || timestampMs <= 0) {
    return '';
  }
  const d = new Date(timestampMs);
  const now = new Date();
  const pad2 = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
  const hm = `${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
  const isSameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  if (isSameDay) {
    return hm;
  }
  if (d.getFullYear() === now.getFullYear()) {
    return `${d.getMonth() + 1}月${d.getDate()}日 ${hm}`;
  }
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()} ${hm}`;
}

function parseTimelineTimestampMs(isoStr: string): number {
  if (!isoStr || isoStr.length === 0) {
    return 0;
  }
  const ts = Date.parse(isoStr);
  return isFinite(ts) && ts > 0 ? ts : 0;
}

function isTimelineItemTrigger(item: TimelineMessageItem): boolean {
  return item.isTurnTrigger || item.kind === 'user';
}

function continuesVisualTurn(prev: TimelineMessageItem, next: TimelineMessageItem): boolean {
  if (next.kind === 'user') {
    return false;
  }
  if (prev.turnId.length > 0 && next.turnId.length > 0) {
    return prev.turnId === next.turnId;
  }
  return !isTimelineItemTrigger(next);
}

/**
 * 计算每个已完成轮次的工作时长（对齐 Paseo Desktop `deriveStreamTurnTiming` + `findTurnFooterSource`）。
 * 仅挂载到每轮的最后一条 `assistant` 回复上，避免多步中间回复重复显示总耗时。
 */
export function deriveCompletedTurnDurations(
  entries: Array<TimelineMessageItem>,
  isTurnActive: boolean
): Map<string, TurnDurationInfo> {
  const result: Map<string, TurnDurationInfo> = new Map<string, TurnDurationInfo>();
  let triggerAtMs = 0;
  let lastItemAtMs = 0;
  let lastAssistantKey = '';
  let previousItem: TimelineMessageItem | null = null;

  const closeCurrentTurn = (): void => {
    if (lastAssistantKey.length === 0 || lastItemAtMs <= 0) {
      return;
    }
    const durationMs = triggerAtMs > 0 ? Math.max(0, lastItemAtMs - triggerAtMs) : -1;
    result.set(lastAssistantKey, new TurnDurationInfo(lastItemAtMs, durationMs));
  };

  for (let i = 0; i < entries.length; i++) {
    const item = entries[i];
    const trigger = isTimelineItemTrigger(item);
    const startsNew = previousItem === null || !continuesVisualTurn(previousItem, item);
    if (startsNew) {
      closeCurrentTurn();
      triggerAtMs = trigger ? parseTimelineTimestampMs(item.timestamp) : 0;
      lastItemAtMs = 0;
      lastAssistantKey = '';
    }
    const itemTs = parseTimelineTimestampMs(item.timestamp);
    if (itemTs > 0) {
      lastItemAtMs = lastItemAtMs > 0 ? Math.max(lastItemAtMs, itemTs) : itemTs;
    }
    if (!trigger && item.kind === 'assistant') {
      lastAssistantKey = item.key;
    }
    previousItem = item;
  }

  if (!isTurnActive) {
    closeCurrentTurn();
  }
  return result;
}

export function guessMimeType(fileName: string, isImageHint: boolean): string {
  const lower = fileName.toLowerCase();
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    return 'image/jpeg';
  }
  if (lower.endsWith('.png')) {
    return 'image/png';
  }
  if (lower.endsWith('.webp')) {
    return 'image/webp';
  }
  if (lower.endsWith('.gif')) {
    return 'image/gif';
  }
  if (lower.endsWith('.pdf')) {
    return 'application/pdf';
  }
  if (lower.endsWith('.md')) {
    return 'text/markdown';
  }
  if (lower.endsWith('.txt') || lower.endsWith('.log')) {
    return 'text/plain';
  }
  if (lower.endsWith('.json')) {
    return 'application/json';
  }
  if (lower.endsWith('.csv')) {
    return 'text/csv';
  }
  if (lower.endsWith('.doc')) {
    return 'application/msword';
  }
  if (lower.endsWith('.docx')) {
    return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  }
  if (lower.endsWith('.xls') || lower.endsWith('.xlsx')) {
    return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  }
  if (lower.endsWith('.zip')) {
    return 'application/zip';
  }
  return isImageHint ? 'image/jpeg' : 'application/octet-stream';
}

export type AgyQuotaDisplayMode = 'used' | 'remaining';
export type AgySwitchJobStatus = 'idle' | 'running' | 'success' | 'error';

export class AgyQuotaWindowItem {
  id: string = '';
  label: string = '';
  hasUsedPct: boolean = false;
  usedPct: number = 0;
  hasRemainingPct: boolean = false;
  remainingPct: number = 0;
  resetsAt: string = '';
  disabled: boolean = false;

  public clone(): AgyQuotaWindowItem {
    const c = new AgyQuotaWindowItem();
    c.id = this.id;
    c.label = this.label;
    c.hasUsedPct = this.hasUsedPct;
    c.usedPct = this.usedPct;
    c.hasRemainingPct = this.hasRemainingPct;
    c.remainingPct = this.remainingPct;
    c.resetsAt = this.resetsAt;
    c.disabled = this.disabled;
    return c;
  }

  public getDisplayPct(mode: AgyQuotaDisplayMode): number | null {
    if (mode === 'used') {
      return this.hasUsedPct ? this.usedPct : null;
    }
    return this.hasRemainingPct ? this.remainingPct : null;
  }
}

export class AgyQuotaPoolItem {
  id: string = '';
  label: string = '';
  windows: Array<AgyQuotaWindowItem> = [];

  public clone(): AgyQuotaPoolItem {
    const c = new AgyQuotaPoolItem();
    c.id = this.id;
    c.label = this.label;
    for (let i = 0; i < this.windows.length; i++) {
      c.windows.push(this.windows[i].clone());
    }
    return c;
  }
}

export class AgyQuotaBarRow {
  poolId: string = '';
  poolLabel: string = '';
  window: AgyQuotaWindowItem = new AgyQuotaWindowItem();

  constructor(poolId: string, poolLabel: string, window: AgyQuotaWindowItem) {
    this.poolId = poolId;
    this.poolLabel = poolLabel;
    this.window = window;
  }

  public getKey(): string {
    return `${this.poolId}_${this.window.id}`;
  }
}

export class AgyAccountItem {
  accountNumber: number = 0;
  email: string = '';
  alias: string = '';
  active: boolean = false;
  disabled: boolean = false;
  quarantined: boolean = false;
  quarantineReason: string = '';
  usageStatus: string = 'unknown'; // 'ok' | 'expired' | 'no-token' | 'error' | 'unknown'
  usageError: string = '';
  planLabel: string = '';
  pools: Array<AgyQuotaPoolItem> = [];
  checkedAt: string = '';

  public getDisplayName(): string {
    return this.alias.trim().length > 0 ? this.alias.trim() : this.email;
  }

  public getFooterLabel(): string {
    return this.alias.trim().length > 0 ? this.email : `账号 #${this.accountNumber}`;
  }

  public getVisibleQuotaRows(): Array<AgyQuotaBarRow> {
    const rows: Array<AgyQuotaBarRow> = [];
    for (let i = 0; i < this.pools.length; i++) {
      const pool = this.pools[i];
      for (let j = 0; j < pool.windows.length; j++) {
        const win = pool.windows[j];
        if (win.disabled) {
          continue;
        }
        if (!win.hasUsedPct && !win.hasRemainingPct) {
          continue;
        }
        rows.push(new AgyQuotaBarRow(pool.id, pool.label, win));
      }
    }
    return rows;
  }

  public getUsageErrorMessage(): string {
    if (this.usageStatus === 'ok') {
      return '';
    }
    if (this.usageError.trim().length > 0) {
      return this.usageError.trim();
    }
    return this.usageStatus === 'expired' ? '登录已过期' : '额度不可用';
  }

  public getRenderKey(
    mode: AgyQuotaDisplayMode,
    switching: boolean,
    deleting: boolean,
    confirmDelete: boolean,
    reloginPhase: string,
    reloginMessage: string,
    tickBucket: number
  ): string {
    let pctSig = '';
    for (let i = 0; i < this.pools.length; i++) {
      const p = this.pools[i];
      for (let j = 0; j < p.windows.length; j++) {
        const w = p.windows[j];
        pctSig += `${p.id}:${w.id}:${w.hasUsedPct ? Math.round(w.usedPct) : -1}:${w.hasRemainingPct ? Math.round(w.remainingPct) : -1}:${w.resetsAt}|`;
      }
    }
    return `agy_${this.accountNumber}_${this.active}_${this.disabled}_${this.quarantined}_${this.usageStatus}_${this.usageError}_${this.checkedAt}_${this.planLabel}_${mode}_${switching}_${deleting}_${confirmDelete}_${reloginPhase}_${reloginMessage}_${tickBucket}_${pctSig}`;
  }

  public clone(): AgyAccountItem {
    const c = new AgyAccountItem();
    c.accountNumber = this.accountNumber;
    c.email = this.email;
    c.alias = this.alias;
    c.active = this.active;
    c.disabled = this.disabled;
    c.quarantined = this.quarantined;
    c.quarantineReason = this.quarantineReason;
    c.usageStatus = this.usageStatus;
    c.usageError = this.usageError;
    c.planLabel = this.planLabel;
    c.checkedAt = this.checkedAt;
    for (let i = 0; i < this.pools.length; i++) {
      c.pools.push(this.pools[i].clone());
    }
    return c;
  }
}

export class AgyRunningInstanceItem {
  pid: number = 0;
  mode: string = '';
  cwd: string = '';
  hasAccountNumber: boolean = false;
  accountNumber: number = 0;

  public clone(): AgyRunningInstanceItem {
    const c = new AgyRunningInstanceItem();
    c.pid = this.pid;
    c.mode = this.mode;
    c.cwd = this.cwd;
    c.hasAccountNumber = this.hasAccountNumber;
    c.accountNumber = this.accountNumber;
    return c;
  }
}

export class AgyAccountsPayload {
  available: boolean = true;
  installHint: string = '';
  error: string = '';
  backend: string = '';
  hasActiveNumber: boolean = false;
  activeNumber: number = 0;
  accounts: Array<AgyAccountItem> = [];
  runningInstances: Array<AgyRunningInstanceItem> = [];
  fetchedAt: string = '';
  refreshedAt: string = '';

  public getActiveAccount(): AgyAccountItem | null {
    for (let i = 0; i < this.accounts.length; i++) {
      if (this.accounts[i].active) {
        return this.accounts[i];
      }
    }
    return null;
  }

  public clone(): AgyAccountsPayload {
    const c = new AgyAccountsPayload();
    c.available = this.available;
    c.installHint = this.installHint;
    c.error = this.error;
    c.backend = this.backend;
    c.hasActiveNumber = this.hasActiveNumber;
    c.activeNumber = this.activeNumber;
    c.fetchedAt = this.fetchedAt;
    c.refreshedAt = this.refreshedAt;
    for (let i = 0; i < this.accounts.length; i++) {
      c.accounts.push(this.accounts[i].clone());
    }
    for (let i = 0; i < this.runningInstances.length; i++) {
      c.runningInstances.push(this.runningInstances[i].clone());
    }
    return c;
  }
}

export class AgySwitchStatus {
  status: AgySwitchJobStatus = 'idle';
  hasNumber: boolean = false;
  accountNumber: number = 0;
  stage: string = '';
  message: string = '';
  updatedAt: string = '';
}

export class AgySwitchStartResult {
  ok: boolean = false;
  started: boolean = false;
  message: string = '';
}

export class AgyLoginCommandResult {
  ok: boolean = false;
  command: string = '';
  args: Array<string> = [];
  message: string = '';
  node: string = '';
}

export class AgyAccountMutationResult {
  ok: boolean = false;
  message: string = '';
  payload: AgyAccountsPayload | null = null;
}

export class AgyAccountsDisplaySettings {
  displayMode: AgyQuotaDisplayMode = 'used';
  refreshIntervalMinutes: number = AGY_DEFAULT_REFRESH_INTERVAL_MINUTES;
  revision: string = '';
  ready: boolean = false;
}

export function formatAgyRefreshInterval(minutes: number): string {
  if (minutes <= 0) {
    return '已关闭';
  }
  if (minutes < 60) {
    return `每 ${minutes} 分钟`;
  }
  if (minutes % 60 === 0) {
    const hours = Math.floor(minutes / 60);
    return `每 ${hours} 小时`;
  }
  return `每 ${minutes} 分钟`;
}

export function formatAgyPctLabel(pct: number, mode: AgyQuotaDisplayMode): string {
  const clamped = Math.max(0, Math.min(100, Math.round(pct)));
  return mode === 'used' ? `已使用 ${clamped}%` : `剩余 ${clamped}%`;
}

export function formatAgyResetLabel(iso: string, nowMs: number): string {
  if (iso.trim().length === 0) {
    return '';
  }
  const targetMs = Date.parse(iso);
  if (Number.isNaN(targetMs)) {
    return '';
  }
  const diffMs = targetMs - nowMs;
  if (diffMs <= 0) {
    return '正在重置';
  }
  const minuteMs = 60000;
  const hourMs = 60 * minuteMs;
  const dayMs = 24 * hourMs;
  const days = Math.floor(diffMs / dayMs);
  const hours = Math.floor((diffMs % dayMs) / hourMs);
  const minutes = Math.floor((diffMs % hourMs) / minuteMs);
  if (days === 1 && hours === 0) {
    return '将在 24小时后重置';
  }
  if (days > 0) {
    return hours > 0 ? `将在 ${days}天${hours}小时后重置` : `将在 ${days}天后重置`;
  }
  if (hours > 0) {
    return minutes > 0 ? `将在 ${hours}小时${minutes}分钟后重置` : `将在 ${hours}小时后重置`;
  }
  return `将在 ${minutes}分钟后重置`;
}

export function formatAgyResetTime(iso: string, nowMs: number): string {
  if (iso.trim().length === 0) {
    return '';
  }
  const targetMs = Date.parse(iso);
  if (Number.isNaN(targetMs)) {
    return '';
  }
  if (targetMs - nowMs <= 0) {
    return '';
  }
  const at = new Date(targetMs);
  const nowDate = new Date(nowMs);
  const pad2 = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
  const timeText = `${pad2(at.getHours())}:${pad2(at.getMinutes())}`;
  const atDayStart = new Date(at.getFullYear(), at.getMonth(), at.getDate()).getTime();
  const nowDayStart = new Date(nowDate.getFullYear(), nowDate.getMonth(), nowDate.getDate()).getTime();
  const dayDiff = Math.round((atDayStart - nowDayStart) / 86400000);
  if (dayDiff === 0) {
    return timeText;
  }
  const weekdays: Array<string> = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
  const wd = weekdays[at.getDay()];
  if (dayDiff <= 6) {
    return `${wd} ${timeText}`;
  }
  return `${at.getMonth() + 1}月${at.getDate()}日 ${wd} ${timeText}`;
}

export function formatAgyFreshness(iso: string, nowMs: number): string {
  if (iso.trim().length === 0) {
    return '';
  }
  const ts = Date.parse(iso);
  if (Number.isNaN(ts)) {
    return '';
  }
  const diffMs = nowMs - ts;
  if (diffMs < 60000) {
    return '更新于 刚刚';
  }
  const diffMin = Math.floor(diffMs / 60000);
  if (diffMin < 60) {
    return `更新于 ${diffMin}分钟前`;
  }
  const diffHours = Math.floor(diffMin / 60);
  if (diffHours < 24) {
    return `更新于 ${diffHours}小时前`;
  }
  const diffDays = Math.floor(diffHours / 24);
  return `更新于 ${diffDays}天前`;
}
