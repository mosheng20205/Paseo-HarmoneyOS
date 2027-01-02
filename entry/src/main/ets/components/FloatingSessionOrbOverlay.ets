import { curves } from '@kit.ArkUI';
import {
  AgentSummary,
  APP_STORAGE_FLOATING_ORB_POS_JSON,
  APP_STORAGE_FLOATING_ORB_RESET_SEQ,
  BotSummary,
  FloatingOrbEdge,
  FloatingOrbPosition,
  formatRelativeTime,
  getStateBucketPriority,
  NativeProfileStore,
  SessionStateBucket,
  WorkspaceSummary
} from '../model/PaseoModels';
import { PaseoColors, PaseoRadius, PaseoType } from '../theme/DesignTokens';
import { SessionStatusIndicator } from './SessionStatusIndicator';

type OrbPanelFilterTab = 'all' | 'running' | 'unread';

class OrbSessionEntry {
  key: string = '';
  agentId: string = '';
  bucket: SessionStateBucket = 'done';
  primaryTitle: string = '';
  secondaryMeta: string = '';
  provider: string = '';
  updatedAt: string = '';
  pendingPermissionCount: number = 0;
  isBot: boolean = false;
  isTeam: boolean = false;
  botColor: string = '';
  bot: BotSummary | null = null;
}

const ORB_VISUAL_SIZE_VP = 50;
const ORB_BOX_SIZE_VP = 60;
const ORB_EDGE_MARGIN_VP = 10;
const ORB_TOP_MARGIN_VP = 12;
const ORB_BOTTOM_MARGIN_VP = 16;
const CLICK_SUPPRESS_AFTER_DRAG_MS = 220;

/**
 * 全应用可拖动贴边会话悬浮球（替代原顶部应用内灵动岛）：
 * 1. 收起态：可在全 App（首页、聊天页等）任意拖动，松手后通过弹簧动效自动贴靠左/右边缘并记住位置；
 *    - 有「进行中」（needs_input / running / waiting）或「已完成未读」（failed / attention）会话时以清晰语义角标与动态环提示；
 *    - 当两者均为 0 时保持低存在感半透明常驻，随时可拖动或点开。
 * 2. 展开态：点击悬浮球打开会话速览面板，聚焦展示「运行中」与「已完成未读（含出错未读）」会话，
 *    点击任意会话即可跨页直达（待审批自动定位审批面板，未读项进入后自动消除未读）。
 */
@Component
export struct FloatingSessionOrbOverlay {
  @Prop @Watch('syncSessionBuckets') agents: Array<AgentSummary> = [];
  @Prop @Watch('syncSessionBuckets') bots: Array<BotSummary> = [];
  @Prop workspaces: Array<WorkspaceSummary> = [];
  @Prop currentViewingAgentId: string = '';
  @Prop orbEnabled: boolean = true;
  @Link expanded: boolean;

  @StorageProp('paseo_safe_top') @Watch('onWindowMetricsChanged') safeTop: number = 36;
  @StorageProp('paseo_safe_bottom') @Watch('onWindowMetricsChanged') safeBottom: number = 28;
  @StorageProp('paseo_keyboard_height') @Watch('onWindowMetricsChanged') keyboardHeight: number = 0;
  @StorageProp('paseo_window_width') @Watch('onWindowMetricsChanged') windowWidth: number = 360;
  @StorageProp('paseo_window_height') @Watch('onWindowMetricsChanged') windowHeight: number = 780;
  @StorageProp('paseo_breakpoint') breakpoint: string = 'sm';
  @StorageProp(APP_STORAGE_FLOATING_ORB_POS_JSON) savedPosJson: string = '';
  @StorageProp(APP_STORAGE_FLOATING_ORB_RESET_SEQ) @Watch('onResetPositionRequested') resetPosSeq: number = 0;

  @State private filterTab: OrbPanelFilterTab = 'all';
  @State private dockedSide: FloatingOrbEdge = 'right';
  @State private posX: number = 290;
  @State private posY: number = 460;
  @State private isDragging: boolean = false;
  @State private isPressed: boolean = false;

  // 由 @Watch('syncSessionBuckets') 派生维护的响应式分组，确保 ArkUI 实时刷新且拖动时零重复排序
  @State private runningEntries: Array<OrbSessionEntry> = [];
  @State private unreadEntries: Array<OrbSessionEntry> = [];
  @State private runningCount: number = 0;
  @State private unreadCount: number = 0;
  @State private needsInputCount: number = 0;
  @State private failedCount: number = 0;
  @State private leadRunningBucket: SessionStateBucket = 'done';

  private savedYRatio: number = 0.68;
  private dragStartX: number = 0;
  private dragStartY: number = 0;
  private dragStartFingerX: number = 0;
  private dragStartFingerY: number = 0;
  private dragUseFingerCoords: boolean = false;
  private lastDragEndTime: number = 0;

  onSelectAgent: (agentId: string, title: string, focusPermission: boolean) => void =
    (_agentId: string, _title: string, _focusPermission: boolean) => {};

  onSelectBot: (bot: BotSummary) => void = (_bot: BotSummary) => {};

  onPersistPosition: (pos: FloatingOrbPosition) => void = (_pos: FloatingOrbPosition) => {};

