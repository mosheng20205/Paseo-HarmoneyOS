import { TimelineMessageItem } from '../model/PaseoModels';

export type TimelineDisplayKind = 'item' | 'work_group';

export class TimelineDisplayEntry {
  kind: TimelineDisplayKind = 'item';
  key: string = '';
  item: TimelineMessageItem | null = null;
  timelineIndex: number = -1;
  items: Array<TimelineMessageItem> = [];
  timelineIndices: Array<number> = [];
  summaryLabel: string = '';
  hasFailure: boolean = false;
  isRunning: boolean = false;

  public static fromItem(item: TimelineMessageItem, timelineIndex: number): TimelineDisplayEntry {
    const entry = new TimelineDisplayEntry();
    entry.kind = 'item';
    entry.key = item.key;
    entry.item = item;
    entry.timelineIndex = timelineIndex;
    return entry;
  }

  public static fromWorkGroup(
    items: Array<TimelineMessageItem>,
    timelineIndices: Array<number>,
    isRunning: boolean
  ): TimelineDisplayEntry {
    const entry = new TimelineDisplayEntry();
    entry.kind = 'work_group';
    entry.key = items.length > 0 ? `wg_${items[0].key}` : 'wg_empty';
    entry.items = items;
    entry.timelineIndices = timelineIndices;
    entry.isRunning = isRunning;
    entry.summaryLabel = summarizeWorkGroupItems(items, isRunning);
    let failed = false;
    for (let i = 0; i < items.length; i++) {
      const st = items[i].status.trim().toLowerCase();
      if (st === 'failed' || st === 'error' || st === 'canceled') {
        failed = true;
        break;
      }
    }
    entry.hasFailure = failed;
    return entry;
  }
}

function isSearchToolName(normalizedName: string): boolean {
  if (normalizedName.length === 0) {
    return false;
  }
  if (
    normalizedName === 'search' ||
    normalizedName === 'grep' ||
    normalizedName === 'glob' ||
    normalizedName === 'ripgrep' ||
    normalizedName === 'grep_search' ||
    normalizedName === 'find_by_name' ||
    normalizedName === 'search_files' ||
    normalizedName === 'list_dir' ||
    normalizedName === 'web_search' ||
    normalizedName === 'llm_context'
  ) {
    return true;
  }
  return normalizedName.endsWith('_web_search') ||
    normalizedName.endsWith('.web_search') ||
    normalizedName.endsWith(':web_search') ||
    normalizedName.endsWith('/web_search') ||
    normalizedName.endsWith('_llm_context') ||
    normalizedName.endsWith('.llm_context') ||
    normalizedName.endsWith(':llm_context') ||
    normalizedName.endsWith('/llm_context');
}

export function resolveCanonicalToolType(item: TimelineMessageItem): string {
  if (item.kind === 'reasoning') {
    return 'thinking';
  }
  const explicit = item.toolType.trim().toLowerCase();
  if (
    explicit === 'shell' ||
    explicit === 'read' ||
    explicit === 'edit' ||
    explicit === 'write' ||
    explicit === 'search' ||
    explicit === 'fetch' ||
    explicit === 'plan' ||
    explicit === 'plain_text'
  ) {
    return explicit;
  }

  const name = item.title.trim().toLowerCase();
  if (isSearchToolName(name)) {
    return 'search';
  }
  if (
    name === 'shell' ||
    name === 'bash' ||
    name === 'sh' ||
    name === 'exec' ||
    name === 'exec_command' ||
    name === 'run_command' ||
    name === 'run_terminal_cmd' ||
    name === 'terminal' ||
    name === 'powershell' ||
    name === 'cmd'
  ) {
    return 'shell';
  }
  if (
    name === 'read' ||
    name === 'read_file' ||
    name === 'view_file' ||
    name === 'read_file_content' ||
    name === 'cat'
  ) {
    return 'read';
  }
  if (
    name === 'write' ||
    name === 'write_file' ||
    name === 'write_to_file' ||
    name === 'create_file'
  ) {
    return 'write';
  }
  if (
    name === 'edit' ||
    name === 'edit_file' ||
    name === 'replace_file_content' ||
    name === 'multi_replace_file_content' ||
    name === 'apply_patch' ||
    name === 'str_replace' ||
    name === 'patch'
  ) {
    return 'edit';
  }
  if (
    name === 'fetch' ||
    name === 'web_fetch' ||
    name === 'read_url_content' ||
    name === 'http_get'
  ) {
    return 'fetch';
  }
  return 'other';
}

export function getCompactWorkRowLabel(item: TimelineMessageItem): string {
  const canonical = resolveCanonicalToolType(item);
  if (canonical === 'thinking') {
    return 'Thinking';
  }
  if (canonical === 'shell') {
    return 'Shell';
  }
  if (canonical === 'read') {
    return 'Read';
  }
  if (canonical === 'edit') {
    return 'Edit';
  }
  if (canonical === 'write') {
    return 'Write';
  }
  if (canonical === 'search') {
    return 'Search';
  }
  if (canonical === 'fetch') {
    return 'Fetch';
  }
  const title = item.title.trim();
  return title.length > 0 ? title : 'Tool';
}

