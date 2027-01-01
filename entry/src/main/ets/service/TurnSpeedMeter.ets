/**
 * Token-rate meter aligned with the PC `turn-speed` plugin (client/meter.ts).
 *
 * Every model call is one step:
 *   decodeMs = completedAt - firstTokenAt
 *   tokPerSecDecode = sum(step.outTokens) / (sum(step.decodeMs) / 1000)
 *
 * During live streaming, the pill shows:
 *   liveTokPerSec = windowChars / (windowSpanSec) / adaptiveCharsPerToken
 * over a 2-second sliding window of streamed character growth (assistant + reasoning only,
 * never tool stdout). Tool windows and permission waits never enter decodeMs.
 */

export type MeterTurnPhase = 'idle' | 'running' | 'completed' | 'failed' | 'canceled';
export type MeterCounterMode = 'percall' | 'cumulative';

const LIVE_WINDOW_MS = 2000;
const MIN_LIVE_SPAN_MS = 250;
const DEFAULT_CHARS_PER_TOKEN = 3.5;
const MAX_TEXT_KEYS = 32;

export interface MeterUsageInput {
  inputTokens: number;
  cachedInputTokens: number;
  outputTokens: number;
  contextWindowMaxTokens: number;
  contextWindowUsedTokens: number;
}

export class MeterSummary {
  phase: MeterTurnPhase = 'idle';
  tooling: boolean = false;
  steps: number = 0;
  decodeMs: number = 0;
  decodeTokens: number = 0;
  tokPerSecDecode: number | null = null;
  liveTokPerSec: number | null = null;
  liveAt: number | null = null;
  outTokens: number = 0;
}

class OpenMeterStep {
  startAt: number = 0;
  firstTokenAt: number = 0;
  lastTokenAt: number = 0;
  chars: number = 0;
  messageId: string = '';
}

class MeterStep {
  startAt: number = 0;
  firstTokenAt: number | null = null;
  completedAt: number = 0;
  decodeMs: number | null = null;
  outTokens: number | null = null;
  chars: number = 0;
  awaitingUsage: boolean = false;
  closedByUsage: boolean = false;

  clone(): MeterStep {
    const c = new MeterStep();
    c.startAt = this.startAt;
    c.firstTokenAt = this.firstTokenAt;
    c.completedAt = this.completedAt;
    c.decodeMs = this.decodeMs;
    c.outTokens = this.outTokens;
    c.chars = this.chars;
    c.awaitingUsage = this.awaitingUsage;
    c.closedByUsage = this.closedByUsage;
    return c;
  }
}

class StreamSample {
  at: number = 0;
  chars: number = 0;

  constructor(at: number, chars: number) {
    this.at = at;
    this.chars = chars;
  }
}

interface DeltaParts {
  amount: number;
  next: number;
  restarted: boolean;
}

function computeDelta(value: number, previous: number): DeltaParts {
  if (value >= previous) {
    return { amount: value - previous, next: value, restarted: false } as DeltaParts;
  }
  return { amount: value, next: value, restarted: true } as DeltaParts;
}

export function meterUsageModeForProvider(provider: string): MeterCounterMode {
  if (provider === 'opencode' || provider.startsWith('opencode')) {
    return 'cumulative';
  }
  return 'percall';
}

export function formatTurnSpeedRate(rate: number): string {
  if (rate >= 100) {
    return `${Math.round(rate)}`;
  }
  if (rate >= 10) {
    return rate.toFixed(1);
  }
  return rate.toFixed(2);
}

export class TurnSpeedMeter {
  private phase: MeterTurnPhase = 'idle';
  private provisional: boolean = false;
  private turnId: string = '';
  private startedAt: number | null = null;
  private openStep: OpenMeterStep | null = null;
  private steps: Array<MeterStep> = [];
  private nextStepStartAt: number | null = null;
  private toolStarts: Map<string, number> = new Map<string, number>();
  private waiting: boolean = false;

  private textLens: Map<string, number> = new Map<string, number>();
  private textTails: Map<string, string> = new Map<string, string>();

  private counterMode: MeterCounterMode = 'percall';
  private usageSeen: boolean = false;
  private prevUsageOut: number | null = null;
  private prevUsageIn: number | null = null;
  private prevUsageCached: number | null = null;
  private perCallOut: number | null = null;
  private perCallIn: number | null = null;

  private streamSamples: Array<StreamSample> = [];
  private lastLiveTokPerSec: number | null = null;
  private lastLiveAt: number | null = null;

  public setCounterMode(mode: MeterCounterMode): void {
    this.counterMode = mode;
  }

  public isRunning(): boolean {
    return this.phase === 'running';
  }