  aboutToAppear(): void {
    const initial = NativeProfileStore.parseFloatingOrbPositionJson(this.savedPosJson);
    this.dockedSide = initial.side;
    this.savedYRatio = initial.yRatio;
    this.applyDockedCoordinates(false);
    this.syncSessionBuckets();
  }

  private getAvailWidth(): number {
    return this.windowWidth > 0 ? this.windowWidth : 360;
  }

  private getAvailHeight(): number {
    const raw = this.windowHeight > 0 ? this.windowHeight : 780;
    return Math.max(260, raw - this.keyboardHeight);
  }

  private getMinX(): number {
    return ORB_EDGE_MARGIN_VP;
  }

  private getMaxX(): number {
    return Math.max(this.getMinX(), this.getAvailWidth() - ORB_BOX_SIZE_VP - ORB_EDGE_MARGIN_VP);
  }

  private getMinY(): number {
    return Math.max(16, this.safeTop) + ORB_TOP_MARGIN_VP;
  }

  private getMaxY(): number {
    const bottomReserve = this.keyboardHeight > 0
      ? 12
      : (Math.max(12, this.safeBottom) + ORB_BOTTOM_MARGIN_VP);
    return Math.max(this.getMinY(), this.getAvailHeight() - ORB_BOX_SIZE_VP - bottomReserve);
  }

  private clamp(value: number, minVal: number, maxVal: number): number {
    if (value < minVal) {
      return minVal;
    }
    if (value > maxVal) {
      return maxVal;
    }
    return value;
  }

  private computeSnapX(side: FloatingOrbEdge): number {
    return side === 'left' ? this.getMinX() : this.getMaxX();
  }

  private computeYFromRatio(ratio: number): number {
    const minY = this.getMinY();
    const maxY = this.getMaxY();
    const clampedRatio = this.clamp(ratio, 0, 1);
    return Math.round(minY + (maxY - minY) * clampedRatio);
  }

  private computeRatioFromY(y: number): number {
    const minY = this.getMinY();
    const maxY = this.getMaxY();
    const span = maxY - minY;
    if (span <= 1) {
      return this.savedYRatio;
    }
    return this.clamp((y - minY) / span, 0, 1);
  }

  private applyDockedCoordinates(animated: boolean): void {
    const targetX = this.computeSnapX(this.dockedSide);
    const targetY = this.computeYFromRatio(this.savedYRatio);
    if (!animated) {
      this.posX = targetX;
      this.posY = targetY;
      return;
    }
    try {
      this.getUIContext().animateTo(
        { curve: curves.springMotion(0.32, 0.84) },
        () => {
          this.posX = targetX;
          this.posY = targetY;
        }
      );
    } catch (_e) {
      this.posX = targetX;
      this.posY = targetY;
    }
  }

  private onWindowMetricsChanged(): void {
    if (this.isDragging) {
      return;
    }
    this.applyDockedCoordinates(true);
  }

  private onResetPositionRequested(): void {
    if (this.resetPosSeq <= 0) {
      return;
    }
    const def = new FloatingOrbPosition();
    this.dockedSide = def.side;
    this.savedYRatio = def.yRatio;
    this.applyDockedCoordinates(true);
  }

  private handlePanStart(event: GestureEvent): void {
    this.isDragging = true;
    this.isPressed = true;
    this.dragStartX = this.posX;
    this.dragStartY = this.posY;
    if (event.fingerList && event.fingerList.length > 0 && event.fingerList[0]) {
      this.dragStartFingerX = event.fingerList[0].globalX;
      this.dragStartFingerY = event.fingerList[0].globalY;
      this.dragUseFingerCoords = true;
    } else {
      this.dragUseFingerCoords = false;
    }
  }

  private handlePanUpdate(event: GestureEvent): void {
    let dx = event.offsetX;
    let dy = event.offsetY;
    if (this.dragUseFingerCoords && event.fingerList && event.fingerList.length > 0 && event.fingerList[0]) {
      dx = event.fingerList[0].globalX - this.dragStartFingerX;
      dy = event.fingerList[0].globalY - this.dragStartFingerY;
    }
    this.posX = this.clamp(this.dragStartX + dx, this.getMinX(), this.getMaxX());
    this.posY = this.clamp(this.dragStartY + dy, this.getMinY(), this.getMaxY());
  }

  private handlePanEnd(): void {
    if (!this.isDragging) {
      return;
    }
    this.isDragging = false;
    this.isPressed = false;
    this.dragUseFingerCoords = false;
    this.lastDragEndTime = Date.now();

    const centerX = this.posX + ORB_BOX_SIZE_VP / 2;
    const nextSide: FloatingOrbEdge = centerX < (this.getAvailWidth() / 2) ? 'left' : 'right';
    const clampedY = this.clamp(this.posY, this.getMinY(), this.getMaxY());
    const nextRatio = this.computeRatioFromY(clampedY);

    this.dockedSide = nextSide;
    this.savedYRatio = nextRatio;

    const snapX = this.computeSnapX(nextSide);
    try {
      this.getUIContext().animateTo(
        { curve: curves.springMotion(0.32, 0.82) },
        () => {
          this.posX = snapX;
          this.posY = clampedY;
        }
      );
    } catch (_e) {
      this.posX = snapX;
      this.posY = clampedY;
    }

    this.onPersistPosition(new FloatingOrbPosition(nextSide, nextRatio));
  }

