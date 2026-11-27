import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { webview } from '@kit.ArkWeb';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostConfig } from '../model/HostConfig';
import { BridgeHostCallbacks, PaseoJsBridge } from '../bridge/PaseoJsBridge';
import { PermissionService } from '../service/PermissionService';
import { FilePickerService } from '../service/FilePickerService';
import { OfflineAssetService } from '../service/OfflineAssetService';

const DOMAIN = 0x0000;
const TAG = 'PaseoWebPage';
const FAB_PREFS_NAME = 'paseo_ui_prefs_v1';
const KEY_FAB_OFFSET_X = 'fab_offset_x';
const KEY_FAB_OFFSET_Y = 'fab_offset_y';
const FAB_EDGE_PADDING = 8;
const QUICK_MENU_GAP = 10;
const QUICK_MENU_BUTTON_WIDTH = 88;
const QUICK_MENU_WIDTH = 108;
const QUICK_MENU_HEIGHT = 144;
const CLICK_SUPPRESS_AFTER_DRAG_MS = 180;
const MAX_RENDER_EXIT_RETRIES = 2;

/**
 * 独立子组件：将可拖动悬浮球的状态更新与手势完全隔离在子组件内部，
 * 避免拖动或位置更新触发父级 PaseoWebPage / ArkWeb 重绘或首帧阻塞。
 */
@Component
struct DraggableQuickTools {
  @Link showQuickTools: boolean;
  onScan: () => void = () => {};
  onRefresh: () => void = () => {};
  onSwitchHost: () => void = () => {};

  @StorageProp('paseo_safe_top') safeTop: number = 36;
  @StorageProp('paseo_safe_bottom') safeBottom: number = 28;
  @StorageProp('paseo_keyboard_height') keyboardHeight: number = 0;
  @StorageProp('paseo_breakpoint') breakpoint: string = 'sm';
  @StorageProp('paseo_window_width') windowWidth: number = 360;
  @StorageProp('paseo_window_height') windowHeight: number = 780;

  @State offsetX: number = 0;
  @State offsetY: number = 0;
  @State isDragging: boolean = false;