  public isActiveForUsage(): boolean {
    return this.phase === 'running' || this.provisional;
  }

  public getTurnId(): string {
    return this.turnId;
  }

  public resetAll(): void {
    this.phase = 'idle';
    this.provisional = false;
    this.turnId = '';
    this.startedAt = null;
    this.openStep = null;
    this.steps = [];
    this.nextStepStartAt = null;
    this.toolStarts.clear();
    this.waiting = false;
    this.textLens.clear();
    this.textTails.clear();
    this.usageSeen = false;
    this.prevUsageOut = null;
    this.prevUsageIn = null;
    this.prevUsageCached = null;
    this.perCallOut = null;
    this.perCallIn = null;
    this.streamSamples = [];
    this.lastLiveTokPerSec = null;
    this.lastLiveAt = null;
  }

  public startTurn(at: number, turnId: string): void {
    // 仅重置本轮步骤状态，保留跨轮累计的 usage 基线与文本长度表（与 turn-speed 一致）
    this.phase = 'running';
    this.provisional = false;
    this.turnId = turnId;
    this.startedAt = at;
    this.openStep = null;
    this.steps = [];
    this.nextStepStartAt = at;
    this.toolStarts.clear();
    this.waiting = false;
    this.streamSamples = [];
    this.lastLiveTokPerSec = null;
    this.lastLiveAt = null;
  }

  public setWaiting(waiting: boolean): void {
    if (this.phase === 'running') {
      this.waiting = waiting;
    } else if (!waiting) {
      this.waiting = false;
    }
  }

  public onText(at: number, key: string, text: string, messageId: string | null): void {
    if (this.phase !== 'running' || text.length === 0) {
      return;
    }
    const prevLen = this.textLens.get(key) ?? 0;
    const prevText = this.textTails.get(key) ?? '';
    let growth: number;
    let nextLen: number;
    if (prevText !== '' && text.startsWith(prevText)) {
      growth = Math.max(0, text.length - prevLen);
      nextLen = text.length;
    } else if (prevText === '') {
      growth = text.length;
      nextLen = text.length;
    } else {
      growth = text.length;
      nextLen = prevLen + text.length;
    }
    if (growth <= 0) {
      return;
    }
    this.textLens.set(key, nextLen);
    this.textTails.set(key, text);
    if (this.textLens.size > MAX_TEXT_KEYS) {
      const keys = Array.from(this.textLens.keys());
      const firstKey = keys.length > 0 ? keys[0] : '';
      if (firstKey !== '') {
        this.textLens.delete(firstKey);
        this.textTails.delete(firstKey);
      }
    }

    const streams: Array<StreamSample> = [];
    for (let i = 0; i < this.streamSamples.length; i++) {
      if (at - this.streamSamples[i].at <= LIVE_WINDOW_MS) {
        streams.push(this.streamSamples[i]);
      }
    }
    streams.push(new StreamSample(at, growth));
    let liveChars = 0;
    for (let i = 0; i < streams.length; i++) {
      liveChars += streams[i].chars;
    }
    const liveSpan = Math.max(MIN_LIVE_SPAN_MS, at - streams[0].at);
    const liveRate = liveChars / (liveSpan / 1000) / this.liveCharsPerToken();
    this.streamSamples = streams;
    this.lastLiveTokPerSec = liveRate;
    this.lastLiveAt = at;

    const tag = messageId ?? '';
    const open = this.openStep;
    if (open !== null && tag !== '' && open.messageId !== '' && tag !== open.messageId) {
      this.closeOpenStep(open.lastTokenAt, true, false);
    }
    const current = this.openStep;
    if (current === null) {
      const baseStart = this.nextStepStartAt ?? this.startedAt ?? at;
      const nextOpen = new OpenMeterStep();
      nextOpen.startAt = Math.min(baseStart, at);
      nextOpen.firstTokenAt = at;
      nextOpen.lastTokenAt = at;
      nextOpen.chars = growth;
      nextOpen.messageId = tag;
      this.openStep = nextOpen;
      this.nextStepStartAt = null;
      return;
    }
    current.messageId = current.messageId !== '' ? current.messageId : tag;
    current.lastTokenAt = Math.max(current.lastTokenAt, at);
    current.chars += growth;
  }

