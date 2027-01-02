import type { Database, Statement } from "bun:sqlite";
import { randomBytes } from "node:crypto";
import type { StateOp, StatePushReply } from "../../hub/state";
import type { StateHub, StatePushInput } from "./state-hub";

const PUMP_MS = 250;
const LOW_HOLD_MS = 15_000;
const BATCH_BYTES = 1_500_000;
const RETRY_MIN_MS = 1_000;
const RETRY_MAX_MS = 10_000;
const FENCED = "another K9 server keeps these tasks now";
const ROW = "*";
const GONE = "-";
const VOLATILE: Record<string, string[]> = { tasks: ["github_synced_at", "live_activity"] };
const LOW_COLUMNS: Record<string, string[]> = {
  tasks: ["progress_percent", "progress_step", "last_activity_at", "screenshot_count", "summary"],
};
const LOW_ROWS: Record<string, string> = { meta: "NEW.key = 'last_tick_at'" };
const RIDERS: Record<string, string[]> = { tasks: ["updated_at"] };

interface Column {
  name: string;
  type: string;
  pk: number;
}

interface Table {
  name: string;
  columns: string[];
  stored: string[];
  keys: Column[];
  read: Statement;
}

interface Marker {
  tbl: string;
  pk: string;
  col: string;
  low: number;
}

interface Change {
  op: StateOp;
  markers: Marker[];
  bytes: number;
}

export interface StateSyncStatus {
  place: string;
  remote: boolean;
  rev: number;
  waiting: number;
  pushes: number;
  changes: number;
  last_push_at: string | null;
  last_error: string | null;
}

const quote = (name: string) => `"${name.replaceAll('"', '""')}"`;
const rowKey = (table: string, key: string) => `${table}\n${key}`;

function keyExpr(table: Table, prefix: string): string {
  const parts = table.keys.map((key) => `${prefix}${quote(key.name)}`);
  return parts.length === 1 ? `CAST(${parts[0]} AS TEXT)` : `json_array(${parts.join(", ")})`;
}

function keyValues(table: Table, key: string): (string | number)[] {
  const values = table.keys.length === 1 ? [key] : (JSON.parse(key) as (string | number)[]);
  return values.map((value, index) => (/INT/i.test(table.keys[index].type) && typeof value === "string" ? Number(value) : value));
}

function bindable(value: unknown): string | number | null {
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value === "string" || typeof value === "number") {
    return value;
  }
  return typeof value === "boolean" ? Number(value) : JSON.stringify(value);
}

export class StateSync {
  private tables = new Map<string, Table>();
  private session = randomBytes(8).toString("hex");
  private seq = 0;
  private tail: Promise<boolean> = Promise.resolve(true);
  private busy = false;
  private timer: ReturnType<typeof setInterval> | null = null;
  private lowSince: number | null = null;
  private retryAt = 0;
  private retryMs = RETRY_MIN_MS;
  private sentIds = "{}";
  private rev = 0;
  private pushes = 0;
  private changes = 0;
  private lastPushAt: string | null = null;
  private lastError: string | null = null;

  constructor(
    private db: Database,
    private hub: StateHub,
    private log: (message: string) => void
  ) {}

  install(): void {
    this.db.exec(
      "CREATE TABLE IF NOT EXISTS _dirty (tbl TEXT NOT NULL, pk TEXT NOT NULL, col TEXT NOT NULL, low INTEGER NOT NULL, PRIMARY KEY (tbl, pk, col)) WITHOUT ROWID"
    );
    this.db.exec("CREATE TABLE IF NOT EXISTS _capture (id INTEGER PRIMARY KEY CHECK (id = 1), active INTEGER NOT NULL)");
    this.db.exec("INSERT OR IGNORE INTO _capture (id, active) VALUES (1, 1)");
    const names = this.db
      .query("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' AND name NOT LIKE '\\_%' ESCAPE '\\'")
      .all() as { name: string }[];
    for (const { name } of names) {
      const columns = this.db.query(`PRAGMA table_info(${quote(name)})`).all() as Column[];
      const keys = columns.filter((column) => column.pk > 0).sort((a, b) => a.pk - b.pk);
      if (!keys.length) {
        throw new Error(`K9 cannot keep the table ${name} on the hub, it has no key`);
      }
      const stored = columns.map((column) => column.name).filter((column) => !VOLATILE[name]?.includes(column));
      const table: Table = {
        name,
        columns: columns.map((column) => column.name),
        stored,
        keys,
        read: this.db.query(
          `SELECT ${stored.map(quote).join(", ")} FROM ${quote(name)} WHERE ${keys.map((key) => `${quote(key.name)} = ?`).join(" AND ")}`
        ),
      };
      this.tables.set(name, table);
      this.watch(table);
    }
  }