  private abilityContext: common.UIAbilityContext | null = null;
  private dragStartOffsetX: number = 0;
  private dragStartOffsetY: number = 0;
  private dragStartFingerX: number = 0;
  private dragStartFingerY: number = 0;
  private dragUseFingerCoords: boolean = false;
  private lastDragEndTime: number = 0;

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.abilityContext = ctx;
    // 异步读取持久化坐标，避免阻塞应用冷启动首帧
    this.loadSavedOffsetAsync(ctx);
  }

  private loadSavedOffsetAsync(context: common.Context): void {
    preferences.getPreferences(context, { name: FAB_PREFS_NAME })
      .then((pref: preferences.Preferences) => {
        return Promise.all([
          pref.get(KEY_FAB_OFFSET_X, 0),
          pref.get(KEY_FAB_OFFSET_Y, 0)
        ]);
      })
      .then((values: Array<preferences.ValueType>) => {
        const savedX = typeof values[0] === 'number' ? values[0] : 0;
        const savedY = typeof values[1] === 'number' ? values[1] : 0;
        if (!this.isDragging && (savedX !== 0 || savedY !== 0)) {
          this.offsetX = this.clampOffsetX(savedX);
          this.offsetY = this.clampOffsetY(savedY);
        }
      })
      .catch((err: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'loadSavedOffsetAsync warning: %{public}s', err.message);
      });
  }

  private saveOffsetAsync(x: number, y: number): void {
    if (!this.abilityContext) {
      return;
    }
    preferences.getPreferences(this.abilityContext, { name: FAB_PREFS_NAME })
      .then((pref: preferences.Preferences) => {
        return Promise.all([
          pref.put(KEY_FAB_OFFSET_X, x),
          pref.put(KEY_FAB_OFFSET_Y, y)
        ]).then(() => pref.flush());
      })
      .catch((err: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'saveOffsetAsync warning: %{public}s', err.message);
      });
  }

  private getFabSize(): number {
    return this.breakpoint === 'sm' ? 42 : 46;
  }

  private getFabRightMargin(): number {
    return this.breakpoint === 'sm' ? 14 : 24;
  }

  private getFabBottomMargin(): number {
    const baseBottom = this.safeBottom > 0 ? this.safeBottom : 16;
    return this.breakpoint === 'sm' ? baseBottom + 64 : baseBottom + 36;
  }

  private getAvailWidth(): number {
    return this.windowWidth > 0 ? this.windowWidth : 360;
  }

  private getAvailHeight(): number {
    const rawHeight = this.windowHeight > 0 ? this.windowHeight : 780;
    return Math.max(240, rawHeight - this.keyboardHeight);
  }

  private getAnchorLeft(): number {
    return this.getAvailWidth() - this.getFabRightMargin() - this.getFabSize();
  }

  private getAnchorTop(): number {
    return this.getAvailHeight() - this.getFabBottomMargin() - this.getFabSize();
  }

  private getMinTop(): number {
    const topBase = this.safeTop > 0 ? this.safeTop : 16;
    return topBase + FAB_EDGE_PADDING;
  }

  private getBottomSafePadding(): number {
    if (this.keyboardHeight > 0) {
      return FAB_EDGE_PADDING;
    }
    const bottomBase = this.safeBottom > 0 ? this.safeBottom : 16;
    return bottomBase + FAB_EDGE_PADDING;
  }

  private clampValue(value: number, minVal: number, maxVal: number): number {
    if (value < minVal) {
      return minVal;
    }
    if (value > maxVal) {
      return maxVal;
    }
    return value;
  }

  private clampOffsetX(rawOffsetX: number): number {
    const fabSize = this.getFabSize();
    const anchorLeft = this.getAnchorLeft();
    const minLeft = FAB_EDGE_PADDING;
    const maxLeft = Math.max(minLeft, this.getAvailWidth() - fabSize - FAB_EDGE_PADDING);
    const clampedLeft = this.clampValue(anchorLeft + rawOffsetX, minLeft, maxLeft);
    return clampedLeft - anchorLeft;
  }

  private clampOffsetY(rawOffsetY: number): number {
    const fabSize = this.getFabSize();
    const anchorTop = this.getAnchorTop();
    const minTop = this.getMinTop();
    const maxTop = Math.max(minTop, this.getAvailHeight() - fabSize - this.getBottomSafePadding());
    const clampedTop = this.clampValue(anchorTop + rawOffsetY, minTop, maxTop);
    return clampedTop - anchorTop;
  }

  private shouldAlignMenuLeft(): boolean {
    const fabSize = this.getFabSize();
    const fabLeft = this.getAnchorLeft() + this.clampOffsetX(this.offsetX);
    return (fabLeft + fabSize / 2) < (this.getAvailWidth() / 2);
  }

  private shouldOpenMenuBelow(): boolean {
    const fabTop = this.getAnchorTop() + this.clampOffsetY(this.offsetY);
    return (fabTop - QUICK_MENU_GAP - QUICK_MENU_HEIGHT) < this.getMinTop();
  }

  private getRenderOffsetX(): number {
    const baseOffsetX = this.clampOffsetX(this.offsetX);
    if (!this.showQuickTools || !this.shouldAlignMenuLeft()) {
      return baseOffsetX;
    }
    return baseOffsetX + (QUICK_MENU_WIDTH - this.getFabSize());
  }

  private getRenderOffsetY(): number {
    const baseOffsetY = this.clampOffsetY(this.offsetY);
    if (!this.showQuickTools || !this.shouldOpenMenuBelow()) {
      return baseOffsetY;
    }
    return baseOffsetY + QUICK_MENU_HEIGHT + QUICK_MENU_GAP;
  }

  private handlePanStart(event: GestureEvent): void {
    this.isDragging = true;
    this.dragStartOffsetX = this.clampOffsetX(this.offsetX);
    this.dragStartOffsetY = this.clampOffsetY(this.offsetY);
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
    this.offsetX = this.clampOffsetX(this.dragStartOffsetX + dx);
    this.offsetY = this.clampOffsetY(this.dragStartOffsetY + dy);
  }

  private handlePanEnd(): void {
    if (!this.isDragging) {
      return;
    }
    this.isDragging = false;
    this.dragUseFingerCoords = false;
    this.lastDragEndTime = Date.now();
    const finalX = this.clampOffsetX(this.offsetX);
    const finalY = this.clampOffsetY(this.offsetY);
    this.offsetX = finalX;
    this.offsetY = finalY;
    this.saveOffsetAsync(finalX, finalY);
  }

  private shouldIgnoreClick(): boolean {
    if (this.isDragging) {
      return true;
    }
    return (Date.now() - this.lastDragEndTime) < CLICK_SUPPRESS_AFTER_DRAG_MS;
  }

  @Builder
  private quickMenuCard() {
    Column({ space: 8 }) {
      Button('扫码配对')
        .width(QUICK_MENU_BUTTON_WIDTH)
        .fontSize(13)
        .height(36)
        .backgroundColor('#2563EB')
        .onClick(() => {
          if (this.shouldIgnoreClick()) {
            return;
          }
          this.showQuickTools = false;
          this.onScan();
        })
      Button('刷新页面')
        .width(QUICK_MENU_BUTTON_WIDTH)
        .fontSize(13)
        .height(36)
        .backgroundColor('#334155')
        .onClick(() => {
          if (this.shouldIgnoreClick()) {
            return;
          }
          this.showQuickTools = false;
          this.onRefresh();
        })
      Button('切换主机')
        .width(QUICK_MENU_BUTTON_WIDTH)
        .fontSize(13)
        .height(36)
        .backgroundColor('#334155')
        .onClick(() => {
          if (this.shouldIgnoreClick()) {
            return;
          }
          this.showQuickTools = false;
          this.onSwitchHost();
        })
    }
    .padding(10)
    .borderRadius(14)
    .backgroundColor('#CC1E293B')
    .border({ width: 1, color: '#475569' })
  }

  @Builder
  private fabButton() {
    Button(this.showQuickTools ? '×' : '⚡')
      .width(this.getFabSize())
      .height(this.getFabSize())
      .fontSize(18)
      .fontColor('#FFFFFF')
      .backgroundColor(this.isDragging ? '#E61E293B' : '#B31E293B')
      .borderRadius(this.getFabSize() / 2)
      .border({ width: 1, color: this.isDragging ? '#60A5FA' : '#475569' })
      .onClick(() => {
        if (this.shouldIgnoreClick()) {
          return;
        }
        this.showQuickTools = !this.showQuickTools;
      })
  }

  build() {
    Column({ space: QUICK_MENU_GAP }) {
      if (this.showQuickTools && !this.shouldOpenMenuBelow()) {
        this.quickMenuCard()
      }

      this.fabButton()

      if (this.showQuickTools && this.shouldOpenMenuBelow()) {
        this.quickMenuCard()
      }
    }
    .alignItems(this.shouldAlignMenuLeft() ? HorizontalAlign.Start : HorizontalAlign.End)
    .margin({ right: this.getFabRightMargin(), bottom: this.getFabBottomMargin() })
    .offset({ x: this.getRenderOffsetX(), y: this.getRenderOffsetY() })
    .parallelGesture(
      PanGesture({ fingers: 1, direction: PanDirection.All, distance: 5 })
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
}

@Component
export struct PaseoWebPage {
  @Prop host: HostConfig = new HostConfig('default', 'Paseo', 'https://app.paseo.sh');
  pathStack: NavPathStack = new NavPathStack();

  @StorageProp('paseo_safe_top') @Watch('onLayoutMetricsChanged') safeTop: number = 36;
  @StorageProp('paseo_safe_bottom') @Watch('onLayoutMetricsChanged') safeBottom: number = 28;
  @StorageProp('paseo_keyboard_height') @Watch('onLayoutMetricsChanged') keyboardHeight: number = 0;
  @StorageProp('paseo_breakpoint') @Watch('onLayoutMetricsChanged') breakpoint: string = 'sm';
  @StorageProp('paseo_window_width') @Watch('onLayoutMetricsChanged') windowWidth: number = 360;

  @State loadProgress: number = 0;
  @State isLoading: boolean = true;
  @State showQuickTools: boolean = false;
  @State loadErrorText: string = '';

  private webController: webview.WebviewController = new webview.WebviewController();
  private bridge: PaseoJsBridge | null = null;
  private abilityContext: common.UIAbilityContext | null = null;
  private renderExitRetryCount: number = 0;

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.abilityContext = ctx;

    const callbacks: BridgeHostCallbacks = {
      onRequestGoHome: () => {
        this.pathStack.pop();
      },
      onScanCompleted: (rawValue: string) => {
        this.handleScannedPayload(rawValue);
      },
      onShowToast: (msg: string) => {
        this.showToast(msg);
      }
    };
    this.bridge = new PaseoJsBridge(ctx, this.webController, callbacks);
  }

  private onLayoutMetricsChanged(): void {
    if (this.bridge) {
      const effectiveTop = this.host.nativeSafeAreaSpacer ? 0 : this.safeTop;
      const effectiveBottom = this.host.nativeSafeAreaSpacer ? 0 : this.safeBottom;
      this.bridge.injectSafeAreaCss(effectiveTop, effectiveBottom, this.keyboardHeight, this.breakpoint, this.windowWidth);
    }
  }

  private handleScannedPayload(rawValue: string): void {
    const trimmed = rawValue.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      this.showToast('识别到配对链接，正在跳转...');
      try {
        this.webController.loadUrl(trimmed);
      } catch (e) {
        const err = e as BusinessError;
        hilog.error(DOMAIN, TAG, 'loadUrl after scan failed: %{public}s', err.message);
      }
      return;
    }

    // 若为纯配对 Token / 指令字符串，则自动写入剪贴板并已同步派发 paseo:qr-scanned 事件给 Web
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, trimmed);
      pasteboard.getSystemPasteboard().setData(data);
      this.showToast('配对码已复制，可直接粘贴连接');
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'copy scanned token failed');
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message,
        duration: 2000
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'showToast failed');
    }
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Column() {
          // 可选原生状态栏安全垫片：避免未适配 --ohos-safe-top 的远端页面顶部被刘海/状态栏遮挡
          if (this.host.nativeSafeAreaSpacer && this.safeTop > 0) {
            Row()
              .width('100%')
              .height(this.safeTop)
              .backgroundColor('#0F1117')
          }

          if (this.isLoading && this.loadProgress > 0 && this.loadProgress < 100) {
            Progress({ value: this.loadProgress, total: 100, type: ProgressType.Linear })
              .width('100%')
              .height(2)
              .color('#3B82F6')
              .backgroundColor('#1E2430')
          }

          if (this.loadErrorText.length > 0) {
            Column({ space: 12 }) {
              Text('无法连接到 Paseo 服务')
                .fontSize(18)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
              Text(this.loadErrorText)
                .fontSize(13)
                .fontColor('#94A3B8')
                .textAlign(TextAlign.Center)
                .padding({ left: 24, right: 24 })
              Row({ space: 12 }) {
                Button('重试')
                  .backgroundColor('#3B82F6')
                  .onClick(() => {
                    this.loadErrorText = '';
                    this.webController.refresh();
                  })
                Button('切换主机')
                  .backgroundColor('#334155')
                  .onClick(() => {
                    this.pathStack.pop();
                  })
              }
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            .backgroundColor('#0F1117')
          } else {
            Web({ src: this.host.url, controller: this.webController })
              .width('100%')
              .layoutWeight(1)
              .backgroundColor('#0F1117')
              // 核心能力开启：JS / LocalStorage / IndexedDB / 文件访问 / 媒体播放
              .javaScriptAccess(true)
              .domStorageAccess(true)
              .databaseAccess(true)
              .fileAccess(true)
              .imageAccess(true)
              .onlineImageAccess(true)
              .mediaPlayGestureAccess(false)
              .cacheMode(CacheMode.Default)
              .mixedMode(this.host.allowMixedContent ? MixedMode.All : MixedMode.None)
              // 离线内置前端：仅在内置离线模式下拦截 https://app.paseo.sh/* 从 rawfile/paseo-web 提供静态资源（含 WASM），且自动通过 Paseo Daemon 默认 Origin 校验
              .onInterceptRequest((event): WebResourceResponse | null => {
                if (!event || this.host.id !== 'builtin-offline') {
                  return null;
                }
                return OfflineAssetService.intercept(this.abilityContext, event.request.getRequestUrl());
              })
              // 注入原生 JSBridge：window.paseoOhos
              .javaScriptProxy({
                object: this.bridge as object,
                name: 'paseoOhos',
                methodList: PaseoJsBridge.getExposedMethodList(),
                controller: this.webController
              })
              .onProgressChange((event) => {
                if (event) {
                  this.loadProgress = event.newProgress;
                  this.isLoading = event.newProgress < 100;
                }
              })
              .onPageBegin(() => {
                this.loadErrorText = '';
                this.isLoading = true;
              })
              .onPageEnd(() => {
                this.isLoading = false;
                this.renderExitRetryCount = 0;
                if (this.bridge) {
                  this.bridge.injectRuntimeBootstrap();
                  this.onLayoutMetricsChanged();
                }
              })
              // 渲染进程异常退出时自动重载，防止停留在黑屏
              .onRenderExited((event) => {
                hilog.error(DOMAIN, TAG, 'Web render exited, reason=%{public}d', event ? event.renderExitReason : -1);
                if (this.renderExitRetryCount < MAX_RENDER_EXIT_RETRIES) {
                  this.renderExitRetryCount += 1;
                  try {
                    this.webController.refresh();
                  } catch (e) {
                    const err = e as BusinessError;
                    hilog.error(DOMAIN, TAG, 'refresh after render exit failed: %{public}s', err.message);
                  }
                } else {
                  this.loadErrorText = '页面渲染进程异常退出，请点击重试恢复';
                }
              })
              .onErrorReceive((event) => {
                if (event && event.request.isMainFrame()) {
                  this.loadErrorText = `${event.error.getErrorInfo()} (${event.error.getErrorCode()})\n${this.host.url}`;
                }
              })
              // 局域网自签名 HTTPS 证书按主机配置放行
              .onSslErrorEvent((event) => {
                if (this.host.ignoreSslErrors) {
                  event.handler.handleConfirm();
                } else {
                  event.handler.handleCancel();
                  this.showToast('SSL 证书校验未通过，如为自签名内网服务请在主机设置中开启忽略证书');
                }
              })
              // 桥接点 2：Paseo 语音模式麦克风 / 摄像头权限动态申请
              .onPermissionRequest((event) => {
                if (!event || !this.abilityContext) {
                  return;
                }
                const resources = event.request.getAccessibleResource();
                PermissionService.requestWebResources(this.abilityContext, resources).then((granted: boolean) => {
                  if (granted) {
                    event.request.grant(resources);
                  } else {
                    event.request.deny();
                    this.showToast('未获得麦克风/相机权限，无法使用语音或拍摄功能');
                  }
                });
              })
              // 桥接点 4：原生图库与文件选择器接管 <input type="file">
              .onShowFileSelector((event): boolean => {
                if (!event || !this.abilityContext) {
                  return false;
                }
                const acceptTypes = event.fileSelector.getAcceptType();
                const isMultiple = event.fileSelector.getMode() === FileSelectorMode.FileOpenMultipleMode;

                FilePickerService.pickFiles(this.abilityContext, acceptTypes, isMultiple)
                  .then((uris: Array<string>) => {
                    event.result.handleFileList(uris);
                  })
                  .catch(() => {
                    event.result.handleFileList([]);
                  });
                return true;
              })
          }

          // 底部导航条安全垫片（键盘弹出时自动收起，避免双倍留白）
          if (this.host.nativeSafeAreaSpacer && this.safeBottom > 0 && this.keyboardHeight === 0) {
            Row()
              .width('100%')
              .height(this.safeBottom)
              .backgroundColor('#0F1117')
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#0F1117')

        // 轻量可折叠、可自由拖动悬浮工具球（独立子组件隔离渲染与手势）
        DraggableQuickTools({
          showQuickTools: $showQuickTools,
          onScan: () => {
            if (this.bridge) {
              this.bridge.startNativeScan('');
            }
          },
          onRefresh: () => {
            this.webController.refresh();
          },
          onSwitchHost: () => {
            this.pathStack.pop();
          }
        })
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
    // 桥接点 3：拦截系统侧滑返回手势，优先在 SPA 内部回退
    .onBackPressed((): boolean => {
      if (this.showQuickTools) {
        this.showQuickTools = false;
        return true;
      }
      try {
        if (this.webController.accessBackward()) {
          this.webController.backward();
          return true;
        }
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'accessBackward check failed');
      }
      return false;
    })
  }
}