  public onToolStarted(at: number, callId: string): void {
    if (this.phase !== 'running' || callId.length === 0 || this.toolStarts.has(callId)) {
      return;
    }
    this.toolStarts.set(callId, at);
    if (this.openStep !== null) {
      this.closeOpenStep(at, true, false);
      return;
    }
    let awaiting = false;
    for (let i = 0; i < this.steps.length; i++) {
      if (this.steps[i].awaitingUsage) {
        awaiting = true;
        break;
      }
    }
    const last = this.steps.length > 0 ? this.steps[this.steps.length - 1] : null;
    if (awaiting) {
      return;
    }
    if (last !== null && last.closedByUsage) {
      return;
    }
    if (last === null) {
      const step = new MeterStep();
      step.startAt = this.nextStepStartAt ?? this.startedAt ?? at;
      step.firstTokenAt = null;
      step.completedAt = at;
      step.decodeMs = null;
      step.outTokens = null;
      step.chars = 0;
      step.awaitingUsage = true;
      step.closedByUsage = false;
      this.steps.push(step);
      this.nextStepStartAt = Math.max(this.nextStepStartAt ?? at, at);
    } else {
      this.nextStepStartAt = Math.max(this.nextStepStartAt ?? at, at);
    }
  }

  public onToolEnded(at: number, callId: string): void {
    if (!this.toolStarts.has(callId)) {
      return;
    }
    this.toolStarts.delete(callId);
    this.nextStepStartAt = Math.max(this.nextStepStartAt ?? at, at);
  }

  public onUsage(at: number, u: MeterUsageInput, duringTurn: boolean = true): void {
    const inp = u.inputTokens;
    const cached = u.cachedInputTokens;
    const out = u.outputTokens;

    const promptClaimed = inp + cached;
    if (this.counterMode === 'percall' && u.contextWindowUsedTokens > 0 &&
      promptClaimed > u.contextWindowUsedTokens * 1.2) {
      this.counterMode = 'cumulative';
    }
    const perCall = this.counterMode === 'percall';
    const outDelta = computeDelta(out, this.prevUsageOut ?? 0);
    const inDelta = computeDelta(inp, this.prevUsageIn ?? 0);
    const cachedDelta = computeDelta(cached, this.prevUsageCached ?? 0);

    const duplicate = perCall && this.usageSeen && this.perCallOut !== null &&
      out === this.perCallOut &&
      inp === (this.perCallIn ?? inp) &&
      cached === this.prevUsageCached;
    let hasObservedWork = this.openStep !== null;
    if (!hasObservedWork) {
      for (let i = 0; i < this.steps.length; i++) {
        if (this.steps[i].awaitingUsage) {
          hasObservedWork = true;
          break;
        }
      }
    }
    const firstCreditable = perCall && !this.usageSeen && duringTurn &&
      this.phase === 'running' && hasObservedWork;
    const newCall = perCall && !duplicate && (this.usageSeen || firstCreditable);
    const effectOut = perCall ? (newCall ? out : 0) : outDelta.amount;
    const effectIn = perCall ? (newCall ? inp : 0) : inDelta.amount;
    const effectCached = perCall ? (newCall ? cached : 0) : cachedDelta.amount;

    if (perCall) {
      this.prevUsageOut = out;
      this.prevUsageIn = inp;
      this.prevUsageCached = cachedDelta.next;
      this.perCallOut = out;
      this.perCallIn = inp;
    } else {
      this.prevUsageOut = outDelta.next;
      this.prevUsageIn = inDelta.next;
      this.prevUsageCached = cachedDelta.next;
    }

    if (!this.usageSeen && !firstCreditable) {
      for (let i = 0; i < this.steps.length; i++) {
        if (this.steps[i].awaitingUsage) {
          const c = this.steps[i].clone();
          c.awaitingUsage = false;
          this.steps[i] = c;
        }
      }
      this.usageSeen = true;
      return;
    }
    if (!duringTurn && this.phase !== 'running') {
      return;
    }
    if (duplicate || effectOut <= 0) {
      return;
    }

    this.closeOpenStep(at, true, true);
    const targetIdx: Array<number> = [];
    for (let i = 0; i < this.steps.length; i++) {
      if (this.steps[i].awaitingUsage) {
        targetIdx.push(i);
      }
    }
    if (targetIdx.length === 0) {
      const step = new MeterStep();
      step.startAt = Math.min(this.nextStepStartAt ?? this.startedAt ?? at, at);
      step.completedAt = at;
      step.firstTokenAt = null;
      step.decodeMs = null;
      step.outTokens = effectOut;
      step.chars = 0;
      step.awaitingUsage = false;
      step.closedByUsage = true;
      this.steps.push(step);
      this.usageSeen = true;
      this.nextStepStartAt = Math.max(this.nextStepStartAt ?? at, at);
      return;
    }

    let totalChars = 0;
    for (let i = 0; i < targetIdx.length; i++) {
      totalChars += this.steps[targetIdx[i]].chars;
    }
    let assigned = 0;
    const nextSteps = this.steps.map((s: MeterStep) => s.clone());
    for (let pos = 0; pos < targetIdx.length; pos++) {
      const index = targetIdx[pos];
      const step = nextSteps[index];
      const isLast = pos === targetIdx.length - 1;
      let share: number;
      if (isLast) {
        share = effectOut - assigned;
      } else if (targetIdx.length === 1) {
        share = effectOut;
      } else if (totalChars > 0) {
        share = Math.round(effectOut * (step.chars / totalChars));
      } else {
        share = Math.round(effectOut / targetIdx.length);
      }
      if (!isLast) {
        assigned += share;
      }
      step.outTokens = Math.max(0, share);
      step.awaitingUsage = false;
      step.closedByUsage = true;
    }
    this.steps = nextSteps;
    this.usageSeen = true;
    this.nextStepStartAt = Math.max(this.nextStepStartAt ?? at, at);
  }