  private shouldIgnoreClick(): boolean {
    if (this.isDragging) {
      return true;
    }
    return (Date.now() - this.lastDragEndTime) < CLICK_SUPPRESS_AFTER_DRAG_MS;
  }

  // ==================== 会话分类（仅运行中 + 已完成未读，融合普通会话与 Bot/Team） ====================

  private isRunningBucket(b: SessionStateBucket): boolean {
    return b === 'needs_input' || b === 'running' || b === 'waiting';
  }

  private isUnreadBucket(b: SessionStateBucket): boolean {
    return b === 'failed' || b === 'attention';
  }

  private findBotForAgent(ag: AgentSummary): BotSummary | null {
    const ownerBotId = ag.getOwnerBotId();
    for (let i = 0; i < this.bots.length; i++) {
      const bot = this.bots[i];
      if (bot.isArchived()) {
        continue;
      }
      if (!bot.isTeam && ownerBotId.length > 0 && bot.id === ownerBotId) {
        return bot;
      }
      if (bot.isTeam && ag.teamId.length > 0 && bot.id === ag.teamId) {
        return bot;
      }
      if (ag.id.length > 0 && (bot.agentId === ag.id || bot.unreadAgentId === ag.id)) {
        return bot;
      }
    }
    return null;
  }

  private findAgentForBot(bot: BotSummary): AgentSummary | null {
    const targetId = bot.unreadAgentId.length > 0 ? bot.unreadAgentId : bot.agentId;
    if (targetId.length > 0) {
      for (let i = 0; i < this.agents.length; i++) {
        if (this.agents[i].id === targetId && this.agents[i].archivedAt.length === 0 && !this.agents[i].background) {
          return this.agents[i];
        }
      }
    }
    for (let i = 0; i < this.agents.length; i++) {
      const ag = this.agents[i];
      if (ag.archivedAt.length > 0 || ag.background) {
        continue;
      }
      if (!bot.isTeam && ag.getOwnerBotId() === bot.id) {
        return ag;
      }
      if (bot.isTeam && ag.teamId === bot.id) {
        return ag;
      }
    }
    return null;
  }

  private buildSessionEntries(): Array<OrbSessionEntry> {
    const out: Array<OrbSessionEntry> = [];
    const coveredBotKeys = new Set<string>();

    for (let i = 0; i < this.agents.length; i++) {
      const ag = this.agents[i];
      if (ag.archivedAt.length > 0 || ag.background) {
        continue;
      }
      const matchedBot = this.findBotForAgent(ag);
      let bucket = ag.deriveStateBucket();
      if (matchedBot) {
        coveredBotKeys.add(`${matchedBot.isTeam ? 'team' : 'bot'}:${matchedBot.hostId}:${matchedBot.id}`);
        const botBucket = matchedBot.deriveStateBucket(ag);
        if (getStateBucketPriority(botBucket) < getStateBucketPriority(bucket)) {
          bucket = botBucket;
        }
      }
      if (!this.isRunningBucket(bucket) && !this.isUnreadBucket(bucket)) {
        continue;
      }
      const entry = new OrbSessionEntry();
      entry.key = `ag_${ag.id}`;
      entry.agentId = ag.id;
      entry.bucket = bucket;
      entry.primaryTitle = matchedBot && matchedBot.name.trim().length > 0
        ? matchedBot.name.trim()
        : this.getPrimaryTitle(ag);
      entry.secondaryMeta = matchedBot
        ? matchedBot.getRolePreview()
        : this.getSecondaryMetaText(ag);
      entry.provider = ag.provider;
      entry.updatedAt = ag.updatedAt || ag.createdAt;
      entry.pendingPermissionCount = ag.pendingPermissions.length;
      if (matchedBot) {
        entry.isBot = true;
        entry.isTeam = matchedBot.isTeam;
        entry.botColor = matchedBot.getAccentColor();
        entry.bot = matchedBot;
      }
      out.push(entry);
    }

    for (let i = 0; i < this.bots.length; i++) {
      const bot = this.bots[i];
      if (bot.isArchived() || bot.offline) {
        continue;
      }
      const botKey = `${bot.isTeam ? 'team' : 'bot'}:${bot.hostId}:${bot.id}`;
      if (coveredBotKeys.has(botKey)) {
        continue;
      }
      const linked = this.findAgentForBot(bot);
      const bucket = bot.deriveStateBucket(linked);
      if (!this.isRunningBucket(bucket) && !this.isUnreadBucket(bucket)) {
        continue;
      }
      const targetAgentId = bot.unreadAgentId.length > 0 ? bot.unreadAgentId : bot.agentId;
      const entry = new OrbSessionEntry();
      entry.key = `bot_${botKey}`;
      entry.agentId = targetAgentId;
      entry.bucket = bucket;
      entry.primaryTitle = bot.name.trim().length > 0 ? bot.name.trim() : (bot.isTeam ? 'Bot 团队' : 'Bot');
      entry.secondaryMeta = bot.getRolePreview();
      entry.provider = linked ? linked.provider : '';
      entry.updatedAt = linked ? (linked.updatedAt || linked.createdAt) : '';
      entry.pendingPermissionCount = linked ? linked.pendingPermissions.length : 0;
      entry.isBot = true;
      entry.isTeam = bot.isTeam;
      entry.botColor = bot.getAccentColor();
      entry.bot = bot;
      out.push(entry);
    }
    return out;
  }

