import { describe, beforeAll, beforeEach, afterEach, afterAll, it, expect } from '@ohos/hypium';
import {
  extractEndpointHost,
  isCellularOnlyRoute,
  isPrivateLanEndpoint,
  NetworkRouteSnapshot,
  shouldSkipLanOnNetwork
} from '../main/ets/service/NetworkRouteHelper';

export default function localUnitTest() {
  describe('localUnitTest', () => {
    beforeAll(() => {
    });
    beforeEach(() => {
    });
    afterEach(() => {
    });
    afterAll(() => {
    });
    it('assertContain', 0, () => {
      let a = 'abc';
      let b = 'b';
      expect(a).assertContain(b);
      expect(a).assertEqual(a);
    });
    it('networkRouteHelperPrivateLanDetection', 0, () => {
      expect(extractEndpointHost('192.168.1.10:6767')).assertEqual('192.168.1.10');
      expect(extractEndpointHost('ws://10.0.0.5:6767/ws')).assertEqual('10.0.0.5');
      expect(extractEndpointHost('[fe80::1]:6767')).assertEqual('fe80::1');

      expect(isPrivateLanEndpoint('192.168.31.100:6767')).assertTrue();
      expect(isPrivateLanEndpoint('10.0.0.8:6767')).assertTrue();
      expect(isPrivateLanEndpoint('172.16.0.2:6767')).assertTrue();
      expect(isPrivateLanEndpoint('desktop-host.local:6767')).assertTrue();
      expect(isPrivateLanEndpoint('127.0.0.1:6767')).assertFalse();
      expect(isPrivateLanEndpoint('localhost:6767')).assertFalse();
      expect(isPrivateLanEndpoint('relay.lingbuilder.com:443')).assertFalse();

      const cellularSnap: NetworkRouteSnapshot = {
        netId: 102,
        hasWifi: false,
        hasCellular: true,
        hasEthernet: false,
        hasVpn: false,
        signature: '102:cell'
      };
      const wifiSnap: NetworkRouteSnapshot = {
        netId: 103,
        hasWifi: true,
        hasCellular: false,
        hasEthernet: false,
        hasVpn: false,
        signature: '103:wifi'
      };
      const cellularVpnSnap: NetworkRouteSnapshot = {
        netId: 104,
        hasWifi: false,
        hasCellular: true,
        hasEthernet: false,
        hasVpn: true,
        signature: '104:cell+vpn'
      };

      expect(isCellularOnlyRoute(cellularSnap)).assertTrue();
      expect(isCellularOnlyRoute(wifiSnap)).assertFalse();
      expect(isCellularOnlyRoute(cellularVpnSnap)).assertFalse();

      expect(shouldSkipLanOnNetwork('192.168.1.10:6767', cellularSnap)).assertTrue();
      expect(shouldSkipLanOnNetwork('127.0.0.1:6767', cellularSnap)).assertFalse();
      expect(shouldSkipLanOnNetwork('192.168.1.10:6767', wifiSnap)).assertFalse();
      expect(shouldSkipLanOnNetwork('192.168.1.10:6767', cellularVpnSnap)).assertFalse();
    });
  });
}