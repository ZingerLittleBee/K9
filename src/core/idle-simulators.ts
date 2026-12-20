import type { K9Database } from "./db";
import { runCommand } from "./exec";
import { listRepos } from "./projects";
import type { K9Config } from "./types";

const SIMULATOR_IDLE_SHUTDOWN_MS = 10 * 60_000;
const SWEEP_INTERVAL_MS = 60_000;
const watchStartedMs = Date.now();
let lastSweepMs = 0;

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

export async function shutDownIdleSimulators(
  config: K9Config,
  db: K9Database,
  log: (message: string) => void
): Promise<void> {
  const now = Date.now();
  if (now - lastSweepMs < SWEEP_INTERVAL_MS) {
    return;
  }
  lastSweepMs = now;
  if (!listRepos(config).some((repo) => repo.platform === "ios")) {
    return;
  }
  const idle = db.listSimulators().filter((sim) => {
    if (sim.task_id) {
      return false;
    }
    const releasedMs = sim.released_at ? Date.parse(sim.released_at) : Number.NaN;
    const idleSinceMs = Number.isFinite(releasedMs) ? releasedMs : watchStartedMs;
    return now - idleSinceMs >= SIMULATOR_IDLE_SHUTDOWN_MS;
  });
  if (idle.length === 0) {
    return;
  }
  const booted = await listBootedUdids();
  if (!booted) {
    return;
  }
  for (const sim of idle) {
    if (!booted.has(sim.udid)) {
      continue;
    }
    const current = db.listSimulators().find((candidate) => candidate.udid === sim.udid);
    if (!current || current.task_id || current.released_at !== sim.released_at) {
      continue;
    }
    const res = await runCommand(["xcrun", "simctl", "shutdown", sim.udid], { timeoutMs: 60000 });
    if (res.exitCode === 0) {
      log(`Shut down Simulator ${sim.name} (${sim.udid}): no task used it for 10 minutes`);
    } else {
      log(`Could not shut down idle Simulator ${sim.name} (${sim.udid}): ${res.stderr.trim() || `exit ${res.exitCode}`}`);
    }
  }
}
