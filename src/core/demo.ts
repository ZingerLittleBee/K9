import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { K9_HOME } from "./paths";
import type { SimDevice } from "./sim-pool";
import type { RexSessionInfo, WorkbenchActivity } from "./types";

export const DEMO_STATE_PATH = join(K9_HOME, "demo.json");
export const DEMO_MODE = existsSync(DEMO_STATE_PATH);
export const DEMO_DIR = join(K9_HOME, "demo");
export const DEMO_AGENT_HOME = join(DEMO_DIR, "home");
export const DEMO_REX_DIR = join(DEMO_DIR, "rex");
export const DEMO_SIMULATOR_DIR = join(DEMO_DIR, "simulators");

export interface DemoDeviceType {
  identifier: string;
  name: string;
  productFamily?: string;
}

export interface DemoRuntime {
  identifier: string;
  name: string;
  version?: string;
  platform?: string;
  isAvailable?: boolean;
  supportedDeviceTypes?: DemoDeviceType[];
}

export interface DemoSimulatorCatalog {
  devices: SimDevice[];
  deviceTypes: DemoDeviceType[];
  runtimes: DemoRuntime[];
}

export interface DemoState {
  version: 1;
  seeded_at: string;
  server_started_at: string;
  github_login: string;
  rex_sessions: RexSessionInfo[];
  simulator_catalog: DemoSimulatorCatalog;
  workbench_activity: Record<string, WorkbenchActivity>;
}

let cachedState: DemoState | null | undefined;

export function readDemoState(): DemoState | null {
  if (!DEMO_MODE) {
    return null;
  }
  if (cachedState !== undefined) {
    return cachedState;
  }
  try {
    cachedState = JSON.parse(readFileSync(DEMO_STATE_PATH, "utf8")) as DemoState;
  } catch {
    cachedState = null;
  }
  return cachedState;
}

export function demoUnavailableMessage(what: string): string {
  return `K9 demo mode: ${what} is unavailable`;
}
