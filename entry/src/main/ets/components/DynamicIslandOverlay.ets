import { curves } from '@kit.ArkUI';
import {
  AgentSummary,
  APP_STORAGE_ISLAND_INSET_TOP,
  formatRelativeTime,
  getStateBucketPriority,
  SessionStateBucket,
  WorkspaceSummary
} from '../model/PaseoModels';
import { PaseoColors, PaseoRadius, PaseoType } from '../theme/DesignTokens';
import { SessionStatusIndicator } from './SessionStatusIndicator';

type IslandFilterTab = 'all' | 'active' | 'completed';

const ISLAND_CAPSULE_INSET_VP = 42;

/**
 * 鸿蒙应用内灵动岛浮窗组件（与系统实况窗 DynamicIslandLiveSync 双模联动）：
 * 1. 收起态（灵动岛胶囊）：仅展示「进行中」会话（needs_input / running / waiting）；
 *    所有已完成的会话不显示在灵动岛胶囊上；无进行中会话时自动收起隐藏，不占顶部空间。
 * 2. 展开态（点击灵动岛 / 点击系统实况窗）：展示完整的「进行中」与「已完成」会话列表，
 *    点击任意会话即可直达对应会话页面（待审批会话自动定位审批面板）。
 */
@Component
export struct DynamicIslandOverlay {
  @Prop @Watch('syncTopInset') agents: Array<AgentSummary> = [];
  @Prop workspaces: Array<WorkspaceSummary> = [];
  @Prop currentViewingAgentId: string = '';
  @Prop @Watch('syncTopInset') islandEnabled: boolean = true;
  @Link expanded: boolean;

  @StorageProp('paseo_safe_top') safeTop: number = 36;
  @StorageProp('paseo_safe_bottom') safeBottom: number = 28;
  @StorageProp('paseo_window_height') windowHeight: number = 780;
  @StorageProp('paseo_breakpoint') breakpoint: string = 'sm';

  @State private filterTab: IslandFilterTab = 'all';

  onSelectAgent: (agentId: string, title: string, focusPermission: boolean) => void =
    (_agentId: string, _title: string, _focusPermission: boolean) => {};

  aboutToAppear(): void {
    this.syncTopInset();
  }

  aboutToDisappear(): void {
    AppStorage.setOrCreate<number>(APP_STORAGE_ISLAND_INSET_TOP, 0);
  }

  private isAgentActive(ag: AgentSummary): boolean {
    if (ag.archivedAt.length > 0 || ag.background) {
      return false;
    }
    const b = ag.deriveStateBucket();
    return b === 'needs_input' || b === 'running' || b === 'waiting';
  }

  private isAgentCompleted(ag: AgentSummary): boolean {
    if (ag.archivedAt.length > 0 || ag.background) {
      return false;
    }
    const b = ag.deriveStateBucket();
    return b === 'attention' || b === 'failed' || b === 'done';
  }