  remove(): void {
    const triggers = this.db
      .query("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE '\\_sync\\_%' ESCAPE '\\'")
      .all() as { name: string }[];
    for (const { name } of triggers) {
      this.db.exec(`DROP TRIGGER ${quote(name)}`);
    }
    this.db.exec("DROP TABLE IF EXISTS _dirty");
    this.db.exec("DROP TABLE IF EXISTS _capture");
  }

  async load(from: StateHub = this.hub): Promise<number> {
    this.capture(from !== this.hub);
    const loaded = new Set<string>();
    const inserts = new Map<string, Statement>();
    let skipped = 0;
    try {
      let cursor: string | null = null;
      do {
        const page = await from.snapshot(cursor);
        if (from === this.hub) {
          this.rev = page.rev;
        }
        this.db.transaction(() => {
          for (const [name, key, doc] of page.rows) {
            const table = this.tables.get(name);
            const columns = table?.columns.filter((column) => column in doc) ?? [];
            if (!table || !columns.length) {
              skipped += 1;
              continue;
            }
            const sql = `INSERT OR REPLACE INTO ${quote(name)} (${columns.map(quote).join(", ")}) VALUES (${columns.map(() => "?").join(", ")})`;
            let insert = inserts.get(sql);
            if (!insert) {
              insert = this.db.query(sql);
              inserts.set(sql, insert);
            }
            insert.run(...columns.map((column) => bindable(doc[column])));
            loaded.add(rowKey(name, key));
          }
        })();
        cursor = page.next;
      } while (cursor);
    } finally {
      this.capture(true);
    }
    for (const table of this.tables.values()) {
      const keys = this.db.query(`SELECT ${keyExpr(table, "")} AS pk FROM ${quote(table.name)}`).all() as { pk: string }[];
      for (const { pk } of keys) {
        if (!loaded.has(rowKey(table.name, pk))) {
          this.mark({ tbl: table.name, pk, col: ROW, low: 0 });
        }
      }
    }
    if (skipped) {
      this.log(`The hub has ${skipped} rows this version of K9 does not know. They stay on the hub untouched.`);
    }
    return loaded.size;
  }

  copy(path: string): void {
    this.db.query("ATTACH DATABASE ? AS legacy").run(path);
    try {
      for (const table of this.tables.values()) {
        const old = (this.db.query(`PRAGMA legacy.table_info(${quote(table.name)})`).all() as Column[]).map((column) => column.name);
        const shared = table.columns.filter((column) => old.includes(column)).map(quote).join(", ");
        if (shared) {
          this.db.exec(`INSERT OR REPLACE INTO main.${quote(table.name)} (${shared}) SELECT ${shared} FROM legacy.${quote(table.name)}`);
        }
      }
      const sequences = this.db.query("SELECT name, seq FROM legacy.sqlite_sequence").all() as { name: string; seq: number }[];
      this.raiseIds(Object.fromEntries(sequences.map(({ name, seq }) => [name, seq])));
    } finally {
      this.db.exec("DETACH DATABASE legacy");
    }
  }

  async claim(): Promise<void> {
    await this.persist(() => this.send({ ops: [], ids: {}, claim: true }));
  }

  async publish(replace = false): Promise<number> {
    for (const table of this.tables.values()) {
      this.db.exec(`INSERT OR IGNORE INTO _dirty (tbl, pk, col, low) SELECT '${table.name}', ${keyExpr(table, "")}, '${ROW}', 0 FROM ${quote(table.name)}`);
    }
    const rows = (this.db.query("SELECT count(DISTINCT tbl || char(10) || pk) AS rows FROM _dirty").get() as { rows: number }).rows;
    await this.persist(() => this.send({ ops: [], ids: {}, adopt: replace ? "replace" : "begin" }));
    await this.flush();
    await this.persist(() => this.send({ ops: [], ids: {}, adopt: "end" }));
    return rows;
  }

  raiseIds(ids: Record<string, number>): void {
    for (const [name, seq] of Object.entries(ids)) {
      if (!this.tables.has(name)) {
        continue;
      }
      this.db.query("INSERT INTO sqlite_sequence (name, seq) SELECT ?, 0 WHERE NOT EXISTS (SELECT 1 FROM sqlite_sequence WHERE name = ?)").run(name, name);
      this.db.query("UPDATE sqlite_sequence SET seq = max(seq, ?) WHERE name = ?").run(seq, name);
    }
  }

