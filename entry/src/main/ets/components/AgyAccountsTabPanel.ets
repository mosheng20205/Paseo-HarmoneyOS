import { pasteboard } from '@kit.BasicServicesKit';
import {
  AGY_DEFAULT_REFRESH_INTERVAL_MINUTES,
  AgyAccountItem,
  AgyAccountMutationResult,
  AgyAccountsDisplaySettings,
  AgyAccountsPayload,
  AgyLoginCommandResult,
  AgyQuotaBarRow,
  AgyQuotaDisplayMode,
  AgyQuotaWindowItem,
  AgyRunningInstanceItem,
  AgySwitchJobStatus,
  AgySwitchStartResult,
  AgySwitchStatus,
  formatAgyFreshness,
  formatAgyPctLabel,
  formatAgyRefreshInterval,
  formatAgyResetLabel,
  formatAgyResetTime
} from '../model/PaseoModels';
import { PaseoNativeClient } from '../service/PaseoNativeClient';
import { PaseoColors, PaseoRadius, PaseoType } from '../theme/DesignTokens';

const SWITCH_POLL_MS: number = 800;
const LOGIN_POLL_MS: number = 1000;
const LOGIN_TIMEOUT_MS: number = 10 * 60 * 1000;
const CLOCK_TICK_MS: number = 30000;

const GOOGLE_COUNTRY_FORM_URL: string =
  'https://policies.google.com/country-association-form?source=policies-site';
const COUNTRY_FIX_STEPS: string =
  `当前地区不支持 Antigravity，请到这个地址更换账号地区：${GOOGLE_COUNTRY_FORM_URL} （中国大陆、香港、澳门等不在支持范围；即使账号是 Google AI Pro / Ultra 会员也一样，换 Clash 节点或重复登录都无效）。请用浏览器登录该 Google 账号，改为美国、日本、新加坡等支持地区，理由选「我经常旅行」，约 1 小时后生效，再回来点「重新登录」。`;

const LOGIN_SUCCESS_RE: RegExp =
  /Successfully authenticated\b|Authentication successful|Signed in as\s+[^\s]+@[^\s]+/i;
const LOGIN_INELIGIBLE_RE: RegExp =
  /Account ineligible:|not eligible for Antigravity|not currently available in your location/i;
const LOGIN_FAILED_RE: RegExp =
  /Authentication failed|Couldn't sign in|failed to authenticate|Sign-in failed|Login failed/i;
const LOCATION_ERROR_RE: RegExp =
  /UNSUPPORTED_LOCATION|关联国家\/地区|国家\/地区版本|not currently available in your location/i;

type LoginPhase = 'idle' | 'opening' | 'waiting' | 'saving' | 'success' | 'error';
type RefreshNoticeKind = '' | 'refreshing' | 'success' | 'error';

interface IntervalOption {
  minutes: number;
  label: string;
  hint: string;
}

const INTERVAL_OPTIONS: Array<IntervalOption> = [
  { minutes: 0, label: '关闭', hint: '仅在手动点击刷新或下拉时通过主机 Clash 查询' },
  { minutes: 15, label: '每 15 分钟', hint: '' },
  { minutes: 30, label: '每 30 分钟', hint: '默认' },
  { minutes: 60, label: '每 1 小时', hint: '' },
  { minutes: 120, label: '每 2 小时', hint: '' }
];

function classifyLoginOutput(lines: Array<string>): string {
  const start = lines.length > 400 ? lines.length - 400 : 0;
  const tail: Array<string> = [];
  for (let i = start; i < lines.length; i++) {
    tail.push(lines[i]);
  }
  const text = `${tail.join('\n')}\n${tail.join('')}`;
  if (LOGIN_INELIGIBLE_RE.test(text)) {
    return 'ineligible';
  }
  if (LOGIN_FAILED_RE.test(text)) {
    return 'failed';
  }
  if (LOGIN_SUCCESS_RE.test(text)) {
    return 'success';
  }
  return '';
}

function formatLocalClockTime(): string {
  const now = new Date();
  const pad2 = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
  return `${pad2(now.getHours())}:${pad2(now.getMinutes())}:${pad2(now.getSeconds())}`;
}

@Component
export struct AgyAccountsTabPanel {
  private client: PaseoNativeClient = PaseoNativeClient.getInstance();

  @Prop @Watch('onPayloadVersionChanged') payloadVersion: number = 0;
  @Prop pluginAvailable: boolean = true;
  @Prop isInitialLoading: boolean = false;
  @Prop @Watch('onConnStatusChanged') connStatus: string = 'connecting';
  @Prop connStatusText: string = '';
  @Prop searchQuery: string = '';
  @Prop horizontalPadding: number = 14;
  @Prop safeBottom: number = 28;
  @Prop gridColumns: number = 1;
  @Prop defaultWorkspaceCwd: string = '';
  @Prop defaultWorkspaceId: string = '';
  @Prop @Watch('onExternalRefresh') externalRefreshSeq: number = 0;

  onToast: (msg: string) => void = () => {};
  onRefreshFinished: () => void = () => {};

  @State private payload: AgyAccountsPayload | null = null;
  @State private displayMode: AgyQuotaDisplayMode = 'used';
  @State private refreshIntervalMinutes: number = AGY_DEFAULT_REFRESH_INTERVAL_MINUTES;
  @State private settingsRevision: string = '';
  @State private settingsReady: boolean = false;
  @State private isSavingSettings: boolean = false;
  @State private showSettingsPanel: boolean = false;

  @State private isRefreshingQuota: boolean = false;
  @State private refreshNoticeKind: RefreshNoticeKind = '';
  @State private refreshNoticeMessage: string = '';

  @State private switchStatus: AgySwitchJobStatus = 'idle';
  @State private switchNumber: number = 0;
  @State private switchStage: string = '';
  @State private switchMessage: string = '';

  @State private showAddCard: boolean = false;
  @State private loginPhase: LoginPhase = 'idle';
  @State private loginTargetNumber: number = 0;
  @State private loginMessage: string = '';
  @State private isSavingAccount: boolean = false;

  @State private confirmingDeleteNumber: number = 0;
  @State private deletingAccountNumber: number = 0;
  @State private nowMs: number = Date.now();

  private mounted: boolean = false;
  private switchRunSeq: number = 0;
  private switchPollTimer: number = -1;
  private loginRunSeq: number = 0;
  private loginPollTimer: number = -1;
  private loginSelectedNode: string = '';
  private noticeClearTimer: number = -1;
  private clockTimer: number = -1;
  private autoRefreshTimer: number = -1;
  private lastAutoRefreshAt: number = 0;
  private autoRefreshInFlight: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    this.payload = this.client.getCachedAgyAccounts();
    this.clockTimer = setInterval(() => {
      if (this.mounted) {
        this.nowMs = Date.now();
      }
    }, CLOCK_TICK_MS);

