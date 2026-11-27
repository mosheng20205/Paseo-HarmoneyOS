import { common } from '@kit.AbilityKit';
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
                if (this.bridge) {
                  this.bridge.injectRuntimeBootstrap();
                  this.onLayoutMetricsChanged();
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

        // 轻量可折叠悬浮工具球：无需改 Paseo 前端代码也能随时原生扫码配对、刷新或切换主机
        Column({ space: 10 }) {
          if (this.showQuickTools) {
            Column({ space: 8 }) {
              Button('扫码配对')
                .fontSize(13)
                .height(36)
                .backgroundColor('#2563EB')
                .onClick(() => {
                  this.showQuickTools = false;
                  if (this.bridge) {
                    this.bridge.startNativeScan('');
                  }
                })
              Button('刷新页面')
                .fontSize(13)
                .height(36)
                .backgroundColor('#334155')
                .onClick(() => {
                  this.showQuickTools = false;
                  this.webController.refresh();
                })
              Button('切换主机')
                .fontSize(13)
                .height(36)
                .backgroundColor('#334155')
                .onClick(() => {
                  this.showQuickTools = false;
                  this.pathStack.pop();
                })
            }
            .padding(10)
            .borderRadius(14)
            .backgroundColor('#CC1E293B')
          }

          Button(this.showQuickTools ? '×' : '⚡')
            .width(this.getFabSize())
            .height(this.getFabSize())
            .fontSize(18)
            .fontColor('#FFFFFF')
            .backgroundColor('#B31E293B')
            .borderRadius(this.getFabSize() / 2)
            .border({ width: 1, color: '#475569' })
            .onClick(() => {
              this.showQuickTools = !this.showQuickTools;
            })
        }
        .alignItems(HorizontalAlign.End)
        .margin({ right: this.getFabRightMargin(), bottom: this.getFabBottomMargin() })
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
