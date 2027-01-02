import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { webview } from '@kit.ArkWeb';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostConfig } from '../model/HostConfig';
import { BridgeHostCallbacks, PaseoJsBridge } from '../bridge/PaseoJsBridge';
import { PermissionService } from '../service/PermissionService';
import { FilePickerService } from '../service/FilePickerService';
import { OFFLINE_ENTRY_URL, OFFLINE_VIRTUAL_ORIGIN, OfflineAssetService } from '../service/OfflineAssetService';
import {
  APP_STORAGE_KEEP_ALIVE_ENABLED,
  BackgroundKeepAliveService
} from '../service/BackgroundKeepAliveService';
import { SystemBarService } from '../service/SystemBarService';
import { PaseoColors, PaseoRadius } from '../theme/DesignTokens';

const DOMAIN = 0x0000;
const TAG = 'PaseoWebPage';
const FAB_PREFS_NAME = 'paseo_ui_prefs_v1';
const KEY_FAB_OFFSET_X = 'fab_offset_x';
const KEY_FAB_OFFSET_Y = 'fab_offset_y';
const FAB_EDGE_PADDING = 8;
const QUICK_MENU_GAP = 10;
const QUICK_MENU_BUTTON_WIDTH = 98;
const QUICK_MENU_WIDTH = 118;
const QUICK_MENU_HEIGHT = 288;
const CLICK_SUPPRESS_AFTER_DRAG_MS = 180;
const MAX_RENDER_EXIT_RETRIES = 2;

/**
 * 独立子组件：将可拖动悬浮球的状态更新与手势完全隔离在子组件内部，
 * 避免拖动或位置更新触发父级 PaseoWebPage / ArkWeb 重绘或首帧阻塞。
 */
