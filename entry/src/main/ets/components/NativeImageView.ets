import { isPermanentImageError, NativeImageCacheService } from '../service/NativeImageCacheService';
import { NativeConnectionState, PaseoClientListener, PaseoNativeClient } from '../service/PaseoNativeClient';
import { PaseoColors, PaseoRadius } from '../theme/DesignTokens';

/**
 * 原生图片加载组件：
 * - 自动解析并缓存宿主机本地路径 / file:// / data: / http(s):// 图片
 * - 支持加载骨架、解码失败提示与点击重试
 * - 点击图片触发全屏缩放预览回调
 */
@Component
export struct NativeImageView {
  @Prop @Watch('onSourceChanged') source: string = '';
  @Prop alt: string = '';
  @Prop workspaceRoot: string = '';
  @Prop localUriHint: string = '';
  @Prop compact: boolean = false;
  @Prop autoHideIfMissing: boolean = false;
  onPreview: (uri: string, alt: string) => void = (_uri: string, _alt: string) => {};

  @State resolvedUri: string = '';
  @State loadState: string = 'loading'; // 'loading' | 'ready' | 'error'
  @State errorMessage: string = '';
  @State hiddenAsMissing: boolean = false;

  private loadSeq: number = 0;
  private connListener: PaseoClientListener | null = null;

  aboutToAppear(): void {
    const listener: PaseoClientListener = {
      onConnectionStateChanged: (state: NativeConnectionState) => {
        if (
          state.status === 'connected' &&
          this.loadState === 'error' &&
          !this.hiddenAsMissing &&
          !isPermanentImageError(this.errorMessage)
        ) {
          this.startLoad(false);
        }
      }
    };
    this.connListener = listener;
    PaseoNativeClient.getInstance().addListener(listener);
    this.startLoad(false);
  }

  aboutToDisappear(): void {
    if (this.connListener) {
      PaseoNativeClient.getInstance().removeListener(this.connListener);
      this.connListener = null;
    }
  }

  private onSourceChanged(): void {
    this.hiddenAsMissing = false;
    this.startLoad(false);
  }

  private startLoad(forceRefresh: boolean): void {
    this.loadSeq += 1;
    const seq = this.loadSeq;
    this.hiddenAsMissing = false;

    if (this.localUriHint.trim().length > 0) {
      this.resolvedUri = this.localUriHint.trim();
      this.loadState = 'ready';
      this.errorMessage = '';
      return;
    }

    if (this.source.trim().length === 0) {
      this.loadState = 'error';
      this.errorMessage = '图片地址无效';
      return;
    }

    if (!forceRefresh) {
      const cached = NativeImageCacheService.getInstance().peekCachedUri(this.source, this.workspaceRoot);
      if (cached.length > 0) {
        this.resolvedUri = cached;
        this.loadState = 'ready';
        this.errorMessage = '';
        return;
      }
    }

    this.loadState = 'loading';
    this.errorMessage = '';
    NativeImageCacheService.getInstance()
      .resolveImageUri(this.source, this.workspaceRoot, this.localUriHint, forceRefresh)
      .then((uri: string) => {
        if (seq !== this.loadSeq) {
          return;
        }
        this.resolvedUri = uri;
        this.loadState = 'ready';
      })
      .catch((err: Error) => {
        if (seq !== this.loadSeq) {
          return;
        }
        const msg = err.message && err.message.length > 0 ? err.message : '图片加载失败';
        this.loadState = 'error';
        this.errorMessage = msg;
        if (this.autoHideIfMissing && isPermanentImageError(msg)) {
          this.hiddenAsMissing = true;
        }
      });
  }

  build() {
    if (this.hiddenAsMissing) {
      Row()
        .width(0)
        .height(0)
    } else if (this.compact) {
      // 紧凑缩略图模式（用于用户气泡、Markdown 图片画廊、工具卡片、思考过程）
      Stack() {
        if (this.loadState === 'ready' && this.resolvedUri.length > 0) {
          Image(this.resolvedUri)
            .width(108)
            .height(108)
            .objectFit(ImageFit.Cover)
            .borderRadius(10)
            .onError(() => {
              this.loadState = 'error';
              this.errorMessage = '解码失败';
            })
            .onClick(() => {
              this.onPreview(this.resolvedUri, this.alt.length > 0 ? this.alt : '图片');
            })
        } else if (this.loadState === 'loading') {
          Column({ space: 4 }) {
            LoadingProgress()
              .width(22)
              .height(22)
              .color(PaseoColors.ACCENT_TEXT)
            Text('加载中')
              .fontSize(10)
              .fontColor(PaseoColors.TEXT_MUTED)
          }
          .width(108)
          .height(108)
          .justifyContent(FlexAlign.Center)
          .borderRadius(10)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        } else {
          Column({ space: 4 }) {
            Text('加载失败')
              .fontSize(11)
              .fontColor(PaseoColors.DANGER_TEXT)
            Text('点击重试')
              .fontSize(10)
              .fontColor(PaseoColors.ACCENT_TEXT)
          }
          .width(108)
          .height(108)
          .justifyContent(FlexAlign.Center)
          .borderRadius(10)
          .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
          .border({ width: 1, color: PaseoColors.DANGER_BORDER })
          .onClick(() => {
            this.startLoad(true);
          })
        }
      }
      .borderRadius(10)
      .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
      .clip(true)
    } else {
      // Markdown 消息大图展示模式
      Column({ space: 4 }) {
        if (this.loadState === 'ready' && this.resolvedUri.length > 0) {
          Image(this.resolvedUri)
            .width('100%')
            .constraintSize({ minHeight: 80, maxHeight: 380 })
            .objectFit(ImageFit.Contain)
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CODE)
            .onError(() => {
              this.loadState = 'error';
              this.errorMessage = '图片解码失败';
            })
            .onClick(() => {
              this.onPreview(this.resolvedUri, this.alt.length > 0 ? this.alt : 'Image');
            })

          if (this.alt.length > 0 && this.alt !== 'Image') {
            Text(this.alt)
              .fontSize(11)
              .fontColor(PaseoColors.TEXT_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        } else if (this.loadState === 'loading') {
          Row({ space: 8 }) {
            LoadingProgress()
              .width(20)
              .height(20)
              .color(PaseoColors.ACCENT)
            Text(this.alt.length > 0 ? `正在加载图片 (${this.alt})...` : '正在加载图片...')
              .fontSize(12)
              .fontColor(PaseoColors.TEXT_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .height(96)
          .padding({ left: 14, right: 14 })
          .justifyContent(FlexAlign.Center)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
        } else {
          Row({ space: 8 }) {
            Column({ space: 3 }) {
              Text(this.alt.length > 0 ? `图片无法显示：${this.alt}` : '图片无法显示')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.DANGER_TEXT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.errorMessage.length > 0 ? this.errorMessage : '点击重试')
                .fontSize(11)
                .fontColor(PaseoColors.TEXT_MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text('重试')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.ACCENT_TEXT)
              .padding({ left: 12, right: 12, top: 5, bottom: 5 })
              .borderRadius(PaseoRadius.PILL)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
          }
          .width('100%')
          .padding(12)
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(PaseoColors.DANGER_BG)
          .border({ width: 0.6, color: PaseoColors.DANGER_BORDER })
          .onClick(() => {
            this.startLoad(true);
          })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }
}
