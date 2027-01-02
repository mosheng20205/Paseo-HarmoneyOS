import { SessionStateBucket } from '../model/PaseoModels';
import { PaseoColors } from '../theme/DesignTokens';

/**
 * 运行中旋转指示器（独立子组件，确保仅在 bucket === 'running' 时运行动画并在切换状态后自动销毁）
 * 视觉对齐 Paseo 桌面端 StatusRing：蓝色实心中心点 + 淡蓝底环 + 90° 弧线 900ms/圈匀速旋转
 */
@Component
struct RunningStatusRing {
  @Prop ringSize: number = 12;
  @Prop dotSize: number = 6;
  @State private spinAngle: number = 0;

  private startSpin(): void {
    this.spinAngle = 0;
    try {
      this.getUIContext().animateTo(
        {
          duration: 900,
          curve: Curve.Linear,
          iterations: -1,
          playMode: PlayMode.Normal
        },
        () => {
          this.spinAngle = 360;
        }
      );
    } catch (_e) {
      // ignore if UIContext unavailable in preview
    }
  }

  private getCircumference(): number {
    return Math.PI * this.ringSize;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 淡蓝底环轨道
      Circle({ width: this.ringSize, height: this.ringSize })
        .fill(Color.Transparent)
        .stroke(PaseoColors.STATUS_RUNNING)
        .strokeWidth(1.5)
        .opacity(0.28)

      // 旋转的 90° 弧线
      Circle({ width: this.ringSize, height: this.ringSize })
        .fill(Color.Transparent)
        .stroke(PaseoColors.STATUS_RUNNING)
        .strokeWidth(1.5)
        .strokeLineCap(LineCapStyle.Round)
        .strokeDashArray([this.getCircumference() * 0.25, this.getCircumference() * 0.75])
        .opacity(0.92)
        .rotate({ angle: this.spinAngle })

      // 中心蓝色实心圆点
      Row()
        .width(this.dotSize)
        .height(this.dotSize)
        .borderRadius(this.dotSize / 2)
        .backgroundColor(PaseoColors.STATUS_RUNNING)
    }
    .width(this.ringSize + 2)
    .height(this.ringSize + 2)
    .onAppear(() => {
      this.startSpin();
    })
  }
}

/**
 * 统一会话/标签 6 态状态指示器（对齐 Paseo 电脑端 WorkspaceStatusIndicator 规范）
 * - running     : 蓝点 + 蓝色旋转光环（进行中 / 创建中）
 * - waiting     : 蓝色静态 8 段虚线环（回合结束，等待后台/子任务）
 * - needs_input : 琥珀黄实心圆形感叹号（待权限审批 / 需用户输入）
 * - attention   : 绿色实心圆点（任务已完成、未读；点进会话后自动变灰）
 * - failed      : 红色实心圆点（执行出错、未读；点进会话后自动变灰）
 * - done        : 低存在感灰色圆点（已完成且已读 / 空闲）
 */
@Component
export struct SessionStatusIndicator {
  @Prop bucket: SessionStateBucket = 'done';
  @Prop indicatorSize: number = 14;

  private getRingSize(): number {
    return Math.max(10, this.indicatorSize - 2);
  }

  private getWaitingSize(): number {
    return Math.max(9, this.indicatorSize - 4);
  }

  private getWaitingDash(): number {
    return (Math.PI * this.getWaitingSize()) / 16;
  }

  private getActiveDotSize(): number {
    return Math.max(6, Math.round(this.indicatorSize * 0.5));
  }

  private getCenterDotSize(): number {
    return Math.max(4, Math.round(this.indicatorSize * 0.43));
  }

  private getAlertSize(): number {
    return Math.max(11, this.indicatorSize - 1);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.bucket === 'running') {
        RunningStatusRing({
          ringSize: this.getRingSize(),
          dotSize: this.getCenterDotSize()
        })
      } else if (this.bucket === 'waiting') {
        Circle({ width: this.getWaitingSize(), height: this.getWaitingSize() })
          .fill(Color.Transparent)
          .stroke(PaseoColors.STATUS_RUNNING)
          .strokeWidth(1.5)
          .strokeDashArray([this.getWaitingDash(), this.getWaitingDash()])
          .opacity(0.9)
      } else if (this.bucket === 'needs_input') {
        Row() {
          Text('!')
            .fontSize(Math.max(8, Math.round(this.getAlertSize() * 0.72)))
            .fontWeight(FontWeight.Bolder)
            .fontColor(PaseoColors.BG_CANVAS)
            .lineHeight(this.getAlertSize())
            .textAlign(TextAlign.Center)
        }
        .width(this.getAlertSize())
        .height(this.getAlertSize())
        .borderRadius(this.getAlertSize() / 2)
        .backgroundColor(PaseoColors.STATUS_WARNING)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
      } else if (this.bucket === 'attention') {
        Row()
          .width(this.getActiveDotSize())
          .height(this.getActiveDotSize())
          .borderRadius(this.getActiveDotSize() / 2)
          .backgroundColor(PaseoColors.STATUS_SUCCESS)
      } else if (this.bucket === 'failed') {
        Row()
          .width(this.getActiveDotSize())
          .height(this.getActiveDotSize())
          .borderRadius(this.getActiveDotSize() / 2)
          .backgroundColor(PaseoColors.STATUS_DANGER)
      } else {
        Row()
          .width(this.getCenterDotSize())
          .height(this.getCenterDotSize())
          .borderRadius(this.getCenterDotSize() / 2)
          .backgroundColor(PaseoColors.STATUS_DONE)
          .opacity(0.38)
      }
    }
    .width(this.indicatorSize)
    .height(this.indicatorSize)
    .flexShrink(0)
  }
}

