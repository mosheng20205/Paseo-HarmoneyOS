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
      'Paseo 内置离线前端 (直连局域网 Daemon)',
      OFFLINE_ENTRY_URL,
      true,
      true,
      true
    );
  }

  private static getDefaultHosts(): Array<HostConfig> {
    return [
      HostStore.createBuiltinOfflineHost(),
      new HostConfig(
        'official-relay',
        'Paseo 官方托管端 (E2EE Relay)',
        'https://app.paseo.sh',
        false,
        false,
        true
      ),
      new HostConfig(
        'local-daemon-demo',
        '局域网 Daemon 示例 (请改为你的内网 IP)',
        'http://192.168.1.100:6767',
        true,
        true,
        true
      )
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
      let migrated = false;
      for (let i = 0; i < parsed.length; i++) {
        const item = parsed[i];
        if (item && item.url) {
          const id = item.id ? item.id : `host_${i}`;
          let url = item.url;
          if (id === 'builtin-offline') {
            hasBuiltin = true;
            if (url !== OFFLINE_ENTRY_URL) {
              url = OFFLINE_ENTRY_URL;
              migrated = true;
            }
          }
          list.push(new HostConfig(
            id,
            item.name ? item.name : '未命名主机',
            url,
            item.allowMixedContent === true,
            item.ignoreSslErrors === true,
            item.nativeSafeAreaSpacer !== false
          ));
        }
      }
      if (list.length === 0) {
        return HostStore.getDefaultHosts();
      }
      if (!hasBuiltin) {
        list.unshift(HostStore.createBuiltinOfflineHost());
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