  private countNeedsInput(runningList: Array<OrbSessionEntry>): number {
    let count = 0;
    for (let i = 0; i < runningList.length; i++) {
      if (runningList[i].bucket === 'needs_input') {
        count += 1;
      }
    }
    return count;
  }

  private countFailedUnread(unreadList: Array<OrbSessionEntry>): number {
    let count = 0;
    for (let i = 0; i < unreadList.length; i++) {
      if (unreadList[i].bucket === 'failed') {
        count += 1;
      }
    }
    return count;
  }

  private syncSessionBuckets(): void {
    const allEntries = this.buildSessionEntries();
    const running: Array<OrbSessionEntry> = [];
    const unread: Array<OrbSessionEntry> = [];
    for (let i = 0; i < allEntries.length; i++) {
      if (this.isRunningBucket(allEntries[i].bucket)) {
        running.push(allEntries[i]);
      } else if (this.isUnreadBucket(allEntries[i].bucket)) {
        unread.push(allEntries[i]);
      }
    }
    running.sort((a: OrbSessionEntry, b: OrbSessionEntry) => {
      const pa = getStateBucketPriority(a.bucket);
      const pb = getStateBucketPriority(b.bucket);
      if (pa !== pb) {
        return pa - pb;
      }
      return (Date.parse(b.updatedAt) || 0) - (Date.parse(a.updatedAt) || 0);
    });
    unread.sort((a: OrbSessionEntry, b: OrbSessionEntry) => {
      const fa = a.bucket === 'failed' ? 0 : 1;
      const fb = b.bucket === 'failed' ? 0 : 1;
      if (fa !== fb) {
        return fa - fb;
      }
      return (Date.parse(b.updatedAt) || 0) - (Date.parse(a.updatedAt) || 0);
    });
    this.runningEntries = running;
    this.unreadEntries = unread;
    this.runningCount = running.length;
    this.unreadCount = unread.length;
    this.needsInputCount = this.countNeedsInput(running);
    this.failedCount = this.countFailedUnread(unread);
    this.leadRunningBucket = this.getLeadRunningBucket(running);
  }

  private getLeadRunningBucket(runningList: Array<OrbSessionEntry>): SessionStateBucket {
    if (runningList.length === 0) {
      return 'done';
    }
    return runningList[0].bucket;
  }

  private formatBadgeNumber(count: number): string {
    return count > 99 ? '99+' : `${count}`;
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
    return null;
  }

  private getPrimaryTitle(ag: AgentSummary): string {
    const ws = this.findWorkspaceById(ag.workspaceId);
    if (ws && ws.getDisplayName().trim().length > 0) {
      return ws.getDisplayName().trim();
    }
    return ag.getDisplayTitle();
  }

  private getTabSubtitle(ag: AgentSummary): string {
    const ws = this.findWorkspaceById(ag.workspaceId);
    const wsName = ws ? ws.getDisplayName().trim() : '';
    const tabTitle = ag.getDisplayTitle().trim();
    if (wsName.length > 0 && tabTitle.length > 0 && tabTitle !== wsName) {
      return tabTitle;
    }
    return '';
  }

  private getProjectLabel(ag: AgentSummary): string {
    const ws = this.findWorkspaceById(ag.workspaceId);
    if (ws && ws.projectDisplayName.trim().length > 0) {
      return ws.projectDisplayName.trim();
    }
    if (ag.projectName.trim().length > 0) {
      return ag.projectName.trim();
    }
    return ag.getShortPath();
  }

  private getSecondaryMetaText(ag: AgentSummary): string {
    const sub = this.getTabSubtitle(ag);
    const proj = this.getProjectLabel(ag);
    if (sub.length > 0 && proj.length > 0) {
      return `${sub} · ${proj}`;
    }
    return sub.length > 0 ? sub : proj;
  }

  private buildOrbAccessibilityText(runningCount: number, unreadCount: number, needsInputCount: number): string {
    if (runningCount === 0 && unreadCount === 0) {
      return '会话悬浮球，当前没有运行中或已完成未读会话，轻点打开速览，拖动可移动位置';
    }
    const parts: Array<string> = ['会话悬浮球'];
    if (needsInputCount > 0) {
      parts.push(`${needsInputCount} 个待审批`);
    }
    if (runningCount > 0) {
      parts.push(`${runningCount} 个运行中`);
    }
    if (unreadCount > 0) {
      parts.push(`${unreadCount} 个已完成未读`);
    }
    parts.push('轻点查看并直达会话');
    return parts.join('，');
  }

  private toggleExpanded(next: boolean): void {
    const duration = next ? 200 : 140;
    try {
      this.getUIContext().animateTo(
        { duration: duration, curve: next ? Curve.EaseOut : Curve.EaseIn },
        () => {
          this.expanded = next;
          if (next) {
            this.filterTab = 'all';
          }
        }
      );
    } catch (_e) {
      this.expanded = next;
      if (next) {
        this.filterTab = 'all';
      }
    }
  }

  private handleSelectSession(entry: OrbSessionEntry): void {
    this.toggleExpanded(false);
    if (entry.agentId.length > 0) {
      this.onSelectAgent(entry.agentId, entry.primaryTitle, entry.bucket === 'needs_input');
      return;
    }
    if (entry.bot) {
      this.onSelectBot(entry.bot);
    }
  }

