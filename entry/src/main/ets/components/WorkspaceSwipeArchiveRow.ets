import { curves } from '@kit.ArkUI';
import { formatShortDate, SessionStateBucket } from '../model/PaseoModels';
import { PaseoColors, PaseoRadius, PaseoType } from '../theme/DesignTokens';
import { SessionStatusIndicator } from './SessionStatusIndicator';

const SWIPE_TRIGGER_VP: number = 72;
const MAX_DRAG_VP: number = 260;
const EXIT_SLIDE_VP: number = -420;

/**
 * 工作区会话行 + 左滑直接归档容器：
 * - 所有展示字段以原始值 @Prop 传入，保证外层 ForEach 使用稳定 ws.id 时仍能 100% 响应式更新状态/标题/角标。
 * - 左滑超过阈值松手即滑出屏幕并渐隐，同时触发归档；若归档未发起、被安全策略拦截或失败，弹性滑回原位。
 */
@Component
export struct WorkspaceSwipeArchiveRow {
  @Prop bucket: SessionStateBucket = 'done';
  @Prop displayName: string = '';
  @Prop pinned: boolean = false;
  @Prop branch: string = '';
  @Prop agentCount: number = 0;
  @Prop activityAt: string = '';
  @Prop pendingPermissionCount: number = 0;
  @Prop @Watch('onArchivingChange') isArchiving: boolean = false;

  onTap: () => void = () => {};
  onMore: () => void = () => {};
  onArchive: () => boolean = () => true;

  @State private offsetX: number = 0;
  @State private dragOpacity: number = 1;
  private startOffsetX: number = 0;

  private onArchivingChange(): void {
    if (!this.isArchiving) {
      this.springBack(0, 1);
    }
  }

  private springBack(targetX: number, targetOpacity: number): void {
    try {
      this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
        this.offsetX = targetX;
        this.dragOpacity = targetOpacity;
      });
    } catch (_e) {
      this.offsetX = targetX;
      this.dragOpacity = targetOpacity;
    }
  }

  private commitArchive(): void {
    const started = this.onArchive();
    if (!started) {
      this.springBack(0, 1);
      return;
    }
    try {
      this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
        this.offsetX = EXIT_SLIDE_VP;
        this.dragOpacity = 0;
      });
    } catch (_e) {
      this.offsetX = EXIT_SLIDE_VP;
      this.dragOpacity = 0;
    }
  }

  build() {
    Row({ space: 10 }) {
      SessionStatusIndicator({
        bucket: this.bucket,
        indicatorSize: 14
      })

      Column({ space: 3 }) {
        Row({ space: 5 }) {
          if (this.pinned) {
            SymbolGlyph($r('sys.symbol.pin_fill'))
              .fontSize(11)
              .fontColor([PaseoColors.WARNING])
          }
          Text(this.displayName)
            .fontSize(PaseoType.BODY_SM)
            .fontWeight(this.bucket !== 'done' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')

        Row({ space: 6 }) {
          if (this.branch.length > 0) {
            Text(this.branch)
              .fontSize(10)
              .fontColor(PaseoColors.TEAL_TEXT)
              .backgroundColor(PaseoColors.TEAL_BG)
              .borderRadius(4)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .maxLines(1)
              .constraintSize({ maxWidth: 110 })
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }

          Row({ space: 3 }) {
            SymbolGlyph($r('sys.symbol.rectangle_stack'))
              .fontSize(10)
              .fontColor([PaseoColors.TEXT_MUTED])
            Text(`${Math.max(1, this.agentCount)}`)
              .fontSize(10)
              .fontColor(PaseoColors.TEXT_MUTED)
          }

          Text(formatShortDate(this.activityAt))
            .fontSize(10)
            .fontColor(PaseoColors.TEXT_SUBTLE)
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      // 统一收纳更多操作（重命名会话 / 新建标签 / 置顶 / 归档），为手机端标题释放更多可读宽度
      Row() {
        SymbolGlyph($r('sys.symbol.more'))
          .fontSize(16)
          .fontColor([PaseoColors.TEXT_MUTED])
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .borderRadius(PaseoRadius.SM)
      .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
      .onClick(() => {
        this.onMore();
      })
    }
    .width('100%')
    .padding({ left: 12, right: 8, top: 9, bottom: 9 })
    .borderRadius(PaseoRadius.MD)
    .backgroundColor(this.pendingPermissionCount > 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD_SUBTLE)
    .border({
      width: 1,
      color: this.pendingPermissionCount > 0 ? PaseoColors.WARNING_BORDER : 'transparent'
    })
    .opacity(this.dragOpacity)
    .translate({ x: this.offsetX })
    .onClick(() => {
      if (this.isArchiving || Math.abs(this.offsetX) > 6) {
        return;
      }
      this.onTap();
    })
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 10 })
        .onActionStart(() => {
          this.startOffsetX = this.offsetX;
        })
        .onActionUpdate((event: GestureEvent) => {
          if (this.isArchiving) {
            return;
          }
          const raw = this.startOffsetX + event.offsetX;
          // 仅响应左滑位移，右滑保持贴边
          this.offsetX = Math.max(-MAX_DRAG_VP, Math.min(0, raw));
        })
        .onActionEnd((event: GestureEvent) => {
          if (this.isArchiving) {
            this.springBack(0, 1);
            return;
          }
          const fastFling = event.velocityX < -1200 && this.offsetX < -24;
          if (this.offsetX <= -SWIPE_TRIGGER_VP || fastFling) {
            this.commitArchive();
          } else {
            this.springBack(0, 1);
          }
        })
        .onActionCancel(() => {
          if (!this.isArchiving) {
            this.springBack(0, 1);
          }
        })
    )
  }
}
