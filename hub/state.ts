export const STATE_PROTOCOL = 1;

const TABLE = /^[a-z_][a-z0-9_]{0,63}$/;
const MACHINE = /^[a-z0-9][a-z0-9-]{0,39}$/;
const MAX_KEY = 512;
const MAX_OPS = 20_000;
const PAGE_ROWS = 200;
const PAGE_BYTES = 2_000_000;
const GONE_DAYS = 30;
const DAY = 86_400_000;

export interface StateSql {
  exec<T = Record<string, unknown>>(query: string, ...bindings: unknown[]): { toArray(): T[] };
}

export type StateOp = { t: string; k: string; row?: Record<string, unknown>; set?: Record<string, unknown>; del?: true };

export interface StatePush {
  session: string;
  seq: number;
  ops: StateOp[];
  ids: Record<string, number>;
  adopt?: "begin" | "replace" | "end";
  claim?: boolean;
}

export interface StateHello {
  id: string;
  protocol: number;
  rev: number;
  empty: boolean;
  adopting: string | null;
  ids: Record<string, number>;
}

export interface StatePushReply {
  rev: number;
  missing: [string, string][];
  stale: boolean;
  fenced: boolean;
}

export interface StatePage {
  rev: number;
  next: string | null;
  rows: { t: string; k: string; doc: string; rev: number; gone: boolean }[];
}

type Stored = { doc: string; gone: number };

const isRecord = (value: unknown): value is Record<string, unknown> => Boolean(value) && typeof value === "object" && !Array.isArray(value);

function stateOps(value: unknown): StateOp[] | null {
  if (!Array.isArray(value) || value.length > MAX_OPS) {
    return null;
  }
  for (const op of value) {
    if (!isRecord(op) || typeof op.t !== "string" || !TABLE.test(op.t) || typeof op.k !== "string" || !op.k || op.k.length > MAX_KEY) {
      return null;
    }
    const kinds = [isRecord(op.row), isRecord(op.set), op.del === true].filter(Boolean).length;
    if (kinds !== 1) {
      return null;
    }
  }
  return value as StateOp[];
}

function stateIds(value: unknown): Record<string, number> | null {
  if (value === undefined || value === null) {
    return {};
  }
  if (!isRecord(value)) {
    return null;
  }
  for (const [table, id] of Object.entries(value)) {
    if (!TABLE.test(table) || !Number.isSafeInteger(id) || (id as number) < 0) {
      return null;
    }
  }
  return value as Record<string, number>;
}

export const isStateMachine = (value: unknown): value is string => typeof value === "string" && MACHINE.test(value);

export function statePush(body: Record<string, unknown>): StatePush | null {
  const ops = stateOps(body.ops);
  const ids = stateIds(body.ids);
  const { session, seq, adopt, claim } = body;
  if (!ops || !ids || typeof session !== "string" || !session || session.length > 64 || !Number.isSafeInteger(seq)) {
    return null;
  }
  if (adopt !== undefined && adopt !== "begin" && adopt !== "replace" && adopt !== "end") {
    return null;
  }
  return { session, seq: seq as number, ops, ids, adopt, claim: claim === true };
}

export function encodeStatePage(page: StatePage): string {
  const rows = page.rows.map((row) => `[${JSON.stringify(row.t)},${JSON.stringify(row.k)},${row.doc},${row.rev},${row.gone ? 1 : 0}]`);
  return `{"rev":${page.rev},"next":${JSON.stringify(page.next)},"rows":[${rows.join(",")}]}`;
}

export class StateStore {
  private rev: number;
  private seen = new Map<string, { session: string; seq: number }>();

