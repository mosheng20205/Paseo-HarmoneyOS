import { common } from '@kit.AbilityKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostConfig, HostStore } from '../model/HostConfig';
import { OFFLINE_VIRTUAL_ORIGIN } from '../service/OfflineAssetService';
import { PaseoWebPage } from './PaseoWebPage';

const DOMAIN = 0x0000;
const TAG = 'PaseoHome';

@Entry
@Component
struct Index {
  private pathStack: NavPathStack = new NavPathStack();
  @StorageProp('paseo_safe_top') safeTop: number = 36;
  @StorageProp('paseo_safe_bottom') safeBottom: number = 28;
  @StorageProp('paseo_breakpoint') breakpoint: string = 'sm';

  @State hosts: Array<HostConfig> = [];
  @State showAddSheet: boolean = false;

  // 新建/编辑主机表单状态
  @State draftName: string = '';
  @State draftUrl: string = '';
  @State draftAllowMixed: boolean = true;
  @State draftIgnoreSsl: boolean = true;
  @State draftNativeSpacer: boolean = true;

  private abilityContext: common.UIAbilityContext | null = null;
  private hasAutoLaunched: boolean = false;

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.abilityContext = ctx;
    this.hosts = HostStore.loadHosts(ctx);

    // 启动直进内置离线 Paseo 前端（与安卓端一致），点击悬浮球“切换主机”可随时回到本页
    if (!this.hasAutoLaunched && this.hosts.length > 0) {
      this.hasAutoLaunched = true;
      let targetHost: HostConfig = this.hosts[0];
      for (let i = 0; i < this.hosts.length; i++) {
        if (this.hosts[i].id === 'builtin-offline') {
          targetHost = this.hosts[i];
          break;
        }
      }
      this.pathStack.pushPathByName('PaseoWebPage', targetHost, false);
    }
  }

  private openHost(host: HostConfig): void {
    this.pathStack.pushPathByName('PaseoWebPage', host);
  }

  private addHostFromForm(): void {
    if (!this.abilityContext) {
      return;
    }
    const cleanUrl = this.draftUrl.trim();
    if (cleanUrl.length === 0) {
      this.showToast('请输入 Paseo Web UI 地址');
      return;
    }
    const finalUrl = HostStore.normalizeUrl(cleanUrl);
    const finalName = this.draftName.trim().length > 0 ? this.draftName.trim() : finalUrl;
    const newItem = new HostConfig(
      `host_${Date.now()}`,
      finalName,
      finalUrl,
      this.draftAllowMixed,
      this.draftIgnoreSsl,
      this.draftNativeSpacer
    );

    const updated: Array<HostConfig> = [newItem];
    for (let i = 0; i < this.hosts.length; i++) {
      updated.push(this.hosts[i]);
    }
    this.hosts = updated;
    HostStore.saveHosts(this.abilityContext, updated);
    this.resetDraft();
    this.showAddSheet = false;
  }

  private deleteHost(id: string): void {
    if (!this.abilityContext) {
      return;
    }
    const updated: Array<HostConfig> = [];
    for (let i = 0; i < this.hosts.length; i++) {
      if (this.hosts[i].id !== id) {
        updated.push(this.hosts[i]);
      }
    }
    this.hosts = updated;
    HostStore.saveHosts(this.abilityContext, updated);
  }

  private async quickScanToConnect(): Promise<void> {
    if (!this.abilityContext) {
      return;
    }
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: true
    };
    try {
      const res: scanBarcode.ScanResult = await scanBarcode.startScanForResult(this.abilityContext, options);
      const scanned = res.originalValue ? res.originalValue.trim() : '';
      const lower = scanned.toLowerCase();
      const offerIdx = lower.indexOf('#offer=');
      const connectIdx = lower.indexOf('#connect=');
      if (offerIdx >= 0 || connectIdx >= 0 || lower.startsWith('relay://')) {
        const fragment = offerIdx >= 0
          ? scanned.substring(offerIdx)
          : (connectIdx >= 0 ? scanned.substring(connectIdx) : `#connect=${encodeURIComponent(scanned)}`);
        const offlineHost = new HostConfig(
          'builtin-offline',
          'Paseo 内置离线前端 (直连局域网 Daemon)',
          `${OFFLINE_VIRTUAL_ORIGIN}/?pair_ts=${Date.now()}${fragment}`,
          true,
          true,
          true
        );
        this.openHost(offlineHost);
      } else if (scanned.startsWith('http://') || scanned.startsWith('https://')) {
        const tempHost = new HostConfig(
          `scan_${Date.now()}`,
          '扫码直连会话',
          scanned,
          scanned.startsWith('http://'),
          true,
          true
        );
        this.openHost(tempHost);
      } else if (scanned.length > 0) {
        this.draftUrl = scanned;
        this.showAddSheet = true;
        this.showToast('已识别扫码内容，请补全连接地址');
      }
    } catch (e) {
      const err = e as BusinessError;
      if (err.code !== 1000500002) {
        hilog.error(DOMAIN, TAG, 'quickScanToConnect failed: %{public}s', err.message);
        this.showToast('扫码失败，请重试');
      }
    }
  }

  private resetDraft(): void {
    this.draftName = '';
    this.draftUrl = '';
    this.draftAllowMixed = true;
    this.draftIgnoreSsl = true;
    this.draftNativeSpacer = true;
  }

  private getHostSubtitle(item: HostConfig): string {
    if (item.id === 'builtin-offline') {
      return '内网 192.168.3.14:6767 · 离线前端';
    }
    if (item.id === 'official-relay') {
      return 'relay.paseo.sh:443 · 官方 E2EE 中继';
    }
    if (item.id === 'cloudflare-tunnel') {
      return 'wss://paseo.msimgimg.xyz:443 · 自有域名';
    }
    return item.url;
  }

  private getGridColumns(): number {
    if (this.breakpoint === 'lg') {
      return 3;
    }
    if (this.breakpoint === 'md') {
      return 2;
    }
    return 1;
  }

  private getHorizontalPadding(): number {
    if (this.breakpoint === 'lg') {
      return 32;
    }
    if (this.breakpoint === 'md') {
      return 24;
    }
    return 16;
  }

  private showToast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2000 });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'showToast failed');
    }
  }

  @Builder
  pageMap(name: string, param: Object) {
    if (name === 'PaseoWebPage') {
      PaseoWebPage({
        host: param as HostConfig,
        pathStack: this.pathStack
      })
    }
  }

  @Builder
  addHostSheetBuilder() {
    Column({ space: 16 }) {
      Text('添加 Paseo 主机')
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor('#F8FAFC')
        .width('100%')

      TextInput({ placeholder: '名称（如：家里 MacBook / 办公服务器）', text: this.draftName })
        .placeholderColor('#64748B')
        .fontColor('#F8FAFC')
        .backgroundColor('#1E293B')
        .borderRadius(10)
        .height(44)
        .onChange((v: string) => {
          this.draftName = v;
        })

      TextInput({ placeholder: '地址（如：http://192.168.1.10:6767 或 https://app.paseo.sh）', text: this.draftUrl })
        .placeholderColor('#64748B')
        .fontColor('#F8FAFC')
        .backgroundColor('#1E293B')
        .borderRadius(10)
        .height(44)
        .onChange((v: string) => {
          this.draftUrl = v;
        })

      Row() {
        Text('允许局域网 HTTP / 混合内容')
          .fontSize(14)
          .fontColor('#CBD5E1')
        Blank()
        Toggle({ type: ToggleType.Switch, isOn: this.draftAllowMixed })
          .onChange((isOn: boolean) => {
            this.draftAllowMixed = isOn;
          })
      }.width('100%')

      Row() {
        Text('信任自签名 HTTPS 证书')
          .fontSize(14)
          .fontColor('#CBD5E1')
        Blank()
        Toggle({ type: ToggleType.Switch, isOn: this.draftIgnoreSsl })
          .onChange((isOn: boolean) => {
            this.draftIgnoreSsl = isOn;
          })
      }.width('100%')

      Row() {
        Text('原生安全区留白（防状态栏遮挡）')
          .fontSize(14)
          .fontColor('#CBD5E1')
        Blank()
        Toggle({ type: ToggleType.Switch, isOn: this.draftNativeSpacer })
          .onChange((isOn: boolean) => {
            this.draftNativeSpacer = isOn;
          })
      }.width('100%')

      Button('保存主机')
        .width('100%')
        .height(44)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .backgroundColor('#2563EB')
        .onClick(() => {
          this.addHostFromForm();
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 20, bottom: this.safeBottom + 24 })
    .backgroundColor('#0F172A')
  }

  build() {
    Navigation(this.pathStack) {
      Column() {
        // 顶部标题栏
        Row() {
          Column({ space: 4 }) {
            Text('Paseo')
              .fontSize(26)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F8FAFC')
            Text('HarmonyOS NEXT 原生混合壳')
              .fontSize(12)
              .fontColor('#94A3B8')
          }
          .alignItems(HorizontalAlign.Start)

          Blank()

          Button('扫码连接')
            .height(36)
            .fontSize(13)
            .backgroundColor('#1E293B')
            .fontColor('#E2E8F0')
            .border({ width: 1, color: '#334155' })
            .margin({ right: 8 })
            .onClick(() => {
              this.quickScanToConnect();
            })

          Button('+ 添加')
            .height(36)
            .fontSize(13)
            .backgroundColor('#2563EB')
            .fontColor('#FFFFFF')
            .onClick(() => {
              this.resetDraft();
              this.showAddSheet = true;
            })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: this.safeTop + 16, bottom: 16 })

        // 主机卡片列表（按 sm/md/lg 断点自适应 1/2/3 列栅格）
        List({ space: 12 }) {
          ForEach(this.hosts, (item: HostConfig) => {
            ListItem() {
              Row() {
                Column({ space: 6 }) {
                  Text(item.name)
                    .fontSize(16)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#F8FAFC')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(this.getHostSubtitle(item))
                    .fontSize(12)
                    .fontColor('#94A3B8')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Button('删除')
                  .height(30)
                  .fontSize(12)
                  .fontColor('#F87171')
                  .backgroundColor('#331C22')
                  .margin({ left: 10 })
                  .onClick(() => {
                    this.deleteHost(item.id);
                  })
              }
              .width('100%')
              .padding(16)
              .borderRadius(14)
              .backgroundColor('#161E2E')
              .border({ width: 1, color: '#243047' })
              .onClick(() => {
                this.openHost(item);
              })
            }
          }, (item: HostConfig) => item.id)
        }
        .lanes(this.getGridColumns(), 12)
        .width('100%')
        .constraintSize({ maxWidth: this.breakpoint === 'lg' ? 1080 : (this.breakpoint === 'md' ? 800 : '100%') })
        .layoutWeight(1)
        .padding({ left: this.getHorizontalPadding(), right: this.getHorizontalPadding() })

        // 底部说明提示
        Text('提示：桌面端执行 paseo daemon start --web-ui 即可开启自托管 Web UI，完整兼容所有 Paseo 动态插件。')
          .fontSize(12)
          .fontColor('#64748B')
          .textAlign(TextAlign.Center)
          .padding({ left: 24, right: 24, top: 12, bottom: this.safeBottom + 16 })
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#0B0F17')
      .bindSheet($$this.showAddSheet, this.addHostSheetBuilder(), {
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        preferType: this.breakpoint === 'sm' ? SheetType.BOTTOM : SheetType.CENTER,
        backgroundColor: '#0F172A',
        dragBar: true
      })
    }
    .hideTitleBar(true)
    .mode(NavigationMode.Stack)
    .navDestination(this.pageMap)
  }
}
