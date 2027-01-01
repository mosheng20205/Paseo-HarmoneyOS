import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NotificationService } from '../service/NotificationService';
import { LiveViewAdapter } from '../service/LiveViewService';
import { BackgroundKeepAliveService } from '../service/BackgroundKeepAliveService';

const DOMAIN = 0x0000;
const TAG = 'PaseoJsBridge';
const BUILTIN_DAEMON_SERVER_ID = 'srv_dYbiDEut--6v';
const BUILTIN_DAEMON_PASSWORD = '462030';
const BUILTIN_DAEMON_PUBLIC_KEY_B64 = 'p9JyM7OfNIOpPntDwaO+Yi1HPjQTJYB2erV6Q86fh1k=';
const BUILTIN_SELFHOSTED_RELAY_ENDPOINT = 'relay.lingbuilder.com:443';
const BUILTIN_LAN_ENDPOINT = '192.168.3.14:6767';
const LEGACY_CF_TUNNEL_ENDPOINT = 'paseo.msimgimg.xyz:443';
const OFFICIAL_RELAY_HOST = 'relay.paseo.sh';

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
  onThemeBarChanged?: (bgColor: string, isDark: boolean) => void;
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
      'goHostManager',
      'isKeepAliveEnabled',
      'setKeepAliveEnabled',
      'syncThemeBar'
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
   * 6. 查询 / 切换鸿蒙原生后台保活状态
   */
  public isKeepAliveEnabled(): boolean {
    return BackgroundKeepAliveService.isEnabled();
  }

  public setKeepAliveEnabled(enabled: boolean): void {
    BackgroundKeepAliveService.setEnabled(this.context, enabled);
  }

  /**
   * 7. 同步 Web 页面顶部背景色与深浅色主题到原生状态栏
   */
  public syncThemeBar(bgColor: string, isDark: boolean): void {
    if (this.callbacks.onThemeBarChanged) {
      this.callbacks.onThemeBarChanged(bgColor, isDark);
    }
  }

  /**
   * 前台恢复通知：触发 Web 侧 visibilitychange 脉冲以唤醒 Paseo AppState 重连校验，
   * 并对后台可能已假死的半开 WebSocket 执行 1.8s 快速探活熔断。
   */
  public notifyForegroundResume(backgroundDurationMs: number): void {
    const safeDuration = Math.max(0, Math.round(backgroundDurationMs));
    const script = `
      (function() {
        if (typeof window.__paseoOhosNotifyForeground === 'function') {
          window.__paseoOhosNotifyForeground(${safeDuration});
        }
      })();
    `;
    this.safeRunJs(script);
  }

  /**
   * 网络切换通知（Wi-Fi <-> 5G 等）：触发 Web 侧 online 事件与快速断链探测
   */
  public notifyNetworkChanged(): void {
    const script = `
      (function() {
        if (typeof window.__paseoOhosNotifyNetworkChange === 'function') {
          window.__paseoOhosNotifyNetworkChange();
        }
      })();
    `;
    this.safeRunJs(script);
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
   * 在文档脚本执行前通过 runJavaScriptOnDocumentStart 注入：
   * 兼容 ArkWeb 内核对非标准协议 tcp:// 与 relay:// 的 URL.hostname / port 解析为空的问题
   */
  public static getDocumentStartScript(): string {
    return `
      (function() {
        if (window.__paseoCustomUrlPatched) return;
        window.__paseoCustomUrlPatched = true;
        var NativeURL = window.URL;
        var needsPatch = true;
        try {
          var pTcp = new NativeURL('tcp://127.0.0.1:6767');
          var pRelay = new NativeURL('relay://relay.lingbuilder.com:443/srv_probe?key=abc&ssl=true');
          if (
            pTcp.hostname === '127.0.0.1' && pTcp.port === '6767' &&
            pRelay.hostname === 'relay.lingbuilder.com' && pRelay.port === '443' &&
            pRelay.pathname === '/srv_probe' && pRelay.searchParams.get('key') === 'abc'
          ) {
            needsPatch = false;
          }
        } catch (e) {}
        if (!needsPatch) return;

        var PatchedURL = function(input, base) {
          var str = String(input);
          var match = base === undefined ? str.match(/^(tcp|relay):\\/\\//i) : null;
          if (match) {
            var schemeLower = match[1].toLowerCase();
            var schemeColon = schemeLower + ':';
            var rest = str.slice(match[0].length);
            var inner = new NativeURL('http://' + rest);
            var authEnd = rest.search(/[/?#]/);
            var rawAuthority = authEnd >= 0 ? rest.slice(0, authEnd) : rest;
            var explicitPort80 = /:80$/i.test(rawAuthority) && inner.port === '';
            var resolvedPort = explicitPort80 ? '80' : inner.port;
            var resolvedHost = explicitPort80 ? (inner.hostname + ':80') : inner.host;
            var formatCustom = function() {
              var s = inner.toString().replace(/^http:/i, schemeColon);
              if (explicitPort80) {
                s = s.replace(new RegExp('^(' + schemeLower + ':\\/\\/[^/?#:]+)', 'i'), '$1:80');
              }
              if (schemeLower === 'tcp' && inner.pathname === '/') {
                s = s.replace(/^(tcp:\\/\\/[^/?#]+)\\//i, '$1');
              }
              return s;
            };
            return {
              protocol: schemeColon,
              get hostname() { return inner.hostname; },
              set hostname(v) { inner.hostname = v; },
              get host() { return resolvedHost; },
              set host(v) { inner.host = v; },
              get port() { return resolvedPort; },
              set port(v) { inner.port = v; },
              get username() { return inner.username; },
              set username(v) { inner.username = v; },
              get password() { return inner.password; },
              set password(v) { inner.password = v; },
              get pathname() { return (schemeLower === 'tcp' && inner.pathname === '/') ? '' : inner.pathname; },
              set pathname(v) { inner.pathname = v; },
              get search() { return inner.search; },
              set search(v) { inner.search = v; },
              get searchParams() { return inner.searchParams; },
              get hash() { return inner.hash; },
              set hash(v) { inner.hash = v; },
              get origin() { return 'null'; },
              get href() { return formatCustom(); },
              toString: function() { return formatCustom(); },
              toJSON: function() { return formatCustom(); }
            };
          }
          return base !== undefined ? new NativeURL(input, base) : new NativeURL(input);
        };
        PatchedURL.prototype = NativeURL.prototype;
        if (NativeURL.createObjectURL) PatchedURL.createObjectURL = NativeURL.createObjectURL.bind(NativeURL);
        if (NativeURL.revokeObjectURL) PatchedURL.revokeObjectURL = NativeURL.revokeObjectURL.bind(NativeURL);
        if (NativeURL.canParse) PatchedURL.canParse = NativeURL.canParse.bind(NativeURL);
        window.URL = PatchedURL;
      })();
      (function() {
        try {
          var serverId = ${JSON.stringify(BUILTIN_DAEMON_SERVER_ID)};
          var daemonPassword = ${JSON.stringify(BUILTIN_DAEMON_PASSWORD)};
          var daemonPublicKeyB64 = ${JSON.stringify(BUILTIN_DAEMON_PUBLIC_KEY_B64)};
          var selfHostedRelayEndpoint = ${JSON.stringify(BUILTIN_SELFHOSTED_RELAY_ENDPOINT)};
          var selfHostedRelayConnId = 'relay:wss:' + selfHostedRelayEndpoint;
          var lanEndpoint = ${JSON.stringify(BUILTIN_LAN_ENDPOINT)};
          var lanConnId = 'direct:' + lanEndpoint;
          var legacyTunnelEndpoint = ${JSON.stringify(LEGACY_CF_TUNNEL_ENDPOINT)};
          var officialRelayHost = ${JSON.stringify(OFFICIAL_RELAY_HOST)};
          var params = new URLSearchParams(window.location.search || '');
          var mode = params.get('prefer');
          var key = '@paseo:daemon-registry';
          var raw = window.localStorage.getItem(key);
          var hosts = [];
          if (raw) {
            var parsed = JSON.parse(raw);
            if (Array.isArray(parsed)) hosts = parsed;
          }
          var changed = false;
          var nowIso = new Date().toISOString();

          // 若本地注册表为空，自动初始化内置主机（仅包含局域网直连与自建 E2EE 中继）
          if (hosts.length === 0) {
            hosts.push({
              serverId: serverId,
              label: 'DESKTOP-19TE7GR',
              password: daemonPassword,
              appearance: { color: '#3b82f6', icon: 'laptop' },
              lifecycle: {},
              connections: [
                { id: lanConnId, type: 'directTcp', endpoint: lanEndpoint, useTls: false },
                {
                  id: selfHostedRelayConnId,
                  type: 'relay',
                  relayEndpoint: selfHostedRelayEndpoint,
                  useTls: true,
                  daemonPublicKeyB64: daemonPublicKeyB64,
                  minimumSecurityMode: 'protected'
                }
              ],
              preferredConnectionId: mode === 'relay' ? selfHostedRelayConnId : lanConnId,
              createdAt: nowIso,
              updatedAt: nowIso
            });
            changed = true;
          }

          for (var i = 0; i < hosts.length; i++) {
            var h = hosts[i];
            if (!h || !Array.isArray(h.connections)) continue;

            // 1. 移除 Paseo 官方中继（relay.paseo.sh）及已废弃的 Cloudflare 隧道连接
            var filteredConns = [];
            for (var f = 0; f < h.connections.length; f++) {
              var fc = h.connections[f];
              if (!fc) continue;
              var isOfficialRelay = fc.type === 'relay' &&
                String(fc.relayEndpoint || '').toLowerCase().indexOf(officialRelayHost) >= 0;
              var isLegacyTunnel = fc.type === 'directTcp' &&
                String(fc.endpoint || '').toLowerCase() === legacyTunnelEndpoint;
              if (isOfficialRelay || isLegacyTunnel) {
                if (h.preferredConnectionId === fc.id) {
                  h.preferredConnectionId = '';
                }
                changed = true;
                continue;
              }
              filteredConns.push(fc);
            }
            h.connections = filteredConns;

            var isBuiltinHost = (h.serverId === serverId);
            if (isBuiltinHost) {
              // 2. 内置 Daemon 访问密码，免手动输入
              if (daemonPassword && h.password !== daemonPassword) {
                h.password = daemonPassword;
                h.updatedAt = nowIso;
                changed = true;
              }
              // 3. 自动补齐局域网直连端点（directTcp）
              var hasLanConn = false;
              for (var l = 0; l < h.connections.length; l++) {
                var lc = h.connections[l];
                if (lc && lc.type === 'directTcp' && lc.endpoint === lanEndpoint) {
                  hasLanConn = true;
                  if (lc.useTls !== false || lc.id !== lanConnId) {
                    lc.id = lanConnId;
                    lc.useTls = false;
                    changed = true;
                  }
                  break;
                }
              }
              if (!hasLanConn) {
                h.connections.unshift({
                  id: lanConnId,
                  type: 'directTcp',
                  endpoint: lanEndpoint,
                  useTls: false
                });
                h.updatedAt = nowIso;
                changed = true;
              }
              // 4. 自动补齐自建 E2EE 中继端点（relay.lingbuilder.com:443）
              var hasSelfHostedRelay = false;
              for (var k = 0; k < h.connections.length; k++) {
                var conn = h.connections[k];
                if (conn && conn.type === 'relay' && conn.relayEndpoint === selfHostedRelayEndpoint) {
                  hasSelfHostedRelay = true;
                  if (conn.id !== selfHostedRelayConnId ||
                    conn.useTls !== true ||
                    conn.daemonPublicKeyB64 !== daemonPublicKeyB64 ||
                    conn.minimumSecurityMode !== 'protected') {
                    conn.id = selfHostedRelayConnId;
                    conn.useTls = true;
                    conn.daemonPublicKeyB64 = daemonPublicKeyB64;
                    conn.minimumSecurityMode = 'protected';
                    h.updatedAt = nowIso;
                    changed = true;
                  }
                  break;
                }
              }
              if (!hasSelfHostedRelay) {
                h.connections.push({
                  id: selfHostedRelayConnId,
                  type: 'relay',
                  relayEndpoint: selfHostedRelayEndpoint,
                  useTls: true,
                  daemonPublicKeyB64: daemonPublicKeyB64,
                  minimumSecurityMode: 'protected'
                });
                h.updatedAt = nowIso;
                changed = true;
              }
            }

            // 5. 按卡片或悬浮球选择的通道调整优先连接（仅支持 direct / relay）
            if (mode === 'relay' || mode === 'direct') {
              var matchIdx = -1;
              for (var j = 0; j < h.connections.length; j++) {
                var c = h.connections[j];
                if (!c) continue;
                if (mode === 'relay' && c.type === 'relay') {
                  if (c.relayEndpoint === selfHostedRelayEndpoint) {
                    matchIdx = j;
                    break;
                  }
                  if (matchIdx < 0) {
                    matchIdx = j;
                  }
                }
                if (mode === 'direct' && c.type === 'directTcp' && !c.useTls) {
                  matchIdx = j;
                  break;
                }
              }
              if (matchIdx >= 0) {
                var target = h.connections[matchIdx];
                if (h.preferredConnectionId !== target.id || matchIdx !== 0) {
                  h.preferredConnectionId = target.id;
                  if (matchIdx > 0) {
                    h.connections.splice(matchIdx, 1);
                    h.connections.unshift(target);
                  }
                  h.updatedAt = nowIso;
                  changed = true;
                }
              }
            } else if (!h.preferredConnectionId && h.connections.length > 0) {
              h.preferredConnectionId = h.connections[0].id;
              h.updatedAt = nowIso;
              changed = true;
            }
          }
          if (changed) {
            window.localStorage.setItem(key, JSON.stringify(hosts));
          }
        } catch (e) {}
      })();
      (function() {
        if (window.__paseoWsFastResumePatched) return;
        window.__paseoWsFastResumePatched = true;
        var NativeWebSocket = window.WebSocket;
        var tracked = new Set();
        var watchdogTimer = null;

        if (typeof NativeWebSocket === 'function') {
          var WrappedWebSocket = function(url, protocols) {
            var ws = protocols !== undefined
              ? new NativeWebSocket(url, protocols)
              : new NativeWebSocket(url);
            var meta = { ws: ws, createdAt: Date.now(), lastInboundAt: Date.now() };
            tracked.add(meta);
            try {
              ws.addEventListener('open', function() {
                meta.lastInboundAt = Date.now();
              });
              ws.addEventListener('message', function() {
                meta.lastInboundAt = Date.now();
              });
              ws.addEventListener('close', function() {
                tracked.delete(meta);
              });
              ws.addEventListener('error', function() {
                if (ws.readyState === 3) tracked.delete(meta);
              });
            } catch (e) {}
            return ws;
          };
          WrappedWebSocket.prototype = NativeWebSocket.prototype;
          WrappedWebSocket.CONNECTING = NativeWebSocket.CONNECTING;
          WrappedWebSocket.OPEN = NativeWebSocket.OPEN;
          WrappedWebSocket.CLOSING = NativeWebSocket.CLOSING;
          WrappedWebSocket.CLOSED = NativeWebSocket.CLOSED;
          window.WebSocket = WrappedWebSocket;
        }

        function pulseVisibilityAndOnline(reason, bgDurationMs) {
          try {
            Object.defineProperty(document, 'visibilityState', {
              configurable: true,
              get: function() { return 'hidden'; }
            });
            Object.defineProperty(document, 'hidden', {
              configurable: true,
              get: function() { return true; }
            });
            document.dispatchEvent(new Event('visibilitychange'));
          } catch (e) {} finally {
            try { delete document.visibilityState; } catch (e) {}
            try { delete document.hidden; } catch (e) {}
          }
          try {
            document.dispatchEvent(new Event('visibilitychange'));
            window.dispatchEvent(new Event('focus'));
            window.dispatchEvent(new Event('online'));
            window.dispatchEvent(new CustomEvent('paseo:app-foreground', {
              detail: { reason: reason, backgroundDurationMs: bgDurationMs }
            }));
          } catch (e) {}
        }

        function armStaleSocketWatchdog(wakeAt, timeoutMs) {
          if (watchdogTimer) {
            clearTimeout(watchdogTimer);
            watchdogTimer = null;
          }
          var openCandidates = [];
          var connectingCandidates = [];
          tracked.forEach(function(meta) {
            if (!meta || !meta.ws) return;
            var rs = meta.ws.readyState;
            if (rs === 1 && meta.createdAt <= wakeAt) {
              openCandidates.push(meta);
            } else if (rs === 0 && (wakeAt - meta.createdAt) >= 2000) {
              connectingCandidates.push(meta);
            } else if (rs === 3) {
              tracked.delete(meta);
            }
          });
          if (openCandidates.length === 0 && connectingCandidates.length === 0) {
            return;
          }
          watchdogTimer = setTimeout(function() {
            watchdogTimer = null;
            for (var i = 0; i < openCandidates.length; i++) {
              var item = openCandidates[i];
              if (item.ws.readyState === 1 && item.lastInboundAt < wakeAt) {
                try {
                  item.ws.close(4000, 'ohos-foreground-stale');
                } catch (e) {}
              }
            }
            for (var j = 0; j < connectingCandidates.length; j++) {
              var cItem = connectingCandidates[j];
              if (cItem.ws.readyState === 0) {
                try {
                  cItem.ws.close(4001, 'ohos-foreground-stale-connecting');
                } catch (e) {}
              }
            }
          }, timeoutMs);
        }

        window.__paseoOhosNotifyForeground = function(bgDurationMs) {
          var dur = typeof bgDurationMs === 'number' ? bgDurationMs : 0;
          var wakeAt = Date.now();
          pulseVisibilityAndOnline('foreground', dur);
          // 后台离开超过 5 秒时启动 1.8 秒死连接快速熔断：
          // 正常存活的连接会在 <300ms 内响应 Paseo 的前台 ping；半开僵死连接则在 1.8s 内立刻重连而非干等 10-50 秒
          if (dur >= 5000) {
            armStaleSocketWatchdog(wakeAt, 1800);
          }
        };

        window.__paseoOhosNotifyNetworkChange = function() {
          var wakeAt = Date.now();
          pulseVisibilityAndOnline('network', 0);
          armStaleSocketWatchdog(wakeAt, 1800);
        };
      })();
    `;
  }

  /**
   * 在页面加载完毕后注入两个实用增强：
   * 1) window.paseoOhosAsync：基于 Promise 的异步桥接封装（如 await window.paseoOhosAsync.scanPairingQR()）
   * 2) window.Notification 垫片：让未经修改的 Paseo Web UI 或插件调用标准 Web Notification 时，自动转为鸿蒙原生通知
   */
  public injectRuntimeBootstrap(): void {
    const urlPatch = PaseoJsBridge.getDocumentStartScript();
    const script = `
      ${urlPatch}
      (function() {
        if (window.__paseoOhosBootstrapped) return;
        window.__paseoOhosBootstrapped = true;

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

        // 同步 Paseo Web 顶部背景色与深浅色模式到鸿蒙原生状态栏，确保图标和文字始终清晰可见
        if (window.paseoOhos && window.paseoOhos.syncThemeBar) {
          var lastSentBg = '';
          var lastSentDark = null;

          function parseCssColor(raw) {
            if (!raw || typeof raw !== 'string') return null;
            var s = raw.trim();
            if (!s || s === 'transparent' || s === 'none') return null;
            var rgbMatch = s.match(/^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)(?:\s*,\s*([0-9.]+))?\s*\)$/i);
            if (rgbMatch) {
              var alpha = rgbMatch[4] !== undefined ? parseFloat(rgbMatch[4]) : 1;
              if (alpha < 0.5) return null;
              return {
                r: Math.min(255, parseInt(rgbMatch[1], 10)),
                g: Math.min(255, parseInt(rgbMatch[2], 10)),
                b: Math.min(255, parseInt(rgbMatch[3], 10))
              };
            }
            var hexMatch = s.match(/^#([0-9a-f]{3}|[0-9a-f]{6})$/i);
            if (hexMatch) {
              var h = hexMatch[1];
              if (h.length === 3) {
                h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2];
              }
              return {
                r: parseInt(h.slice(0, 2), 16),
                g: parseInt(h.slice(2, 4), 16),
                b: parseInt(h.slice(4, 6), 16)
              };
            }
            return null;
          }

          function toHexColor(c) {
            function pad(n) {
              var h = n.toString(16).toUpperCase();
              return h.length < 2 ? '0' + h : h;
            }
            return '#' + pad(c.r) + pad(c.g) + pad(c.b);
          }

          function detectTopSurfaceColor() {
            try {
              var x = Math.max(8, Math.floor((window.innerWidth || 360) / 2));
              var el = document.elementFromPoint(x, 4);
              while (el && el !== document.documentElement) {
                var parsed = parseCssColor(window.getComputedStyle(el).backgroundColor);
                if (parsed) return parsed;
                el = el.parentElement;
              }
            } catch (e) {}
            try {
              var rootEl = document.getElementById('root');
              if (rootEl) {
                var rootFirst = rootEl.firstElementChild;
                if (rootFirst) {
                  var c1 = parseCssColor(window.getComputedStyle(rootFirst).backgroundColor);
                  if (c1) return c1;
                }
                var cRoot = parseCssColor(window.getComputedStyle(rootEl).backgroundColor);
                if (cRoot) return cRoot;
              }
              var cBody = document.body ? parseCssColor(window.getComputedStyle(document.body).backgroundColor) : null;
              if (cBody) return cBody;
              var cHtml = parseCssColor(window.getComputedStyle(document.documentElement).backgroundColor);
              if (cHtml) return cHtml;
            } catch (e) {}
            try {
              var meta = document.querySelector('meta[name="theme-color"]');
              if (meta && meta.content) {
                var cMeta = parseCssColor(meta.content);
                if (cMeta) return cMeta;
              }
            } catch (e) {}
            return { r: 0, g: 0, b: 0 };
          }

          function reportThemeBar() {
            try {
              var c = detectTopSurfaceColor();
              var hex = toHexColor(c);
              var luminance = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b;
              var isDark = luminance < 140;
              if (hex !== lastSentBg || isDark !== lastSentDark) {
                lastSentBg = hex;
                lastSentDark = isDark;
                window.paseoOhos.syncThemeBar(hex, isDark);
              }
            } catch (e) {}
          }

          reportThemeBar();
          setTimeout(reportThemeBar, 250);
          setTimeout(reportThemeBar, 900);
          setTimeout(reportThemeBar, 2000);

          try {
            var themeObserver = new MutationObserver(function() {
              reportThemeBar();
            });
            themeObserver.observe(document.documentElement, {
              attributes: true,
              attributeFilter: ['class', 'style', 'data-theme']
            });
            if (document.body) {
              themeObserver.observe(document.body, {
                attributes: true,
                attributeFilter: ['class', 'style', 'data-theme']
              });
            }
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