const IOS_SPINNER_PERIOD_MS: number = 850;
const IOS_SPINNER_ANGLES: Array<number> = [0, 45, 90, 135, 180, 225, 270, 315];
const IOS_SPINNER_OPACITIES: Array<number> = [1.0, 0.14, 0.22, 0.32, 0.44, 0.58, 0.72, 0.86];

/**
 * Apple iOS 风格菊花加载指示器（UIActivityIndicatorView 8 瓣渐变刻度）
 * 使用墙钟时间同步初始相位，确保流式输出触发列表项刷新时旋转连续无跳变
 */
@Component
struct IosActivitySpinner {
  @Prop spinnerSize: number = 13;
  @Prop tintColor: string = PaseoColors.STATUS_RUNNING;
  @State private spinAngle: number = 0;

  aboutToAppear(): void {
    this.spinAngle = ((Date.now() % IOS_SPINNER_PERIOD_MS) / IOS_SPINNER_PERIOD_MS) * 360;
  }

  private startSpin(): void {
    const startAngle = ((Date.now() % IOS_SPINNER_PERIOD_MS) / IOS_SPINNER_PERIOD_MS) * 360;
    this.spinAngle = startAngle;
    try {
      this.getUIContext().animateTo(
        {
          duration: IOS_SPINNER_PERIOD_MS,
          curve: Curve.Linear,
          iterations: -1,
          playMode: PlayMode.Normal
        },
        () => {
          this.spinAngle = startAngle + 360;
        }
      );
    } catch (_e) {
      // ignore if UIContext unavailable in preview
    }
  }

  private getSpokeWidth(): number {
    return Math.max(1.3, Math.round(this.spinnerSize * 0.115 * 10) / 10);
  }

  private getSpokeHeight(): number {
    return Math.max(3.0, Math.round(this.spinnerSize * 0.28 * 10) / 10);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      ForEach(IOS_SPINNER_ANGLES, (deg: number, idx: number) => {
        Column() {
          Row()
            .width(this.getSpokeWidth())
            .height(this.getSpokeHeight())
            .borderRadius(this.getSpokeWidth() / 2)
            .backgroundColor(this.tintColor)
            .opacity(IOS_SPINNER_OPACITIES[idx])
        }
        .width(this.spinnerSize)
        .height(this.spinnerSize)
        .alignItems(HorizontalAlign.Center)
        .justifyContent(FlexAlign.Start)
        .rotate({ angle: deg })
      }, (deg: number) => `ios_spoke_${deg}`)
    }
    .width(this.spinnerSize)
    .height(this.spinnerSize)
    .rotate({ angle: this.spinAngle })
    .onAppear(() => {
      this.startSpin();
    })
  }
}

/**
 * 会话单条消息状态指示器（Apple iOS 18 HIG Dark Mode）
 * - running   : iOS 风格 8 瓣转圈（任务/工具/思考/回复仍在进行中）
 * - completed : Apple System Green (#30D158) 实心圆点（该条消息已完成）
 * - failed    : Apple System Red (#FF453A) 实心圆点（该条消息执行失败）
 */
@Component
export struct TimelineItemStatusIndicator {
  @Prop status: string = 'completed'; // 'running' | 'completed' | 'failed'
  @Prop indicatorSize: number = 13;
  @Prop spinnerColor: string = PaseoColors.STATUS_RUNNING;

  private getDotSize(): number {
    return Math.max(6, Math.round(this.indicatorSize * 0.54));
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.status === 'running') {
        IosActivitySpinner({
          spinnerSize: this.indicatorSize,
          tintColor: this.spinnerColor
        })
      } else if (this.status === 'failed') {
        Row()
          .width(this.getDotSize())
          .height(this.getDotSize())
          .borderRadius(this.getDotSize() / 2)
          .backgroundColor(PaseoColors.STATUS_DANGER)
          .shadow({
            radius: 4,
            color: '#4DFF453A',
            offsetX: 0,
            offsetY: 0
          })
      } else {
        Row()
          .width(this.getDotSize())
          .height(this.getDotSize())
          .borderRadius(this.getDotSize() / 2)
          .backgroundColor(PaseoColors.STATUS_SUCCESS)
          .shadow({
            radius: 4,
            color: '#4D30D158',
            offsetX: 0,
            offsetY: 0
          })
      }
    }
    .width(this.indicatorSize)
    .height(this.indicatorSize)
    .flexShrink(0)
  }
}
