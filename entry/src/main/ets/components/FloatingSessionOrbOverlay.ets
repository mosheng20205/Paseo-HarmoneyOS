import { curves } from '@kit.ArkUI';
import {
  AgentSummary,
  APP_STORAGE_FLOATING_ORB_POS_JSON,
  APP_STORAGE_FLOATING_ORB_RESET_SEQ,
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
  @State private runningAgents: Array<AgentSummary> = [];
  @State private unreadAgents: Array<AgentSummary> = [];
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

  // ==================== 会话分类（仅运行中 + 已完成未读） ====================

  private isAgentRunning(ag: AgentSummary): boolean {
    if (ag.archivedAt.length > 0 || ag.background) {
      return false;
    }
    const b = ag.deriveStateBucket();
    return b === 'needs_input' || b === 'running' || b === 'waiting';
  }

  private isAgentUnreadCompleted(ag: AgentSummary): boolean {
    if (ag.archivedAt.length > 0 || ag.background) {
      return false;
    }
    const b = ag.deriveStateBucket();
    return b === 'failed' || b === 'attention';
  }

  private getRunningAgents(): Array<AgentSummary> {
    const out: Array<AgentSummary> = [];
    for (let i = 0; i < this.agents.length; i++) {
      if (this.isAgentRunning(this.agents[i])) {
        out.push(this.agents[i]);
      }
    }
    out.sort((a: AgentSummary, b: AgentSummary) => {
      const pa = getStateBucketPriority(a.deriveStateBucket());
      const pb = getStateBucketPriority(b.deriveStateBucket());
      if (pa !== pb) {
        return pa - pb;
      }
      return (Date.parse(b.updatedAt || b.createdAt) || 0) - (Date.parse(a.updatedAt || a.createdAt) || 0);
    });
    return out;
  }

  private getUnreadCompletedAgents(): Array<AgentSummary> {
    const out: Array<AgentSummary> = [];
    for (let i = 0; i < this.agents.length; i++) {
      if (this.isAgentUnreadCompleted(this.agents[i])) {
        out.push(this.agents[i]);
      }
    }
    out.sort((a: AgentSummary, b: AgentSummary) => {
      const fa = a.deriveStateBucket() === 'failed' ? 0 : 1;
      const fb = b.deriveStateBucket() === 'failed' ? 0 : 1;
      if (fa !== fb) {
        return fa - fb;
      }
      return (Date.parse(b.updatedAt || b.createdAt) || 0) - (Date.parse(a.updatedAt || a.createdAt) || 0);
    });
    return out;
  }

  private countNeedsInput(runningList: Array<AgentSummary>): number {
    let count = 0;
    for (let i = 0; i < runningList.length; i++) {
      if (runningList[i].deriveStateBucket() === 'needs_input') {
        count += 1;
      }
    }
    return count;
  }

  private countFailedUnread(unreadList: Array<AgentSummary>): number {
    let count = 0;
    for (let i = 0; i < unreadList.length; i++) {
      if (unreadList[i].deriveStateBucket() === 'failed') {
        count += 1;
      }
    }
    return count;
  }

  private syncSessionBuckets(): void {
    const running = this.getRunningAgents();
    const unread = this.getUnreadCompletedAgents();
    this.runningAgents = running;
    this.unreadAgents = unread;
    this.runningCount = running.length;
    this.unreadCount = unread.length;
    this.needsInputCount = this.countNeedsInput(running);
    this.failedCount = this.countFailedUnread(unread);
    this.leadRunningBucket = this.getLeadRunningBucket(running);
  }

  private getLeadRunningBucket(runningList: Array<AgentSummary>): SessionStateBucket {
    if (runningList.length === 0) {
      return 'done';
    }
    return runningList[0].deriveStateBucket();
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

  private handleSelectSession(ag: AgentSummary): void {
    const bucket = ag.deriveStateBucket();
    const title = this.getPrimaryTitle(ag);
    this.toggleExpanded(false);
    this.onSelectAgent(ag.id, title, bucket === 'needs_input');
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
    return PaseoColors.BORDER_DEFAULT;
  }

  private getOrbBackgroundColor(runningCount: number, unreadCount: number, needsInputCount: number, failedCount: number): string {
    if (this.isDragging) {
      return '#172338';
    }
    if (needsInputCount > 0) {
      return '#221A0E';
    }
    if (runningCount > 0) {
      return '#111D35';
    }
    if (failedCount > 0) {
      return '#231317';
    }
    if (unreadCount > 0) {
      return '#0C2418';
    }
    return '#131C2D';
  }

  private getOrbOpacity(runningCount: number, unreadCount: number): number {
    if (this.isDragging || this.isPressed) {
      return 1;
    }
    if (runningCount === 0 && unreadCount === 0) {
      return 0.42;
    }
    return 0.94;
  }

  @Builder
  private floatingOrbView() {
    Stack({ alignContent: Alignment.Center }) {
      // 主圆形悬浮按钮（50×50vp，配合外层 60×60vp 热区满足移动端 >=48vp 触控规范）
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
            .fontSize(20)
            .fontColor([PaseoColors.TEXT_SECONDARY])
        }
      }
      .width(ORB_VISUAL_SIZE_VP)
      .height(ORB_VISUAL_SIZE_VP)
      .borderRadius(ORB_VISUAL_SIZE_VP / 2)
      .backgroundColor(
        this.getOrbBackgroundColor(this.runningCount, this.unreadCount, this.needsInputCount, this.failedCount)
      )
      .border({
        width: this.isDragging ? 1.5 : 1.2,
        color: this.getOrbBorderColor(this.runningCount, this.unreadCount, this.needsInputCount, this.failedCount)
      })
      .shadow({
        radius: this.isDragging ? 22 : 16,
        color: 'rgba(0, 0, 0, 0.62)',
        offsetY: this.isDragging ? 8 : 5
      })

      // 右上角主数字徽章：
      // - 有已完成未读时优先显示未读数（含出错用红色，否则绿色）
      // - 无未读但有运行中时显示运行数（含待审批用琥珀黄，否则科技蓝）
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
          .backgroundColor(this.failedCount > 0 ? PaseoColors.DANGER_SOLID : '#16A34A')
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
  private sessionRow(ag: AgentSummary) {
    Row({ space: 10 }) {
      SessionStatusIndicator({
        bucket: ag.deriveStateBucket(),
        indicatorSize: 15
      })

      Column({ space: 5 }) {
        Row({ space: 6 }) {
          Text(this.getPrimaryTitle(ag))
            .fontSize(PaseoType.BODY_SM)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          if (this.currentViewingAgentId.length > 0 && this.currentViewingAgentId === ag.id) {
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

          if (ag.deriveStateBucket() === 'needs_input') {
            Text(ag.pendingPermissions.length > 0 ? `待审批 ${ag.pendingPermissions.length}` : '待处理')
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(PaseoColors.WARNING_CHIP_TEXT)
              .backgroundColor(PaseoColors.WARNING_CHIP_BG)
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .flexShrink(0)
          } else if (ag.deriveStateBucket() === 'running') {
            Text('运行中')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .flexShrink(0)
          } else if (ag.deriveStateBucket() === 'waiting') {
            Text('等待中')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .flexShrink(0)
          } else if (ag.deriveStateBucket() === 'failed') {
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
          Text(this.getSecondaryMetaText(ag))
            .fontSize(11)
            .fontColor(PaseoColors.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          if (ag.provider.length > 0) {
            Text(ag.provider)
              .fontSize(10)
              .fontColor(PaseoColors.TEXT_SUBTLE)
              .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
              .borderRadius(4)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .flexShrink(0)
          }

          Text(formatRelativeTime(ag.updatedAt))
            .fontSize(10)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .flexShrink(0)
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(13)
        .fontColor([PaseoColors.TEXT_SUBTLE])
        .flexShrink(0)
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 12, right: 10, top: 10, bottom: 10 })
    .borderRadius(PaseoRadius.MD)
    .backgroundColor(
      ag.deriveStateBucket() === 'needs_input'
        ? PaseoColors.WARNING_BG
        : (ag.deriveStateBucket() === 'failed'
          ? '#1E1114'
          : (this.currentViewingAgentId === ag.id ? PaseoColors.BG_CARD_ELEVATED : PaseoColors.BG_CARD))
    )
    .border({
      width: 1,
      color: ag.deriveStateBucket() === 'needs_input'
        ? PaseoColors.WARNING_BORDER
        : (ag.deriveStateBucket() === 'failed'
          ? PaseoColors.DANGER_BORDER
          : (this.currentViewingAgentId === ag.id ? PaseoColors.ACCENT_BORDER : PaseoColors.BORDER_SUBTLE))
    })
    .onClick(() => {
      this.handleSelectSession(ag);
    })
  }

  @Builder
  private expandedPanelView() {
    Stack({ alignContent: this.breakpoint === 'sm' ? Alignment.Bottom : Alignment.Center }) {
      // 全屏暗色遮罩，点击任意空白处关闭
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(3, 6, 12, 0.72)')
        .onClick(() => {
          this.toggleExpanded(false);
        })

      // 速览面板主体（手机端底部拇指友好浮卡，平板/折叠屏居中卡片）
      Column({ space: 12 }) {
        // 顶部把手提示
        Row()
          .width(36)
          .height(4)
          .borderRadius(2)
          .backgroundColor(PaseoColors.BORDER_STRONG)
          .margin({ top: 10 })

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

        // 过滤切换胶囊：全部待看 / 运行中 / 已完成未读
        Row({ space: 8 }) {
          Row({ space: 5 }) {
            Text('全部待看')
              .fontSize(12)
              .fontWeight(this.filterTab === 'all' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.filterTab === 'all' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
            Text(`${this.runningCount + this.unreadCount}`)
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.filterTab === 'all' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
              .backgroundColor(this.filterTab === 'all' ? '#1D4ED8' : PaseoColors.BG_CARD_ELEVATED)
              .borderRadius(8)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          }
          .height(34)
          .padding({ left: 12, right: 12 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.filterTab === 'all' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
          .border({ width: 1, color: this.filterTab === 'all' ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE })
          .onClick(() => {
            this.filterTab = 'all';
          })

          Row({ space: 5 }) {
            Text('运行中')
              .fontSize(12)
              .fontWeight(this.filterTab === 'running' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.filterTab === 'running' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
            Text(`${this.runningCount}`)
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.filterTab === 'running' ? '#FFFFFF' : PaseoColors.ACCENT_TEXT)
              .backgroundColor(this.filterTab === 'running' ? '#1D4ED8' : PaseoColors.ACCENT_SOFT)
              .borderRadius(8)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          }
          .height(34)
          .padding({ left: 12, right: 12 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.filterTab === 'running' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
          .border({ width: 1, color: this.filterTab === 'running' ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE })
          .onClick(() => {
            this.filterTab = 'running';
          })

          Row({ space: 5 }) {
            Text('已完成未读')
              .fontSize(12)
              .fontWeight(this.filterTab === 'unread' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.filterTab === 'unread' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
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
                  ? '#1D4ED8'
                  : (this.failedCount > 0 ? PaseoColors.DANGER_BG : PaseoColors.SUCCESS_BG)
              )
              .borderRadius(8)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          }
          .height(34)
          .padding({ left: 12, right: 12 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(this.filterTab === 'unread' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
          .border({ width: 1, color: this.filterTab === 'unread' ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE })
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
                ForEach(this.runningAgents, (ag: AgentSummary) => {
                  ListItem() {
                    this.sessionRow(ag)
                  }
                }, (ag: AgentSummary) => `orb_run_${ag.id}_${ag.status}_${ag.pendingPermissions.length}_${ag.waitingOn}_${ag.updatedAt}_${this.currentViewingAgentId === ag.id}`)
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
                ForEach(this.unreadAgents, (ag: AgentSummary) => {
                  ListItem() {
                    this.sessionRow(ag)
                  }
                }, (ag: AgentSummary) => `orb_unr_${ag.id}_${ag.status}_${ag.requiresAttention}_${ag.attentionReason}_${ag.updatedAt}_${this.currentViewingAgentId === ag.id}`)
              }
            }
          }
          .width('100%')
          .constraintSize({ maxHeight: '64%' })
          .padding({ left: 16, right: 16, bottom: 16 })
          .cachedCount(6)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width(this.breakpoint === 'sm' ? '94%' : '80%')
      .constraintSize({ maxWidth: 500 })
      .margin(
        this.breakpoint === 'sm'
          ? { bottom: Math.max(12, this.safeBottom) + 12 }
          : { top: 24, bottom: 24 }
      )
      .borderRadius(24)
      .backgroundColor('#0A101D')
      .border({ width: 1, color: '#2B3E5E' })
      .shadow({ radius: 28, color: 'rgba(0, 0, 0, 0.75)', offsetY: 10 })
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
