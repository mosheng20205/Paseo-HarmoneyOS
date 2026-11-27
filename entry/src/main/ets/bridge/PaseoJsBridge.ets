import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NotificationService } from '../service/NotificationService';
import { LiveViewAdapter } from '../service/LiveViewService';

const DOMAIN = 0x0000;
const TAG = 'PaseoJsBridge';

export interface SafeAreaPayload {
  top: number;
  bottom: number;
  keyboardHeight: number;
  breakpoint: string;
  windowWidth: number;
}

export interface BridgeHostCallbacks {
  onRequestGoHome: () => void;
  onScanCompleted: (rawValue: string) => void;
  onShowToast: (message: string) => void;
}

/**
 * 通过 ArkWeb javaScriptProxy 注入为 window.paseoOhos
 * 遵循 ArkTS 严格静态类型要求，暴露给 Web 侧的所有方法入参/出参均使用基础类型，避免跨端序列化异常
 */
export class PaseoJsBridge {
  private context: common.UIAbilityContext;
  private webController: webview.WebviewController;
  private callbacks: BridgeHostCallbacks;
  private liveViewAdapter: LiveViewAdapter;

  constructor(
    context: common.UIAbilityContext,
    webController: webview.WebviewController,
    callbacks: BridgeHostCallbacks
  ) {
    this.context = context;
    this.webController = webController;
    this.callbacks = callbacks;
    this.liveViewAdapter = new LiveViewAdapter(context);
  }

  public static getExposedMethodList(): Array<string> {
    return [
      'getSafeAreaJson',
      'scanPairingQR',
      'notifyAgentEvent',
      'updateAgentLiveStatus',
      'stopAgentLiveStatus',
      'copyText',
      'goHostManager'
    ];
  }

  /**
   * 1. 获取当前鸿蒙窗口安全区、软键盘高度和屏幕断点（JSON 字符串）
   */
  public getSafeAreaJson(): string {
    const payload: SafeAreaPayload = {
      top: AppStorage.get<number>('paseo_safe_top') ?? 0,
      bottom: AppStorage.get<number>('paseo_safe_bottom') ?? 0,
      keyboardHeight: AppStorage.get<number>('paseo_keyboard_height') ?? 0,
      breakpoint: AppStorage.get<string>('paseo_breakpoint') ?? 'sm',
      windowWidth: AppStorage.get<number>('paseo_window_width') ?? 360
    };
    return JSON.stringify(payload);
  }

  /**
   * 2. 拉起鸿蒙原生 Scan Kit 扫描 Paseo 配对二维码
   * callbackId 可选：若由 window.paseoOhosAsync.scanPairingQR() 发起，完成后自动 resolve Promise
   * 同时向 Web 派发 CustomEvent('paseo:qr-scanned', { detail: { value } })
   */
  public scanPairingQR(callbackId: string = ''): void {
    this.startNativeScan(callbackId);
  }

