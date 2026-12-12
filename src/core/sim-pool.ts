import { runCommand } from "./exec";
import type { K9Config, SimulatorFamily } from "./types";

interface SimDevice {
  udid: string;
  name: string;
  state: string;
  isAvailable: boolean;
  deviceTypeIdentifier?: string;
}

export interface PoolSimulator {
  udid: string;
  name: string;
  family: SimulatorFamily;
}

function familyOf(device: SimDevice): SimulatorFamily {
  return /ipad/i.test(device.deviceTypeIdentifier || device.name) ? "ipad" : "iphone";
}

export async function discoverSimulators(config: K9Config): Promise<PoolSimulator[]> {
  const res = await runCommand(["xcrun", "simctl", "list", "devices", "available", "-j"], {
    timeoutMs: 15000,
  });
  if (res.exitCode !== 0) {
    return [];
  }

  const parsed = JSON.parse(res.stdout || "{}") as { devices?: Record<string, SimDevice[]> };
  const allDevices: SimDevice[] = [];
  for (const [runtime, list] of Object.entries(parsed.devices || {})) {
    if (!runtime.includes("iOS")) {
      continue;
    }
    for (const dev of list) {
      if (dev.isAvailable) {
        allDevices.push(dev);
      }
    }
  }

  const selected: PoolSimulator[] = [];
  const seen = new Set<string>();
  const select = (device: SimDevice) => {
    seen.add(device.udid);
    selected.push({ udid: device.udid, name: device.name, family: familyOf(device) });
  };

  for (const udid of config.simulators.udids) {
    const match = allDevices.find((d) => d.udid === udid);
    if (match && !seen.has(match.udid)) {
      select(match);
    }
  }

  for (const name of config.simulators.names) {
    const match = allDevices.find((d) => d.name === name && !seen.has(d.udid));
    if (match) {
      select(match);
    }
  }

  if (selected.length === 0) {
    const phones = allDevices.filter((d) => /iphone/i.test(d.name));
    const preferred = phones.filter((d) => /heeler/i.test(d.name));
    for (const device of (preferred.length > 0 ? preferred : phones).slice(0, Math.max(2, config.max_concurrency))) {
      select(device);
    }
  }

  if (!selected.some((d) => d.family === "ipad")) {
    const tablets = allDevices.filter((d) => /ipad/i.test(d.name) && familyOf(d) === "ipad" && !seen.has(d.udid));
    const tablet = tablets.find((d) => /heeler/i.test(d.name)) || tablets[0];
    if (tablet) {
      select(tablet);
    }
  }

  return selected;
}
