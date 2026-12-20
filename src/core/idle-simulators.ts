import type { K9Database } from "./db";
import { DEMO_MODE, readDemoState } from "./demo";
import { runCommand } from "./exec";
import { listRepos } from "./projects";
import type { K9Config, SimulatorLease } from "./types";

const SIMULATOR_IDLE_SHUTDOWN_MS = 10 * 60_000;
const BOOT_CHECK_INTERVAL_MS = 15_000;
const SWEEP_INTERVAL_MS = 60_000;
let lastBootCheckMs = 0;
let lastSweepMs = 0;
let bootedPoolUdids: Set<string> | null = null;
const idleBootedSinceMs = new Map<string, number>();

async function listBootedUdids(): Promise<Set<string> | null> {
  const res = await runCommand(["xcrun", "simctl", "list", "devices", "booted", "-j"], { timeoutMs: 15000 });
  if (res.exitCode !== 0) {
    return null;
  }
  try {
    const parsed = JSON.parse(res.stdout || "{}") as { devices?: Record<string, Array<{ udid: string; state: string }>> };
    const booted = new Set<string>();
    for (const list of Object.values(parsed.devices || {})) {
      for (const device of list) {
        if (device.state === "Booted") {
          booted.add(device.udid);
        }
      }
    }
    return booted;
  } catch {
    return null;
  }
}

function sameState(a: Set<string> | null, b: Set<string> | null): boolean {
  if (a === null || b === null) {
    return a === b;
  }
  return a.size === b.size && [...a].every((udid) => b.has(udid));
}

export function simulatorBooted(udid: string): boolean | null {
  if (DEMO_MODE) {
    const device = readDemoState()?.simulator_catalog.devices.find((candidate) => candidate.udid === udid);
    return device ? device.state === "Booted" : null;
  }
  return bootedPoolUdids ? bootedPoolUdids.has(udid) : null;
}

function trackIdleBooted(pool: SimulatorLease[], booted: Set<string>, now: number): void {
  const poolUdids = new Set(pool.map((sim) => sim.udid));
  for (const udid of idleBootedSinceMs.keys()) {
    if (!poolUdids.has(udid)) {
      idleBootedSinceMs.delete(udid);
    }
  }
  for (const sim of pool) {
    if (sim.task_id || !booted.has(sim.udid)) {
      idleBootedSinceMs.delete(sim.udid);
    } else if (!idleBootedSinceMs.has(sim.udid)) {
      idleBootedSinceMs.set(sim.udid, now);
    }
  }
}

async function shutDownIdle(
  db: K9Database,
  pool: SimulatorLease[],
  booted: Set<string>,
  now: number,
  log: (message: string) => void
): Promise<void> {
  const idle = pool.filter((sim) => {
    const seenMs = idleBootedSinceMs.get(sim.udid);
    if (seenMs === undefined) {
      return false;
    }
    const releasedMs = sim.released_at ? Date.parse(sim.released_at) : Number.NaN;
    const idleSinceMs = Number.isFinite(releasedMs) ? Math.max(seenMs, releasedMs) : seenMs;
    return now - idleSinceMs >= SIMULATOR_IDLE_SHUTDOWN_MS;
  });
  for (const sim of idle) {
    const current = db.listSimulators().find((candidate) => candidate.udid === sim.udid);
    if (!current || current.task_id || current.released_at !== sim.released_at) {
      continue;
    }
    const res = await runCommand(["xcrun", "simctl", "shutdown", sim.udid], { timeoutMs: 60000 });
    if (res.exitCode === 0) {
      booted.delete(sim.udid);
      idleBootedSinceMs.delete(sim.udid);
      log(`Shut down Simulator ${sim.name} (${sim.udid}): no task used it for 10 minutes`);
    } else {
      log(`Could not shut down idle Simulator ${sim.name} (${sim.udid}): ${res.stderr.trim() || `exit ${res.exitCode}`}`);
    }
  }
}

export async function watchSimulators(
  config: K9Config,
  db: K9Database,
  log: (message: string) => void
): Promise<boolean> {
  const now = Date.now();
  if (now - lastBootCheckMs < BOOT_CHECK_INTERVAL_MS) {
    return false;
  }
  lastBootCheckMs = now;
  const previous = bootedPoolUdids;
  if (!listRepos(config).some((repo) => repo.platform === "ios")) {
    bootedPoolUdids = null;
    idleBootedSinceMs.clear();
    return previous !== null;
  }
  const booted = await listBootedUdids();
  const pool = db.listSimulators();
  if (booted) {
    trackIdleBooted(pool, booted, now);
    if (now - lastSweepMs >= SWEEP_INTERVAL_MS) {
      lastSweepMs = now;
      await shutDownIdle(db, pool, booted, now, log);
    }
  }
  bootedPoolUdids = booted ? new Set(pool.filter((sim) => booted.has(sim.udid)).map((sim) => sim.udid)) : null;
  return !sameState(previous, bootedPoolUdids);
}