  public async startNativeScan(callbackId: string = ''): Promise<string> {
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: true
    };
    try {
      const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(this.context, options);
      const value = result.originalValue ? result.originalValue : '';
      if (value.length > 0) {
        this.deliverScanResultToWeb(callbackId, value, '');
        this.callbacks.onScanCompleted(value);
      } else {
        this.deliverScanResultToWeb(callbackId, '', 'EMPTY_RESULT');
      }
      return value;
    } catch (e) {
      const err = e as BusinessError;
      // 1000500002 为用户主动取消扫码，不弹错误提示
      if (err.code !== 1000500002) {
        hilog.error(DOMAIN, TAG, 'Scan Kit failed: %{public}d %{public}s', err.code, err.message);
        this.callbacks.onShowToast('扫码启动失败，请重试');
      }
      this.deliverScanResultToWeb(callbackId, '', `CANCEL_OR_ERROR:${err.code}`);
      return '';
    }
  }

  /**
   * 3. 触发鸿蒙系统本地通知（用于 Agent 审批提醒、长任务完成通知）
   */
  public notifyAgentEvent(title: string, body: string, tag: string = 'Paseo Agent'): void {
    NotificationService.publishAgentAlert(this.context, title, body, tag);
  }

  /**
   * 3b. 创建或更新鸿蒙实况窗（Live View）Agent 任务进度；未开通实况窗权限时自动降级为系统通知
   */
  public updateAgentLiveStatus(taskId: string, title: string, detail: string, progress: number): void {
    this.liveViewAdapter.updateAgentProgress(taskId, title, detail, progress);
  }

  /**
   * 3c. 结束并收起鸿蒙实况窗（Live View）任务卡片
   */
  public stopAgentLiveStatus(taskId: string): void {
    this.liveViewAdapter.stopAgentProgress(taskId);
  }

  /**
   * 4. 写入系统剪贴板
   */
  public copyText(text: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.callbacks.onShowToast('已复制到剪贴板');
      });
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'copyText failed: %{public}s', err.message);
    }
  }

  /**
   * 5. 返回原生主机管理页
   */
  public goHostManager(): void {
    this.callbacks.onRequestGoHome();
  }

  /**
   * 注入安全区与窗口断点 CSS 变量到网页 :root（适配折叠屏展开/折叠与平板分屏）
   */
  public injectSafeAreaCss(
    topVp: number,
    bottomVp: number,
    keyboardVp: number,
    breakpoint: string = 'sm',
    windowWidthVp: number = 360
  ): void {
    const safeBp = JSON.stringify(breakpoint);
    const script = `
      (function() {
        var root = document.documentElement;
        if (!root) return;
        root.style.setProperty('--ohos-safe-top', '${topVp}px');
        root.style.setProperty('--ohos-safe-bottom', '${bottomVp}px');
        root.style.setProperty('--ohos-keyboard-height', '${keyboardVp}px');
        root.style.setProperty('--ohos-window-width', '${windowWidthVp}px');
        root.style.setProperty('--ohos-breakpoint', ${safeBp});
        root.setAttribute('data-ohos-breakpoint', ${safeBp});
        window.dispatchEvent(new CustomEvent('paseo:safe-area-change', {
          detail: {
            top: ${topVp},
            bottom: ${bottomVp},
            keyboardHeight: ${keyboardVp},
            breakpoint: ${safeBp},
            windowWidth: ${windowWidthVp}
          }
        }));
      })();
    `;
    this.safeRunJs(script);
  }

  /**
   * 在页面加载完毕后注入两个实用增强：
   * 1) window.paseoOhosAsync：基于 Promise 的异步桥接封装（如 await window.paseoOhosAsync.scanPairingQR()）
   * 2) window.Notification 垫片：让未经修改的 Paseo Web UI 或插件调用标准 Web Notification 时，自动转为鸿蒙原生通知
   */
  public injectRuntimeBootstrap(): void {
    const script = `
      (function() {
        if (window.__paseoOhosBootstrapped) return;
        window.__paseoOhosBootstrapped = true;

        // 兼容 ArkWeb 内核对非标准协议 tcp:// 的 URL.hostname 解析为空的问题
        if (!window.__paseoTcpUrlPatched) {
          window.__paseoTcpUrlPatched = true;
          var NativeURL = window.URL;
          var needsPatch = true;
          try {
            var probe = new NativeURL('tcp://127.0.0.1:6767');
            if (probe.hostname === '127.0.0.1' && probe.port === '6767') needsPatch = false;
          } catch (e) {}
          if (needsPatch) {
            var formatTcp = function(inner) {
              var s = inner.toString().replace(/^http:/i, 'tcp:');
              if (inner.pathname === '/') {
                s = s.replace(/^(tcp:\\/\\/[^/?#]+)\\//i, '$1');
              }
              return s;
            };
            var PatchedURL = function(input, base) {
              var str = String(input);
              if (base === undefined && /^tcp:\\/\\//i.test(str)) {
                var inner = new NativeURL('http://' + str.slice(6));
                return {
                  protocol: 'tcp:',
                  get hostname() { return inner.hostname; },
                  set hostname(v) { inner.hostname = v; },
                  get host() { return inner.host; },
                  set host(v) { inner.host = v; },
                  get port() { return inner.port; },
                  set port(v) { inner.port = v; },
                  get username() { return inner.username; },
                  get password() { return inner.password; },
                  get pathname() { return inner.pathname === '/' ? '' : inner.pathname; },
                  get search() { return inner.search; },
                  get searchParams() { return inner.searchParams; },
                  get hash() { return inner.hash; },
                  get origin() { return 'null'; },
                  get href() { return formatTcp(inner); },
                  toString: function() { return formatTcp(inner); },
                  toJSON: function() { return formatTcp(inner); }
                };
              }
              return base !== undefined ? new NativeURL(input, base) : new NativeURL(input);
            };
            PatchedURL.prototype = NativeURL.prototype;
            if (NativeURL.createObjectURL) PatchedURL.createObjectURL = NativeURL.createObjectURL.bind(NativeURL);
            if (NativeURL.revokeObjectURL) PatchedURL.revokeObjectURL = NativeURL.revokeObjectURL.bind(NativeURL);
            if (NativeURL.canParse) PatchedURL.canParse = NativeURL.canParse.bind(NativeURL);
            window.URL = PatchedURL;
          }
        }

        var pending = {};
        var seq = 1;
        window.__paseoOhosResolve = function(id, value, err) {
          var cb = pending[id];
          if (!cb) return;
          delete pending[id];
          if (err) cb.reject(new Error(err));
          else cb.resolve(value);
        };

        window.paseoOhosAsync = {
          scanPairingQR: function() {
            return new Promise(function(resolve, reject) {
              if (!window.paseoOhos || !window.paseoOhos.scanPairingQR) {
                reject(new Error('paseoOhos bridge unavailable'));
                return;
              }
              var id = 'scan_' + (seq++);
              pending[id] = { resolve: resolve, reject: reject };
              window.paseoOhos.scanPairingQR(id);
            });
          }
        };

        // 接管标准浏览器 Notification API，转发到鸿蒙原生系统通知
        if (window.paseoOhos && window.paseoOhos.notifyAgentEvent) {
          var OhosNotification = function(title, options) {
            var body = (options && options.body) ? String(options.body) : '';
            var tag = (options && options.tag) ? String(options.tag) : 'Paseo Agent';
            window.paseoOhos.notifyAgentEvent(String(title || 'Paseo'), body, tag);
          };
          OhosNotification.permission = 'granted';
          OhosNotification.requestPermission = function(cb) {
            if (typeof cb === 'function') cb('granted');
            return Promise.resolve('granted');
          };
          OhosNotification.prototype.close = function() {};
          try {
            window.Notification = OhosNotification;
          } catch (e) {}
        }
      })();
    `;
    this.safeRunJs(script);
  }

  private deliverScanResultToWeb(callbackId: string, value: string, errMsg: string): void {
    const safeId = JSON.stringify(callbackId);
    const safeVal = JSON.stringify(value);
    const safeErr = JSON.stringify(errMsg);
    const script = `
      (function() {
        if (${safeId} && typeof window.__paseoOhosResolve === 'function') {
          window.__paseoOhosResolve(${safeId}, ${safeVal}, ${safeErr});
        }
        if (${safeVal}) {
          window.dispatchEvent(new CustomEvent('paseo:qr-scanned', { detail: { value: ${safeVal} } }));
        }
      })();
    `;
    this.safeRunJs(script);
  }

  private safeRunJs(script: string): void {
    try {
      this.webController.runJavaScript(script).catch((err: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'runJavaScript failed: %{public}s', err.message);
      });
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'runJavaScript sync error: %{public}s', err.message);
    }
  }
}
