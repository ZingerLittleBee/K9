import { DurableObject } from "cloudflare:workers";
import page from "./page.html";
import { STATE_PROTOCOL, StateStore, encodeStatePage, isStateMachine, statePush } from "./state";

interface Env {
  HUB: DurableObjectNamespace<Hub>;
  FILES: R2Bucket;
  HUB_OWNER_TOKEN: string;
  RETENTION_DAYS: string;
  MAX_STORED_GB: string;
}

type Access = { role: "owner" | "view" } | { role: "machine"; machine: string };
type Reply = { status: number; body: Record<string, unknown> };
type RunInfo = Record<(typeof INFO_FIELDS)[number], string | null>;
type Progress = { percent: number | null; step: string | null; log: string | null };
type Outcome = { label: string; tone: string; exit_code: number | null; summary: string | null };
type FileRow = { name: string; size: number; sha256: string };

type RunRow = {
  id: string;
  machine: string;
  info: string;
  created_at: number;
  updated_at: number;
  finished_at: number | null;
  percent: number | null;
  step: string | null;
  outcome: string | null;
  log: string;
  writes: number;
};

const DAY = 86_400_000;
const MAX_JSON = 250_000;
const MAX_LOG = 32_000;
const MAX_WRITES = 2_000;
const MAX_FILE = 5_000_000;
const MAX_FILES = 60;
const MAX_RUN_BYTES = 60_000_000;
const MAX_RUNS_PER_DAY = 300;
const MAX_WRITES_PER_DAY = 10_000;
const MAX_STATE_BODY = 12_000_000;
const TRASH_BATCH = 1_000;
const INFO_FIELDS = ["title", "repo", "task", "kind", "branch", "commit"] as const;
const TONES = ["green", "red", "grey"];
const RUN_ID = /^[a-z0-9]{8,40}$/;
const MACHINE = /^[a-z0-9][a-z0-9-]{0,39}$/;
const FILE_NAME = /^[A-Za-z0-9][A-Za-z0-9._-]{0,119}$/;
const RUN_COLUMNS = "id, machine, info, created_at, updated_at, finished_at, percent, step, outcome, log, writes";
const TYPES: Record<string, string> = {
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  gif: "image/gif",
  webp: "image/webp",
  txt: "text/plain; charset=utf-8",
  log: "text/plain; charset=utf-8",
  md: "text/plain; charset=utf-8",
  csv: "text/plain; charset=utf-8",
  json: "text/plain; charset=utf-8",
  xml: "text/plain; charset=utf-8",
};

