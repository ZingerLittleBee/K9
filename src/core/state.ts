import { Database } from "bun:sqlite";
import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";
import { STATE_PROTOCOL, type StateHello } from "../../hub/state";
import { loadConfig } from "./config";
import { K9Database, MEMORY_DB } from "./db";
import { hubAccess, isOwnerToken, type HubAccess } from "./hub";
import { holdCommandsUntil } from "./exec";
import { deployHub } from "./hub-cli";
import { BACKUPS_DIR, DB_PATH, STATE_HOME_PATH, STORE_PATH, collapseHome } from "./paths";
import { LocalStateHub, RemoteStateHub, StateHubError, type StateHub } from "./state-hub";
import { StateSync } from "./state-sync";
import { K9_VERSION } from "./version";

const LOCAL_HOME = "local";
const CLOSE_WAIT_MS = 2_500;

export class StateStartError extends Error {
  constructor(
    message: string,
    readonly retry: boolean
  ) {
    super(message);
  }
}

export interface OpenState {
  db: K9Database;
  sync: StateSync;
  close(): Promise<void>;
}

function knownHome(): string | null {
  try {
    return readFileSync(STATE_HOME_PATH, "utf8").trim() || null;
  } catch {
    return null;
  }
}

function putAway(path: string): string {
  mkdirSync(BACKUPS_DIR, { recursive: true });
  const stamp = new Date().toISOString().replace(/[-:]/g, "").replace(/\..*/, "").replace("T", "-");
  const target = join(BACKUPS_DIR, `${basename(path, ".db")}-${stamp}.db`);
  renameSync(path, target);
  for (const suffix of ["-wal", "-shm"]) {
    rmSync(`${path}${suffix}`, { force: true });
  }
  return target;
}

async function greet(hub: StateHub, log: (message: string) => void): Promise<StateHello> {
  const hello = () => hub.hello(K9_VERSION);
  try {
    const first = await hello().catch((err) => {
      if (err instanceof StateHubError && err.outdated) {
        return null;
      }
      throw err;
    });
    if (first && first.protocol >= STATE_PROTOCOL) {
      return first;
    }
    log("The hub is older than this K9. Updating it…");
    try {
      await deployHub();
    } catch (err) {
      throw new StateStartError(`K9 could not update the hub: ${err instanceof Error ? err.message : String(err)}\nRun "k9 hub deploy".`, false);
    }
    return await hello();
  } catch (err) {
    if (err instanceof StateStartError) {
      throw err;
    }
    const known = err instanceof StateHubError;
    const reason = err instanceof Error ? err.message : String(err);
    if (known && (err.status === 401 || err.status === 403)) {
      throw new StateStartError(`The hub at ${hub.place} did not accept this Mac's key (${reason}).`, false);
    }
    throw new StateStartError(`K9 keeps its tasks on the hub at ${hub.place}, and it does not answer (${reason}).`, !known || err.retry);
  }
}

export async function exportState(path: string): Promise<number> {
  const { remote, known } = stateAccess();
  if (!known || (!remote && !existsSync(STORE_PATH))) {
    throw new Error(
      existsSync(DB_PATH)
        ? `K9 still keeps its tasks in ${collapseHome(DB_PATH)}. Copy that file while the server is stopped.`
        : "K9 has no tasks yet."
    );
  }
  if (existsSync(path)) {
    throw new Error(`${path} exists already.`);
  }
  const hub: StateHub = remote ? new RemoteStateHub(remote) : new LocalStateHub(STORE_PATH);
  const db = new K9Database(MEMORY_DB);
  try {
    const hello = await hub.hello(K9_VERSION);
    if (remote && hello.id !== known) {
      throw new Error(`The hub at ${hub.place} is not the one K9 kept its tasks on.`);
    }
    const sync = new StateSync(db.handle, hub, () => {});
    sync.install();
    const rows = await sync.load();
    sync.raiseIds(hello.ids);
    sync.remove();
    db.handle.query("VACUUM INTO ?").run(path);
    return rows;
  } finally {
    db.close();
    hub.close();
  }
}

function stateAccess(): { remote: HubAccess | null; known: string | null } {
  let access: HubAccess | null;
  try {
    access = hubAccess(loadConfig());
  } catch (err) {
    throw new StateStartError(`K9 cannot read config.toml: ${err instanceof Error ? err.message : String(err)}`, true);
  }
  const remote = access && isOwnerToken(access.token) ? access : null;
  const known = knownHome();
  if (!remote && known && known !== LOCAL_HOME) {
    throw new StateStartError(
      `K9 keeps its tasks on a hub, and this Mac has lost its address or its key. Put url back under [hub] in config.toml and K9_HUB_TOKEN in ~/.k9/.env.`,
      false
    );
  }
  return { remote, known };
}

