import { curves } from '@kit.ArkUI';
import { formatShortDate, SessionStateBucket } from '../model/PaseoModels';
import { PaseoColors, PaseoRadius, PaseoType } from '../theme/DesignTokens';
import { SessionStatusIndicator } from './SessionStatusIndicator';

const SWIPE_TRIGGER_VP: number = 72;
const MAX_DRAG_VP: number = 260;
const EXIT_SLIDE_VP: number = -420;

/**
 * 工作区会话行 + 左滑直接归档容器（Apple iOS Inset Grouped 风格）：
 * - 所有展示字段以原始值 @Prop 传入，保证外层 ForEach 使用稳定 ws.id 时仍能 100% 响应式更新状态/标题/角标。
 * - 左滑时底层渐显 iOS 红色「归档」反馈；超过阈值松手即滑出屏幕并渐隐，同时触发归档。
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
    Stack({ alignContent: Alignment.End }) {
      // iOS 左滑归档红色提示底层（仅拖动时显现）
      if (this.offsetX < -4) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.archivebox_fill'))
            .fontSize(15)
            .fontColor(['#FFFFFF'])
          Text(this.offsetX <= -SWIPE_TRIGGER_VP ? '松手归档' : '归档')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
        }
        .height('100%')
        .padding({ left: 16, right: 16 })
        .justifyContent(FlexAlign.End)
        .alignItems(VerticalAlign.Center)
        .borderRadius(PaseoRadius.MD)
        .backgroundColor(this.offsetX <= -SWIPE_TRIGGER_VP ? PaseoColors.DANGER : PaseoColors.DANGER_BORDER)
        .opacity(Math.min(1, Math.abs(this.offsetX) / 48))
      }

      Row({ space: 12 }) {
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
                .fontSize(10.5)
                .fontColor(PaseoColors.TEAL_TEXT)
                .backgroundColor(PaseoColors.TEAL_BG)
                .borderRadius(5)
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .maxLines(1)
                .constraintSize({ maxWidth: 112 })
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.rectangle_stack'))
                .fontSize(10)
                .fontColor([PaseoColors.TEXT_SUBTLE])
              Text(`${Math.max(1, this.agentCount)}`)
                .fontSize(11)
                .fontColor(PaseoColors.TEXT_SUBTLE)
            }

            Text(formatShortDate(this.activityAt))
              .fontSize(11)
              .fontColor(PaseoColors.TEXT_SUBTLE)
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // iOS 圆形次级操作按钮（扩大至 44vp 触控热区）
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
        .accessibilityText('更多会话操作')
        .onClick(() => {
          this.onMore();
        })
      }
      .width('100%')
      .constraintSize({ minHeight: 54 })
      .padding({ left: 12, right: 10, top: 9, bottom: 9 })
      .borderRadius(PaseoRadius.MD)
      .backgroundColor(this.pendingPermissionCount > 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD_SUBTLE)
      .stateStyles({
        normal: {
          .backgroundColor(this.pendingPermissionCount > 0 ? PaseoColors.WARNING_BG : PaseoColors.BG_CARD_SUBTLE)
        },
        pressed: {
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        }
      })
      .border({
        width: this.pendingPermissionCount > 0 ? 0.8 : 0,
        color: this.pendingPermissionCount > 0 ? PaseoColors.WARNING_BORDER : Color.Transparent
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
    .width('100%')
    .borderRadius(PaseoRadius.MD)
    .clip(true)
  }
}
