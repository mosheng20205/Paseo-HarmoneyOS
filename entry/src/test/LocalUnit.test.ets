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
  });
}