  // ==================== 悬浮球收起态视觉 ====================

  private getOrbBorderColor(runningCount: number, unreadCount: number, needsInputCount: number, failedCount: number): string {
    if (this.isDragging) {
      return PaseoColors.ACCENT;
    }
    if (needsInputCount > 0) {
      return PaseoColors.WARNING_BORDER;
    }
    if (runningCount > 0) {
      return PaseoColors.ACCENT_BORDER;
    }
    if (failedCount > 0) {
      return PaseoColors.DANGER_BORDER;
    }
    if (unreadCount > 0) {
      return PaseoColors.SUCCESS_BORDER;
    }
    return 'rgba(255, 255, 255, 0.18)';
  }

  private getOrbBackgroundColor(runningCount: number, unreadCount: number, needsInputCount: number, failedCount: number): string {
    if (this.isDragging) {
      return '#D92C2C2E';
    }
    if (needsInputCount > 0) {
      return '#E62B1F0B';
    }
    if (runningCount > 0) {
      return '#E6142030';
    }
    if (failedCount > 0) {
      return '#E62C1414';
    }
    if (unreadCount > 0) {
      return '#E60E2917';
    }
    return '#CC1C1C1E';
  }

  private getOrbOpacity(runningCount: number, unreadCount: number): number {
    if (this.isDragging || this.isPressed) {
      return 1;
    }
    if (runningCount === 0 && unreadCount === 0) {
      return 0.56;
    }
    return 0.96;
  }

