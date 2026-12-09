import { runCommand } from "./exec";
import type { K9Config } from "./types";

interface SimDevice {
  udid: string;
  name: string;
  state: string;
  isAvailable: boolean;
}

export async function discoverSimulators(config: K9Config): Promise<Array<{ udid: string; name: string }>> {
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

  const selected: Array<{ udid: string; name: string }> = [];
  const seen = new Set<string>();

  for (const udid of config.simulators.udids) {
    const match = allDevices.find((d) => d.udid === udid);
    if (match && !seen.has(match.udid)) {
      seen.add(match.udid);
      selected.push({ udid: match.udid, name: match.name });
    }
  }

  for (const name of config.simulators.names) {
    const match = allDevices.find((d) => d.name === name && !seen.has(d.udid));
    if (match) {
      seen.add(match.udid);
      selected.push({ udid: match.udid, name: match.name });
    }
  }

  if (selected.length > 0) {
    return selected;
  }

  const preferred = allDevices.filter((d) => /heeler/i.test(d.name) && /iphone/i.test(d.name));
  const fallback = preferred.length > 0 ? preferred : allDevices.filter((d) => /iphone/i.test(d.name));

  return fallback.slice(0, Math.max(2, config.max_concurrency)).map((d) => ({
    udid: d.udid,
    name: d.name,
  }));
}