  private getActiveAgents(): Array<AgentSummary> {
    const out: Array<AgentSummary> = [];
    for (let i = 0; i < this.agents.length; i++) {
      if (this.isAgentActive(this.agents[i])) {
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

  private getCompletedAgents(): Array<AgentSummary> {
    const out: Array<AgentSummary> = [];
    for (let i = 0; i < this.agents.length; i++) {
      if (this.isAgentCompleted(this.agents[i])) {
        out.push(this.agents[i]);
      }
    }
    out.sort((a: AgentSummary, b: AgentSummary) => {
      const ba = a.deriveStateBucket();
      const bb = b.deriveStateBucket();
      const unreadA = (ba === 'attention' || ba === 'failed') ? 1 : 0;
      const unreadB = (bb === 'attention' || bb === 'failed') ? 1 : 0;
      if (unreadA !== unreadB) {
        return unreadB - unreadA;
      }
      return (Date.parse(b.updatedAt || b.createdAt) || 0) - (Date.parse(a.updatedAt || a.createdAt) || 0);
    });
    return out;
  }

  private syncTopInset(): void {
    const hasActive = this.islandEnabled && this.getActiveAgents().length > 0;
    const nextInset = hasActive ? ISLAND_CAPSULE_INSET_VP : 0;
    const prevInset = AppStorage.get<number>(APP_STORAGE_ISLAND_INSET_TOP) ?? 0;
    if (prevInset !== nextInset) {
      AppStorage.setOrCreate<number>(APP_STORAGE_ISLAND_INSET_TOP, nextInset);
    }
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

  private getLeadBucket(activeList: Array<AgentSummary>): SessionStateBucket {
    if (activeList.length === 0) {
      return 'done';
    }
    return activeList[0].deriveStateBucket();
  }

  private countNeedsInput(activeList: Array<AgentSummary>): number {
    let count = 0;
    for (let i = 0; i < activeList.length; i++) {
      if (activeList[i].deriveStateBucket() === 'needs_input') {
        count += 1;
      }
    }
    return count;
  }

  private getCapsulePrimaryLabel(activeList: Array<AgentSummary>): string {
    if (activeList.length === 0) {
      return '';
    }
    if (activeList.length === 1) {
      return this.getPrimaryTitle(activeList[0]);
    }
    return `${activeList.length} 个会话进行中 · ${this.getPrimaryTitle(activeList[0])}`;
  }

  private toggleExpanded(next: boolean): void {
    try {
      this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
        this.expanded = next;
        if (next) {
          this.filterTab = 'all';
        }
      });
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

  private getSecondaryMetaText(ag: AgentSummary): string {
    const sub = this.getTabSubtitle(ag);
    const proj = this.getProjectLabel(ag);
    if (sub.length > 0 && proj.length > 0) {
      return `${sub} · ${proj}`;
    }
    return sub.length > 0 ? sub : proj;
  }

  @Builder
  private islandSessionRow(ag: AgentSummary, isActiveSection: boolean) {
    Row({ space: 10 }) {
      SessionStatusIndicator({
        bucket: ag.deriveStateBucket(),
        indicatorSize: 14
      })

      Column({ space: 5 }) {
        // 第一行：会话标题 + 当前标识 + 状态徽章（避免与第二行时间/标签挤压重叠）
        Row({ space: 6 }) {
          Text(this.getPrimaryTitle(ag))
            .fontSize(PaseoType.BODY_SM)
            .fontWeight(
              (isActiveSection || ag.deriveStateBucket() === 'attention' || ag.deriveStateBucket() === 'failed')
                ? FontWeight.Medium
                : FontWeight.Normal
            )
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
            Text('进行中')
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
            Text('出错')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.DANGER_TEXT)
              .backgroundColor(PaseoColors.DANGER_BG)
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .flexShrink(0)
          } else if (ag.deriveStateBucket() === 'attention') {
            Text('新完成')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.SUCCESS_TEXT)
              .backgroundColor(PaseoColors.SUCCESS_BG)
              .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 1, bottom: 1 })
              .flexShrink(0)
          } else {
            Text('已完成')
              .fontSize(10)
              .fontColor(PaseoColors.TEXT_MUTED)
              .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
              .borderRadius(6)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .flexShrink(0)
          }
        }
        .width('100%')

        // 第二行：子标签 / 项目路径 + 供应商标签 + 相对时间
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
    .padding({ left: 12, right: 10, top: 10, bottom: 10 })
    .borderRadius(PaseoRadius.MD)
    .backgroundColor(
      ag.deriveStateBucket() === 'needs_input'
        ? PaseoColors.WARNING_BG
        : (this.currentViewingAgentId === ag.id ? PaseoColors.BG_CARD_ELEVATED : PaseoColors.BG_CARD)
    )
    .border({
      width: 1,
      color: ag.deriveStateBucket() === 'needs_input'
        ? PaseoColors.WARNING_BORDER
        : (this.currentViewingAgentId === ag.id ? PaseoColors.ACCENT_BORDER : PaseoColors.BORDER_SUBTLE)
    })
    .onClick(() => {
      this.handleSelectSession(ag);
    })
  }

  build() {
    if (this.expanded) {
      // 展开态：全屏半透明遮罩 + 顶部灵动岛会话列表卡片
      Stack({ alignContent: Alignment.Top }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(3, 6, 12, 0.72)')
          .onClick(() => {
            this.toggleExpanded(false);
          })

        Column({ space: 12 }) {
          // 顶部拖拽指示条
          Row()
            .width(36)
            .height(4)
            .borderRadius(2)
            .backgroundColor(PaseoColors.BORDER_STRONG)
            .margin({ top: 8 })

          // 标题栏
          Row({ space: 10 }) {
            Row() {
              if (this.getActiveAgents().length > 0) {
                SessionStatusIndicator({
                  bucket: this.getLeadBucket(this.getActiveAgents()),
                  indicatorSize: 16
                })
              } else {
                SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                  .fontSize(16)
                  .fontColor([PaseoColors.SUCCESS])
              }
            }
            .width(34)
            .height(34)
            .justifyContent(FlexAlign.Center)
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(
              this.getActiveAgents().length > 0 ? PaseoColors.ACCENT_SOFT : PaseoColors.SUCCESS_BG
            )
            .border({
              width: 1,
              color: this.getActiveAgents().length > 0 ? PaseoColors.ACCENT_BORDER : PaseoColors.SUCCESS_BORDER
            })

            Column({ space: 2 }) {
              Text('灵动岛 · 会话实时列表')
                .fontSize(PaseoType.TITLE_SM)
                .fontWeight(FontWeight.Bold)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text(
                `进行中 ${this.getActiveAgents().length} · 已完成 ${this.getCompletedAgents().length} · 点击直达会话`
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
            .width(32)
            .height(32)
            .justifyContent(FlexAlign.Center)
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
            .onClick(() => {
              this.toggleExpanded(false);
            })
          }
          .width('100%')
          .padding({ left: 16, right: 16 })

          // 过滤胶囊：全部 / 进行中 / 已完成
          Row({ space: 8 }) {
            Row({ space: 4 }) {
              Text('全部')
                .fontSize(12)
                .fontWeight(this.filterTab === 'all' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.filterTab === 'all' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
              Text(`${this.getActiveAgents().length + this.getCompletedAgents().length}`)
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.filterTab === 'all' ? '#FFFFFF' : PaseoColors.TEXT_SECONDARY)
                .backgroundColor(this.filterTab === 'all' ? '#1D4ED8' : PaseoColors.BG_CARD_ELEVATED)
                .borderRadius(8)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            }
            .height(30)
            .padding({ left: 11, right: 11 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.filterTab === 'all' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .border({ width: 1, color: this.filterTab === 'all' ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE })
            .onClick(() => {
              this.filterTab = 'all';
            })

            Row({ space: 4 }) {
              Text('进行中')
                .fontSize(12)
                .fontWeight(this.filterTab === 'active' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.filterTab === 'active' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
              Text(`${this.getActiveAgents().length}`)
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.filterTab === 'active' ? '#FFFFFF' : PaseoColors.ACCENT_TEXT)
                .backgroundColor(this.filterTab === 'active' ? '#1D4ED8' : PaseoColors.ACCENT_SOFT)
                .borderRadius(8)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            }
            .height(30)
            .padding({ left: 11, right: 11 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.filterTab === 'active' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .border({ width: 1, color: this.filterTab === 'active' ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE })
            .onClick(() => {
              this.filterTab = 'active';
            })

            Row({ space: 4 }) {
              Text('已完成')
                .fontSize(12)
                .fontWeight(this.filterTab === 'completed' ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.filterTab === 'completed' ? '#FFFFFF' : PaseoColors.TEXT_MUTED)
              Text(`${this.getCompletedAgents().length}`)
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.filterTab === 'completed' ? '#FFFFFF' : PaseoColors.SUCCESS_TEXT)
                .backgroundColor(this.filterTab === 'completed' ? '#1D4ED8' : PaseoColors.SUCCESS_BG)
                .borderRadius(8)
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            }
            .height(30)
            .padding({ left: 11, right: 11 })
            .borderRadius(PaseoRadius.PILL)
            .backgroundColor(this.filterTab === 'completed' ? PaseoColors.ACCENT_BG : PaseoColors.BG_CARD)
            .border({ width: 1, color: this.filterTab === 'completed' ? PaseoColors.ACCENT : PaseoColors.BORDER_SUBTLE })
            .onClick(() => {
              this.filterTab = 'completed';
            })
          }
          .width('100%')
          .padding({ left: 16, right: 16 })

          // 会话分组虚拟滚动列表（List 按需复用，百条以上会话零卡顿秒开）
          List({ space: 8 }) {
            if (this.filterTab === 'all' || this.filterTab === 'active') {
              ListItem() {
                Row({ space: 6 }) {
                  Text('进行中')
                    .fontSize(PaseoType.CAPTION)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(PaseoColors.ACCENT_TEXT)
                  Text(`${this.getActiveAgents().length}`)
                    .fontSize(10)
                    .fontColor(PaseoColors.TEXT_MUTED)
                  Blank()
                  Text('仅进行中会话显示在灵动岛')
                    .fontSize(10)
                    .fontColor(PaseoColors.TEXT_SUBTLE)
                }
                .width('100%')
                .padding({ top: 2 })
              }

              if (this.getActiveAgents().length === 0) {
                ListItem() {
                  Row({ space: 8 }) {
                    SymbolGlyph($r('sys.symbol.checkmark_circle'))
                      .fontSize(15)
                      .fontColor([PaseoColors.TEXT_SUBTLE])
                    Text('当前没有进行中的会话')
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
                ForEach(this.getActiveAgents(), (ag: AgentSummary) => {
                  ListItem() {
                    this.islandSessionRow(ag, true)
                  }
                }, (ag: AgentSummary) => `isl_act_${ag.id}_${ag.status}_${ag.pendingPermissions.length}_${ag.waitingOn}_${ag.updatedAt}_${this.currentViewingAgentId === ag.id}`)
              }
            }

            if (this.filterTab === 'all' || this.filterTab === 'completed') {
              ListItem() {
                Row({ space: 6 }) {
                  Text('已完成')
                    .fontSize(PaseoType.CAPTION)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(PaseoColors.SUCCESS_TEXT)
                  Text(`${this.getCompletedAgents().length}`)
                    .fontSize(10)
                    .fontColor(PaseoColors.TEXT_MUTED)
                  Blank()
                  Text('不占用顶部灵动岛')
                    .fontSize(10)
                    .fontColor(PaseoColors.TEXT_SUBTLE)
                }
                .width('100%')
                .padding({ top: this.filterTab === 'all' ? 6 : 2 })
              }

              if (this.getCompletedAgents().length === 0) {
                ListItem() {
                  Row({ space: 8 }) {
                    Text('暂无已完成会话')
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
                ForEach(this.getCompletedAgents(), (ag: AgentSummary) => {
                  ListItem() {
                    this.islandSessionRow(ag, false)
                  }
                }, (ag: AgentSummary) => `isl_done_${ag.id}_${ag.status}_${ag.requiresAttention}_${ag.attentionReason}_${ag.updatedAt}_${this.currentViewingAgentId === ag.id}`)
              }
            }
          }
          .width('100%')
          .flexShrink(1)
          .constraintSize({
            maxHeight: Math.max(160, Math.floor((this.windowHeight > 0 ? this.windowHeight : 780) - this.safeTop - this.safeBottom - 200))
          })
          .padding({ left: 16, right: 16, bottom: 16 })
          .cachedCount(6)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
        }
        .width(this.breakpoint === 'sm' ? '94%' : '82%')
        .constraintSize({
          maxWidth: 520,
          maxHeight: Math.max(240, Math.floor((this.windowHeight > 0 ? this.windowHeight : 780) - this.safeTop - this.safeBottom - 24))
        })
        .margin({ top: this.safeTop + 6 })
        .borderRadius(24)
        .backgroundColor('#0A101D')
        .border({ width: 1, color: '#2B3E5E' })
        .shadow({ radius: 28, color: 'rgba(0, 0, 0, 0.72)', offsetY: 10 })
        .clip(true)
        .transition(
          TransitionEffect.translate({ y: -18 })
            .combine(TransitionEffect.scale({ x: 0.96, y: 0.96, centerY: 0 }))
            .animation({ duration: 180, curve: Curve.EaseOut })
        )
      }
      .width('100%')
      .height('100%')
      .position({ x: 0, y: 0 })
      .zIndex(950)
    } else if (this.islandEnabled && this.getActiveAgents().length > 0) {
      // 收起态：顶部居中灵动岛胶囊（仅在存在进行中会话时显示，已完成会话不显示）
      Row() {
        Row({ space: 8 }) {
          SessionStatusIndicator({
            bucket: this.getLeadBucket(this.getActiveAgents()),
            indicatorSize: 14
          })

          Text(this.getCapsulePrimaryLabel(this.getActiveAgents()))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor('#F8FAFC')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: this.breakpoint === 'sm' ? 190 : 280 })

          if (this.countNeedsInput(this.getActiveAgents()) > 0) {
            Text(`待审批 ${this.countNeedsInput(this.getActiveAgents())}`)
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(PaseoColors.WARNING_CHIP_TEXT)
              .backgroundColor(PaseoColors.WARNING_CHIP_BG)
              .borderRadius(PaseoRadius.PILL)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .flexShrink(0)
          } else {
            Text(this.getActiveAgents().length > 1 ? `${this.getActiveAgents().length}` : '进行中')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
              .borderRadius(PaseoRadius.PILL)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .flexShrink(0)
          }

          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(10)
            .fontColor([PaseoColors.TEXT_MUTED])
            .flexShrink(0)
        }
        .height(34)
        .padding({ left: 12, right: 11 })
        .borderRadius(PaseoRadius.PILL)
        .backgroundColor('#04070E')
        .border({
          width: 1,
          color: this.countNeedsInput(this.getActiveAgents()) > 0
            ? PaseoColors.WARNING_BORDER
            : '#2A3B58'
        })
        .shadow({ radius: 16, color: 'rgba(0, 0, 0, 0.55)', offsetY: 4 })
        .onClick(() => {
          this.toggleExpanded(true);
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: this.safeTop + 4, left: 12, right: 12 })
      .position({ x: 0, y: 0 })
      .hitTestBehavior(HitTestMode.Transparent)
      .zIndex(900)
      .transition(
        TransitionEffect.OPACITY
          .combine(TransitionEffect.scale({ x: 0.85, y: 0.85, centerY: 0 }))
          .animation({ curve: curves.springMotion() })
      )
    }
  }
}
