import { runCommand } from "./exec";
import { getEngineOrder } from "./rex";
import { refreshGitHubLogin } from "./settings";
import type { K9Config, SetupCheck, SetupCheckId, SetupEnvironment } from "./types";

const PROBE_TIMEOUT_MS = 5000;
const GH_LINK = "https://cli.github.com";
const ENGINE_LINK = "https://code.claude.com/docs/en/setup";
const XCODE_LINK = "https://apps.apple.com/app/xcode/id497799835";

type CheckFields = Omit<SetupCheck, "id" | "required" | "title">;

interface CheckSpec {
  id: SetupCheckId;
  required: boolean;
  title: string;
}

const SPECS: Record<SetupCheckId, CheckSpec> = {
  git: { id: "git", required: true, title: "Git" },
  gh: { id: "gh", required: true, title: "GitHub CLI" },
  gh_auth: { id: "gh_auth", required: true, title: "GitHub Sign-In" },
  rex: { id: "rex", required: true, title: "Rex" },
  engine: { id: "engine", required: true, title: "Coding Agent" },
  ripgrep: { id: "ripgrep", required: false, title: "ripgrep" },
  xcode: { id: "xcode", required: false, title: "Xcode" },
};

function result(id: SetupCheckId, fields: Partial<CheckFields> & Pick<CheckFields, "status">): SetupCheck {
  return { ...SPECS[id], detail: null, fix: null, link: null, ...fields };
}

function which(command: string): string | null {
  return Bun.which(command, { PATH: process.env.PATH || "" }) || null;
}

async function exitsCleanly(cmd: string[]): Promise<{ ok: boolean; stdout: string }> {
  try {
    const res = await runCommand(cmd, { timeoutMs: PROBE_TIMEOUT_MS });
    return { ok: res.exitCode === 0, stdout: res.stdout.trim() };
  } catch {
    return { ok: false, stdout: "" };
  }
}

function raceTimeout<T>(promise: Promise<T>, ms: number, fallback: T): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<T>((resolve) => {
    timer = setTimeout(() => resolve(fallback), ms);
  });
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

function withTimeout(id: SetupCheckId, probe: () => Promise<SetupCheck>): Promise<SetupCheck> {
  const status = SPECS[id].required ? "missing" : "warning";
  const run = probe().catch((err) =>
    result(id, { status, detail: err instanceof Error ? err.message : String(err) })
  );
  return raceTimeout(
    run,
    PROBE_TIMEOUT_MS + 500,
    result(id, { status, detail: `The check did not finish within ${PROBE_TIMEOUT_MS / 1000} seconds` })
  );
}

async function probeGit(developerTools: Promise<boolean>): Promise<SetupCheck> {
  if (!(await developerTools)) {
    return result("git", { status: "missing", fix: "xcode-select --install" });
  }
  const version = await exitsCleanly(["git", "--version"]);
  return version.ok
    ? result("git", { status: "ok", detail: version.stdout.split("\n")[0] || null })
    : result("git", { status: "missing", fix: "xcode-select --install" });
}

async function probeGh(): Promise<SetupCheck> {
  const path = which("gh");
  return path
    ? result("gh", { status: "ok", detail: path })
    : result("gh", { status: "missing", fix: "brew install gh", link: GH_LINK });
}

async function probeGhAuth(): Promise<SetupCheck> {
  if (!which("gh")) {
    return result("gh_auth", { status: "missing", detail: "Install GitHub CLI first" });
  }
  const started = Date.now();
  const status = await exitsCleanly(["gh", "auth", "status", "--hostname", "github.com"]);
  if (!status.ok) {
    return result("gh_auth", { status: "missing", fix: "gh auth login" });
  }
  const remaining = Math.max(0, PROBE_TIMEOUT_MS - (Date.now() - started));
  const login = await raceTimeout(refreshGitHubLogin(), remaining, null);
  return result("gh_auth", { status: "ok", detail: login ? `Signed in as ${login}` : null });
}

async function probeRex(): Promise<SetupCheck> {
  const path = which("rex");
  return path
    ? result("rex", { status: "ok", detail: path })
    : result("rex", { status: "missing", detail: "Install Rex and open it once." });
}

async function probeEngine(config: K9Config): Promise<SetupCheck> {
  const names = Object.keys(config.executor.engines);
  const found = names.filter((name) => {
    const command = config.executor.engines[name]?.command;
    return typeof command === "string" && command !== "" && which(command) !== null;
  });
  if (found.length === 0) {
    return result("engine", {
      status: "missing",
      detail: names.length > 0 ? `None of ${names.join(", ")} was found on PATH` : "No coding agents are configured",
      link: ENGINE_LINK,
    });
  }
  const active = config.executor.active_engine;
  if (found.includes(active)) {
    return result("engine", { status: "ok", detail: found.join(", ") });
  }
  const fallback = getEngineOrder(config).find((name) => found.includes(name));
  return result("engine", {
    status: "warning",
    detail: fallback
      ? `${active} was not found; K9 falls back to ${fallback}`
      : `${active} was not found, and ${found.join(", ")} is not in the fallback list`,
  });
}

async function probeRipgrep(): Promise<SetupCheck> {
  const path = which("rg");
  return path
    ? result("ripgrep", { status: "ok", detail: path })
    : result("ripgrep", {
        status: "warning",
        detail: "The K9 Agent uses it to search repositories.",
        fix: "brew install ripgrep",
      });
}

async function probeXcode(developerTools: Promise<boolean>): Promise<SetupCheck> {
  const missing = result("xcode", { status: "warning", detail: "Only needed for iOS repositories.", link: XCODE_LINK });
  if (!(await developerTools)) {
    return missing;
  }
  const simctl = await exitsCleanly(["xcrun", "simctl", "help"]);
  return simctl.ok ? result("xcode", { status: "ok" }) : missing;
}

export async function runEnvironmentCheck(config: K9Config): Promise<SetupEnvironment> {
  const developerTools = exitsCleanly(["xcode-select", "-p"]).then((res) => res.ok);
  const checks = await Promise.all([
    withTimeout("git", () => probeGit(developerTools)),
    withTimeout("gh", probeGh),
    withTimeout("gh_auth", probeGhAuth),
    withTimeout("rex", probeRex),
    withTimeout("engine", () => probeEngine(config)),
    withTimeout("ripgrep", probeRipgrep),
    withTimeout("xcode", () => probeXcode(developerTools)),
  ]);
  return { checked_at: new Date().toISOString(), checks };
}