  @Builder
  private floatingOrbView() {
    Stack({ alignContent: Alignment.Center }) {
      // Apple iOS AssistiveTouch 毛玻璃悬浮球（50×50vp，配合外层 60×60vp 热区满足 >=48vp 触控规范）
      Stack({ alignContent: Alignment.Center }) {
        if (this.runningCount > 0) {
          SessionStatusIndicator({
            bucket: this.leadRunningBucket,
            indicatorSize: 22
          })
        } else if (this.failedCount > 0) {
          SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
            .fontSize(22)
            .fontColor([PaseoColors.STATUS_DANGER])
        } else if (this.unreadCount > 0) {
          SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
            .fontSize(22)
            .fontColor([PaseoColors.STATUS_SUCCESS])
        } else {
          SymbolGlyph($r('sys.symbol.rectangle_stack'))
            .fontSize(19)
            .fontColor([PaseoColors.TEXT_PRIMARY])
        }
      }
      .width(ORB_VISUAL_SIZE_VP)
      .height(ORB_VISUAL_SIZE_VP)
      .borderRadius(ORB_VISUAL_SIZE_VP / 2)
      .backgroundColor(
        this.getOrbBackgroundColor(this.runningCount, this.unreadCount, this.needsInputCount, this.failedCount)
      )
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
      .border({
        width: this.isDragging ? 1.2 : 0.6,
        color: this.getOrbBorderColor(this.runningCount, this.unreadCount, this.needsInputCount, this.failedCount)
      })
      .shadow({
        radius: this.isDragging ? 24 : 18,
        color: 'rgba(0, 0, 0, 0.58)',
        offsetY: this.isDragging ? 8 : 5
      })

      // 右上角主数字徽章（Apple Notification Badge）
      if (this.unreadCount > 0) {
        Text(this.formatBadgeNumber(this.unreadCount))
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .textAlign(TextAlign.Center)
          .constraintSize({ minWidth: 18 })
          .height(18)
          .padding({ left: 5, right: 5 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.failedCount > 0 ? PaseoColors.DANGER_SOLID : PaseoColors.SUCCESS)
          .border({ width: 1.5, color: PaseoColors.BG_CANVAS })
          .position({ x: ORB_BOX_SIZE_VP - 21, y: 1 })
      } else if (this.runningCount > 0) {
        Text(this.formatBadgeNumber(this.runningCount))
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.needsInputCount > 0 ? PaseoColors.WARNING_CHIP_TEXT : '#FFFFFF')
          .textAlign(TextAlign.Center)
          .constraintSize({ minWidth: 18 })
          .height(18)
          .padding({ left: 5, right: 5 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.needsInputCount > 0 ? PaseoColors.WARNING_CHIP_BG : PaseoColors.ACCENT_BG)
          .border({ width: 1.5, color: PaseoColors.BG_CANVAS })
          .position({ x: ORB_BOX_SIZE_VP - 21, y: 1 })
      }

      // 当「运行中」与「已完成未读」同时存在时，右下角额外显示运行中数量小胶囊，两类数量一眼可分
      if (this.runningCount > 0 && this.unreadCount > 0) {
        Text(this.formatBadgeNumber(this.runningCount))
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.needsInputCount > 0 ? PaseoColors.WARNING_CHIP_TEXT : '#FFFFFF')
          .textAlign(TextAlign.Center)
          .constraintSize({ minWidth: 16 })
          .height(16)
          .padding({ left: 4, right: 4 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.needsInputCount > 0 ? PaseoColors.WARNING_CHIP_BG : PaseoColors.ACCENT_BG)
          .border({ width: 1.5, color: PaseoColors.BG_CANVAS })
          .position({ x: ORB_BOX_SIZE_VP - 20, y: ORB_BOX_SIZE_VP - 18 })
      }
    }
    .width(ORB_BOX_SIZE_VP)
    .height(ORB_BOX_SIZE_VP)
    .opacity(this.getOrbOpacity(this.runningCount, this.unreadCount))
    .scale({
      x: this.isDragging ? 1.06 : (this.isPressed ? 0.94 : 1),
      y: this.isDragging ? 1.06 : (this.isPressed ? 0.94 : 1)
    })
    .animation({ duration: 140, curve: Curve.EaseOut })
    .position({ x: this.posX, y: this.posY })
    .hitTestBehavior(HitTestMode.Default)
    .accessibilityText(this.buildOrbAccessibilityText(this.runningCount, this.unreadCount, this.needsInputCount))
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.isPressed = true;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        if (!this.isDragging) {
          this.isPressed = false;
        }
      }
    })
    .onClick(() => {
      if (this.shouldIgnoreClick()) {
        return;
      }
      this.toggleExpanded(true);
    })
    .parallelGesture(
      PanGesture({ fingers: 1, direction: PanDirection.All, distance: 6 })
        .onActionStart((event: GestureEvent) => {
          this.handlePanStart(event);
        })
        .onActionUpdate((event: GestureEvent) => {
          this.handlePanUpdate(event);
        })
        .onActionEnd(() => {
          this.handlePanEnd();
        })
        .onActionCancel(() => {
          this.handlePanEnd();
        })
    )
  }

  // ==================== 展开态会话列表行与面板 ====================

  @Builder
  private sessionRow(entry: OrbSessionEntry) {
    Row({ space: 10 }) {
      SessionStatusIndicator({
        bucket: entry.bucket,
        indicatorSize: 15
      })

      Column({ space: 5 }) {
        Row({ space: 6 }) {
          if (entry.isBot) {
            Text(entry.isTeam ? '团队' : 'Bot')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(entry.isTeam ? PaseoColors.INDIGO_BORDER : entry.botColor)
              .borderRadius(5)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .flexShrink(0)
          }

          Text(entry.primaryTitle)
            .fontSize(PaseoType.BODY_SM)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          if (this.currentViewingAgentId.length > 0 && entry.agentId.length > 0 && this.currentViewingAgentId === entry.agentId) {
            Text('当前')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEAL_TEXT)
              .backgroundColor(PaseoColors.TEAL_BG)
              .border({ width: 1, color: PaseoColors.TEAL_BORDER })
              .borderRadius(5)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .flexShrink(0)
          }

          if (entry.bucket === 'needs_input') {
            Text(entry.pendingPermissionCount > 0 ? `待审批 ${entry.pendingPermissionCount}` : '待处理')
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(PaseoColors.WARNING_CHIP_TEXT)
              .backgroundColor(PaseoColors.WARNING_CHIP_BG)
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .flexShrink(0)
          } else if (entry.bucket === 'running') {
            Text('运行中')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .flexShrink(0)
          } else if (entry.bucket === 'waiting') {
            Text('等待中')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .flexShrink(0)
          } else if (entry.bucket === 'failed') {
            Text('出错未读')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.DANGER_TEXT)
              .backgroundColor(PaseoColors.DANGER_BG)
              .border({ width: 1, color: PaseoColors.DANGER_BORDER })
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 1, bottom: 1 })
              .flexShrink(0)
          } else {
            Text('完成未读')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.SUCCESS_TEXT)
              .backgroundColor(PaseoColors.SUCCESS_BG)
              .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 1, bottom: 1 })
              .flexShrink(0)
          }
        }
        .width('100%')

        Row({ space: 6 }) {
          Text(entry.secondaryMeta)
            .fontSize(11)
            .fontColor(PaseoColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          if (entry.provider.length > 0) {
            Text(entry.provider)
              .fontSize(10)
              .fontColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
              .borderRadius(4)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .flexShrink(0)
          }

          if (entry.updatedAt.length > 0) {
            Text(formatRelativeTime(entry.updatedAt))
              .fontSize(10)
              .fontColor(PaseoColors.TEXT_SUBTLE)
              .flexShrink(0)
          }
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(12)
        .fontColor([PaseoColors.CHEVRON])
        .flexShrink(0)
    }
    .width('100%')
    .constraintSize({ minHeight: 58 })
    .padding({ left: 14, right: 12, top: 10, bottom: 10 })
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(
      entry.bucket === 'needs_input'
        ? PaseoColors.WARNING_BG
        : (entry.bucket === 'failed'
          ? PaseoColors.DANGER_BG
          : (entry.agentId.length > 0 && this.currentViewingAgentId === entry.agentId ? PaseoColors.BG_CARD_ELEVATED : PaseoColors.BG_CARD))
    )
    .border({
      width: (entry.bucket === 'needs_input' || entry.bucket === 'failed' || (entry.agentId.length > 0 && this.currentViewingAgentId === entry.agentId)) ? 0.8 : 0,
      color: entry.bucket === 'needs_input'
        ? PaseoColors.WARNING_BORDER
        : (entry.bucket === 'failed'
          ? PaseoColors.DANGER_BORDER
          : (entry.agentId.length > 0 && this.currentViewingAgentId === entry.agentId ? PaseoColors.ACCENT : Color.Transparent))
    })
    .onClick(() => {
      this.handleSelectSession(entry);
    })
  }

  @Builder
  private expandedPanelView() {
    Stack({ alignContent: this.breakpoint === 'sm' ? Alignment.Bottom : Alignment.Center }) {
      // 全屏暗色遮罩，点击任意空白处关闭
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.68)')
        .onClick(() => {
          this.toggleExpanded(false);
        })

      // Apple iOS 速览毛玻璃弹层
      Column({ space: 12 }) {
        // iOS Grabber 顶部把手
        Row()
          .width(36)
          .height(5)
          .borderRadius(3)
          .backgroundColor(PaseoColors.BORDER_STRONG)
          .margin({ top: 9 })

        // 标题栏
        Row({ space: 10 }) {
          Row() {
            if (this.runningCount > 0) {
              SessionStatusIndicator({
                bucket: this.leadRunningBucket,
                indicatorSize: 16
              })
            } else if (this.failedCount > 0) {
              SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                .fontSize(16)
                .fontColor([PaseoColors.STATUS_DANGER])
            } else if (this.unreadCount > 0) {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                .fontSize(16)
                .fontColor([PaseoColors.STATUS_SUCCESS])
            } else {
              SymbolGlyph($r('sys.symbol.rectangle_stack'))
                .fontSize(16)
                .fontColor([PaseoColors.TEXT_SECONDARY])
            }
          }
          .width(36)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(
            this.runningCount > 0
              ? PaseoColors.ACCENT_SOFT
              : (this.failedCount > 0
                ? PaseoColors.DANGER_BG
                : (this.unreadCount > 0 ? PaseoColors.SUCCESS_BG : PaseoColors.BG_CARD_ELEVATED))
          )
          .border({
            width: 1,
            color: this.runningCount > 0
              ? PaseoColors.ACCENT_BORDER
              : (this.failedCount > 0
                ? PaseoColors.DANGER_BORDER
                : (this.unreadCount > 0 ? PaseoColors.SUCCESS_BORDER : PaseoColors.BORDER_DEFAULT))
          })

          Column({ space: 2 }) {
            Text('会话速览')
              .fontSize(PaseoType.TITLE_SM)
              .fontWeight(FontWeight.Bold)
              .fontColor(PaseoColors.TEXT_PRIMARY)
            Text(
              this.runningCount === 0 && this.unreadCount === 0
                ? '当前没有运行中或已完成未读会话'
                : `运行中 ${this.runningCount} · 已完成未读 ${this.unreadCount} · 点击直达`
            )
              .fontSize(PaseoType.MICRO)
              .fontColor(PaseoColors.TEXT_MUTED)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Row() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(14)
              .fontColor([PaseoColors.TEXT_SECONDARY])
          }
          .width(36)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .accessibilityText('关闭会话速览')
          .onClick(() => {
            this.toggleExpanded(false);
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        // Apple iOS 无框过滤切换胶囊：全部待看 / 运行中 / 已完成未读
        Row({ space: 8 }) {
          Row({ space: 5 }) {
            Text('全部待看')
              .fontSize(13)
              .fontWeight(this.filterTab === 'all' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.filterTab === 'all' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
            Text(`${this.runningCount + this.unreadCount}`)
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.filterTab === 'all' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
              .backgroundColor(this.filterTab === 'all' ? PaseoColors.BADGE_ON_ACCENT : PaseoColors.BG_CARD_ELEVATED)
              .borderRadius(PaseoRadius.PILL)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          }
          .height(34)
          .padding({ left: 13, right: 11 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.filterTab === 'all' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
          .onClick(() => {
            this.filterTab = 'all';
          })

          Row({ space: 5 }) {
            Text('运行中')
              .fontSize(13)
              .fontWeight(this.filterTab === 'running' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.filterTab === 'running' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
            Text(`${this.runningCount}`)
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.filterTab === 'running' ? '#FFFFFF' : PaseoColors.ACCENT_TEXT)
              .backgroundColor(this.filterTab === 'running' ? PaseoColors.BADGE_ON_ACCENT : PaseoColors.ACCENT_SOFT)
              .borderRadius(PaseoRadius.PILL)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          }
          .height(34)
          .padding({ left: 13, right: 11 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.filterTab === 'running' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
          .onClick(() => {
            this.filterTab = 'running';
          })

          Row({ space: 5 }) {
            Text('已完成未读')
              .fontSize(13)
              .fontWeight(this.filterTab === 'unread' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.filterTab === 'unread' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
            Text(`${this.unreadCount}`)
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(
                this.filterTab === 'unread'
                  ? '#FFFFFF'
                  : (this.failedCount > 0 ? PaseoColors.DANGER_TEXT : PaseoColors.SUCCESS_TEXT)
              )
              .backgroundColor(
                this.filterTab === 'unread'
                  ? PaseoColors.BADGE_ON_ACCENT
                  : (this.failedCount > 0 ? PaseoColors.DANGER_BG : PaseoColors.SUCCESS_BG)
              )
              .borderRadius(PaseoRadius.PILL)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          }
          .height(34)
          .padding({ left: 13, right: 11 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.filterTab === 'unread' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
          .onClick(() => {
            this.filterTab = 'unread';
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        // 主体列表
        if (this.filterTab === 'all' && this.runningCount === 0 && this.unreadCount === 0) {
          Column({ space: 8 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.checkmark_circle'))
                .fontSize(26)
                .fontColor([PaseoColors.TEXT_SUBTLE])
            }
            .width(48)
            .height(48)
            .justifyContent(FlexAlign.Center)
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })

            Text('所有会话均已处理完毕')
              .fontSize(PaseoType.BODY_SM)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_SECONDARY)

            Text('有新的运行中任务、待审批或完成未读结果时会在这里实时出现')
              .fontSize(PaseoType.CAPTION)
              .fontColor(PaseoColors.TEXT_MUTED)
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 24, bottom: 28 })
        } else {
          List({ space: 8 }) {
            if (this.filterTab === 'all' || this.filterTab === 'running') {
              ListItem() {
                Row({ space: 6 }) {
                  Text('正在运行中')
                    .fontSize(PaseoType.CAPTION)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(PaseoColors.ACCENT_TEXT)
                  Text(`${this.runningCount}`)
                    .fontSize(10)
                    .fontColor(PaseoColors.TEXT_MUTED)
                  Blank()
                  Text('含待审批 · 运行中 · 等待中')
                    .fontSize(10)
                    .fontColor(PaseoColors.TEXT_SUBTLE)
                }
                .width('100%')
                .padding({ top: 2 })
              }

              if (this.runningCount === 0) {
                ListItem() {
                  Row({ space: 8 }) {
                    SymbolGlyph($r('sys.symbol.checkmark_circle'))
                      .fontSize(15)
                      .fontColor([PaseoColors.TEXT_SUBTLE])
                    Text('当前没有运行中的会话')
                      .fontSize(PaseoType.CAPTION)
                      .fontColor(PaseoColors.TEXT_SUBTLE)
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 12, bottom: 12 })
                  .borderRadius(PaseoRadius.MD)
                  .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
                  .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
                }
              } else {
                ForEach(this.runningEntries, (entry: OrbSessionEntry) => {
                  ListItem() {
                    this.sessionRow(entry)
                  }
                }, (entry: OrbSessionEntry) => `orb_run_${entry.key}_${entry.bucket}_${entry.pendingPermissionCount}_${entry.updatedAt}_${this.currentViewingAgentId === entry.agentId}`)
              }
            }

            if (this.filterTab === 'all' || this.filterTab === 'unread') {
              ListItem() {
                Row({ space: 6 }) {
                  Text('已完成未读')
                    .fontSize(PaseoType.CAPTION)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.failedCount > 0 ? PaseoColors.DANGER_TEXT : PaseoColors.SUCCESS_TEXT)
                  Text(`${this.unreadCount}`)
                    .fontSize(10)
                    .fontColor(PaseoColors.TEXT_MUTED)
                  Blank()
                  Text('含出错未读 · 点进自动已读')
                    .fontSize(10)
                    .fontColor(PaseoColors.TEXT_SUBTLE)
                }
                .width('100%')
                .padding({ top: this.filterTab === 'all' ? 6 : 2 })
              }

              if (this.unreadCount === 0) {
                ListItem() {
                  Row({ space: 8 }) {
                    SymbolGlyph($r('sys.symbol.checkmark_circle'))
                      .fontSize(15)
                      .fontColor([PaseoColors.TEXT_SUBTLE])
                    Text('暂无已完成未读会话')
                      .fontSize(PaseoType.CAPTION)
                      .fontColor(PaseoColors.TEXT_SUBTLE)
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 12, bottom: 12 })
                  .borderRadius(PaseoRadius.MD)
                  .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
                  .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
                }
              } else {
                ForEach(this.unreadEntries, (entry: OrbSessionEntry) => {
                  ListItem() {
                    this.sessionRow(entry)
                  }
                }, (entry: OrbSessionEntry) => `orb_unr_${entry.key}_${entry.bucket}_${entry.updatedAt}_${this.currentViewingAgentId === entry.agentId}`)
              }
            }
          }
          .width('100%')
          .flexShrink(1)
          .constraintSize({
            maxHeight: Math.max(160, Math.floor(this.getAvailHeight() - this.safeTop - this.safeBottom - 200))
          })
          .padding({ left: 16, right: 16, bottom: 16 })
          .cachedCount(6)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width(this.breakpoint === 'sm' ? '94%' : '80%')
      .constraintSize({
        maxWidth: 500,
        maxHeight: Math.max(240, Math.floor(this.getAvailHeight() - this.safeTop - this.safeBottom - 24))
      })
      .margin(
        this.breakpoint === 'sm'
          ? { bottom: Math.max(12, this.safeBottom) + 12 }
          : { top: 24, bottom: 24 }
      )
      .borderRadius(28)
      .backgroundColor('#E6141416')
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
      .border({ width: 0.5, color: PaseoColors.BORDER_DEFAULT })
      .shadow({ radius: 30, color: 'rgba(0, 0, 0, 0.72)', offsetY: 10 })
      .clip(true)
      .transition(
        TransitionEffect.OPACITY
          .combine(TransitionEffect.translate({ y: 24 }))
          .combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }))
          .animation({ duration: 190, curve: Curve.EaseOut })
      )
    }
    .width('100%')
    .height('100%')
    .position({ x: 0, y: 0 })
    .hitTestBehavior(HitTestMode.Default)
  }

  build() {
    if (this.expanded) {
      this.expandedPanelView()
    } else if (this.orbEnabled) {
      Stack({ alignContent: Alignment.TopStart }) {
        this.floatingOrbView()
      }
      .width('100%')
      .height('100%')
      .position({ x: 0, y: 0 })
      .hitTestBehavior(HitTestMode.None)
    }
  }
}