    if (this.connStatus === 'connected') {
      this.syncSettingsFromHost();
      this.resumeSwitchStatusIfRunning();
    }
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.switchRunSeq += 1;
    this.loginRunSeq += 1;
    this.clearSwitchPollTimer();
    this.clearLoginPollTimer();
    this.clearNoticeTimer();
    this.clearAutoRefreshTimer();
    if (this.clockTimer >= 0) {
      clearInterval(this.clockTimer);
      this.clockTimer = -1;
    }
  }

  private onPayloadVersionChanged(): void {
    this.payload = this.client.getCachedAgyAccounts();
    this.nowMs = Date.now();
  }

  private onConnStatusChanged(): void {
    if (this.connStatus === 'connected') {
      this.syncSettingsFromHost();
      this.resumeSwitchStatusIfRunning();
    } else {
      this.clearAutoRefreshTimer();
    }
  }

  private onExternalRefresh(): void {
    if (this.externalRefreshSeq > 0) {
      this.triggerQuotaRefresh(true);
    }
  }

  private clearSwitchPollTimer(): void {
    if (this.switchPollTimer >= 0) {
      clearTimeout(this.switchPollTimer);
      this.switchPollTimer = -1;
    }
  }

  private clearLoginPollTimer(): void {
    if (this.loginPollTimer >= 0) {
      clearTimeout(this.loginPollTimer);
      this.loginPollTimer = -1;
    }
  }

  private clearNoticeTimer(): void {
    if (this.noticeClearTimer >= 0) {
      clearTimeout(this.noticeClearTimer);
      this.noticeClearTimer = -1;
    }
  }

  private clearAutoRefreshTimer(): void {
    if (this.autoRefreshTimer >= 0) {
      clearInterval(this.autoRefreshTimer);
      this.autoRefreshTimer = -1;
    }
  }

  private scheduleNoticeClear(delayMs: number): void {
    this.clearNoticeTimer();
    this.noticeClearTimer = setTimeout(() => {
      this.noticeClearTimer = -1;
      if (this.mounted) {
        this.refreshNoticeKind = '';
        this.refreshNoticeMessage = '';
      }
    }, delayMs);
  }

  private restartAutoRefreshTimer(): void {
    this.clearAutoRefreshTimer();
    if (this.refreshIntervalMinutes <= 0 || this.connStatus !== 'connected') {
      return;
    }
    const intervalMs = this.refreshIntervalMinutes * 60000;
    this.autoRefreshTimer = setInterval(() => {
      if (!this.mounted || this.connStatus !== 'connected' || !this.pluginAvailable) {
        return;
      }
      if (this.isRefreshingQuota || this.autoRefreshInFlight || this.switchStatus === 'running') {
        return;
      }
      const now = Date.now();
      if (now - this.lastAutoRefreshAt < intervalMs * 0.9) {
        return;
      }
      this.autoRefreshInFlight = true;
      this.lastAutoRefreshAt = now;
      this.runHostQuotaRefresh(false, true);
    }, intervalMs);
  }

  private syncSettingsFromHost(): void {
    this.client.readAgyDisplaySettings()
      .then((s: AgyAccountsDisplaySettings) => {
        if (!this.mounted) {
          return;
        }
        if (s.ready) {
          this.displayMode = s.displayMode;
          this.refreshIntervalMinutes = s.refreshIntervalMinutes;
          this.settingsRevision = s.revision;
          this.settingsReady = true;
          this.restartAutoRefreshTimer();
        }
      })
      .catch(() => {});
  }

  private changeDisplayMode(nextMode: AgyQuotaDisplayMode): void {
    if (this.displayMode === nextMode) {
      return;
    }
    this.displayMode = nextMode;
    if (this.connStatus !== 'connected') {
      return;
    }
    this.client.writeAgyDisplaySettings(this.settingsRevision, nextMode, this.refreshIntervalMinutes)
      .then((saved: AgyAccountsDisplaySettings) => {
        if (!this.mounted) {
          return;
        }
        this.settingsRevision = saved.revision;
        this.settingsReady = true;
      })
      .catch(() => {});
  }

  private changeRefreshInterval(minutes: number): void {
    if (this.isSavingSettings || minutes === this.refreshIntervalMinutes) {
      return;
    }
    if (this.connStatus !== 'connected') {
      this.onToast('请先连接到 Paseo 主机');
      return;
    }
    this.isSavingSettings = true;
    this.client.writeAgyDisplaySettings(this.settingsRevision, this.displayMode, minutes)
      .then((saved: AgyAccountsDisplaySettings) => {
        if (!this.mounted) {
          return;
        }
        this.isSavingSettings = false;
        this.refreshIntervalMinutes = saved.refreshIntervalMinutes;
        this.settingsRevision = saved.revision;
        this.settingsReady = true;
        this.restartAutoRefreshTimer();
        this.onToast(
          minutes <= 0
            ? '已关闭自动刷新'
            : `已保存：${formatAgyRefreshInterval(minutes)}自动刷新`
        );
      })
      .catch((err: Error) => {
        if (!this.mounted) {
          return;
        }
        this.isSavingSettings = false;
        this.onToast(`保存设置失败：${err.message}`);
      });
  }

  private triggerQuotaRefresh(fromPullRefresh: boolean = false): void {
    if (this.connStatus !== 'connected') {
      this.onToast('请先连接到 Paseo 主机');
      if (fromPullRefresh) {
        this.onRefreshFinished();
      }
      return;
    }
    if (this.isRefreshingQuota || this.autoRefreshInFlight) {
      if (fromPullRefresh) {
        this.onRefreshFinished();
      }
      return;
    }
    this.runHostQuotaRefresh(fromPullRefresh, false);
  }

  private runHostQuotaRefresh(fromPullRefresh: boolean, isAuto: boolean): void {
    this.clearNoticeTimer();
    this.isRefreshingQuota = true;
    this.refreshNoticeKind = 'refreshing';
    this.refreshNoticeMessage = isAuto
      ? '正在通过主机 Clash 自动刷新额度…'
      : '正在通过主机 Clash 刷新额度…';

    this.client.fetchAgyAccounts(true)
      .then((nextPayload: AgyAccountsPayload | null) => {
        if (!this.mounted) {
          return;
        }
        if (nextPayload) {
          this.payload = nextPayload;
        }
        this.nowMs = Date.now();
        this.isRefreshingQuota = false;
        this.autoRefreshInFlight = false;
        const clock = formatLocalClockTime();
        this.refreshNoticeKind = 'success';
        this.refreshNoticeMessage = isAuto
          ? `已自动刷新 · ${clock}`
          : `额度已刷新 · ${clock}`;
        if (!isAuto) {
          this.onToast(`额度已刷新 · ${clock}`);
        }
        this.scheduleNoticeClear(4000);
        if (fromPullRefresh) {
          this.onRefreshFinished();
        }
      })
      .catch((err: Error) => {
        if (!this.mounted) {
          return;
        }
        this.isRefreshingQuota = false;
        this.autoRefreshInFlight = false;
        const detail = err.message.trim().length > 0 ? err.message : '刷新失败';
        this.refreshNoticeKind = 'error';
        this.refreshNoticeMessage = isAuto
          ? `自动刷新失败：${detail}`
          : `刷新失败：${detail}`;
        if (!isAuto) {
          this.onToast(`刷新失败：${detail}`);
        }
        this.scheduleNoticeClear(6000);
        if (fromPullRefresh) {
          this.onRefreshFinished();
        }
      });
  }

  private resumeSwitchStatusIfRunning(): void {
    const run = ++this.switchRunSeq;
    this.client.getAgySwitchStatus()
      .then((st: AgySwitchStatus) => {
        if (!this.mounted || this.switchRunSeq !== run) {
          return;
        }
        if (st.status === 'running' && st.hasNumber) {
          this.switchStatus = 'running';
          this.switchNumber = st.accountNumber;
          this.switchStage = st.stage.length > 0 ? st.stage : `正在切换到账号 ${st.accountNumber}…`;
          this.switchMessage = st.message;
          this.pollSwitchStatusLoop(run, st.accountNumber, this.switchStage, 0);
        }
      })
      .catch(() => {});
  }

  private startSwitchAccount(account: AgyAccountItem): void {
    if (this.connStatus !== 'connected') {
      this.onToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.isActionsLocked() || account.disabled || account.active) {
      return;
    }
    const run = ++this.switchRunSeq;
    this.clearSwitchPollTimer();
    this.switchStatus = 'running';
    this.switchNumber = account.accountNumber;
    this.switchStage = '正在通过主机 Clash 启动切换…';
    this.switchMessage = '';

    this.client.startAgyAccountSwitch(account.accountNumber)
      .then((res: AgySwitchStartResult) => {
        if (!this.mounted || this.switchRunSeq !== run) {
          return;
        }
        if (!res.ok || !res.started) {
          const msg = res.message.trim().length > 0 ? res.message : '切换账号失败。';
          this.switchStatus = res.ok ? 'idle' : 'error';
          this.switchStage = '';
          this.switchMessage = msg;
          this.onToast(msg);
          return;
        }
        this.switchStage = res.message.length > 0 ? res.message : '正在选择主机 Clash 节点…';
        this.pollSwitchStatusLoop(run, account.accountNumber, this.switchStage, 0);
      })
      .catch((err: Error) => {
        if (!this.mounted || this.switchRunSeq !== run) {
          return;
        }
        const msg = err.message.trim().length > 0 ? err.message : '切换账号失败。';
        this.switchStatus = 'error';
        this.switchStage = '';
        this.switchMessage = msg;
        this.onToast(msg);
      });
  }

  private pollSwitchStatusLoop(
    run: number,
    accountNumber: number,
    fallbackStage: string,
    failures: number
  ): void {
    if (!this.mounted || this.switchRunSeq !== run) {
      return;
    }
    this.clearSwitchPollTimer();
    this.switchPollTimer = setTimeout(() => {
      this.switchPollTimer = -1;
      if (!this.mounted || this.switchRunSeq !== run) {
        return;
      }
      this.client.getAgySwitchStatus()
        .then((st: AgySwitchStatus) => {
          if (!this.mounted || this.switchRunSeq !== run) {
            return;
          }
          if (st.status === 'running') {
            this.switchStatus = 'running';
            this.switchNumber = st.hasNumber ? st.accountNumber : accountNumber;
            this.switchStage = st.stage.length > 0 ? st.stage : fallbackStage;
            this.switchMessage = st.message;
            this.pollSwitchStatusLoop(run, accountNumber, this.switchStage, 0);
            return;
          }
          this.switchStatus = st.status === 'success' ? 'success' : 'error';
          this.switchNumber = st.hasNumber ? st.accountNumber : accountNumber;
          this.switchStage = '';
          const msg = st.message.trim().length > 0
            ? st.message
            : (st.status === 'success' ? `已切换到账号 ${accountNumber}。` : '切换账号失败。');
          this.switchMessage = msg;
          if (st.status === 'success') {
            this.onToast(`${msg}（新会话生效）`);
            this.client.fetchAgyAccounts(false)
              .then((nextPayload: AgyAccountsPayload | null) => {
                if (this.mounted && nextPayload) {
                  this.payload = nextPayload;
                  this.nowMs = Date.now();
                }
              })
              .catch(() => {});
          } else {
            this.onToast(msg);
          }
        })
        .catch((err: Error) => {
          if (!this.mounted || this.switchRunSeq !== run) {
            return;
          }
          if (failures + 1 < 5) {
            this.pollSwitchStatusLoop(run, accountNumber, fallbackStage, failures + 1);
            return;
          }
          const msg = err.message.trim().length > 0 ? err.message : '读取切换进度失败。';
          this.switchStatus = 'error';
          this.switchStage = '';
          this.switchMessage = msg;
          this.onToast(msg);
        });
    }, SWITCH_POLL_MS);
  }

  private stopLoginWatch(): void {
    this.loginRunSeq += 1;
    this.clearLoginPollTimer();
  }

  private startHostLogin(target: AgyAccountItem | null): void {
    if (this.connStatus !== 'connected') {
      this.onToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.defaultWorkspaceCwd.trim().length === 0) {
      this.onToast('请先在主页打开或连接一个工作区，再启动主机登录终端');
      return;
    }
    this.stopLoginWatch();
    this.loginSelectedNode = '';
    const run = this.loginRunSeq;
    const targetNum = target ? target.accountNumber : 0;
    const hasRestore = target !== null && this.payload !== null && this.payload.hasActiveNumber;
    const restoreNum = hasRestore && this.payload ? this.payload.activeNumber : 0;

    this.loginTargetNumber = targetNum;
    this.loginPhase = 'opening';
    this.loginMessage = target === null
      ? '正在通过主机 Clash 准备 agy 登录…'
      : `正在通过主机 Clash 准备账号 #${target.accountNumber} 重新登录…`;

    this.client.getAgyLoginCommand()
      .then((info: AgyLoginCommandResult) => {
        if (!this.mounted || this.loginRunSeq !== run) {
          return;
        }
        if (!info.ok || info.command.length === 0) {
          const msg = info.message.length > 0 ? info.message : '未找到 agy，无法登录。';
          this.loginPhase = 'error';
          this.loginMessage = msg;
          this.onToast(msg);
          return;
        }
        this.loginSelectedNode = info.node;
        const nodeHint = info.node.length > 0 ? `已选择主机 Clash 节点「${info.node}」。` : '';
        const termName = target === null ? 'agy 登录' : `agy 重新登录 #${target.accountNumber}`;
        this.client.createHostTerminal(
          this.defaultWorkspaceCwd,
          termName,
          info.command,
          info.args,
          this.defaultWorkspaceId
        )
          .then((terminalId: string) => {
            if (!this.mounted || this.loginRunSeq !== run) {
              return;
            }
            this.loginPhase = 'waiting';
            this.loginMessage = target === null
              ? `${nodeHint}已在电脑主机打开登录终端与浏览器，完成 Google 授权后将自动保存账号…`
              : `${nodeHint}请在电脑浏览器登录 ${target.email}，完成后会自动保存并恢复当前账号…`;
            this.onToast(
              target === null
                ? `${nodeHint}已在电脑主机启动 agy 登录`
                : `${nodeHint}已在电脑主机启动账号 #${target.accountNumber} 重新登录`
            );
            this.pollHostLoginLoop(run, terminalId, target, hasRestore, restoreNum, Date.now());
          })
          .catch((termErr: Error) => {
            if (!this.mounted || this.loginRunSeq !== run) {
              return;
            }
            const msg = termErr.message.length > 0 ? termErr.message : '无法在主机创建登录终端。';
            this.loginPhase = 'error';
            this.loginMessage = msg;
            this.onToast(msg);
          });
      })
      .catch((err: Error) => {
        if (!this.mounted || this.loginRunSeq !== run) {
          return;
        }
        const msg = err.message.length > 0 ? err.message : '获取登录命令失败。';
        this.loginPhase = 'error';
        this.loginMessage = msg;
        this.onToast(msg);
      });
  }

  private pollHostLoginLoop(
    run: number,
    terminalId: string,
    target: AgyAccountItem | null,
    hasRestore: boolean,
    restoreNum: number,
    startedAt: number
  ): void {
    if (!this.mounted || this.loginRunSeq !== run) {
      return;
    }
    this.clearLoginPollTimer();
    this.loginPollTimer = setTimeout(() => {
      this.loginPollTimer = -1;
      if (!this.mounted || this.loginRunSeq !== run) {
        return;
      }
      this.client.captureHostTerminal(terminalId, true)
        .then((lines: Array<string>) => {
          if (!this.mounted || this.loginRunSeq !== run) {
            return;
          }
          const signal = classifyLoginOutput(lines);
          if (signal.length > 0) {
            this.finishHostLogin(run, signal, target, hasRestore, restoreNum);
            return;
          }
          if (Date.now() - startedAt >= LOGIN_TIMEOUT_MS) {
            const msg = target === null
              ? '等待登录超时，请确认授权完成后点「保存当前登录」。'
              : `等待账号 #${target.accountNumber} 登录超时，请查看主机登录终端后重试。`;
            this.loginPhase = 'error';
            this.loginMessage = msg;
            this.onToast(msg);
            return;
          }
          this.pollHostLoginLoop(run, terminalId, target, hasRestore, restoreNum, startedAt);
        })
        .catch(() => {
          if (!this.mounted || this.loginRunSeq !== run) {
            return;
          }
          if (Date.now() - startedAt >= LOGIN_TIMEOUT_MS) {
            this.loginPhase = 'error';
            this.loginMessage = '等待登录超时，请重试或手动点「保存当前登录」。';
            return;
          }
          this.pollHostLoginLoop(run, terminalId, target, hasRestore, restoreNum, startedAt);
        });
    }, LOGIN_POLL_MS);
  }

  private finishHostLogin(
    run: number,
    signal: string,
    target: AgyAccountItem | null,
    hasRestore: boolean,
    restoreNum: number
  ): void {
    if (!this.mounted || this.loginRunSeq !== run) {
      return;
    }
    if (signal === 'failed') {
      const msg = target === null
        ? 'Google 授权未完成，请查看电脑端登录终端后重试。'
        : `账号 #${target.accountNumber} 的 Google 授权未完成，请查看电脑端登录终端后重试。`;
      this.loginPhase = 'error';
      this.loginMessage = msg;
      this.onToast(msg);
      return;
    }
    if (signal === 'ineligible') {
      const nodeNote = this.loginSelectedNode.length > 0
        ? `插件已自动选择主机 Clash 节点「${this.loginSelectedNode}」`
        : '插件已自动选择主机 Clash 节点';
      const advice = `${nodeNote}，但换节点不会改变结果：${COUNTRY_FIX_STEPS}`;
      const msg = target === null
        ? `Google 授权已完成，但 Antigravity 服务端判定该账号所在地区不可用（UNSUPPORTED_LOCATION），登录未保存。${advice}`
        : `Google 授权已完成，但 Antigravity 服务端判定账号 #${target.accountNumber}（${target.email}）所在地区不可用（UNSUPPORTED_LOCATION），登录未保存，账号仍保持隔离。${advice}`;
      this.loginPhase = 'error';
      this.loginMessage = msg;
      this.onToast('该账号地区不支持 Antigravity，请先更换 Google 地区');
      return;
    }
    this.loginPhase = 'saving';
    this.loginMessage = target === null
      ? '授权成功，正在主机端保存账号…'
      : `授权成功，正在主机端保存账号 #${target.accountNumber}…`;

    const slot = target ? target.accountNumber : 0;
    const expectedEmail = target ? target.email : '';
    this.client.addAgyAccount(slot, expectedEmail, hasRestore, restoreNum)
      .then((res: AgyAccountMutationResult) => {
        if (!this.mounted || this.loginRunSeq !== run) {
          return;
        }
        if (res.payload) {
          this.payload = res.payload;
          this.nowMs = Date.now();
        }
        if (!res.ok) {
          this.loginPhase = 'error';
          this.loginMessage = res.message.length > 0 ? res.message : '保存账号失败。';
          this.onToast(this.loginMessage);
          return;
        }
        this.loginPhase = 'success';
        this.loginMessage = target !== null
          ? `账号 #${target.accountNumber} 已重新登录并保存。`
          : (res.message.length > 0 ? res.message : '新账号已保存到 aswap。');
        this.onToast(this.loginMessage);
      })
      .catch((err: Error) => {
        if (!this.mounted || this.loginRunSeq !== run) {
          return;
        }
        const msg = err.message.length > 0 ? err.message : '保存账号失败。';
        this.loginPhase = 'error';
        this.loginMessage = msg;
        this.onToast(msg);
      });
  }

  private saveCurrentHostLogin(): void {
    if (this.connStatus !== 'connected') {
      this.onToast('请先连接到 Paseo 主机');
      return;
    }
    if (this.isSavingAccount || this.isLoginBusy()) {
      return;
    }
    this.stopLoginWatch();
    this.loginTargetNumber = 0;
    this.loginPhase = 'saving';
    this.loginMessage = '正在通过主机 Clash 保存当前 agy 登录…';
    this.isSavingAccount = true;

    this.client.addAgyAccount(0, '', false, 0)
      .then((res: AgyAccountMutationResult) => {
        if (!this.mounted) {
          return;
        }
        this.isSavingAccount = false;
        if (res.payload) {
          this.payload = res.payload;
          this.nowMs = Date.now();
        }
        if (res.ok) {
          this.loginPhase = 'success';
          this.loginMessage = res.message.length > 0 ? res.message : '新账号已加入 aswap。';
          this.onToast(this.loginMessage);
        } else {
          this.loginPhase = 'error';
          this.loginMessage = res.message.length > 0 ? res.message : '保存账号失败。';
          this.onToast(this.loginMessage);
        }
      })
      .catch((err: Error) => {
        if (!this.mounted) {
          return;
        }
        this.isSavingAccount = false;
        const msg = err.message.length > 0 ? err.message : '保存账号失败。';
        this.loginPhase = 'error';
        this.loginMessage = msg;
        this.onToast(msg);
      });
  }

  private deleteAccount(account: AgyAccountItem): void {
    if (this.connStatus !== 'connected' || this.deletingAccountNumber > 0) {
      return;
    }
    this.confirmingDeleteNumber = 0;
    this.deletingAccountNumber = account.accountNumber;
    this.client.removeAgyAccount(account.accountNumber)
      .then((res: AgyAccountMutationResult) => {
        if (!this.mounted) {
          return;
        }
        this.deletingAccountNumber = 0;
        if (res.payload) {
          this.payload = res.payload;
          this.nowMs = Date.now();
        }
        if (res.ok) {
          if (this.loginTargetNumber === account.accountNumber) {
            this.loginPhase = 'idle';
            this.loginMessage = '';
            this.loginTargetNumber = 0;
          }
          this.onToast(res.message.length > 0 ? res.message : `已删除账号 #${account.accountNumber}`);
        } else {
          this.onToast(res.message.length > 0 ? res.message : '删除账号失败。');
        }
      })
      .catch((err: Error) => {
        if (!this.mounted) {
          return;
        }
        this.deletingAccountNumber = 0;
        this.onToast(`删除失败：${err.message}`);
      });
  }

  private copyCountryFormUrl(): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, GOOGLE_COUNTRY_FORM_URL);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.onToast('已复制 Google 地区变更表单链接');
      });
    } catch (_e) {
      this.onToast('复制链接失败');
    }
  }

  private isLoginBusy(): boolean {
    return this.loginPhase === 'opening' || this.loginPhase === 'waiting' || this.loginPhase === 'saving';
  }

  private isActionsLocked(): boolean {
    return this.switchStatus === 'running' || this.isLoginBusy() || this.deletingAccountNumber > 0 || this.isSavingAccount;
  }

  private getWindowToneColor(win: AgyQuotaWindowItem): string {
    if (!win.hasUsedPct) {
      return PaseoColors.STATUS_WARNING;
    }
    if (win.usedPct > 90) {
      return PaseoColors.STATUS_DANGER;
    }
    if (win.usedPct >= 70) {
      return PaseoColors.STATUS_WARNING;
    }
    return PaseoColors.STATUS_SUCCESS;
  }

  private getFilteredAccounts(): Array<AgyAccountItem> {
    if (!this.payload) {
      return [];
    }
    const q = this.searchQuery.trim().toLowerCase();
    if (q.length === 0) {
      return this.payload.accounts;
    }
    const filtered: Array<AgyAccountItem> = [];
    for (let i = 0; i < this.payload.accounts.length; i++) {
      const acc = this.payload.accounts[i];
      const hay = `${acc.email} ${acc.alias} #${acc.accountNumber} ${acc.planLabel}`.toLowerCase();
      if (hay.indexOf(q) >= 0) {
        filtered.push(acc);
      }
    }
    return filtered;
  }

  private getToolbarSubtitle(): string {
    if (!this.payload) {
      return this.connStatus === 'connected' ? 'Antigravity 账号管理' : this.connStatusText;
    }
    const active = this.payload.getActiveAccount();
    const base = active ? `当前 ${active.getDisplayName()}` : '未检测到 aswap 账号';
    const runningCount = this.payload.runningInstances.length;
    return runningCount > 0 ? `${base} · ${runningCount} 个 agy 会话` : base;
  }

  @Builder
  private quotaWindowBar(row: AgyQuotaBarRow) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text(`${row.poolLabel} · ${row.window.label}`)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        Text(
          row.window.getDisplayPct(this.displayMode) === null
            ? '—'
            : formatAgyPctLabel(row.window.getDisplayPct(this.displayMode) as number, this.displayMode)
        )
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(6)
          .borderRadius(3)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)

        Row()
          .width(
            `${row.window.getDisplayPct(this.displayMode) === null
              ? 0
              : Math.max(0, Math.min(100, row.window.getDisplayPct(this.displayMode) as number))}%`
          )
          .height(6)
          .borderRadius(3)
          .backgroundColor(this.getWindowToneColor(row.window))
      }
      .width('100%')
      .height(6)

      if (formatAgyResetLabel(row.window.resetsAt, this.nowMs).length > 0) {
        Text(
          formatAgyResetTime(row.window.resetsAt, this.nowMs).length > 0
            ? `${formatAgyResetLabel(row.window.resetsAt, this.nowMs)} · ${formatAgyResetTime(row.window.resetsAt, this.nowMs)}`
            : formatAgyResetLabel(row.window.resetsAt, this.nowMs)
        )
          .fontSize(11)
          .fontColor(PaseoColors.TEXT_MUTED)
          .maxLines(2)
          .width('100%')
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 4, bottom: 4 })
  }

  @Builder
  private accountCard(account: AgyAccountItem) {
    Column({ space: 10 }) {
      // 卡片顶栏：账号名称 + 计划/状态徽章 + 操作按钮
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.wand_and_stars'))
          .fontSize(14)
          .fontColor([account.active ? PaseoColors.SUCCESS : PaseoColors.TEXT_MUTED])

        Text(account.getDisplayName())
          .fontSize(PaseoType.BODY_SM)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (account.planLabel.length > 0) {
          Text(account.planLabel)
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.ACCENT_TEXT)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
            .borderRadius(6)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        }

        if (account.disabled) {
          Text('停用')
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.TEXT_MUTED)
            .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
            .borderRadius(6)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        }

        if (account.quarantined) {
          Text('需重新登录')
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(PaseoColors.WARNING_TEXT)
            .backgroundColor(PaseoColors.WARNING_BG)
            .border({ width: 1, color: PaseoColors.WARNING_BORDER })
            .borderRadius(6)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        }

        if (account.active) {
          Row({ space: 5 }) {
            Row()
              .width(7)
              .height(7)
              .borderRadius(4)
              .backgroundColor(PaseoColors.SUCCESS)
            Text('当前')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.SUCCESS_TEXT)
          }
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.SUCCESS_BG)
          .border({ width: 1, color: PaseoColors.SUCCESS_BORDER })
        }

        if (account.quarantined) {
          Row({ space: 4 }) {
            if (this.loginTargetNumber === account.accountNumber && this.isLoginBusy()) {
              LoadingProgress()
                .width(12)
                .height(12)
                .color('#FFFFFF')
            }
            Text(this.loginTargetNumber === account.accountNumber && this.isLoginBusy() ? '登录中' : '重新登录')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
          }
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.ACCENT_BG)
          .opacity(this.isActionsLocked() ? 0.5 : 1)
          .onClick(() => {
            if (!this.isActionsLocked()) {
              this.startHostLogin(account);
            }
          })
        } else if (!account.active) {
          Row({ space: 4 }) {
            if (this.switchStatus === 'running' && this.switchNumber === account.accountNumber) {
              LoadingProgress()
                .width(12)
                .height(12)
                .color(PaseoColors.TEXT_PRIMARY)
            }
            Text(
              this.switchStatus === 'running' && this.switchNumber === account.accountNumber
                ? '切换中'
                : '切换'
            )
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.TEXT_PRIMARY)
          }
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(PaseoRadius.PILL)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
          .opacity(this.isActionsLocked() || account.disabled ? 0.5 : 1)
          .onClick(() => {
            this.startSwitchAccount(account);
          })
        }
      }
      .width('100%')

      // 额度进度条列表
      if (account.getVisibleQuotaRows().length > 0) {
        Column({ space: 4 }) {
          ForEach(
            account.getVisibleQuotaRows(),
            (row: AgyQuotaBarRow) => {
              this.quotaWindowBar(row)
            },
            (row: AgyQuotaBarRow) =>
              `${row.getKey()}_${this.displayMode}_${row.window.usedPct}_${row.window.remainingPct}_${row.window.resetsAt}_${Math.floor(this.nowMs / 30000)}`
          )
        }
        .width('100%')
      } else if (account.getUsageErrorMessage().length === 0) {
        Text('暂无额度数据')
          .fontSize(12)
          .fontColor(PaseoColors.TEXT_MUTED)
          .width('100%')
      }

      // 额度错误信息
      if (account.getUsageErrorMessage().length > 0) {
        Text(account.getUsageErrorMessage())
          .fontSize(12)
          .fontColor(PaseoColors.DANGER_TEXT)
          .lineHeight(18)
          .width('100%')
      }

      // 隔离说明
      if (account.quarantined) {
        Text(
          `aswap 已隔离此账号（${account.quarantineReason.length > 0 ? account.quarantineReason : '登录校验未通过'}）。点右上角「重新登录」在电脑主机重新授权；也可删除后重新添加。`
        )
          .fontSize(12)
          .fontColor(PaseoColors.DANGER_TEXT)
          .lineHeight(18)
          .width('100%')
      }

      // 重新登录状态块
      if (this.loginTargetNumber === account.accountNumber && this.loginPhase !== 'idle') {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            if (this.isLoginBusy()) {
              LoadingProgress()
                .width(13)
                .height(13)
                .color(PaseoColors.ACCENT)
            } else {
              SymbolGlyph(
                this.loginPhase === 'success'
                  ? $r('sys.symbol.checkmark_circle_fill')
                  : $r('sys.symbol.xmark_circle_fill')
              )
                .fontSize(14)
                .fontColor([this.loginPhase === 'success' ? PaseoColors.SUCCESS : PaseoColors.DANGER])
            }
            Text(this.loginMessage)
              .fontSize(12)
              .lineHeight(17)
              .fontColor(
                this.loginPhase === 'error'
                  ? PaseoColors.DANGER_TEXT
                  : (this.loginPhase === 'success' ? PaseoColors.SUCCESS_TEXT : PaseoColors.TEXT_SECONDARY)
              )
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)

          if (this.loginPhase === 'error' && LOCATION_ERROR_RE.test(this.loginMessage)) {
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.rectangle_on_rectangle'))
                .fontSize(12)
                .fontColor([PaseoColors.ACCENT_TEXT])
              Text('复制 Google 更换地区链接')
                .fontSize(12)
                .fontColor(PaseoColors.ACCENT_TEXT)
            }
            .padding({ left: 8, right: 10, top: 5, bottom: 5 })
            .borderRadius(PaseoRadius.SM)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
            .onClick(() => {
              this.copyCountryFormUrl();
            })
          }
        }
        .width('100%')
        .padding(10)
        .borderRadius(PaseoRadius.SM)
        .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
      }

      // 内联删除二次确认
      if (this.confirmingDeleteNumber === account.accountNumber) {
        Column({ space: 8 }) {
          Text(`确定删除账号 #${account.accountNumber}？只会从主机 aswap 移除，不会注销当前 agy 登录。`)
            .fontSize(12)
            .fontColor(PaseoColors.DANGER_TEXT)
            .lineHeight(18)
            .width('100%')

          Row({ space: 8 }) {
            Button(this.deletingAccountNumber === account.accountNumber ? '删除中…' : '确认删除')
              .height(32)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(PaseoColors.DANGER_TEXT)
              .backgroundColor(PaseoColors.DANGER_BG)
              .border({ width: 1, color: PaseoColors.DANGER_BORDER })
              .borderRadius(PaseoRadius.SM)
              .enabled(this.deletingAccountNumber === 0)
              .onClick(() => {
                this.deleteAccount(account);
              })

            Button('取消')
              .height(32)
              .fontSize(12)
              .fontColor(PaseoColors.TEXT_SECONDARY)
              .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
              .borderRadius(PaseoRadius.SM)
              .enabled(this.deletingAccountNumber === 0)
              .onClick(() => {
                this.confirmingDeleteNumber = 0;
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .borderRadius(PaseoRadius.SM)
        .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
        .border({ width: 1, color: PaseoColors.DANGER_BORDER })
      }

      // 底部元信息 + 更新时间 + 删除按钮
      Row({ space: 8 }) {
        Text(account.getFooterLabel())
          .fontSize(11)
          .fontColor(PaseoColors.TEXT_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (formatAgyFreshness(account.checkedAt, this.nowMs).length > 0) {
          Text(formatAgyFreshness(account.checkedAt, this.nowMs))
            .fontSize(11)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .maxLines(1)
        }

        Row({ space: 3 }) {
          SymbolGlyph($r('sys.symbol.trash'))
            .fontSize(12)
            .fontColor([PaseoColors.TEXT_MUTED])
          Text('删除')
            .fontSize(11)
            .fontColor(PaseoColors.TEXT_MUTED)
        }
        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
        .borderRadius(PaseoRadius.SM)
        .opacity(this.isActionsLocked() ? 0.4 : 1)
        .onClick(() => {
          if (!this.isActionsLocked()) {
            this.confirmingDeleteNumber =
              this.confirmingDeleteNumber === account.accountNumber ? 0 : account.accountNumber;
          }
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(PaseoColors.BG_CARD)
    .border({
      width: 1,
      color: account.active ? PaseoColors.SUCCESS_BORDER : PaseoColors.BORDER_SUBTLE
    })
  }

  @Builder
  private settingsCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.gearshape'))
          .fontSize(14)
          .fontColor([PaseoColors.ACCENT_TEXT])
        Text('自动刷新间隔')
          .fontSize(PaseoType.BODY_SM)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
          .layoutWeight(1)
        Text(formatAgyRefreshInterval(this.refreshIntervalMinutes))
          .fontSize(12)
          .fontColor(PaseoColors.ACCENT_TEXT)
        Row() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(13)
            .fontColor([PaseoColors.TEXT_MUTED])
        }
        .width(28)
        .height(28)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.SM)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .onClick(() => {
          this.showSettingsPanel = false;
        })
      }
      .width('100%')

      Text('按该间隔经电脑主机 Clash 代理自动查询当前账号额度，并同步到主机插件设置。')
        .fontSize(12)
        .fontColor(PaseoColors.TEXT_MUTED)
        .lineHeight(17)
        .width('100%')

      Column({ space: 6 }) {
        ForEach(INTERVAL_OPTIONS, (opt: IntervalOption) => {
          Row({ space: 10 }) {
            SymbolGlyph(
              this.refreshIntervalMinutes === opt.minutes
                ? $r('sys.symbol.checkmark_circle_fill')
                : $r('sys.symbol.circle')
            )
              .fontSize(16)
              .fontColor([
                this.refreshIntervalMinutes === opt.minutes
                  ? PaseoColors.ACCENT
                  : PaseoColors.TEXT_SUBTLE
              ])

            Column({ space: 2 }) {
              Text(opt.label)
                .fontSize(13)
                .fontWeight(
                  this.refreshIntervalMinutes === opt.minutes ? FontWeight.Medium : FontWeight.Normal
                )
                .fontColor(
                  this.refreshIntervalMinutes === opt.minutes
                    ? PaseoColors.TEXT_PRIMARY
                    : PaseoColors.TEXT_SECONDARY
                )
              if (opt.hint.length > 0) {
                Text(opt.hint)
                  .fontSize(11)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .borderRadius(PaseoRadius.MD)
          .backgroundColor(
            this.refreshIntervalMinutes === opt.minutes
              ? PaseoColors.BG_CARD_ELEVATED
              : PaseoColors.BG_CARD_SUBTLE
          )
          .border({
            width: 1,
            color: this.refreshIntervalMinutes === opt.minutes
              ? PaseoColors.ACCENT_BORDER
              : PaseoColors.BORDER_SUBTLE
          })
          .opacity(this.isSavingSettings ? 0.6 : 1)
          .onClick(() => {
            this.changeRefreshInterval(opt.minutes);
          })
        }, (opt: IntervalOption) => `int_${opt.minutes}_${this.refreshIntervalMinutes}_${this.isSavingSettings}`)
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(PaseoColors.BG_CARD)
    .border({ width: 1, color: PaseoColors.ACCENT_BORDER })
  }

  @Builder
  private addAccountCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(14)
          .fontColor([PaseoColors.ACCENT_TEXT])
        Text('添加账号')
          .fontSize(PaseoType.BODY_SM)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
          .layoutWeight(1)
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_up'))
            .fontSize(14)
            .fontColor([PaseoColors.TEXT_MUTED])
        }
        .width(28)
        .height(28)
        .justifyContent(FlexAlign.Center)
        .borderRadius(PaseoRadius.SM)
        .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
        .onClick(() => {
          this.showAddCard = false;
        })
      }
      .width('100%')

      Text('点击「登录新账号」将在电脑主机终端经 Clash 节点运行 agy login（浏览器在电脑端打开授权），授权完成后自动保存到 aswap；也可直接点「保存当前登录」。')
        .fontSize(12)
        .fontColor(PaseoColors.TEXT_MUTED)
        .lineHeight(18)
        .width('100%')

      if (this.loginTargetNumber === 0 && this.loginPhase !== 'idle') {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            if (this.isLoginBusy()) {
              LoadingProgress()
                .width(13)
                .height(13)
                .color(PaseoColors.ACCENT)
            } else {
              SymbolGlyph(
                this.loginPhase === 'success'
                  ? $r('sys.symbol.checkmark_circle_fill')
                  : $r('sys.symbol.xmark_circle_fill')
              )
                .fontSize(14)
                .fontColor([this.loginPhase === 'success' ? PaseoColors.SUCCESS : PaseoColors.DANGER])
            }
            Text(this.loginMessage)
              .fontSize(12)
              .lineHeight(17)
              .fontColor(
                this.loginPhase === 'error'
                  ? PaseoColors.DANGER_TEXT
                  : (this.loginPhase === 'success' ? PaseoColors.SUCCESS_TEXT : PaseoColors.TEXT_SECONDARY)
              )
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)

          if (this.loginPhase === 'error' && LOCATION_ERROR_RE.test(this.loginMessage)) {
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.rectangle_on_rectangle'))
                .fontSize(12)
                .fontColor([PaseoColors.ACCENT_TEXT])
              Text('复制 Google 更换地区链接')
                .fontSize(12)
                .fontColor(PaseoColors.ACCENT_TEXT)
            }
            .padding({ left: 8, right: 10, top: 5, bottom: 5 })
            .borderRadius(PaseoRadius.SM)
            .backgroundColor(PaseoColors.ACCENT_SOFT)
            .onClick(() => {
              this.copyCountryFormUrl();
            })
          }
        }
        .width('100%')
        .padding(10)
        .borderRadius(PaseoRadius.SM)
        .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
      }

      Row({ space: 8 }) {
        Button(
          this.loginTargetNumber === 0 && this.loginPhase === 'opening'
            ? '打开中…'
            : (this.loginTargetNumber === 0 && this.loginPhase === 'waiting'
              ? '等待授权…'
              : (this.loginTargetNumber === 0 && this.loginPhase === 'saving' ? '保存中…' : '登录新账号'))
        )
          .height(36)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(PaseoColors.ACCENT_BG)
          .borderRadius(PaseoRadius.SM)
          .enabled(!this.isLoginBusy() && this.deletingAccountNumber === 0)
          .onClick(() => {
            this.startHostLogin(null);
          })

        Button(this.isSavingAccount ? '保存中…' : '保存当前登录')
          .height(36)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_PRIMARY)
          .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
          .border({ width: 1, color: PaseoColors.BORDER_DEFAULT })
          .borderRadius(PaseoRadius.SM)
          .enabled(!this.isSavingAccount && !this.isLoginBusy())
          .onClick(() => {
            this.saveCurrentHostLogin();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(PaseoRadius.LG)
    .backgroundColor(PaseoColors.BG_CARD)
    .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
  }

  build() {
    if (this.isInitialLoading && this.payload === null) {
      Column({ space: 10 }) {
        LoadingProgress()
          .width(32)
          .height(32)
          .color(PaseoColors.ACCENT)
        Text('正在通过主机加载 Antigravity 账号…')
          .fontSize(PaseoType.BODY_SM)
          .fontColor(PaseoColors.TEXT_MUTED)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    } else if (!this.pluginAvailable) {
      Column({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.person_crop_circle_fill'))
          .fontSize(30)
          .fontColor([PaseoColors.TEXT_SUBTLE])
        Text('当前主机未启用 agy-accounts 插件')
          .fontSize(PaseoType.BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(PaseoColors.TEXT_SECONDARY)
        Text('在电脑端 Paseo 启用 agy-accounts 插件后下拉刷新，所有网络请求均经电脑端 Clash 节点执行')
          .fontSize(PaseoType.CAPTION)
          .fontColor(PaseoColors.TEXT_SUBTLE)
          .textAlign(TextAlign.Center)
          .padding({ left: 28, right: 28 })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    } else if (this.connStatus !== 'connected' && this.payload === null) {
      Column({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.bolt_fill'))
          .fontSize(28)
          .fontColor([PaseoColors.TEXT_SUBTLE])
        Text(this.connStatusText.length > 0 ? this.connStatusText : '未连接到电脑主机')
          .fontSize(PaseoType.BODY_SM)
          .fontColor(PaseoColors.TEXT_MUTED)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    } else {
      List({ space: 10 }) {
        // 顶栏：当前账号 + 主机 Clash 标识 + 已使用/剩余切换 + 设置 + 刷新
        ListItem() {
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Column({ space: 3 }) {
                Text(this.getToolbarSubtitle())
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.TEXT_PRIMARY)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })

                Row({ space: 4 }) {
                  SymbolGlyph($r('sys.symbol.bolt_fill'))
                    .fontSize(10)
                    .fontColor([PaseoColors.TEAL_TEXT])
                  Text('经电脑主机 Clash 代理执行')
                    .fontSize(10)
                    .fontColor(PaseoColors.TEAL_TEXT)
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              // 已使用 / 剩余 分段切换
              Row({ space: 2 }) {
                Text('已使用')
                  .fontSize(11)
                  .fontWeight(this.displayMode === 'used' ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.displayMode === 'used' ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_MUTED)
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(6)
                  .backgroundColor(this.displayMode === 'used' ? PaseoColors.BG_CARD : Color.Transparent)
                  .onClick(() => {
                    this.changeDisplayMode('used');
                  })

                Text('剩余')
                  .fontSize(11)
                  .fontWeight(this.displayMode === 'remaining' ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.displayMode === 'remaining' ? PaseoColors.TEXT_PRIMARY : PaseoColors.TEXT_MUTED)
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(6)
                  .backgroundColor(this.displayMode === 'remaining' ? PaseoColors.BG_CARD : Color.Transparent)
                  .onClick(() => {
                    this.changeDisplayMode('remaining');
                  })
              }
              .padding(2)
              .borderRadius(8)
              .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
              .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })

              // 设置按钮
              Row() {
                SymbolGlyph($r('sys.symbol.gearshape'))
                  .fontSize(15)
                  .fontColor([this.showSettingsPanel ? PaseoColors.ACCENT_TEXT : PaseoColors.TEXT_MUTED])
              }
              .width(32)
              .height(32)
              .justifyContent(FlexAlign.Center)
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(this.showSettingsPanel ? PaseoColors.ACCENT_SOFT : PaseoColors.BG_CARD)
              .border({
                width: 1,
                color: this.showSettingsPanel ? PaseoColors.ACCENT_BORDER : PaseoColors.BORDER_SUBTLE
              })
              .onClick(() => {
                this.showSettingsPanel = !this.showSettingsPanel;
              })

              // 刷新按钮（通过电脑主机 Clash 代理刷新实时额度）
              Row({ space: 4 }) {
                if (this.isRefreshingQuota) {
                  LoadingProgress()
                    .width(13)
                    .height(13)
                    .color(PaseoColors.ACCENT)
                } else if (this.refreshNoticeKind === 'success') {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(13)
                    .fontColor([PaseoColors.SUCCESS])
                } else if (this.refreshNoticeKind === 'error') {
                  SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                    .fontSize(13)
                    .fontColor([PaseoColors.DANGER])
                }
                Text(this.isRefreshingQuota ? '刷新中' : '刷新')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.isRefreshingQuota ? PaseoColors.ACCENT_TEXT : PaseoColors.TEXT_PRIMARY)
              }
              .height(32)
              .padding({ left: 9, right: 9 })
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(PaseoColors.BG_CARD)
              .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
              .opacity(this.isRefreshingQuota ? 0.7 : 1)
              .onClick(() => {
                this.triggerQuotaRefresh(false);
              })
            }
            .width('100%')

            // 切换进度提示条
            if (this.switchStatus === 'running') {
              Row({ space: 8 }) {
                LoadingProgress()
                  .width(14)
                  .height(14)
                  .color(PaseoColors.ACCENT)
                Text(
                  this.switchStage.length > 0
                    ? this.switchStage
                    : `正在切换到账号 ${this.switchNumber}…`
                )
                  .fontSize(12)
                  .fontColor(PaseoColors.ACCENT_TEXT)
                  .maxLines(2)
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .borderRadius(PaseoRadius.SM)
              .backgroundColor(PaseoColors.ACCENT_SOFT)
              .border({ width: 1, color: PaseoColors.ACCENT_BORDER })
            }

            // 刷新反馈提示条
            if (this.refreshNoticeKind.length > 0 && this.refreshNoticeMessage.length > 0) {
              Row({ space: 6 }) {
                if (this.refreshNoticeKind === 'refreshing') {
                  LoadingProgress()
                    .width(13)
                    .height(13)
                    .color(PaseoColors.TEXT_MUTED)
                } else if (this.refreshNoticeKind === 'success') {
                  Row()
                    .width(7)
                    .height(7)
                    .borderRadius(4)
                    .backgroundColor(PaseoColors.SUCCESS)
                } else {
                  SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
                    .fontSize(13)
                    .fontColor([PaseoColors.DANGER])
                }
                Text(this.refreshNoticeMessage)
                  .fontSize(12)
                  .fontColor(
                    this.refreshNoticeKind === 'success'
                      ? PaseoColors.SUCCESS_TEXT
                      : (this.refreshNoticeKind === 'error' ? PaseoColors.DANGER_TEXT : PaseoColors.TEXT_MUTED)
                  )
                  .maxLines(2)
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 4, right: 4 })
            }

            // 切换失败错误提示条
            if (this.switchStatus === 'error' && this.switchMessage.length > 0) {
              Column({ space: 6 }) {
                Text(this.switchMessage)
                  .fontSize(12)
                  .fontColor(PaseoColors.DANGER_TEXT)
                  .lineHeight(18)
                  .width('100%')
                if (LOCATION_ERROR_RE.test(this.switchMessage)) {
                  Row({ space: 5 }) {
                    SymbolGlyph($r('sys.symbol.rectangle_on_rectangle'))
                      .fontSize(12)
                      .fontColor([PaseoColors.ACCENT_TEXT])
                    Text('复制 Google 更换地区链接')
                      .fontSize(12)
                      .fontColor(PaseoColors.ACCENT_TEXT)
                  }
                  .padding({ left: 8, right: 10, top: 5, bottom: 5 })
                  .borderRadius(PaseoRadius.SM)
                  .backgroundColor(PaseoColors.ACCENT_SOFT)
                  .onClick(() => {
                    this.copyCountryFormUrl();
                  })
                }
              }
              .width('100%')
              .padding(10)
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.DANGER_BG)
              .border({ width: 1, color: PaseoColors.DANGER_BORDER })
            }
          }
          .width('100%')
        }

        // 内嵌设置卡片
        if (this.showSettingsPanel) {
          ListItem() {
            this.settingsCard()
          }
        }

        // 服务端错误
        if (this.payload !== null && this.payload.error.length > 0) {
          ListItem() {
            Text(this.payload.error)
              .fontSize(12)
              .fontColor(PaseoColors.DANGER_TEXT)
              .lineHeight(18)
              .width('100%')
              .padding(12)
              .borderRadius(PaseoRadius.MD)
              .backgroundColor(PaseoColors.DANGER_BG)
              .border({ width: 1, color: PaseoColors.DANGER_BORDER })
          }
        }

        // 未安装 aswap 提示卡片
        if (this.payload !== null && !this.payload.available) {
          ListItem() {
            Column({ space: 8 }) {
              Text('未找到 aswap')
                .fontSize(PaseoType.BODY)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_PRIMARY)
              Text(
                this.payload.installHint.length > 0
                  ? this.payload.installHint
                  : '在电脑主机安装 antigravity-swap 后即可在 Paseo 内切换账号。'
              )
                .fontSize(12)
                .fontColor(PaseoColors.TEXT_MUTED)
                .lineHeight(18)
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding(16)
            .borderRadius(PaseoRadius.LG)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
          }
        }

        // 账号列表
        if (this.payload !== null && this.payload.available && this.getFilteredAccounts().length === 0) {
          ListItem() {
            Column({ space: 8 }) {
              Text(
                this.searchQuery.trim().length > 0
                  ? '未找到匹配的 Antigravity 账号'
                  : '当前暂无已保存的 Antigravity 账号'
              )
                .fontSize(PaseoType.BODY_SM)
                .fontColor(PaseoColors.TEXT_MUTED)
            }
            .width('100%')
            .padding({ top: 24, bottom: 24 })
            .alignItems(HorizontalAlign.Center)
          }
        } else {
          ForEach(
            this.getFilteredAccounts(),
            (account: AgyAccountItem) => {
              ListItem() {
                this.accountCard(account)
              }
            },
            (account: AgyAccountItem) => account.getRenderKey(
              this.displayMode,
              this.switchStatus === 'running' && this.switchNumber === account.accountNumber,
              this.deletingAccountNumber === account.accountNumber,
              this.confirmingDeleteNumber === account.accountNumber,
              this.loginTargetNumber === account.accountNumber ? this.loginPhase : 'idle',
              this.loginTargetNumber === account.accountNumber ? this.loginMessage : '',
              Math.floor(this.nowMs / 30000)
            )
          )
        }

        // 正在运行的 agy 会话列表
        if (this.payload !== null && this.payload.runningInstances.length > 0) {
          ListItem() {
            Column({ space: 8 }) {
              Text(`正在运行的 agy 会话（${this.payload.runningInstances.length}）`)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_MUTED)
                .width('100%')

              ForEach(
                this.payload.runningInstances.slice(0, 4),
                (inst: AgyRunningInstanceItem) => {
                  Row({ space: 8 }) {
                    Text(`${inst.mode} · ${inst.hasAccountNumber ? `#${inst.accountNumber}` : '未知账号'}`)
                      .fontSize(12)
                      .fontColor(PaseoColors.TEXT_SECONDARY)
                      .maxLines(1)
                    Blank()
                    Text(inst.cwd)
                      .fontSize(11)
                      .fontColor(PaseoColors.TEXT_MUTED)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .constraintSize({ maxWidth: '60%' })
                  }
                  .width('100%')
                },
                (inst: AgyRunningInstanceItem) => `inst_${inst.pid}_${inst.accountNumber}_${inst.cwd}`
              )

              if (this.payload.runningInstances.length > 4) {
                Text(`还有 ${this.payload.runningInstances.length - 4} 个会话…`)
                  .fontSize(11)
                  .fontColor(PaseoColors.TEXT_SUBTLE)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(14)
            .borderRadius(PaseoRadius.LG)
            .backgroundColor(PaseoColors.BG_CARD)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
          }
        }

        // 添加账号入口（折叠 / 展开）
        ListItem() {
          if (this.showAddCard) {
            this.addAccountCard()
          } else {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(13)
                .fontColor([PaseoColors.TEXT_MUTED])
              Text('添加账号')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(PaseoColors.TEXT_MUTED)
            }
            .width('100%')
            .height(40)
            .justifyContent(FlexAlign.Center)
            .borderRadius(PaseoRadius.MD)
            .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
            .border({ width: 1, color: PaseoColors.BORDER_SUBTLE })
            .onClick(() => {
              this.showAddCard = true;
            })
          }
        }

        // 底部摘要提示
        ListItem() {
          Text(
            `${this.displayMode === 'used' ? '显示已使用额度' : '显示剩余额度'} · ${
              this.refreshIntervalMinutes > 0
                ? `${formatAgyRefreshInterval(this.refreshIntervalMinutes)}自动刷新`
                : '自动刷新已关闭'
            } · 走电脑主机 Clash 代理`
          )
            .fontSize(11)
            .fontColor(PaseoColors.TEXT_SUBTLE)
            .textAlign(TextAlign.Center)
            .width('100%')
            .padding({ top: 4, bottom: 8 })
        }
      }
      .width('100%')
      .height('100%')
      .padding({
        left: this.horizontalPadding,
        right: this.horizontalPadding
      })
      .contentEndOffset(this.safeBottom + 20)
      .edgeEffect(EdgeEffect.Spring)
    }
  }
}
