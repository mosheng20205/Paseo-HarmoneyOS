import { connection } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'NetworkRouteHelper';

export interface NetworkRouteSnapshot {
  netId: number;
  hasWifi: boolean;
  hasCellular: boolean;
  hasEthernet: boolean;
  hasVpn: boolean;
  signature: string;
}

export function detectNetworkRoute(): NetworkRouteSnapshot {
  let netId = 0;
  let hasWifi = false;
  let hasCellular = false;
  let hasEthernet = false;
  let hasVpn = false;

  try {
    const defaultNet = connection.getDefaultNetSync();
    if (defaultNet && defaultNet.netId > 0) {
      netId = defaultNet.netId;
      const caps = connection.getNetCapabilitiesSync(defaultNet);
      if (caps && caps.bearerTypes) {
        for (let i = 0; i < caps.bearerTypes.length; i++) {
          const bearer = caps.bearerTypes[i];
          if (bearer === connection.NetBearType.BEARER_WIFI) {
            hasWifi = true;
          } else if (bearer === connection.NetBearType.BEARER_CELLULAR) {
            hasCellular = true;
          } else if (bearer === connection.NetBearType.BEARER_ETHERNET) {
            hasEthernet = true;
          } else if (bearer === connection.NetBearType.BEARER_VPN) {
            hasVpn = true;
          }
        }
      }
    }

    // 检查是否存在激活中的 VPN 网络（如 WireGuard / Tailscale / Clash TUN），
    // 即使默认路由显示蜂窝，VPN 激活时内网地址仍可能可达。
    if (!hasVpn) {
      const allNets = connection.getAllNetsSync();
      if (allNets && allNets.length > 0) {
        for (let i = 0; i < allNets.length; i++) {
          const handle = allNets[i];
          if (!handle || handle.netId <= 0 || handle.netId === netId) {
            continue;
          }
          try {
            const caps = connection.getNetCapabilitiesSync(handle);
            if (caps && caps.bearerTypes) {
              for (let j = 0; j < caps.bearerTypes.length; j++) {
                if (caps.bearerTypes[j] === connection.NetBearType.BEARER_VPN) {
                  hasVpn = true;
                  break;
                }
              }
            }
          } catch (_inner) {
            // ignore individual net capability errors
          }
          if (hasVpn) {
            break;
          }
        }
      }
    }
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    hilog.warn(DOMAIN, TAG, 'detectNetworkRoute fallback: %{public}s', msg);
  }

  const bearers: Array<string> = [];
  if (hasWifi) {
    bearers.push('wifi');
  }
  if (hasCellular) {
    bearers.push('cell');
  }
  if (hasEthernet) {
    bearers.push('eth');
  }
  if (hasVpn) {
    bearers.push('vpn');
  }
  const bearerKey = bearers.length > 0 ? bearers.join('+') : 'unknown';
  return {
    netId: netId,
    hasWifi: hasWifi,
    hasCellular: hasCellular,
    hasEthernet: hasEthernet,
    hasVpn: hasVpn,
    signature: `${netId}:${bearerKey}`
  };
}

export function isCellularOnlyRoute(snap: NetworkRouteSnapshot): boolean {
  return snap.hasCellular && !snap.hasWifi && !snap.hasEthernet && !snap.hasVpn;
}

export function extractEndpointHost(endpoint: string): string {
  const cleaned = endpoint.trim().replace(/^wss?:\/\//i, '').replace(/^https?:\/\//i, '').replace(/\/.*$/, '');
  if (cleaned.length === 0) {
    return '';
  }
  if (cleaned.startsWith('[')) {
    const endIdx = cleaned.indexOf(']');
    if (endIdx > 1) {
      return cleaned.substring(1, endIdx).trim().toLowerCase();
    }
    return '';
  }
  const colonIdx = cleaned.lastIndexOf(':');
  if (colonIdx > 0 && cleaned.indexOf(':') === colonIdx) {
    return cleaned.substring(0, colonIdx).trim().toLowerCase();
  }
  return cleaned.trim().toLowerCase();
}

/**
 * 判断 endpoint 是否属于仅局域网可达的私网/本地主机地址。
 * 注意：127.0.0.1 / localhost / ::1 返回 false，确保 USB `hdc rport` 调试在蜂窝网络下仍可用。
 */
export function isPrivateLanEndpoint(endpoint: string): boolean {
  const host = extractEndpointHost(endpoint);
  if (host.length === 0) {
    return false;
  }
  if (host === 'localhost' || host === '::1' || host.startsWith('127.')) {
    return false;
  }
  if (host.endsWith('.local') || host.endsWith('.lan') || host.endsWith('.home')) {
    return true;
  }
  if (host.indexOf(':') >= 0) {
    // IPv6 链路本地 fe80::/10 或唯一本地 fc00::/7 (fc.. / fd..)
    return host.startsWith('fe80:') || host.startsWith('fc') || host.startsWith('fd');
  }
  const ipv4Parts = host.split('.');
  if (ipv4Parts.length === 4) {
    const a = parseInt(ipv4Parts[0], 10);
    const b = parseInt(ipv4Parts[1], 10);
    const c = parseInt(ipv4Parts[2], 10);
    const d = parseInt(ipv4Parts[3], 10);
    const allValid = !isNaN(a) && !isNaN(b) && !isNaN(c) && !isNaN(d) &&
      a >= 0 && a <= 255 && b >= 0 && b <= 255 && c >= 0 && c <= 255 && d >= 0 && d <= 255;
    if (allValid) {
      if (a === 10) {
        return true;
      }
      if (a === 172 && b >= 16 && b <= 31) {
        return true;
      }
      if (a === 192 && b === 168) {
        return true;
      }
      if (a === 169 && b === 254) {
        return true;
      }
      return false;
    }
  }
  // 无点号的单段主机名（如 DESKTOP-19TE7GR）通常为局域网主机
  if (host.indexOf('.') < 0) {
    return true;
  }
  return false;
}

export function shouldSkipLanOnNetwork(lanEndpoint: string, snap: NetworkRouteSnapshot): boolean {
  if (lanEndpoint.trim().length === 0) {
    return true;
  }
  return isCellularOnlyRoute(snap) && isPrivateLanEndpoint(lanEndpoint);
}