  public endTurn(at: number, kind: MeterTurnPhase, usage: MeterUsageInput | null, provisional: boolean = false): void {
    // 与 meter.ts 一致：provisional 只是临时结束，后续真正的非 provisional turn_ended 仍能进来结算 usage
    if (this.phase !== 'running' && !this.provisional) {
      return;
    }
    if (usage !== null) {
      this.onUsage(at, usage, true);
    }
    this.toolStarts.clear();
    if (provisional) {
      this.closeOpenStep(at, true, false);
      this.phase = 'completed';
      this.provisional = true;
      return;
    }
    if (kind === 'completed') {
      this.closeOpenStep(at, false, false);
      const nextSteps: Array<MeterStep> = [];
      for (let i = 0; i < this.steps.length; i++) {
        const c = this.steps[i].clone();
        if (c.awaitingUsage) {
          c.awaitingUsage = false;
        }
        nextSteps.push(c);
      }
      this.steps = nextSteps;
      this.phase = 'completed';
      this.provisional = false;
      return;
    }
    // failed / canceled: 剔除未结算的 step，与 turn-speed 一致
    this.openStep = null;
    const kept: Array<MeterStep> = [];
    for (let i = 0; i < this.steps.length; i++) {
      if (!this.steps[i].awaitingUsage) {
        kept.push(this.steps[i].clone());
      }
    }
    this.steps = kept;
    this.phase = kind === 'failed' ? 'failed' : 'canceled';
    this.provisional = false;
  }

  public getSummary(): MeterSummary {
    const out = new MeterSummary();
    let decodeMs = 0;
    let decodeTokens = 0;
    let outTokens = 0;
    for (let i = 0; i < this.steps.length; i++) {
      const step = this.steps[i];
      if (step.decodeMs !== null && step.outTokens !== null) {
        decodeMs += step.decodeMs;
        decodeTokens += step.outTokens;
      }
      if (step.outTokens !== null) {
        outTokens += step.outTokens;
      }
    }
    out.phase = this.phase;
    out.tooling = this.toolStarts.size > 0;
    out.steps = this.steps.length;
    out.decodeMs = decodeMs;
    out.decodeTokens = decodeTokens;
    out.tokPerSecDecode = decodeMs > 0 && decodeTokens > 0 ? decodeTokens / (decodeMs / 1000) : null;
    out.liveTokPerSec = this.phase === 'running' ? this.lastLiveTokPerSec : null;
    out.liveAt = this.lastLiveAt;
    out.outTokens = outTokens;
    return out;
  }

  private closeOpenStep(at: number, awaitingUsage: boolean, closedByUsage: boolean): void {
    const open = this.openStep;
    if (open === null) {
      return;
    }
    this.openStep = null;
    if (open.chars <= 0) {
      return;
    }
    const completedAt = Math.max(at, open.lastTokenAt);
    const step = new MeterStep();
    step.startAt = open.startAt;
    step.firstTokenAt = open.firstTokenAt;
    step.completedAt = completedAt;
    step.decodeMs = Math.max(0, completedAt - open.firstTokenAt);
    step.outTokens = null;
    step.chars = open.chars;
    step.awaitingUsage = awaitingUsage;
    step.closedByUsage = closedByUsage;
    this.steps.push(step);
    this.nextStepStartAt = Math.max(this.nextStepStartAt ?? completedAt, completedAt);
  }

  private liveCharsPerToken(): number {
    let chars = 0;
    let tokens = 0;
    for (let i = 0; i < this.steps.length; i++) {
      const step = this.steps[i];
      if (step.outTokens !== null && step.outTokens > 0 && step.chars > 0 && !step.awaitingUsage) {
        chars += step.chars;
        tokens += step.outTokens;
      }
    }
    if (chars <= 0 || tokens <= 0) {
      return DEFAULT_CHARS_PER_TOKEN;
    }
    return Math.min(10, Math.max(1.5, chars / tokens));
  }
}