  constructor(
    private sql: StateSql,
    private transaction: <T>(run: () => T) => T
  ) {
    sql.exec(
      "CREATE TABLE IF NOT EXISTS state_rows (tbl TEXT NOT NULL, pk TEXT NOT NULL, doc TEXT NOT NULL, rev INTEGER NOT NULL, owner TEXT NOT NULL, gone INTEGER NOT NULL DEFAULT 0, at INTEGER NOT NULL, PRIMARY KEY (tbl, pk)) WITHOUT ROWID"
    );
    sql.exec("CREATE TABLE IF NOT EXISTS state_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID");
    this.rev = sql.exec<{ rev: number | null }>("SELECT max(rev) AS rev FROM state_rows").toArray()[0]?.rev ?? 0;
  }

  hello(machine: string, protocol: number, version: string): StateHello {
    this.setMeta(`machine:${machine}`, JSON.stringify({ protocol, version, seen_at: Date.now() }));
    const id = this.meta("id") ?? crypto.randomUUID();
    if (!this.meta("id")) {
      this.setMeta("id", id);
    }
    return {
      id,
      protocol: STATE_PROTOCOL,
      rev: this.rev,
      empty: this.sql.exec("SELECT 1 FROM state_rows WHERE gone = 0 LIMIT 1").toArray().length === 0,
      adopting: this.meta("adopting"),
      ids: this.ids(),
    };
  }

  push(machine: string, { session, seq, ops, ids, adopt, claim }: StatePush): StatePushReply {
    const missing: [string, string][] = [];
    const seen = this.seen.get(machine);
    if (seen && seen.session === session && seq <= seen.seq) {
      return { rev: this.rev, missing, stale: true, fenced: false };
    }
    const writer = this.meta("session");
    if (!claim && writer !== null && writer !== session) {
      return { rev: this.rev, missing, stale: false, fenced: true };
    }
    this.seen.set(machine, { session, seq });
    return this.transaction(() => {
      const rev = this.rev + 1;
      const now = Date.now();
      let applied = 0;
      if (claim && writer !== session) {
        this.setMeta("session", session);
      }
      if (adopt === "begin" || adopt === "replace") {
        this.setMeta("adopting", machine);
      }
      if (adopt === "replace") {
        this.sql.exec("UPDATE state_rows SET doc = '{}', rev = ?, gone = 1, at = ? WHERE gone = 0", rev, now);
        applied += 1;
      }
      if (adopt === "end") {
        this.sql.exec("DELETE FROM state_meta WHERE key = 'adopting'");
      }
      for (const op of ops) {
        const known = this.sql.exec<Stored>("SELECT doc, gone FROM state_rows WHERE tbl = ? AND pk = ?", op.t, op.k).toArray()[0];
        if (op.row) {
          this.sql.exec(
            "INSERT INTO state_rows (tbl, pk, doc, rev, owner, gone, at) VALUES (?, ?, ?, ?, ?, 0, ?) ON CONFLICT DO UPDATE SET doc = excluded.doc, rev = excluded.rev, owner = excluded.owner, gone = 0, at = excluded.at",
            op.t, op.k, JSON.stringify(op.row), rev, machine, now
          );
        } else if (op.set) {
          if (!known || known.gone) {
            missing.push([op.t, op.k]);
            continue;
          }
          const doc = JSON.stringify({ ...(JSON.parse(known.doc) as Record<string, unknown>), ...op.set });
          this.sql.exec("UPDATE state_rows SET doc = ?, rev = ?, at = ? WHERE tbl = ? AND pk = ?", doc, rev, now, op.t, op.k);
        } else {
          if (!known || known.gone) {
            continue;
          }
          this.sql.exec("UPDATE state_rows SET doc = '{}', rev = ?, gone = 1, at = ? WHERE tbl = ? AND pk = ?", rev, now, op.t, op.k);
        }
        applied += 1;
      }
      const known = this.ids();
      const raised = Object.entries(ids).filter(([table, id]) => id > (known[table] ?? 0));
      if (raised.length) {
        this.setMeta("ids", JSON.stringify({ ...known, ...Object.fromEntries(raised) }));
      }
      if (applied) {
        this.rev = rev;
      }
      return { rev: this.rev, missing, stale: false, fenced: false };
    });
  }