const encoder = new TextEncoder();
const hex = (bytes: ArrayBuffer) => [...new Uint8Array(bytes)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
const reply = (status: number, body: Record<string, unknown> = { ok: true }): Reply => ({ status, body });
const refuse = (status: number, error: string) => reply(status, { error });
const respond = ({ status, body }: Reply) => Response.json(body, { status, headers: { "cache-control": "no-store" } });
const fileKey = (run: string, name: string, sha256: string) => `${run}/${name}/${sha256}`;
const today = () => Math.floor(Date.now() / DAY);
const clip = (value: unknown, limit: number) => (typeof value === "string" && value.trim() ? value.trim().slice(0, limit) : null);

async function signature(secret: string, text: string) {
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", key, encoder.encode(text))).slice(0, 32);
}

async function equal(left: string, right: string) {
  const [a, b] = await Promise.all([left, right].map((text) => crypto.subtle.digest("SHA-256", encoder.encode(text))));
  return crypto.subtle.timingSafeEqual(a, b);
}

async function accessOf(token: string, secret: string): Promise<Access | null> {
  const [kind, ...parts] = token.split(".");
  if (kind === "v" && parts.length === 1) {
    return (await equal(parts[0], await signature(secret, "view"))) ? { role: "view" } : null;
  }
  if (kind === "m" && parts.length === 2) {
    const [machine, signed] = parts;
    return (await equal(signed, await signature(secret, `machine:${machine}`))) ? { role: "machine", machine } : null;
  }
  return (await equal(token, secret)) ? { role: "owner" } : null;
}

function segments(path: string) {
  try {
    return path.split("/").slice(1).map(decodeURIComponent);
  } catch {
    return [];
  }
}

async function readBody(request: Request, limit: number) {
  const length = Number(request.headers.get("content-length") ?? Number.NaN);
  if (!(length <= limit)) {
    return null;
  }
  const body = await request.arrayBuffer();
  return body.byteLength <= limit ? body : null;
}

async function readJson(request: Request) {
  const body = await readBody(request, MAX_JSON);
  try {
    const parsed: unknown = JSON.parse(new TextDecoder().decode(body ?? new ArrayBuffer(0)));
    return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? (parsed as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

export class Hub extends DurableObject<Env> {
  private sql = this.ctx.storage.sql;
  private state = new StateStore(this.sql, (run) => this.ctx.storage.transactionSync(run));
  private purges = false;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS runs (
        n INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, machine TEXT NOT NULL, info TEXT NOT NULL,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, finished_at INTEGER,
        percent REAL, step TEXT, outcome TEXT, log TEXT NOT NULL DEFAULT '', writes INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE IF NOT EXISTS files (
        run TEXT NOT NULL, name TEXT NOT NULL, size INTEGER NOT NULL, sha256 TEXT NOT NULL, stored INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (run, name)
      ) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS daily (
        machine TEXT NOT NULL, day INTEGER NOT NULL, runs INTEGER NOT NULL DEFAULT 0, writes INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (machine, day)
      ) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS trash (key TEXT PRIMARY KEY) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS usage (id INTEGER PRIMARY KEY CHECK (id = 1), bytes INTEGER NOT NULL);
      INSERT OR IGNORE INTO usage (id, bytes) VALUES (1, 0);
    `);
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  async create(id: string, machine: string, info: RunInfo, startedAt: number): Promise<Reply> {
    const now = Date.now();
    const known = this.row(id);
    if (known) {
      return known.machine === machine ? reply(200) : refuse(409, "this run belongs to another machine");
    }
    if (this.spent(machine).runs >= MAX_RUNS_PER_DAY) {
      return refuse(429, "this machine has used up its runs for today");
    }
    this.sql.exec("INSERT INTO daily (machine, day, runs) VALUES (?, ?, 1) ON CONFLICT DO UPDATE SET runs = runs + 1", machine, today());
    this.sql.exec("INSERT INTO runs (id, machine, info, created_at, updated_at) VALUES (?, ?, ?, ?, ?)", id, machine, JSON.stringify(info), Math.min(startedAt, now), now);
    this.broadcast(id);
    if ((await this.ctx.storage.getAlarm()) === null) {
      await this.ctx.storage.setAlarm(now + DAY);
    }
    return reply(201);
  }

  progress(id: string, writer: string | null, { percent, step, log }: Progress): Reply {
    const run = this.row(id);
    const refused = this.refused(run, writer);
    if (refused) {
      return refused;
    }
    if (run.finished_at !== null) {
      return refuse(410, "this run is over");
    }
    if (run.writes >= MAX_WRITES || this.spent(run.machine).writes >= MAX_WRITES_PER_DAY) {
      return refuse(429, "this run has used up its updates");
    }
    this.countWrite(run.machine);
    this.sql.exec(
      "UPDATE runs SET percent = coalesce(?, percent), step = coalesce(?, step), log = coalesce(?, log), writes = writes + 1, updated_at = ? WHERE id = ?",
      percent, step, log, Date.now(), id,
    );
    this.broadcast(id);
    return reply(200);
  }

  reserve(id: string, writer: string | null, name: string, size: number, sha256: string): Reply {
    const run = this.row(id);
    const refused = this.refused(run, writer);
    if (refused) {
      return refused;
    }
    const known = this.sql.exec<{ size: number; sha256: string; stored: number }>("SELECT size, sha256, stored FROM files WHERE run = ? AND name = ?", id, name).toArray()[0];
    if (known?.stored) {
      return known.sha256 === sha256 ? reply(200, { stored: true }) : refuse(409, "a stored file cannot be replaced");
    }
    const used = this.sql.exec<{ count: number; bytes: number }>("SELECT count(*) AS count, coalesce(sum(size), 0) AS bytes FROM files WHERE run = ? AND name <> ?", id, name).one();
    if (used.count >= MAX_FILES || used.bytes + size > MAX_RUN_BYTES) {
      return refuse(429, "this run has used up its file space");
    }
    if (this.spent(run.machine).writes >= MAX_WRITES_PER_DAY) {
      return refuse(429, "this machine has used up its updates for today");
    }
    const added = size - (known?.size ?? 0);
    const total = this.sql.exec<{ bytes: number }>("SELECT bytes FROM usage").one().bytes;
    if (total + added > Math.max(0, Number(this.env.MAX_STORED_GB) || 5) * 1e9) {
      return refuse(429, "the hub has used up its file space");
    }
    this.sql.exec("INSERT OR REPLACE INTO files (run, name, size, sha256) VALUES (?, ?, ?, ?)", id, name, size, sha256);
    this.sql.exec("UPDATE usage SET bytes = bytes + ?", added);
    this.countWrite(run.machine);
    return reply(200, { stored: false });
  }

  confirm(id: string, name: string, sha256: string): Reply {
    const stored = this.sql.exec("UPDATE files SET stored = 1 WHERE run = ? AND name = ? AND sha256 = ? RETURNING name", id, name, sha256).toArray();
    if (!stored.length) {
      return refuse(409, "the run was deleted or got another file with this name");
    }
    this.sql.exec("UPDATE runs SET updated_at = ? WHERE id = ?", Date.now(), id);
    this.broadcast(id);
    return reply(200);
  }

  finish(id: string, writer: string | null, outcome: Outcome, log: string | null, finishedAt: number | null): Reply {
    const run = this.row(id);
    const refused = this.refused(run, writer);
    if (refused) {
      return refused;
    }
    const text = JSON.stringify(outcome);
    if (run.finished_at !== null) {
      return run.outcome === text ? reply(200) : refuse(409, "this run already has another result");
    }
    const now = Date.now();
    const at = finishedAt === null ? now : Math.min(now, Math.max(run.created_at, finishedAt));
    this.sql.exec("UPDATE runs SET finished_at = ?, updated_at = ?, outcome = ?, log = coalesce(?, log) WHERE id = ?", at, now, text, log, id);
    this.broadcast(id);
    return reply(200);
  }

  list(limit: number): Reply {
    const rows = this.sql.exec<RunRow>(`SELECT ${RUN_COLUMNS} FROM runs ORDER BY n DESC LIMIT ?`, limit).toArray();
    return reply(200, { runs: rows.map((row) => this.view(row, false)) });
  }

  detail(id: string): Reply {
    const run = this.row(id);
    return run ? reply(200, { run: this.view(run, true) }) : refuse(404, "no such run");
  }

  fileHash(id: string, name: string) {
    return this.sql.exec<{ sha256: string }>("SELECT sha256 FROM files WHERE run = ? AND name = ? AND stored = 1", id, name).toArray()[0]?.sha256 ?? null;
  }

  async remove(id: string): Promise<Reply> {
    if (!this.row(id)) {
      return refuse(404, "no such run");
    }
    this.erase(id);
    this.send({ removed: id });
    await this.emptyTrash();
    return reply(200);
  }

  async fetch(request: Request) {
    const url = new URL(request.url);
    const [, kind, action] = segments(url.pathname);
    if (kind === "state") {
      return this.stateRequest(request, action, url);
    }
    const { 0: client, 1: server } = new WebSocketPair();
    this.ctx.acceptWebSocket(server);
    return new Response(null, { status: 101, webSocket: client, headers: { "sec-websocket-protocol": "k9-hub" } });
  }

  webSocketClose(socket: WebSocket) {
    socket.close();
  }

  private async stateRequest(request: Request, action: string, url: URL) {
    const json = (body: string) => new Response(body, { headers: { "content-type": "application/json", "cache-control": "no-store" } });
    if (request.method === "GET" && action === "snapshot") {
      return json(encodeStatePage(this.state.snapshot(url.searchParams.get("cursor"))));
    }
    if (request.method === "GET" && action === "changes") {
      return json(encodeStatePage(this.state.changes(url.searchParams.get("after") ?? "0")));
    }
    if (request.method !== "POST" || (action !== "hello" && action !== "push")) {
      return respond(refuse(404, "not found"));
    }
    if (!(Number(request.headers.get("content-length") ?? Number.NaN) <= MAX_STATE_BODY)) {
      return respond(refuse(413, "a state request has at most 12 MB and needs a content-length"));
    }
    const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
    if (!body || !isStateMachine(body.machine)) {
      return respond(refuse(400, "a state request names its machine"));
    }
    if (action === "hello") {
      return respond(reply(200, { ...this.state.hello(body.machine, Number(body.protocol) || 0, clip(body.version, 40) ?? "") }));
    }
    const push = statePush(body);
    if (!push) {
      return respond(refuse(400, "a push is a numbered list of row changes"));
    }
    const pushed = this.state.push(body.machine, push);
    if (!this.purges) {
      this.purges = true;
      if ((await this.ctx.storage.getAlarm()) === null) {
        await this.ctx.storage.setAlarm(Date.now() + DAY);
      }
    }
    return respond(reply(200, { ...pushed }));
  }

  async alarm() {
    const before = Date.now() - Math.max(1, Number(this.env.RETENTION_DAYS) || 14) * DAY;
    for (const { id } of this.sql.exec<{ id: string }>("SELECT id FROM runs WHERE created_at < ?", before).toArray()) {
      this.erase(id);
    }
    this.sql.exec("DELETE FROM daily WHERE day < ?", today());
    this.state.purge();
    await this.emptyTrash();
    if (["runs", "trash", "state_rows"].some((table) => this.sql.exec(`SELECT 1 FROM ${table} LIMIT 1`).toArray().length)) {
      await this.ctx.storage.setAlarm(Date.now() + DAY);
    }
  }

  private erase(id: string) {
    const files = this.sql.exec<FileRow>("DELETE FROM files WHERE run = ? RETURNING name, size, sha256", id).toArray();
    for (const { name, sha256 } of files) {
      this.sql.exec("INSERT OR IGNORE INTO trash (key) VALUES (?)", fileKey(id, name, sha256));
    }
    this.sql.exec("DELETE FROM runs WHERE id = ?", id);
    this.sql.exec("UPDATE usage SET bytes = max(0, bytes - ?)", files.reduce((sum, { size }) => sum + size, 0));
  }

  private async emptyTrash() {
    while (true) {
      const keys = this.sql.exec<{ key: string }>("SELECT key FROM trash LIMIT ?", TRASH_BATCH).toArray().map(({ key }) => key);
      if (!keys.length) {
        return;
      }
      try {
        await this.env.FILES.delete(keys);
      } catch (error) {
        console.error("Could not delete files, trying again with the next clean-up", error);
        return;
      }
      for (const key of keys) {
        this.sql.exec("DELETE FROM trash WHERE key = ?", key);
      }
    }
  }

  private row(id: string): RunRow {
    return this.sql.exec<RunRow>(`SELECT ${RUN_COLUMNS} FROM runs WHERE id = ?`, id).toArray()[0];
  }

  private spent(machine: string) {
    return this.sql.exec<{ runs: number; writes: number }>("SELECT runs, writes FROM daily WHERE machine = ? AND day = ?", machine, today()).toArray()[0] ?? { runs: 0, writes: 0 };
  }

  private countWrite(machine: string) {
    this.sql.exec("INSERT INTO daily (machine, day, writes) VALUES (?, ?, 1) ON CONFLICT DO UPDATE SET writes = writes + 1", machine, today());
  }

  private refused(run: RunRow | undefined, writer: string | null) {
    if (!run) {
      return refuse(404, "no such run");
    }
    return writer !== null && run.machine !== writer ? refuse(403, "this run belongs to another machine") : null;
  }

  private view({ info, outcome, log, writes: _, ...row }: RunRow, full: boolean) {
    const files = this.sql.exec<FileRow>("SELECT name, size, sha256 FROM files WHERE run = ? AND stored = 1 ORDER BY name", row.id).toArray();
    return { ...row, ...(JSON.parse(info) as RunInfo), outcome: outcome && (JSON.parse(outcome) as Outcome), ...(full ? { log } : {}), files };
  }

  private broadcast(id: string) {
    const sockets = this.ctx.getWebSockets();
    const row = sockets.length ? this.row(id) : undefined;
    if (row) {
      this.send({ run: this.view(row, true) });
    }
  }

  private send(message: Record<string, unknown>) {
    const text = JSON.stringify(message);
    for (const socket of this.ctx.getWebSockets()) {
      try {
        socket.send(text);
      } catch {
        socket.close();
      }
    }
  }
}

type HubStub = DurableObjectStub<Hub>;

const logOf = (body: Record<string, unknown>) => (typeof body.log === "string" ? body.log.replaceAll("\0", "").slice(-MAX_LOG) : null);

async function createRun(request: Request, hub: HubStub, writer: string | null) {
  const body = await readJson(request);
  const { id, machine } = body ?? {};
  if (typeof id !== "string" || !RUN_ID.test(id) || typeof machine !== "string" || !MACHINE.test(machine)) {
    return refuse(400, "a run needs an id and a machine");
  }
  if (writer !== null && writer !== machine) {
    return refuse(403, "this token is for another machine");
  }
  const info = Object.fromEntries(INFO_FIELDS.map((field) => [field, clip(body?.[field], 400)])) as RunInfo;
  const startedAt = Number(body?.started_at);
  return hub.create(id, machine, info, startedAt > Date.now() - 7 * DAY ? startedAt : Date.now());
}

async function putProgress(request: Request, hub: HubStub, run: string, writer: string | null) {
  const body = await readJson(request);
  if (!body) {
    return refuse(400, "progress is a JSON object of at most 250 KB");
  }
  const percent = typeof body.percent === "number" && Number.isFinite(body.percent) ? Math.min(100, Math.max(0, Math.round(body.percent))) : null;
  return hub.progress(run, writer, { percent, step: clip(body.step, 400), log: logOf(body) });
}

async function putFile(request: Request, env: Env, hub: HubStub, run: string, name: string, writer: string | null) {
  if (!FILE_NAME.test(name)) {
    return refuse(400, "file names use letters, digits, dots, dashes and underscores");
  }
  const body = await readBody(request, MAX_FILE);
  if (!body) {
    return refuse(413, "a file has at most 5 MB and needs a content-length");
  }
  const sha256 = hex(await crypto.subtle.digest("SHA-256", body));
  const reserved = await hub.reserve(run, writer, name, body.byteLength, sha256);
  if (reserved.status !== 200 || reserved.body.stored) {
    return reserved;
  }
  const key = fileKey(run, name, sha256);
  await env.FILES.put(key, body);
  const confirmed = await hub.confirm(run, name, sha256);
  if (confirmed.status !== 200) {
    await env.FILES.delete(key);
  }
  return confirmed;
}

async function finishRun(request: Request, hub: HubStub, run: string, writer: string | null) {
  const body = await readJson(request);
  const label = clip(body?.label, 60);
  const exitCode = body?.exit_code ?? null;
  if (!label || !TONES.includes(body?.tone as string) || (exitCode !== null && !Number.isSafeInteger(exitCode))) {
    return refuse(400, "a result needs a label, a tone and, if there is one, a whole exit_code");
  }
  const finishedAt = typeof body!.finished_at === "number" && Number.isFinite(body!.finished_at) ? Math.round(body!.finished_at) : null;
  const outcome = { label, tone: body!.tone as string, exit_code: exitCode as number | null, summary: clip(body!.summary, 8_000) };
  return hub.finish(run, writer, outcome, logOf(body!), finishedAt);
}

async function getFile(env: Env, hub: HubStub, run: string, name: string) {
  const sha256 = await hub.fileHash(run, name);
  const object = sha256 ? await env.FILES.get(fileKey(run, name, sha256)) : null;
  if (!object) {
    return respond(refuse(404, "no such file"));
  }
  return new Response(object.body, {
    headers: {
      "content-type": TYPES[name.split(".").pop()!.toLowerCase()] ?? "application/octet-stream",
      "content-length": String(object.size),
      "cache-control": "private, no-store",
      "x-content-type-options": "nosniff",
      "content-security-policy": "sandbox; default-src 'none'",
    },
  });
}

function pageResponse() {
  const nonce = crypto.randomUUID();
  return new Response(page.replaceAll("__NONCE__", nonce), {
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "referrer-policy": "no-referrer",
      "x-content-type-options": "nosniff",
      "content-security-policy": `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; img-src blob:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
    },
  });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.protocol === "http:" && url.hostname !== "127.0.0.1" && url.hostname !== "localhost") {
      return respond(refuse(403, "use https"));
    }
    if (url.pathname === "/" && request.method === "GET") {
      return pageResponse();
    }
    const [version, kind, run, part, name, ...rest] = segments(url.pathname);
    if (version !== "v1" || rest.length || (kind !== "state" && run !== undefined && !RUN_ID.test(run))) {
      return respond(refuse(404, "not found"));
    }
    if (!env.HUB_OWNER_TOKEN || env.HUB_OWNER_TOKEN.length < 32) {
      return respond(refuse(503, "HUB_OWNER_TOKEN is missing or shorter than 32 characters"));
    }
    const protocols = request.headers.get("sec-websocket-protocol")?.split(",").map((text) => text.trim());
    const token = request.headers.get("authorization")?.match(/^Bearer (\S+)$/)?.[1] ?? (protocols?.[0] === "k9-hub" ? protocols[1] : undefined);
    const access = token ? await accessOf(token, env.HUB_OWNER_TOKEN) : null;
    if (!access) {
      return respond(refuse(401, "this token is not valid here"));
    }
    const writer = access.role === "machine" ? access.machine : null;
    const reads = access.role !== "machine";
    const writes = access.role !== "view";
    const hub = env.HUB.getByName("hub");
    const route = [request.method, kind, run && ":id", part, name && ":name"].filter(Boolean).join(" ");

    if (route === "GET hub") return respond(reply(200, { name: "k9-hub", version: 1, state: STATE_PROTOCOL, ...access }));
    if (kind === "state") return access.role === "owner" && !part ? hub.fetch(request) : respond(refuse(403, "this token cannot do that"));
    if (route === "POST runs" && writes) return respond(await createRun(request, hub, writer));
    if (route === "PUT runs :id progress" && writes) return respond(await putProgress(request, hub, run, writer));
    if (route === "PUT runs :id files :name" && writes) return respond(await putFile(request, env, hub, run, name, writer));
    if (route === "POST runs :id finish" && writes) return respond(await finishRun(request, hub, run, writer));
    if (route === "DELETE runs :id" && access.role === "owner") return respond(await hub.remove(run));
    if (route === "GET runs" && reads) return respond(await hub.list(Math.min(Math.max(Math.trunc(Number(url.searchParams.get("limit"))) || 50, 1), 200)));
    if (route === "GET runs :id" && reads) return respond(await hub.detail(run));
    if (route === "GET runs :id files :name" && reads) return getFile(env, hub, run, name);
    if (route === "GET stream" && reads && request.headers.get("upgrade")?.toLowerCase() === "websocket") return hub.fetch(request);
    return respond(refuse(403, "this token cannot do that"));
  },
} satisfies ExportedHandler<Env>;