export function getCompactWorkRowPreview(item: TimelineMessageItem): string {
  if (item.kind === 'reasoning') {
    return '';
  }
  const raw = item.text.trim().length > 0 ? item.text : item.toolTarget;
  return raw.replace(/\s+/g, ' ').trim();
}

export function isWorkGroupableItem(item: TimelineMessageItem): boolean {
  if (item.kind === 'reasoning') {
    return true;
  }
  if (item.kind !== 'tool' || item.isTurnTrigger) {
    return false;
  }
  const canonical = resolveCanonicalToolType(item);
  if (canonical === 'plan') {
    return false;
  }
  if (item.title.trim().toLowerCase() === 'speak') {
    return false;
  }
  return true;
}

export function summarizeWorkGroupItems(
  items: Array<TimelineMessageItem>,
  isRunning: boolean = false
): string {
  const editedFiles: Set<string> = new Set<string>();
  const readFiles: Set<string> = new Set<string>();
  let thoughtCount = 0;
  let commandCount = 0;
  let searchCount = 0;
  let otherToolCount = 0;

  for (let i = 0; i < items.length; i++) {
    const item = items[i];
    if (item.kind === 'reasoning') {
      thoughtCount += 1;
      continue;
    }
    if (item.isTurnTrigger) {
      continue;
    }
    const canonical = resolveCanonicalToolType(item);
    const target = item.toolTarget.trim().length > 0
      ? item.toolTarget.trim()
      : (item.text.trim().length > 0 ? item.text.trim() : item.key);
    if (canonical === 'edit' || canonical === 'write') {
      editedFiles.add(target);
    } else if (canonical === 'shell') {
      commandCount += 1;
    } else if (canonical === 'read') {
      readFiles.add(target);
    } else if (canonical === 'search') {
      searchCount += 1;
    } else {
      otherToolCount += 1;
    }
  }

  const parts: Array<string> = [];
  if (editedFiles.size > 0) {
    parts.push(`编辑了 ${editedFiles.size} 个文件`);
  }
  if (commandCount > 0) {
    parts.push(`运行了 ${commandCount} 个命令`);
  }
  if (readFiles.size > 0) {
    parts.push(`读取了 ${readFiles.size} 个文件`);
  }
  if (searchCount > 0) {
    parts.push(`搜索了 ${searchCount} 次`);
  }
  if (otherToolCount > 0) {
    parts.push(`使用了 ${otherToolCount} 个其他工具`);
  }

  if (parts.length === 0) {
    if (thoughtCount > 0) {
      return isRunning ? '思考中…' : '已思考';
    }
    return isRunning ? '执行中…' : '查看过程详情';
  }
  if (parts.length === 1) {
    return parts[0];
  }
  if (parts.length === 2) {
    return `${parts[0]} 并 ${parts[1]}`;
  }
  const headParts: Array<string> = [];
  for (let i = 0; i < parts.length - 1; i++) {
    headParts.push(parts[i]);
  }
  return `${headParts.join('，')} 并 ${parts[parts.length - 1]}`;
}

export function buildTimelineDisplayEntries(
  timeline: Array<TimelineMessageItem>,
  alwaysExpandReasoning: boolean,
  isAgentRunning: boolean
): Array<TimelineDisplayEntry> {
  const entries: Array<TimelineDisplayEntry> = [];
  if (timeline.length === 0) {
    return entries;
  }

  if (alwaysExpandReasoning) {
    for (let i = 0; i < timeline.length; i++) {
      entries.push(TimelineDisplayEntry.fromItem(timeline[i], i));
    }
    return entries;
  }

  let pendingItems: Array<TimelineMessageItem> = [];
  let pendingIndices: Array<number> = [];

  const flushPending = (): void => {
    if (pendingItems.length === 0) {
      return;
    }
    let groupRunning = false;
    if (isAgentRunning) {
      const lastIdx = pendingIndices[pendingIndices.length - 1];
      if (lastIdx === timeline.length - 1) {
        groupRunning = true;
      } else {
        for (let k = 0; k < pendingItems.length; k++) {
          const st = pendingItems[k].status.trim().toLowerCase();
          if (st === 'running' || st === 'pending' || st === 'in_progress') {
            groupRunning = true;
            break;
          }
        }
      }
    }
    entries.push(TimelineDisplayEntry.fromWorkGroup(pendingItems, pendingIndices, groupRunning));
    pendingItems = [];
    pendingIndices = [];
  };

  for (let i = 0; i < timeline.length; i++) {
    const item = timeline[i];
    if (isWorkGroupableItem(item)) {
      pendingItems.push(item);
      pendingIndices.push(i);
    } else {
      // 任意 assistant 回复、todo 计划卡片、user 消息等均立即断开分段
      flushPending();
      entries.push(TimelineDisplayEntry.fromItem(item, i));
    }
  }
  flushPending();
  return entries;
}
