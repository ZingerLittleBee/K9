import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";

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
export const DB_PATH = join(K9_HOME, "state.db");
export const RUNTIME_DIR = join(K9_HOME, "runtime");
export const PID_PATH = join(RUNTIME_DIR, "k9.pid");
export const SOCK_PATH = join(RUNTIME_DIR, "k9.sock");
export const LOG_PATH = join(RUNTIME_DIR, "server.log");
export const RUNS_DIR = join(K9_HOME, "runs");
export const PROJECTS_DIR = join(K9_HOME, "projects");
export const WORKTREES_DIR = join(K9_HOME, "worktrees");
export const WORKBENCH_IMAGES_DIR = join(K9_HOME, "workbench", "images");
export const LESSONS_PATH = join(K9_HOME, "lessons.json");
export const PROJECT_ROOT = resolve(dirname(import.meta.dir), "..");
export const PROMPTS_DIR = join(PROJECT_ROOT, "prompts");

export function projectDocumentPath(projectId: string): string {
  return join(PROJECTS_DIR, projectId, "PROJECT.md");
}