  start(): void {
    this.timer ??= setInterval(() => this.tick(), PUMP_MS);
  }

  stop(): void {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
  }

  async flush(withinMs = Infinity): Promise<void> {
    await this.sent(true, Date.now() + withinMs);
  }

  async settle(): Promise<void> {
    await this.sent(false);
  }

  status(): StateSyncStatus {
    return {
      place: this.hub.place,
      remote: this.hub.remote,
      rev: this.rev,
      waiting: (this.db.query("SELECT count(*) AS waiting FROM _dirty").get() as { waiting: number }).waiting,
      pushes: this.pushes,
      changes: this.changes,
      last_push_at: this.lastPushAt,
      last_error: this.lastError,
    };
  }

  private watch(table: Table): void {
    const name = table.name;
    const active = "(SELECT active FROM _capture) = 1";
    const lowRow = LOW_ROWS[name] ? `CASE WHEN ${LOW_ROWS[name]} THEN 1 ELSE 0 END` : "0";
    const mark = (key: string, column: string, low: string) =>
      `INSERT INTO _dirty (tbl, pk, col, low) VALUES ('${name}', ${key}, '${column}', ${low}) ON CONFLICT DO UPDATE SET low = min(low, excluded.low);`;
    const trigger = (suffix: string, event: string, when: string, body: string) =>
      this.db.exec(`CREATE TRIGGER IF NOT EXISTS ${quote(`_sync_${name}_${suffix}`)} AFTER ${event} ON ${quote(name)} WHEN ${when} BEGIN ${body} END`);
    const keyColumns = table.keys.map((key) => key.name);
    trigger("ins", "INSERT", active, mark(keyExpr(table, "NEW."), ROW, lowRow));
    trigger("del", "DELETE", active, mark(keyExpr(table, "OLD."), GONE, "0"));
    trigger(
      "key",
      `UPDATE OF ${keyColumns.map(quote).join(", ")}`,
      `${active} AND ${keyExpr(table, "OLD.")} IS NOT ${keyExpr(table, "NEW.")}`,
      mark(keyExpr(table, "OLD."), GONE, "0") + mark(keyExpr(table, "NEW."), ROW, "0")
    );
    for (const column of table.stored) {
      if (keyColumns.includes(column) || RIDERS[name]?.includes(column)) {
        continue;
      }
      trigger(
        `upd_${column}`,
        `UPDATE OF ${quote(column)}`,
        `${active} AND OLD.${quote(column)} IS NOT NEW.${quote(column)}`,
        mark(keyExpr(table, "NEW."), column, LOW_COLUMNS[name]?.includes(column) ? "1" : lowRow)
      );
    }
  }

  private capture(active: boolean): void {
    this.db.query("UPDATE _capture SET active = ?").run(active ? 1 : 0);
  }

  private mark({ tbl, pk, col, low }: Marker): void {
    this.db
      .query("INSERT INTO _dirty (tbl, pk, col, low) VALUES (?, ?, ?, ?) ON CONFLICT DO UPDATE SET low = min(low, excluded.low)")
      .run(tbl, pk, col, low);
  }

  private tick(): void {
    const now = Date.now();
    if (this.busy || now < this.retryAt) {
      return;
    }
    const waiting = this.db.query("SELECT max(low = 0) AS high, max(low) AS low FROM _dirty").get() as { high: number | null; low: number | null };
    this.lowSince = waiting.low ? (this.lowSince ?? now) : null;
    const all = this.lowSince !== null && now - this.lowSince >= LOW_HOLD_MS;
    if (waiting.high || all) {
      void this.pump(all);
    }
  }

  private pump(all: boolean): Promise<boolean> {
    const run = this.tail.then(() => this.cycle(all)).catch(() => false);
    this.tail = run;
    return run;
  }

  private async cycle(all: boolean): Promise<boolean> {
    this.busy = true;
    const waiting: Change[] = [];
    try {
      waiting.push(...this.drain(all));
      const ids = this.ids();
      let sendIds = JSON.stringify(ids) !== this.sentIds;
      while (waiting.length || sendIds) {
        const batch: Change[] = [];
        let bytes = 0;
        while (waiting.length && (!batch.length || bytes + waiting[0].bytes <= BATCH_BYTES)) {
          bytes += waiting[0].bytes;
          batch.push(waiting.shift()!);
        }
        let reply: StatePushReply;
        try {
          reply = await this.send({ ops: batch.map((change) => change.op), ids: sendIds ? ids : {} });
        } catch (err) {
          waiting.unshift(...batch);
          throw err;
        }
        if (sendIds) {
          this.sentIds = JSON.stringify(ids);
          sendIds = false;
        }
        this.rev = reply.rev;
        this.pushes += 1;
        this.changes += batch.length;
        this.lastPushAt = new Date().toISOString();
        for (const [tbl, pk] of reply.missing) {
          this.mark({ tbl, pk, col: ROW, low: 0 });
        }
      }
      this.recovered();
      return true;
    } catch (err) {
      for (const change of waiting) {
        for (const marker of change.markers) {
          this.mark(marker);
        }
      }
      this.failed(err);
      this.retryAt = Date.now() + this.retryMs;
      this.retryMs = Math.min(this.retryMs * 2, RETRY_MAX_MS);
      return false;
    } finally {
      this.busy = false;
    }
  }

