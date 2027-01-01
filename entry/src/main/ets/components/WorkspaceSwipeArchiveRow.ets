import { curves } from '@kit.ArkUI';

const SWIPE_TRIGGER_VP: number = 72;
const MAX_DRAG_VP: number = 260;
const EXIT_SLIDE_VP: number = -420;

/**
 * 会话左滑直接归档容器：左滑超过阈值松手即滑出屏幕并渐隐，同时触发归档。
 * 若归档被 Daemon 安全策略拦截或失败，isArchiving 复位时该行会弹性滑回原位。
 */
@Component
export struct WorkspaceSwipeArchiveRow {
  @Prop @Watch('onArchivingChange') isArchiving: boolean = false;
  @BuilderParam content: () => void = this.defaultContent;
  onArchive: () => void = () => {};

  @State private offsetX: number = 0;
  @State private dragOpacity: number = 1;
  private startOffsetX: number = 0;

  @Builder
  private defaultContent() {
  }

  private onArchivingChange(): void {
    if (!this.isArchiving) {
      this.springBack(0, 1);
    }
  }

  private springBack(targetX: number, targetOpacity: number): void {
    this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
      this.offsetX = targetX;
      this.dragOpacity = targetOpacity;
    });
  }

  private commitArchive(): void {
    this.onArchive();
    this.getUIContext().animateTo({ curve: curves.springMotion() }, () => {
      this.offsetX = EXIT_SLIDE_VP;
      this.dragOpacity = 0;
    });
  }

  build() {
    Row() {
      this.content()
    }
    .width('100%')
    .opacity(this.dragOpacity)
    .translate({ x: this.offsetX })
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
