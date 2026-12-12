import { runCommand } from "./exec";
import type { K9Config, SimulatorFamily } from "./types";

export interface SimDevice {
  udid: string;
  name: string;
  state: string;
  isAvailable: boolean;
  deviceTypeIdentifier?: string;
  runtime: string;
}

export type PoolReason = "udid" | "name" | "auto";

export interface PoolSimulator {
  udid: string;
  name: string;
  family: SimulatorFamily;
  reason: PoolReason;
}

export function familyOf(device: SimDevice): SimulatorFamily {
  return /ipad/i.test(device.deviceTypeIdentifier || device.name) ? "ipad" : "iphone";
}

export async function listAvailableSimulators(): Promise<SimDevice[]> {
  const res = await runCommand(["xcrun", "simctl", "list", "devices", "available", "-j"], {
    timeoutMs: 15000,
  });
  if (res.exitCode !== 0) {
    return [];
  }

  const parsed = JSON.parse(res.stdout || "{}") as { devices?: Record<string, Omit<SimDevice, "runtime">[]> };
  const devices: SimDevice[] = [];
  for (const [runtime, list] of Object.entries(parsed.devices || {})) {
    if (!runtime.includes("iOS")) {
      continue;
    }
    for (const dev of list) {
      if (dev.isAvailable) {
        devices.push({
          udid: dev.udid,
          name: dev.name,
          state: dev.state,
          isAvailable: dev.isAvailable,
          deviceTypeIdentifier: dev.deviceTypeIdentifier,
          runtime,
        });
      }
    }
  }
  return devices;
}

export function selectPoolSimulators(config: K9Config, allDevices: SimDevice[]): PoolSimulator[] {
  const selected: PoolSimulator[] = [];
  const seen = new Set<string>();
  const select = (device: SimDevice, reason: PoolReason) => {
    seen.add(device.udid);
    selected.push({ udid: device.udid, name: device.name, family: familyOf(device), reason });
  };

  for (const udid of config.simulators.udids) {
    const match = allDevices.find((d) => d.udid === udid);
    if (match && !seen.has(match.udid)) {
      select(match, "udid");
    }
  }

  for (const name of config.simulators.names) {
    const match = allDevices.find((d) => d.name === name && !seen.has(d.udid));
    if (match) {
      select(match, "name");
    }
  }

  if (selected.length === 0) {
    const phones = allDevices.filter((d) => /iphone/i.test(d.name));
    const preferred = phones.filter((d) => /heeler/i.test(d.name));
    for (const device of (preferred.length > 0 ? preferred : phones).slice(0, Math.max(2, config.max_concurrency))) {
      select(device, "auto");
    }
  }

  if (!selected.some((d) => d.family === "ipad")) {
    const tablets = allDevices.filter((d) => /ipad/i.test(d.name) && familyOf(d) === "ipad" && !seen.has(d.udid));
    const tablet = tablets.find((d) => /heeler/i.test(d.name)) || tablets[0];
    if (tablet) {
      select(tablet, "auto");
    }
  }

  return selected;
}

export async function discoverSimulators(config: K9Config): Promise<PoolSimulator[]> {
  return selectPoolSimulators(config, await listAvailableSimulators());
}