@Component
struct DraggableQuickTools {
  @Link showQuickTools: boolean;
  @Prop transportMode: string = 'direct';
  @Prop keepAliveEnabled: boolean = true;
  onScan: () => void = () => {};
  onPastePair: () => void = () => {};
  onSelectTransport: (mode: string) => void = (_mode: string) => {};
  onToggleKeepAlive: () => void = () => {};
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
    Scroll() {
      Column({ space: 6 }) {
        Button('扫码配对')
          .width(QUICK_MENU_BUTTON_WIDTH)
          .fontSize(13)
          .height(34)
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(PaseoColors.ACCENT_BG)
          .onClick(() => {
            if (this.shouldIgnoreClick()) {
              return;
            }
            this.showQuickTools = false;
            this.onScan();
          })
        Button('粘贴配对')
          .width(QUICK_MENU_BUTTON_WIDTH)
          .fontSize(13)
          .height(34)
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(PaseoColors.ACCENT_SOFT)
          .fontColor(PaseoColors.ACCENT_TEXT)
          .onClick(() => {
            if (this.shouldIgnoreClick()) {
              return;
            }
            this.showQuickTools = false;
            this.onPastePair();
          })
        Button(this.transportMode === 'direct' ? '● 局域网' : '局域网直连')
          .width(QUICK_MENU_BUTTON_WIDTH)
          .fontSize(12)
          .height(32)
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(this.transportMode === 'direct' ? PaseoColors.TEAL_BORDER : PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            if (this.shouldIgnoreClick()) {
              return;
            }
            this.showQuickTools = false;
            this.onSelectTransport('direct');
          })
        Button(this.transportMode === 'relay' ? '● 自建中继' : '自建中继')
          .width(QUICK_MENU_BUTTON_WIDTH)
          .fontSize(12)
          .height(32)
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(this.transportMode === 'relay' ? PaseoColors.TEAL_BORDER : PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            if (this.shouldIgnoreClick()) {
              return;
            }
            this.showQuickTools = false;
            this.onSelectTransport('relay');
          })
        Button(this.keepAliveEnabled ? '● 后台保活' : '后台保活:关')
          .width(QUICK_MENU_BUTTON_WIDTH)
          .fontSize(12)
          .height(32)
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(this.keepAliveEnabled ? PaseoColors.SUCCESS_BORDER : PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            if (this.shouldIgnoreClick()) {
              return;
            }
            this.showQuickTools = false;
            this.onToggleKeepAlive();
          })
        Button('刷新页面')
          .width(QUICK_MENU_BUTTON_WIDTH)
          .fontSize(13)
          .height(34)
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            if (this.shouldIgnoreClick()) {
              return;
            }
            this.showQuickTools = false;
            this.onRefresh();
          })
        Button('返回原生')
          .width(QUICK_MENU_BUTTON_WIDTH)
          .fontSize(13)
          .height(34)
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .onClick(() => {
            if (this.shouldIgnoreClick()) {
              return;
            }
            this.showQuickTools = false;
            this.onSwitchHost();
          })
      }
      .padding(10)
    }
    .scrollable(ScrollDirection.Vertical)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .constraintSize({ maxHeight: '55%' })
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(PaseoColors.BG_GLASS)
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .border({ width: 0.5, color: PaseoColors.BORDER_STRONG })
  }

  @Builder
  private fabButton() {
    Row() {
      SymbolGlyph(this.showQuickTools ? $r('sys.symbol.xmark') : $r('sys.symbol.bolt_fill'))
        .fontSize(17)
        .fontColor(['#FFFFFF'])
    }
    .width(this.getFabSize())
    .height(this.getFabSize())
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.isDragging ? '#E62C2C2E' : '#CC1C1C1E')
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .borderRadius(this.getFabSize() / 2)
    .border({ width: 0.6, color: this.isDragging ? PaseoColors.ACCENT : 'rgba(255, 255, 255, 0.18)' })
    .shadow({ radius: 14, color: 'rgba(0, 0, 0, 0.55)', offsetY: 4 })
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
  @Prop host: HostConfig = new HostConfig('builtin-offline', '局域网直连（Wi-Fi 优先）', OFFLINE_ENTRY_URL, true, true, true);
  pathStack: NavPathStack = new NavPathStack();

  @StorageProp('paseo_safe_top') @Watch('onLayoutMetricsChanged') safeTop: number = 36;
  @StorageProp('paseo_safe_bottom') @Watch('onLayoutMetricsChanged') safeBottom: number = 28;
  @StorageProp('paseo_keyboard_height') @Watch('onLayoutMetricsChanged') keyboardHeight: number = 0;
  @StorageProp('paseo_breakpoint') @Watch('onLayoutMetricsChanged') breakpoint: string = 'sm';
  @StorageProp('paseo_window_width') @Watch('onLayoutMetricsChanged') windowWidth: number = 360;
  @StorageProp('paseo_foreground_seq') @Watch('onAppForegroundChanged') foregroundSeq: number = 0;
  @StorageProp('paseo_last_bg_duration_ms') lastBgDurationMs: number = 0;
  @StorageProp('paseo_network_change_seq') @Watch('onNetworkChanged') networkChangeSeq: number = 0;
  @StorageProp(APP_STORAGE_KEEP_ALIVE_ENABLED) keepAliveEnabled: boolean = true;

  @State loadProgress: number = 0;
  @State isLoading: boolean = true;
  @State showQuickTools: boolean = false;
  @State showPairSheet: boolean = false;
  @State pairInputText: string = '';
  @State transportMode: string = 'direct';
  @State loadErrorText: string = '';
  @State statusBarBgColor: string = '#000000';

  private webController: webview.WebviewController = new webview.WebviewController();
  private bridge: PaseoJsBridge | null = null;
  private abilityContext: common.UIAbilityContext | null = null;
  private renderExitRetryCount: number = 0;
  private readonly documentStartScripts: Array<ScriptItem> = [
    { script: PaseoJsBridge.getDocumentStartScript(), scriptRules: ['*'] }
  ];

  private isOfflineModeHost(): boolean {
    return this.host.id === 'builtin-offline' ||
      this.host.id === 'selfhosted-relay';
  }

  private getInitialTransportMode(): string {
    if (this.host.id === 'selfhosted-relay') {
      return 'relay';
    }
    return 'direct';
  }

  private getInitialWebUrl(): string {
    if (!this.isOfflineModeHost()) {
      return this.host.url;
    }
    const raw = this.host.url;
    if (raw.indexOf('#offer=') >= 0 || raw.indexOf('#connect=') >= 0 || raw.indexOf('prefer=') >= 0) {
      return raw;
    }
    return `${OFFLINE_VIRTUAL_ORIGIN}/?prefer=${this.getInitialTransportMode()}`;
  }

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.abilityContext = ctx;
    this.transportMode = this.getInitialTransportMode();

    const callbacks: BridgeHostCallbacks = {
      onRequestGoHome: () => {
        this.pathStack.pop();
      },
      onScanCompleted: (rawValue: string) => {
        this.handleScannedPayload(rawValue);
      },
      onShowToast: (msg: string) => {
        this.showToast(msg);
      },
      onThemeBarChanged: (bgColor: string, isDark: boolean) => {
        this.applyWebThemeBar(bgColor, isDark);
      }
    };
    this.bridge = new PaseoJsBridge(ctx, this.webController, callbacks);
    SystemBarService.apply(true);
  }

  aboutToDisappear(): void {
    SystemBarService.apply(true);
  }

  private applyWebThemeBar(bgColor: string, isDark: boolean): void {
    if (/^#[0-9a-fA-F]{6}$/.test(bgColor)) {
      this.statusBarBgColor = bgColor;
    } else {
      this.statusBarBgColor = isDark ? '#000000' : '#FFFFFF';
    }
    SystemBarService.apply(isDark);
  }

  private onLayoutMetricsChanged(): void {
    if (this.bridge) {
      const effectiveTop = this.host.nativeSafeAreaSpacer ? 0 : this.safeTop;
      const effectiveBottom = this.host.nativeSafeAreaSpacer ? 0 : this.safeBottom;
      this.bridge.injectSafeAreaCss(effectiveTop, effectiveBottom, this.keyboardHeight, this.breakpoint, this.windowWidth);
    }
  }

  private onAppForegroundChanged(): void {
    if (this.foregroundSeq <= 0) {
      return;
    }
    try {
      this.webController.onActive();
      webview.WebviewController.resumeAllTimers();
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'wake ArkWeb on foreground warning: %{public}s', err.message);
    }
    if (this.bridge) {
      this.bridge.notifyForegroundResume(this.lastBgDurationMs);
    }
  }

  private onNetworkChanged(): void {
    if (this.networkChangeSeq <= 0) {
      return;
    }
    if (this.bridge) {
      this.bridge.notifyNetworkChanged();
    }
  }

  private toggleKeepAlive(): void {
    if (!this.abilityContext) {
      return;
    }
    const nextState = !this.keepAliveEnabled;
    BackgroundKeepAliveService.setEnabled(this.abilityContext, nextState);
    this.showToast(nextState
      ? '后台保活已开启（切后台保持长连接）'
      : '后台保活已关闭（仅切回前台快速重连）');
  }

  private switchTransportMode(nextMode: string): void {
    const resolvedMode = nextMode === 'relay' ? 'relay' : 'direct';
    this.transportMode = resolvedMode;
    const toastLabel = resolvedMode === 'relay'
      ? '已切换为自建中继（relay.lingbuilder.com）'
      : '已切换为局域网直连优先';
    this.showToast(toastLabel);
    try {
      if (this.isOfflineModeHost()) {
        this.webController.loadUrl(`${OFFLINE_VIRTUAL_ORIGIN}/?prefer=${resolvedMode}&net_ts=${Date.now()}`);
      } else {
        this.webController.refresh();
      }
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'reload after transport switch failed: %{public}s', err.message);
    }
  }

  private buildOfflinePairingUrl(rawValue: string): string | null {
    const trimmed = rawValue.trim();
    if (trimmed.length === 0) {
      return null;
    }
    const lower = trimmed.toLowerCase();
    const offerIdx = lower.indexOf('#offer=');
    if (offerIdx >= 0) {
      const fragment = trimmed.substring(offerIdx);
      return `${OFFLINE_VIRTUAL_ORIGIN}/?pair_ts=${Date.now()}${fragment}`;
    }
    const connectIdx = lower.indexOf('#connect=');
    if (connectIdx >= 0) {
      const fragment = trimmed.substring(connectIdx);
      return `${OFFLINE_VIRTUAL_ORIGIN}/?pair_ts=${Date.now()}${fragment}`;
    }
    if (lower.startsWith('relay://')) {
      return `${OFFLINE_VIRTUAL_ORIGIN}/?pair_ts=${Date.now()}#connect=${encodeURIComponent(trimmed)}`;
    }
    return null;
  }

  private importPairingPayload(rawValue: string): boolean {
    const trimmed = rawValue.trim();
    if (trimmed.length === 0) {
      this.showToast('请输入配对链接或 relay:// 地址');
      return false;
    }

    const offlinePairUrl = this.buildOfflinePairingUrl(trimmed);
    if (offlinePairUrl !== null) {
      this.showToast('正在导入配对连接...');
      try {
        // 使用 ?pair_ts= 强制真实文档导航，避免同域 #hash 变化不触发 SPA OfferLinkListener
        this.webController.loadUrl(offlinePairUrl);
        return true;
      } catch (e) {
        const err = e as BusinessError;
        hilog.error(DOMAIN, TAG, 'loadUrl pairing payload failed: %{public}s', err.message);
        this.showToast('导入配对链接失败，请重试');
        return false;
      }
    }

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      this.showToast('识别到配对链接，正在跳转...');
      try {
        this.webController.loadUrl(trimmed);
        return true;
      } catch (e) {
        const err = e as BusinessError;
        hilog.error(DOMAIN, TAG, 'loadUrl after scan failed: %{public}s', err.message);
        return false;
      }
    }

    return false;
  }

  private handleScannedPayload(rawValue: string): void {
    const trimmed = rawValue.trim();
    if (this.importPairingPayload(trimmed)) {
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

  @Builder
  private pairSheetBuilder() {
    Column() {
      Text('粘贴配对链接')
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(PaseoColors.TEXT_PRIMARY)
        .width('100%')
        .padding({ left: 20, right: 20, top: 20, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          Text('支持自建中继配对链接（#offer=...）或 relay://relay.lingbuilder.com:443/... 连接串，导入后将自动合并到同一主机。')
            .fontSize(13)
            .fontColor(PaseoColors.TEXT_MUTED)
            .width('100%')

          TextArea({ placeholder: '长按此处粘贴配对链接或 relay:// URI', text: this.pairInputText })
            .placeholderColor(PaseoColors.TEXT_SUBTLE)
            .fontColor(PaseoColors.TEXT_PRIMARY)
            .caretColor(PaseoColors.ACCENT)
            .backgroundColor(PaseoColors.BG_INPUT)
            .borderRadius(PaseoRadius.MD)
            .height(108)
            .width('100%')
            .onChange((val: string) => {
              this.pairInputText = val;
            })

          Row({ space: 10 }) {
            Button('取消')
              .layoutWeight(1)
              .height(44)
              .fontSize(15)
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
              .fontColor(PaseoColors.TEXT_SECONDARY)
              .onClick(() => {
                this.showPairSheet = false;
              })

            Button('立即配对')
              .layoutWeight(1)
              .height(44)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.ACCENT_BG)
              .fontColor('#FFFFFF')
              .onClick(() => {
                if (this.importPairingPayload(this.pairInputText)) {
                  this.pairInputText = '';
                  this.showPairSheet = false;
                }
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 2, bottom: this.safeBottom + 24 })
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Auto)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PaseoColors.BG_SURFACE)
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
              .backgroundColor(this.statusBarBgColor)
          }

          if (this.isLoading && this.loadProgress > 0 && this.loadProgress < 100) {
            Progress({ value: this.loadProgress, total: 100, type: ProgressType.Linear })
              .width('100%')
              .height(2)
              .color(PaseoColors.ACCENT)
              .backgroundColor(PaseoColors.BG_CARD)
          }

          if (this.loadErrorText.length > 0) {
            Column({ space: 12 }) {
              Text('无法连接到 Paseo 服务')
                .fontSize(18)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text(this.loadErrorText)
                .fontSize(13)
                .fontColor(PaseoColors.TEXT_MUTED)
                .textAlign(TextAlign.Center)
                .padding({ left: 24, right: 24 })
              Row({ space: 12 }) {
                Button('重试')
                  .borderRadius(PaseoRadius.PILL)
                  .backgroundColor(PaseoColors.ACCENT_BG)
                  .onClick(() => {
                    this.loadErrorText = '';
                    this.webController.refresh();
                  })
                Button('切换主机')
                  .borderRadius(PaseoRadius.PILL)
                  .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
                  .onClick(() => {
                    this.pathStack.pop();
                  })
              }
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(PaseoColors.BG_CANVAS)
          } else {
            Web({ src: this.getInitialWebUrl(), controller: this.webController })
              .width('100%')
              .layoutWeight(1)
              .backgroundColor(this.statusBarBgColor)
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
              // 离线内置前端：在局域网优先与公网 E2EE Relay 模式下均从 rawfile/paseo-web 提供静态资源（含 WASM），避免公网弱网拉取前端失败
              .onInterceptRequest((event): WebResourceResponse | null => {
                if (!event || !this.isOfflineModeHost()) {
                  return null;
                }
                return OfflineAssetService.intercept(this.abilityContext, event.request.getRequestUrl());
              })
              // 在页面脚本执行前注入 tcp:// 与 relay:// URL 解析垫片
              .runJavaScriptOnDocumentStart(this.documentStartScripts)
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
              .backgroundColor(this.statusBarBgColor)
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.statusBarBgColor)

        // 轻量可折叠、可自由拖动悬浮工具球（独立子组件隔离渲染与手势）
        DraggableQuickTools({
          showQuickTools: $showQuickTools,
          transportMode: this.transportMode,
          keepAliveEnabled: this.keepAliveEnabled,
          onScan: () => {
            if (this.bridge) {
              this.bridge.startNativeScan('');
            }
          },
          onPastePair: () => {
            this.pairInputText = '';
            this.showPairSheet = true;
          },
          onSelectTransport: (mode: string) => {
            this.switchTransportMode(mode);
          },
          onToggleKeepAlive: () => {
            this.toggleKeepAlive();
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
      .bindSheet($$this.showPairSheet, this.pairSheetBuilder(), {
        detents: [SheetSize.MEDIUM],
        preferType: this.breakpoint === 'sm' ? SheetType.BOTTOM : SheetType.CENTER,
        scrollSizeMode: ScrollSizeMode.CONTINUOUS,
        backgroundColor: PaseoColors.BG_SURFACE,
        dragBar: true
      })
    }
    .hideTitleBar(true)
    // 桥接点 3：拦截系统侧滑返回手势，优先在 SPA 内部回退
    .onBackPressed((): boolean => {
      if (this.showPairSheet) {
        this.showPairSheet = false;
        return true;
      }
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