  private async send(push: Omit<StatePushInput, "session" | "seq">): Promise<StatePushReply> {
    const reply = await this.hub.push({ ...push, session: this.session, seq: ++this.seq });
    if (reply.fenced) {
      throw new Error(FENCED);
    }
    if (reply.stale) {
      throw new Error("the hub took a newer change first");
    }
    return reply;
  }

  private drain(all: boolean): Change[] {
    const markers = this.db.query("SELECT tbl, pk, col, low FROM _dirty ORDER BY tbl, pk").all() as Marker[];
    const rows = new Map<string, Marker[]>();
    for (const marker of markers) {
      const key = rowKey(marker.tbl, marker.pk);
      rows.set(key, [...(rows.get(key) ?? []), marker]);
    }
    const changes: Change[] = [];
    const forget = this.db.query("DELETE FROM _dirty WHERE tbl = ? AND pk = ?");
    for (const group of rows.values()) {
      if (!all && group.every((marker) => marker.low === 1)) {
        continue;
      }
      const { tbl, pk } = group[0];
      forget.run(tbl, pk);
      const table = this.tables.get(tbl);
      if (!table) {
        continue;
      }
      const row = table.read.get(...keyValues(table, pk)) as Record<string, unknown> | null;
      const columns = group.map((marker) => marker.col);
      const op: StateOp = !row
        ? { t: tbl, k: pk, del: true }
        : columns.includes(ROW) || columns.includes(GONE)
          ? { t: tbl, k: pk, row }
          : { t: tbl, k: pk, set: Object.fromEntries(columns.filter((column) => column in row).map((column) => [column, row[column]])) };
      if (op.set && !Object.keys(op.set).length) {
        continue;
      }
      for (const rider of op.set ? (RIDERS[tbl] ?? []) : []) {
        op.set![rider] = row![rider];
      }
      changes.push({ op, markers: group, bytes: JSON.stringify(op).length });
    }
    return changes;
  }

  private ids(): Record<string, number> {
    const rows = this.db.query("SELECT name, seq FROM sqlite_sequence").all() as { name: string; seq: number }[];
    return Object.fromEntries(rows.filter(({ name }) => this.tables.has(name)).map(({ name, seq }) => [name, seq]));
  }

  private async sent(all: boolean, until = Infinity): Promise<void> {
    while (true) {
      await this.tail;
      if (Date.now() >= until) {
        return;
      }
      if (!this.db.query(all ? "SELECT 1 FROM _dirty LIMIT 1" : "SELECT 1 FROM _dirty WHERE low = 0 LIMIT 1").get()) {
        return;
      }
      const wait = this.retryAt - Date.now();
      if (wait > 0) {
        await Bun.sleep(Math.min(wait, PUMP_MS));
      } else {
        await this.pump(all);
      }
    }
  }

  private async persist(work: () => Promise<unknown>): Promise<void> {
    let wait = RETRY_MIN_MS;
    while (true) {
      try {
        await work();
        this.recovered();
        return;
      } catch (err) {
        this.failed(err);
        await Bun.sleep(wait);
        wait = Math.min(wait * 2, RETRY_MAX_MS);
      }
    }
  }

  private failed(err: unknown): void {
    const reason = err instanceof Error ? err.message : String(err);
    if (this.lastError !== reason) {
      this.log(
        reason === FENCED
          ? "Another K9 server keeps these tasks now, so this one starts no more commands. Stop the other one, then restart this one."
          : `${this.place()} did not take a change (${reason}). K9 keeps trying and holds back what depends on it.`
      );
    }
    this.lastError = reason;
  }

  private recovered(): void {
    if (this.lastError) {
      this.log(`${this.place()} takes changes again.`);
    }
    this.lastError = null;
    this.retryMs = RETRY_MIN_MS;
    this.retryAt = 0;
  }

  private place(): string {
    return this.hub.remote ? "The hub" : "The state file";
  }
}
