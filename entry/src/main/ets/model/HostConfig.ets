import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { OFFLINE_ENTRY_URL } from '../service/OfflineAssetService';

const DOMAIN = 0x0000;
const TAG = 'PaseoHostStore';
const STORE_NAME = 'paseo_hosts_store_v1';
const KEY_HOSTS = 'hosts_json';

export class HostConfig {
  id: string = '';
  name: string = '';
  url: string = '';
  allowMixedContent: boolean = false;
  ignoreSslErrors: boolean = false;
  nativeSafeAreaSpacer: boolean = true;

  constructor(
    id: string,
    name: string,
    url: string,
    allowMixedContent: boolean = false,
    ignoreSslErrors: boolean = false,
    nativeSafeAreaSpacer: boolean = true
  ) {
    this.id = id;
    this.name = name;
    this.url = url;
    this.allowMixedContent = allowMixedContent;
    this.ignoreSslErrors = ignoreSslErrors;
    this.nativeSafeAreaSpacer = nativeSafeAreaSpacer;
  }
}

interface RawHostItem {
  id?: string;
  name?: string;
  url?: string;
  allowMixedContent?: boolean;
  ignoreSslErrors?: boolean;
  nativeSafeAreaSpacer?: boolean;
}

export class HostStore {
  private static createBuiltinOfflineHost(): HostConfig {
    return new HostConfig(
      'builtin-offline',
      '局域网直连（Wi-Fi 优先）',
      OFFLINE_ENTRY_URL,
      true,
      true,
      true
    );
  }

  private static createSelfHostedRelayHost(): HostConfig {
    return new HostConfig(
      'selfhosted-relay',
      '公网 · 自建中继（relay.lingbuilder.com）',
      OFFLINE_ENTRY_URL,
      true,
      true,
      true
    );
  }

  private static getDefaultHosts(): Array<HostConfig> {
    return [
      HostStore.createBuiltinOfflineHost(),
      HostStore.createSelfHostedRelayHost()
    ];
  }

  public static loadHosts(context: common.Context): Array<HostConfig> {
    try {
      const pref = preferences.getPreferencesSync(context, { name: STORE_NAME });
      const rawJson = pref.getSync(KEY_HOSTS, '') as string;
      if (!rawJson || rawJson.trim().length === 0) {
        const defaults = HostStore.getDefaultHosts();
        HostStore.saveHosts(context, defaults);
        return defaults;
      }
      const parsed = JSON.parse(rawJson) as Array<RawHostItem>;
      const list: Array<HostConfig> = [];
      let hasBuiltin = false;
      let hasSelfHostedRelay = false;
      let migrated = false;
      for (let i = 0; i < parsed.length; i++) {
        const item = parsed[i];
        if (item && item.url) {
          const id = item.id ? item.id : `host_${i}`;
          if (id === 'official-relay' || id === 'cloudflare-tunnel' || id === 'local-daemon-demo') {
            migrated = true;
            continue;
          }
          let name = item.name ? item.name : '未命名主机';
          let url = item.url;
          let allowMixed = item.allowMixedContent === true;
          let ignoreSsl = item.ignoreSslErrors === true;
          if (id === 'builtin-offline') {
            hasBuiltin = true;
            if (url !== OFFLINE_ENTRY_URL ||
              name !== '局域网直连（Wi-Fi 优先）' ||
              !allowMixed || !ignoreSsl) {
              url = OFFLINE_ENTRY_URL;
              name = '局域网直连（Wi-Fi 优先）';
              allowMixed = true;
              ignoreSsl = true;
              migrated = true;
            }
          } else if (id === 'selfhosted-relay') {
            hasSelfHostedRelay = true;
            if (url !== OFFLINE_ENTRY_URL ||
              name !== '公网 · 自建中继（relay.lingbuilder.com）' ||
              !allowMixed || !ignoreSsl) {
              url = OFFLINE_ENTRY_URL;
              name = '公网 · 自建中继（relay.lingbuilder.com）';
              allowMixed = true;
              ignoreSsl = true;
              migrated = true;
            }
          }
          list.push(new HostConfig(
            id,
            name,
            url,
            allowMixed,
            ignoreSsl,
            item.nativeSafeAreaSpacer !== false
          ));
        }
      }
      if (list.length === 0) {
        const defaults = HostStore.getDefaultHosts();
        HostStore.saveHosts(context, defaults);
        return defaults;
      }
      if (!hasBuiltin) {
        list.unshift(HostStore.createBuiltinOfflineHost());
        migrated = true;
      }
      if (!hasSelfHostedRelay) {
        let insertIdx = 1;
        for (let i = 0; i < list.length; i++) {
          if (list[i].id === 'builtin-offline') {
            insertIdx = i + 1;
            break;
          }
        }
        list.splice(insertIdx, 0, HostStore.createSelfHostedRelayHost());
        migrated = true;
      }
      if (migrated) {
        HostStore.saveHosts(context, list);
      }
      return list;
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'loadHosts failed: %{public}s', err.message);
      return HostStore.getDefaultHosts();
    }
  }

  public static saveHosts(context: common.Context, hosts: Array<HostConfig>): void {
    try {
      const pref = preferences.getPreferencesSync(context, { name: STORE_NAME });
      pref.putSync(KEY_HOSTS, JSON.stringify(hosts));
      pref.flush().catch((err: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'flush hosts failed: %{public}s', err.message);
      });
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'saveHosts failed: %{public}s', err.message);
    }
  }

  public static normalizeUrl(input: string): string {
    const trimmed = input.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return `https://${trimmed}`;
  }
}
