import { describe, beforeAll, beforeEach, afterEach, afterAll, it, expect } from '@ohos/hypium';
import {
  extractEndpointHost,
  isCellularOnlyRoute,
  isPrivateLanEndpoint,
  NetworkRouteSnapshot,
  shouldSkipLanOnNetwork
} from '../main/ets/service/NetworkRouteHelper';
import {
  isAgentNotFoundErrorMessage,
  isCreationTaskAgentReady,
  resolveCreationProgressTransition
} from '../main/ets/service/CreationProgressHelper';
import {
  chacha20Poly1305Decrypt,
  chacha20Poly1305Encrypt
} from '../main/ets/crypto/NoiseCrypto';
import {
  extractImageRefsFromText,
  extractToolCardImageRefs,
  isPermanentImageError,
  isTransientImageError
} from '../main/ets/service/NativeImageCacheService';

function hexToBytes(hex: string): Uint8Array {
  const clean = hex.replace(/\s+/g, '');
  const out = new Uint8Array(clean.length / 2);
  for (let i = 0; i < out.byteLength; i++) {
    out[i] = parseInt(clean.substring(i * 2, i * 2 + 2), 16);
  }
  return out;
}

function bytesToHex(bytes: Uint8Array): string {
  const chars = '0123456789abcdef';
  let out = '';
  for (let i = 0; i < bytes.byteLength; i++) {
    const b = bytes[i];
    out += chars.charAt((b >>> 4) & 0x0f);
    out += chars.charAt(b & 0x0f);
  }
  return out;
}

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

    it('creationProgressDoesNotTreatPreallocatedAgentIdAsReady', 0, () => {
      const preallocatedId = 'f7bb1e9d-1e6c-4b3f-906e-97435556dbb9';

      const accepted = resolveCreationProgressTransition({
        rawPhase: 'accepted',
        kind: 'workspace',
        isolation: 'directory',
        hasWorkspaceSnapshot: false,
        hasAgentSnapshot: false,
        workspaceId: 'ws_1',
        agentId: preallocatedId,
        errorMessage: ''
      });
      expect(accepted.phase).assertEqual('starting');
      expect(accepted.agentReady).assertFalse();
      expect(accepted.readyAgentId).assertEqual('');
      expect(accepted.plannedAgentId).assertEqual(preallocatedId);

      const wsReady = resolveCreationProgressTransition({
        rawPhase: 'workspace_ready',
        kind: 'workspace',
        isolation: 'directory',
        hasWorkspaceSnapshot: true,
        hasAgentSnapshot: false,
        workspaceId: 'ws_1',
        agentId: preallocatedId,
        errorMessage: ''
      });
      expect(wsReady.phase).assertEqual('workspace_ready');
      expect(wsReady.agentReady).assertFalse();
      expect(wsReady.readyAgentId).assertEqual('');
      expect(wsReady.plannedAgentId).assertEqual(preallocatedId);

      const agentReady = resolveCreationProgressTransition({
        rawPhase: 'agent_ready',
        kind: 'workspace',
        isolation: 'directory',
        hasWorkspaceSnapshot: true,
        hasAgentSnapshot: true,
        workspaceId: 'ws_1',
        agentId: preallocatedId,
        errorMessage: ''
      });
      expect(agentReady.phase).assertEqual('agent_ready');
      expect(agentReady.agentReady).assertTrue();
      expect(agentReady.readyAgentId).assertEqual(preallocatedId);

      const promptStarted = resolveCreationProgressTransition({
        rawPhase: 'prompt_started',
        kind: 'workspace',
        isolation: 'directory',
        hasWorkspaceSnapshot: true,
        hasAgentSnapshot: true,
        workspaceId: 'ws_1',
        agentId: preallocatedId,
        errorMessage: ''
      });
      expect(promptStarted.phase).assertEqual('agent_ready');
      expect(promptStarted.agentReady).assertTrue();
      expect(promptStarted.readyAgentId).assertEqual(preallocatedId);

      const completed = resolveCreationProgressTransition({
        rawPhase: 'completed',
        kind: 'workspace',
        isolation: 'directory',
        hasWorkspaceSnapshot: true,
        hasAgentSnapshot: true,
        workspaceId: 'ws_1',
        agentId: preallocatedId,
        errorMessage: ''
      });
      expect(completed.phase).assertEqual('completed');
      expect(completed.agentReady).assertTrue();
      expect(completed.readyAgentId).assertEqual(preallocatedId);

      expect(isCreationTaskAgentReady('starting', preallocatedId)).assertFalse();
      expect(isCreationTaskAgentReady('workspace_ready', preallocatedId)).assertFalse();
      expect(isCreationTaskAgentReady('agent_ready', preallocatedId)).assertTrue();
      expect(isCreationTaskAgentReady('completed', preallocatedId)).assertTrue();
      expect(isCreationTaskAgentReady('agent_ready', '')).assertFalse();
      expect(isAgentNotFoundErrorMessage(`Agent not found: ${preallocatedId}`)).assertTrue();
      expect(isAgentNotFoundErrorMessage('Permission denied')).assertFalse();
    });

    it('chacha20Poly1305Rfc8439AndLargePayload', 0, () => {
      // RFC 8439 Section 2.8.2 AEAD test vector
      const key = hexToBytes('808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f');
      const nonce = hexToBytes('070000004041424344454647');
      const aad = hexToBytes('50515253c0c1c2c3c4c5c6c7');
      const pt = hexToBytes(
        '4c616469657320616e642047656e746c656d656e206f662074686520636c6173' +
        '73206f66202739393a204966204920636f756c64206f6666657220796f75206f' +
        '6e6c79206f6e652074697020666f7220746865206675747572652c2073756e73' +
        '637265656e20776f756c642062652069742e'
      );
      const expectedCtWithTag =
        'd31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d6' +
        '3dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b36' +
        '92ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc' +
        '3ff4def08e4b7a9de576d26586cec64b6116' +
        '1ae10b594f09e26a7e902ecbd0600691';

      const encrypted = chacha20Poly1305Encrypt(key, nonce, aad, pt);
      expect(bytesToHex(encrypted)).assertEqual(expectedCtWithTag);

      const decrypted = chacha20Poly1305Decrypt(key, nonce, aad, encrypted);
      expect(decrypted !== null).assertTrue();
      expect(bytesToHex(decrypted!)).assertEqual(bytesToHex(pt));

      // Verify large binary payload (280 KiB, spans multiple 64 KiB Noise chunks / 17,920 Poly1305 blocks)
      const large = new Uint8Array(280 * 1024 + 13);
      for (let i = 0; i < large.byteLength; i++) {
        large[i] = (i * 31 + 7) & 0xff;
      }
      const encLarge = chacha20Poly1305Encrypt(key, nonce, new Uint8Array(0), large);
      const decLarge = chacha20Poly1305Decrypt(key, nonce, new Uint8Array(0), encLarge);
      expect(decLarge !== null).assertTrue();
      expect(decLarge!.byteLength).assertEqual(large.byteLength);
      expect(decLarge![0]).assertEqual(large[0]);
      expect(decLarge![large.byteLength - 1]).assertEqual(large[large.byteLength - 1]);
    });

    it('toolCardImageExtractionAndErrorClassification', 0, () => {
      // Placeholder ellipsis path in comments must be ignored
      const placeholderRefs = extractImageRefsFromText(
        '// 2. file:// URI（例如 file:///C:/Users/.../v2_chat_idle.jpeg）'
      );
      expect(placeholderRefs.length).assertEqual(0);

      // read tool reading C++ source code with "C:\\qr.png" must not produce fake image thumbnail
      const readCppRefs = extractToolCardImageRefs(
        'read',
        '/T:/github/wx-hook-4.2.2.13/cpp/tests/test_login_ui.cpp',
        'REQUIRE(ValidateCommandPayload(20004, nlohmann::json{{"path", "C:\\\\qr.png"}}, error));'
      );
      expect(readCppRefs.length).assertEqual(0);

      // read tool reading an actual image file MUST still extract that image
      const readImgRefs = extractToolCardImageRefs(
        'read',
        '/T:/github/paseo/HarmonyOS/artifacts/real_shot.png',
        ''
      );
      expect(readImgRefs.length).assertEqual(1);
      expect(readImgRefs[0].alt).assertEqual('real_shot.png');

      // shell tool outputting a real image path MUST still extract that image
      const shellRefs = extractToolCardImageRefs(
        'shell',
        'capture screen',
        'Saved screenshot to C:/Users/Administrator/.paseo/uploads/upload_1/image.jpeg'
      );
      expect(shellRefs.length).assertEqual(1);
      expect(shellRefs[0].alt).assertEqual('image.jpeg');

      expect(isPermanentImageError("ENOENT: no such file or directory, open 'C:\\qr.png'")).assertTrue();
      expect(isTransientImageError("ENOENT: no such file or directory, open 'C:\\qr.png'")).assertFalse();
      expect(isTransientImageError('尚未连接到 Paseo 主机')).assertTrue();
      expect(isTransientImageError('正在切换通道')).assertTrue();
      expect(isTransientImageError('拉取图片超时')).assertTrue();
    });
  });
}