  snapshot(cursor: string | null): StatePage {
    const [table, key] = this.cursor(cursor);
    const rows = this.sql
      .exec<{ tbl: string; pk: string; doc: string; rev: number }>(
        "SELECT tbl, pk, doc, rev FROM state_rows WHERE gone = 0 AND (tbl > ? OR (tbl = ? AND pk > ?)) ORDER BY tbl, pk LIMIT ?",
        table, table, key, PAGE_ROWS
      )
      .toArray();
    const page: StatePage = { rev: this.rev, next: null, rows: [] };
    let bytes = 0;
    for (const row of rows) {
      if (page.rows.length && bytes + row.doc.length > PAGE_BYTES) {
        break;
      }
      bytes += row.doc.length;
      page.rows.push({ t: row.tbl, k: row.pk, doc: row.doc, rev: row.rev, gone: false });
    }
    const last = page.rows[page.rows.length - 1];
    if (last && (page.rows.length < rows.length || rows.length === PAGE_ROWS)) {
      page.next = JSON.stringify([last.t, last.k]);
    }
    return page;
  }

  changes(cursor: string): StatePage {
    const [after, table, key] = this.changeCursor(cursor);
    const rows = this.sql
      .exec<{ tbl: string; pk: string; doc: string; rev: number; gone: number }>(
        "SELECT tbl, pk, doc, rev, gone FROM state_rows WHERE rev > ? OR (rev = ? AND (tbl > ? OR (tbl = ? AND pk > ?))) ORDER BY rev, tbl, pk LIMIT ?",
        after, after, table, table, key, PAGE_ROWS
      )
      .toArray();
    const page: StatePage = { rev: this.rev, next: null, rows: [] };
    let bytes = 0;
    for (const row of rows) {
      if (page.rows.length && bytes + row.doc.length > PAGE_BYTES) {
        break;
      }
      bytes += row.doc.length;
      page.rows.push({ t: row.tbl, k: row.pk, doc: row.doc, rev: row.rev, gone: row.gone === 1 });
    }
    const last = page.rows[page.rows.length - 1];
    if (last && (page.rows.length < rows.length || rows.length === PAGE_ROWS)) {
      page.next = JSON.stringify([last.rev, last.t, last.k]);
    }
    return page;
  }

  purge(): void {
    this.sql.exec("DELETE FROM state_rows WHERE gone = 1 AND at < ?", Date.now() - GONE_DAYS * DAY);
  }

  private ids(): Record<string, number> {
    const stored = this.meta("ids");
    return stored ? (JSON.parse(stored) as Record<string, number>) : {};
  }

  private meta(key: string): string | null {
    return this.sql.exec<{ value: string }>("SELECT value FROM state_meta WHERE key = ?", key).toArray()[0]?.value ?? null;
  }

  private setMeta(key: string, value: string): void {
    this.sql.exec("INSERT INTO state_meta (key, value) VALUES (?, ?) ON CONFLICT DO UPDATE SET value = excluded.value", key, value);
  }

  private changeCursor(cursor: string): [number, string, string] {
    try {
      const parsed: unknown = JSON.parse(cursor);
      if (Number.isSafeInteger(parsed)) {
        return [parsed as number, "\uffff", ""];
      }
      if (Array.isArray(parsed) && Number.isSafeInteger(parsed[0]) && typeof parsed[1] === "string" && typeof parsed[2] === "string") {
        return [parsed[0] as number, parsed[1], parsed[2]];
      }
    } catch {}
    return [0, "\uffff", ""];
  }

  private cursor(cursor: string | null): [string, string] {
    if (!cursor) {
      return ["", ""];
    }
    try {
      const parsed: unknown = JSON.parse(cursor);
      if (Array.isArray(parsed) && typeof parsed[0] === "string" && typeof parsed[1] === "string") {
        return [parsed[0], parsed[1]];
      }
    } catch {}
    return ["", ""];
  }
}
