import { Database } from "bun:sqlite";
import {
  STATE_PROTOCOL,
  StateStore,
  encodeStatePage,
  type StateHello,
  type StateOp,
  type StatePushReply,
} from "../../hub/state";
import type { HubAccess } from "./hub";

const HELLO_TIMEOUT_MS = 20_000;
const PAGE_TIMEOUT_MS = 60_000;
const PUSH_TIMEOUT_MS = 60_000;
const LOCAL_MACHINE = "local";

export type StateRow = [table: string, key: string, doc: Record<string, unknown>, rev: number, gone: number];

export interface StateRows {
  rev: number;
  next: string | null;
  rows: StateRow[];
}

export interface StatePushInput {
  session: string;
  seq: number;
  ops: StateOp[];
  ids: Record<string, number>;
  adopt?: "begin" | "replace" | "end";
  claim?: boolean;
}

export interface StateHub {
  readonly place: string;
  readonly remote: boolean;
  hello(version: string): Promise<StateHello>;
  snapshot(cursor: string | null): Promise<StateRows>;
  push(input: StatePushInput): Promise<StatePushReply>;
  close(): void;
}

export class StateHubError extends Error {
  constructor(
    message: string,
    readonly status: number | null
  ) {
    super(message);
  }

  get retry(): boolean {
    return this.status === null || this.status === 429 || this.status >= 500;
  }

  get outdated(): boolean {
    return this.status === 404;
  }
}

export class RemoteStateHub implements StateHub {
  readonly remote = true;

  constructor(private hub: HubAccess) {}

  get place(): string {
    return this.hub.url;
  }

  hello(version: string): Promise<StateHello> {
    return this.request("POST", "hello", { machine: this.hub.machine, protocol: STATE_PROTOCOL, version }, HELLO_TIMEOUT_MS) as Promise<StateHello>;
  }

  snapshot(cursor: string | null): Promise<StateRows> {
    return this.request("GET", `snapshot${cursor ? `?cursor=${encodeURIComponent(cursor)}` : ""}`, null, PAGE_TIMEOUT_MS) as Promise<StateRows>;
  }

  push(input: StatePushInput): Promise<StatePushReply> {
    return this.request("POST", "push", { machine: this.hub.machine, ...input }, PUSH_TIMEOUT_MS) as Promise<StatePushReply>;
  }

  close(): void {}

  private async request(method: string, path: string, body: object | null, timeoutMs: number): Promise<unknown> {
    let response: Response;
    let text: string;
    try {
      response = await fetch(`${this.hub.url}/v1/state/${path}`, {
        method,
        headers: { authorization: `Bearer ${this.hub.token}`, ...(body ? { "content-type": "application/json" } : {}) },
        body: body ? JSON.stringify(body) : undefined,
        redirect: "error",
        signal: AbortSignal.timeout(timeoutMs),
      });
      text = await response.text();
    } catch (err) {
      throw new StateHubError(err instanceof Error ? err.message : String(err), null);
    }
    let answer: unknown = null;
    try {
      answer = JSON.parse(text);
    } catch {}
    if (!response.ok || !answer || typeof answer !== "object") {
      const reason = (answer as { error?: unknown } | null)?.error;
      throw new StateHubError(typeof reason === "string" ? reason : `HTTP ${response.status}`, response.status);
    }
    return answer;
  }
}

export class LocalStateHub implements StateHub {
  readonly remote = false;
  private db: Database;
  private store: StateStore;

  constructor(readonly place: string) {
    this.db = new Database(place, { create: true });
    this.db.exec("PRAGMA journal_mode = WAL;");
    this.db.exec("PRAGMA busy_timeout = 5000;");
    this.store = new StateStore(
      {
        exec: (query, ...bindings) => {
          const rows = this.db.query(query).all(...(bindings as never[])) as never[];
          return { toArray: () => rows };
        },
      },
      (run) => this.db.transaction(run).immediate()
    );
    this.store.purge();
  }

  async hello(version: string): Promise<StateHello> {
    return this.store.hello(LOCAL_MACHINE, STATE_PROTOCOL, version);
  }

  async snapshot(cursor: string | null): Promise<StateRows> {
    return JSON.parse(encodeStatePage(this.store.snapshot(cursor))) as StateRows;
  }

  async push(input: StatePushInput): Promise<StatePushReply> {
    return this.store.push(LOCAL_MACHINE, input);
  }

  close(): void {
    this.db.close();
  }
}