async function reach(hub: StateHub, remote: HubAccess | null, known: string | null, log: (message: string) => void): Promise<StateHello> {
  const hello = await greet(hub, log);
  if (hello.protocol > STATE_PROTOCOL) {
    throw new StateStartError("The hub is newer than this K9. Update K9 on this Mac.", false);
  }
  if (known && known !== LOCAL_HOME && known !== (remote ? hello.id : LOCAL_HOME)) {
    throw new StateStartError(
      `The hub at ${hub.place} is not the one K9 kept its tasks on. To start over on this hub, delete ${collapseHome(STATE_HOME_PATH)}.`,
      false
    );
  }
  return hello;
}

function settleFile(path: string): void {
  const file = new K9Database(path);
  file.handle.exec("PRAGMA wal_checkpoint(TRUNCATE);");
  file.close();
}

export async function importState(path: string, log: (message: string) => void): Promise<number> {
  if (!existsSync(path)) {
    throw new Error(`${path} does not exist.`);
  }
  const probe = new Database(path);
  try {
    if (!probe.query("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'tasks'").get()) {
      throw new Error(`${path} is not a file with K9 tasks.`);
    }
  } finally {
    probe.close();
  }
  const { remote, known } = stateAccess();
  const hub: StateHub = remote ? new RemoteStateHub(remote) : new LocalStateHub(STORE_PATH);
  const db = new K9Database(MEMORY_DB);
  try {
    const hello = await reach(hub, remote, known, log);
    const sync = new StateSync(db.handle, hub, log);
    sync.install();
    await sync.claim();
    settleFile(path);
    sync.copy(path);
    const rows = await sync.publish(true);
    writeFileSync(STATE_HOME_PATH, `${remote ? hello.id : LOCAL_HOME}\n`, "utf8");
    if (path === DB_PATH || path === STORE_PATH) {
      putAway(path);
    }
    return rows;
  } finally {
    db.close();
    hub.close();
  }
}

export async function openState(log: (message: string) => void): Promise<OpenState> {
  const { remote, known } = stateAccess();
  const hub: StateHub = remote ? new RemoteStateHub(remote) : new LocalStateHub(STORE_PATH);
  let db: K9Database | null = null;
  try {
    const hello = await reach(hub, remote, known, log);
    const home = remote ? hello.id : LOCAL_HOME;
    const machine = remote ? remote.machine : LOCAL_HOME;
    const place = remote ? `the hub at ${hub.place}` : collapseHome(STORE_PATH);
    const file = remote && existsSync(STORE_PATH) ? STORE_PATH : existsSync(DB_PATH) ? DB_PATH : null;
    const source = file && (hello.adopting === null ? hello.empty : hello.adopting === machine) ? file : null;
    if (hello.adopting !== null && !source) {
      throw new StateStartError(
        `A move of the tasks to ${place} was cut off${hello.adopting === machine ? "" : ` on ${hello.adopting}`}. Put them there again with "k9 import <file>". The file K9 used before is in ${collapseHome(BACKUPS_DIR)}.`,
        false
      );
    }
    if (file && !source) {
      throw new StateStartError(
        `${remote ? `The hub at ${hub.place}` : collapseHome(STORE_PATH)} has a task list, and so has ${collapseHome(file)}. K9 cannot tell which one is current. To use the ${remote ? "hub's" : `one in ${collapseHome(STORE_PATH)}`}, move ${collapseHome(file)} away. To use the ${remote ? "file" : "other"}, run "k9 import ${collapseHome(file)}".`,
        false
      );
    }
    db = new K9Database(MEMORY_DB);
    const sync = new StateSync(db.handle, hub, log);
    sync.install();
    await sync.claim();
    if (source === STORE_PATH) {
      const store = new LocalStateHub(STORE_PATH);
      try {
        await sync.load(store);
      } finally {
        store.close();
      }
    } else if (source) {
      settleFile(source);
      sync.copy(source);
    } else {
      const rows = await sync.load();
      if (remote) {
        log(`Read ${rows} rows from the hub at ${hub.place}.`);
      }
    }
    if (source) {
      log(`Moving what K9 knows from ${collapseHome(source)} to ${place}…`);
      const rows = await sync.publish();
      log(`Moved ${rows} rows. The old file is kept as ${collapseHome(putAway(source))}.`);
    }
    db.runMigrations();
    sync.raiseIds(hello.ids);
    db.confirmWith(() => sync.settle());
    holdCommandsUntil(() => sync.settle());
    sync.start();
    if (known !== home) {
      writeFileSync(STATE_HOME_PATH, `${home}\n`, "utf8");
    }
    const opened = db;
    return {
      db: opened,
      sync,
      close: async () => {
        sync.stop();
        await Promise.race([sync.flush(CLOSE_WAIT_MS), Bun.sleep(CLOSE_WAIT_MS)]);
        opened.close();
        hub.close();
      },
    };
  } catch (err) {
    db?.close();
    hub.close();
    if (err instanceof StateStartError) {
      throw err;
    }
    const known = err instanceof StateHubError;
    throw new StateStartError(err instanceof Error ? err.message : String(err), known && err.retry);
  }
}
