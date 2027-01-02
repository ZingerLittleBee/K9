import { realpathSync } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";

export function expandHome(inputPath: string): string {
  if (inputPath === "~") {
    return homedir();
  }
  if (inputPath.startsWith("~/")) {
    return join(homedir(), inputPath.slice(2));
  }
  return inputPath;
}

export function collapseHome(inputPath: string): string {
  const home = homedir();
  if (inputPath === home) {
    return "~";
  }
  if (inputPath.startsWith(`${home}/`)) {
    return `~/${inputPath.slice(home.length + 1)}`;
  }
  return inputPath;
}

export const K9_HOME = resolve(expandHome(process.env.K9_HOME || "~/.k9"));
export const CONFIG_PATH = join(K9_HOME, "config.toml");
export const ENV_PATH = join(K9_HOME, ".env");
export const AUTH_PATH = join(K9_HOME, "auth.json");
export const INSTALLATION_ID_PATH = join(K9_HOME, "installation-id");
export const DB_PATH = join(K9_HOME, "state.db");
export const STORE_PATH = join(K9_HOME, "store.db");
export const STATE_HOME_PATH = join(K9_HOME, "state-home");
export const BACKUPS_DIR = join(K9_HOME, "backups");
export const RUNTIME_DIR = join(K9_HOME, "runtime");
export const PID_PATH = join(RUNTIME_DIR, "k9.pid");
export const SOCK_PATH = join(RUNTIME_DIR, "k9.sock");
export const LOG_PATH = join(RUNTIME_DIR, "server.log");
export const RUNS_DIR = join(K9_HOME, "runs");
export const PROJECTS_DIR = join(K9_HOME, "projects");
export const WORKTREES_DIR = join(K9_HOME, "worktrees");
export const WORKBENCH_IMAGES_DIR = join(K9_HOME, "workbench", "images");
export const IS_STANDALONE = Bun.isStandaloneExecutable;
export const EXECUTABLE_PATH = realpathSync(process.execPath);
export const SOURCE_ROOT = IS_STANDALONE ? null : resolve(import.meta.dir, "..", "..");
export const APP_BUNDLE_PATH = IS_STANDALONE ? containingAppBundle(EXECUTABLE_PATH) : null;
export const PROMPTS_DIR = SOURCE_ROOT
  ? join(SOURCE_ROOT, "prompts")
  : resolve(dirname(EXECUTABLE_PATH), "..", "Resources", "prompts");
export const HUB_SOURCE_DIR = SOURCE_ROOT
  ? join(SOURCE_ROOT, "hub")
  : resolve(dirname(EXECUTABLE_PATH), "..", "Resources", "hub");

function containingAppBundle(executablePath: string): string | null {
  const helpersDir = dirname(executablePath);
  const contentsDir = dirname(helpersDir);
  const bundle = dirname(contentsDir);
  return basename(helpersDir) === "Helpers" && basename(contentsDir) === "Contents" && bundle.endsWith(".app")
    ? bundle
    : null;
}

export function projectDocumentPath(projectId: string): string {
  return join(PROJECTS_DIR, projectId, "PROJECT.md");
}
