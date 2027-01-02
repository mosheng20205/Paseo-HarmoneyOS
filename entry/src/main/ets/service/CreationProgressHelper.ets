export type CreationTaskPhase =
  | 'starting'
  | 'workspace_ready'
  | 'creating_agent'
  | 'agent_ready'
  | 'completed'
  | 'failed';

export interface CreationProgressInput {
  rawPhase: string;
  kind: 'workspace' | 'agent';
  isolation: string;
  hasWorkspaceSnapshot: boolean;
  hasAgentSnapshot: boolean;
  workspaceId: string;
  agentId: string;
  errorMessage: string;
}

export interface CreationProgressTransition {
  phase: CreationTaskPhase;
  statusLabel: string;
  errorMessage: string;
  agentReady: boolean;
  readyAgentId: string;
  plannedAgentId: string;
}

export function isCreationTaskAgentReady(phase: CreationTaskPhase, agentId: string): boolean {
  return agentId.trim().length > 0 && (phase === 'agent_ready' || phase === 'completed');
}

export function isAgentNotFoundErrorMessage(message: string): boolean {
  return message.toLowerCase().indexOf('agent not found') >= 0;
}

export function resolveCreationProgressTransition(
  input: CreationProgressInput
): CreationProgressTransition {
  const phaseLower = input.rawPhase.trim().toLowerCase();
  const trimmedErr = input.errorMessage.trim();
  const trimmedAgentId = input.agentId.trim();

  if (phaseLower === 'failed' || trimmedErr.length > 0) {
    return {
      phase: 'failed',
      statusLabel: '创建失败',
      errorMessage: trimmedErr.length > 0 ? trimmedErr : '创建失败',
      agentReady: false,
      readyAgentId: '',
      plannedAgentId: trimmedAgentId
    };
  }

  if (phaseLower === 'completed') {
    const ready = trimmedAgentId.length > 0;
    return {
      phase: 'completed',
      statusLabel: input.kind === 'agent' ? '标签已就绪' : '会话已就绪',
      errorMessage: '',
      agentReady: ready,
      readyAgentId: ready ? trimmedAgentId : '',
      plannedAgentId: trimmedAgentId
    };
  }

  if (
    phaseLower === 'agent_ready' ||
    phaseLower === 'prompt_started' ||
    (phaseLower.length === 0 && input.hasAgentSnapshot && trimmedAgentId.length > 0)
  ) {
    const ready = trimmedAgentId.length > 0;
    return {
      phase: 'agent_ready',
      statusLabel: phaseLower === 'prompt_started'
        ? 'Agent 已启动，正在执行首条指令…'
        : 'Agent 已启动，正在同步状态…',
      errorMessage: '',
      agentReady: ready,
      readyAgentId: ready ? trimmedAgentId : '',
      plannedAgentId: trimmedAgentId
    };
  }

  if (
    phaseLower === 'workspace_ready' ||
    phaseLower === 'creating_agent' ||
    (phaseLower.length === 0 && input.hasWorkspaceSnapshot)
  ) {
    return {
      phase: input.kind === 'agent' ? 'creating_agent' : 'workspace_ready',
      statusLabel: input.kind === 'agent'
        ? '正在启动新标签 Agent…'
        : '工作区已就绪，正在启动 Agent…',
      errorMessage: '',
      agentReady: false,
      readyAgentId: '',
      plannedAgentId: trimmedAgentId
    };
  }

  // accepted 或未知前置阶段：服务端虽已预分配 agentId/workspaceId，但 Agent 尚未创建注册，绝不能提前放行发送消息
  return {
    phase: input.kind === 'agent' ? 'creating_agent' : 'starting',
    statusLabel: input.kind === 'agent'
      ? '正在启动新标签 Agent…'
      : (input.isolation === 'worktree' ? '正在创建 Git Worktree 工作区…' : '正在创建独立工作区…'),
    errorMessage: '',
    agentReady: false,
    readyAgentId: '',
    plannedAgentId: trimmedAgentId
  };
}
