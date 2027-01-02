import { randomUUID } from "node:crypto";
import type { CloudTestResult } from "./cloud-test";
import {
  HubError,
  finishHubRun,
  hubRunLink,
  openHubRun,
  updateHubRun,
  type HubAccess,
  type HubOutcome,
  type HubProgress,
  type HubRunInfo,
} from "./hub";

const HEARTBEAT_MS = 180_000;
const FINISH_BUDGET_MS = 5_000;
const INTERRUPTED_BUDGET_MS = 2_000;
const RETRY_MS = 500;

function outcomeOf(result: CloudTestResult): HubOutcome {
  if (result.status === "ABORTED") {
    return { label: "Stopped", tone: "grey" };
  }
  if (result.status === "TIMEOUT") {
    return { label: "Timed Out", tone: "red" };
  }
  return {
    label: result.ok ? "Passed" : "Failed",
    tone: result.ok ? "green" : "red",
    exit_code: result.error ? null : result.exitCode,
  };
}

export class CloudTestReport {
  private readonly id = randomUUID().replaceAll("-", "");
  private readonly info: HubRunInfo;
  private readonly opening: Promise<boolean>;
  private readonly heartbeat: ReturnType<typeof setInterval>;
  private opened = false;

  constructor(
    private readonly hub: HubAccess,
    info: HubRunInfo,
    private readonly clean: (text: string) => string,
    private readonly say: (line: string) => void
  ) {
    this.info = { ...info, title: clean(info.title), started_at: Date.now() };
    this.opening = this.open();
    this.heartbeat = setInterval(() => void this.update({}), HEARTBEAT_MS);
    this.heartbeat.unref();
  }

  async update(progress: HubProgress): Promise<void> {
    if (await this.opening) {
      await updateHubRun(this.hub, this.id, progress).catch(() => {});
    }
  }

  async finish(result: CloudTestResult, signal?: AbortSignal): Promise<void> {
    clearInterval(this.heartbeat);
    const interrupted = result.status === "ABORTED";
    const timeout = AbortSignal.timeout(interrupted ? INTERRUPTED_BUDGET_MS : FINISH_BUDGET_MS);
    const budget = signal && !interrupted ? AbortSignal.any([timeout, signal]) : timeout;
    const outcome: HubOutcome = {
      ...outcomeOf(result),
      summary: result.error && this.clean(result.error),
      ...(result.output ? { log: this.clean(result.output) } : {}),
      finished_at: Date.now(),
    };
    while (true) {
      try {
        if (!this.opened) {
          await openHubRun(this.hub, this.id, this.info, budget);
          this.opened = true;
        }
        await finishHubRun(this.hub, this.id, outcome, budget);
        return;
      } catch (err) {
        if (budget.aborted || (err instanceof HubError && err.refused)) {
          this.say(`Could not report the result to the hub: ${err instanceof Error ? err.message : String(err)}`);
          return;
        }
      }
      await Bun.sleep(RETRY_MS);
    }
  }

  private async open(): Promise<boolean> {
    try {
      await openHubRun(this.hub, this.id, this.info);
      this.opened = true;
      this.say(`Follow it at ${hubRunLink(this.hub, this.id)}`);
    } catch (err) {
      this.say(`The hub does not answer, going on without it: ${err instanceof Error ? err.message : String(err)}`);
    }
    return this.opened;
  }
}
