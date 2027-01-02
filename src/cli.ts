#!/usr/bin/env bun
import React from "react";
import { render } from "ink";
import { existsSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import type { AuthInteraction, AuthPrompt } from "@earendil-works/pi-ai";
import {
  defaultConfig,
  ensureK9Home,
  loadConfig,
  resolveDeviceDerivedPath,
  resolveXcodeCasPath,
} from "./core/config";
import { ensureBaseApp } from "./core/base-app";
import {
  CLOUD_TEST_USAGE,
  DEFAULT_CLOUD_TEST_MAX_CONCURRENCY,
  formatCloudTestsStatusLine,
  parseCloudTestArgs,
  runCloudTest,
} from "./core/cloud-test";
import { credentialStore, credentialSummarySync } from "./core/credentials";
import { exportState, importState, openState } from "./core/state";
import { DEMO_MODE, demoUnavailableMessage } from "./core/demo";
import { apiChannelReady, getProviderOrder } from "./core/dispatcher";
import { runEnvironmentCheck } from "./core/doctor";
import { runGC } from "./core/engine";
import { runHubCommand } from "./core/hub-cli";
import {
  getServerStatus,
  sendIpcRequest,
  startServerDetached,
  stopServer,
} from "./core/ipc";
import { printMemoryEntry, printMemoryReport, printMemoryUndo } from "./core/memory-report";
import {
  APP_BUNDLE_PATH,
  AUTH_PATH,
  CONFIG_PATH,
  ENV_PATH,
  EXECUTABLE_PATH,
  K9_HOME,
  LOG_PATH,
  RUNS_DIR,
  SOURCE_ROOT,
  collapseHome,
  expandHome,
} from "./core/paths";
import {
  PROJECT_DOCUMENT_INLINE_LIMIT,
  legacyRepo,
  listRepos,
  readProjectInstructions,
  repoForCwd,
  repoUrlMarker,
  resolveRepoSelector,
  scopeConfig,
  summarizeProjects,
} from "./core/projects";
import { runServerDaemon } from "./core/server";
import { taskState } from "./core/task-state";
import { ensureSubscriptionChannel, type SettingsPayload, type SettingsProject } from "./core/settings";
import {
  abortablePrompt,
  channelReadiness,
  channelStatusText,
  loginControl,
  loginErrorMessage,
  loginSubscription,
  requireSubscription,
  type SubscriptionDef,
} from "./core/subscriptions";
import type {
  K9Config,
  MemoryReport,
  MemoryUndo,
  ProjectConfig,
  RepoPolicy,
  RepoScopedConfig,
  SetupCheck,
} from "./core/types";
import { K9_VERSION } from "./core/version";
import { DEFAULT_DEMO_HOME, runDemo, stopDemo } from "./demo/command";
import { App } from "./tui/App";
import { formatAge } from "./tui/format";
import { createIpcWebBackend, startWebConsoleServer } from "./web/server";

function printHelp(): void {
  const appUsage = SOURCE_ROOT
    ? "k9 app [--rebuild]              Launch native macOS K9.app (builds if missing)"
    : "k9 app                          Open K9.app (starts the server if stopped)";
  const demoUsage = SOURCE_ROOT
    ? `  k9 demo [--home PATH] [--app] [--lang CODE]  Reseed a demo home (default ~/.k9-demo) and start its server; --app opens K9.app on it
  k9 demo stop [--home PATH]      Stop the server of a demo home
`
    : "";
  console.log(`K9 - Local macOS automation board and orchestrator for GitHub repositories

Usage:
  k9                              Open TUI board (auto-starts server if stopped)
  ${appUsage}
  k9 web [--host HOST] [--port PORT] [--demo] [--home PATH] [--reseed] [--open]
                                  Start mobile-friendly local Web Console (default 127.0.0.1:9099)
  k9 server start [--web] [--host HOST] [--port PORT]  Start persistent background server
  k9 server stop                  Stop server (connected TUI boards exit automatically)
  k9 server status                Show server and queue status
  k9 server logs                  Print recent server logs
  k9 pr <number> [--repo KEY] [--engine NAME]  Screen and enqueue PR verification and takeover workflow
  k9 issue <number> [--repo KEY] [--engine N]  Screen and enqueue issue triage / bug repro
  k9 local <branch> [--repo KEY] [--engine N]  Enqueue a local git branch for Pre-PR verification
  k9 task <title> [instructions] [--instructions TEXT] [--instructions-file PATH] [--repo KEY] [--engine NAME] [--base BRANCH] [--simulator]
                                  Dispatch an ad-hoc task in a fresh worktree (alias: k9 adhoc)
  k9 merge-local <task_id> [--method squash|merge|rebase] [--message TEXT] [--delete-branch]
                                  Merge a completed local/ad-hoc/evaluation branch into base_branch
  k9 projects                     List projects, repositories and shared document paths
  k9 project list [--json]        List projects with their state and the policy in effect
  k9 project show <id> [--json]   Show one project with its repositories and where each policy value comes from
  k9 project pause <id>           Pause a project; only runs you start yourself still run there
  k9 project resume <id> [--skip-backlog]
                                  Resume it; --skip-backlog leaves alone what came in during the pause
  k9 project cloud-test <id> <cloud|local|default>
                                  Set cloud test offload for a project (default uses cloud for iOS, off for others)
  k9 babysit <task_id>            Run tier-major babysit step on a PR task
  k9 run <task_id> [--engine N]   Approve a needs_decision/on_hold task to run in Rex
  k9 progress <id> <pct> <step>   Report live progress for an active task
  k9 preview start|stop|status <task_id>  Start, stop or inspect a web task's preview server
  k9 open <task_id>               Open HTML report for a task (e.g. pr-456)
  k9 approve <draft_id>           Approve and publish a pending GitHub draft
  k9 gc                           Clean up Rex sessions and worktrees for merged/closed items
  k9 export <file>                Write a copy of the tasks, runs and drafts K9 keeps into a SQLite file
  k9 import <file>                Replace what K9 keeps with such a file (server stopped)
  k9 cache base-app --repo PATH --base REF [--sim-destination DEST | --udid UDID] [--scheme NAME]
                                  Return a cached baseline .app bundle for before-screenshots (builds lazily on miss)
  k9 cloud-test [--repo DIR] [--cmd CMD] [--model NAME] [--dirty] [--force] [--max-concurrency N] [--timeout SEC] [--poll SEC] [--keep-branch] [--json] [-- CMD...]
                                  Run a shell command in a Grok cloud agent and return its exit code and output
  k9 hub [status|deploy [--new-key]|link|invite <machine>|join]
                                  See the runs of your machines from anywhere, through a hub on your Cloudflare account
  k9 audit-disk                   Audit worktree, Simulator, and DerivedData disk usage
  k9 memory list [--all]          Show what K9 learned for later agent runs
  k9 memory show <id>             Show one learned note with its evidence
  k9 memory undo <batch>          Take back everything one memory batch changed
  k9 login [chatgpt] [--activate]  Sign in with ChatGPT (Plus or Pro) for the API channel
  k9 logout [chatgpt]             Sign out of ChatGPT
  k9 doctor                       Check this Mac's tools, the API channel and repositories
  k9 config                       Show config and secret file paths and API channel readiness
${demoUsage}  k9 version                      Print the K9 version
`);
}

function parseFlag(args: string[], flag: string): string | null {
  const idx = args.indexOf(flag);
  if (idx >= 0 && idx + 1 < args.length) {
    return args[idx + 1];
  }
  return null;
}

function flagValueOrExit(args: string[], flag: string): string | null {
  if (!args.includes(flag)) {
    return null;
  }
  const value = parseFlag(args, flag);
  if (!value || value.startsWith("--")) {
    console.error(`${flag} needs a value`);
    process.exit(1);
  }
  return value;
}

function parseCommandArgs(
  args: string[],
  valueFlags: readonly string[],
  boolFlags: readonly string[],
  freeTextFlags: readonly string[] = []
): { positionals: string[]; values: Map<string, string>; flags: Set<string> } {
  const positionals: string[] = [];
  const values = new Map<string, string>();
  const flags = new Set<string>();
  const valueSet = new Set(valueFlags);
  const boolSet = new Set(boolFlags);
  const freeTextSet = new Set(freeTextFlags);
  let afterDoubleDash = false;
  for (let i = 1; i < args.length; i++) {
    const token = args[i];
    if (!afterDoubleDash && token === "--") {
      afterDoubleDash = true;
      continue;
    }
    if (!afterDoubleDash && token.startsWith("--")) {
      if (boolSet.has(token)) {
        flags.add(token);
        continue;
      }
      if (valueSet.has(token)) {
        const next = args[i + 1];
        if (next === undefined || (!freeTextSet.has(token) && (!next || next.startsWith("--")))) {
          throw new Error(`${token} needs a value`);
        }
        values.set(token, next);
        i += 1;
        continue;
      }
      throw new Error(`Unknown option: ${token}`);
    }
    positionals.push(token);
  }
  return { positionals, values, flags };
}

const DEMO_USAGE = `Usage: k9 demo [--home PATH] [--app] [--lang CODE]
       k9 demo stop [--home PATH]`;

const WEB_USAGE = `Usage: k9 web [--host HOST] [--port PORT] [--demo] [--home PATH] [--reseed] [--open]`;

async function runWebCommand(args: string[]): Promise<void> {
  if (args.includes("-h") || args.includes("--help")) {
    console.log(WEB_USAGE);
    return;
  }
  let parsed: { positionals: string[]; values: Map<string, string>; flags: Set<string> };
  try {
    parsed = parseCommandArgs(
      args,
      ["--host", "--port", "--home"],
      ["--demo", "--reseed", "--open"]
    );
  } catch (err) {
    console.error(err instanceof Error ? err.message : String(err));
    console.error(WEB_USAGE);
    process.exit(1);
  }
  if (parsed.positionals.length > 0) {
    console.error(WEB_USAGE);
    process.exit(1);
  }

  const hostFlag = parsed.values.get("--host")?.trim();
  const portFlag = parsed.values.get("--port")?.trim();
  const homeFlag = parsed.values.get("--home")?.trim() ?? null;
  const demoFlag = parsed.flags.has("--demo");
  const reseedFlag = parsed.flags.has("--reseed");
  const openFlag = parsed.flags.has("--open");

  if (portFlag !== undefined) {
    const parsedPort = Number(portFlag);
    if (!Number.isInteger(parsedPort) || parsedPort < 0 || parsedPort > 65535) {
      console.error(`Invalid --port "${portFlag}". Use an integer between 0 and 65535`);
      process.exit(1);
    }
  }

  if (reseedFlag && !demoFlag) {
    console.error("--reseed requires --demo");
    process.exit(1);
  }

  if (demoFlag) {
    const targetHome = resolve(expandHome(homeFlag ?? DEFAULT_DEMO_HOME));
    const alreadySeeded =
      existsSync(join(targetHome, "demo.json")) &&
      (existsSync(join(targetHome, "state.db")) || existsSync(join(targetHome, "store.db")));
    if (reseedFlag || !alreadySeeded) {
      runDemo({ home: homeFlag, app: false, lang: null });
    }
    const childArgs = ["web"];
    if (hostFlag) childArgs.push("--host", hostFlag);
    if (portFlag !== undefined) childArgs.push("--port", portFlag);
    if (openFlag) childArgs.push("--open");
    const cmd = SOURCE_ROOT
      ? [process.execPath, join(SOURCE_ROOT, "src", "cli.ts"), ...childArgs]
      : [EXECUTABLE_PATH, ...childArgs];
    const proc = Bun.spawn(cmd, {
      cwd: SOURCE_ROOT ?? targetHome,
      env: { ...process.env, K9_HOME: targetHome },
      stdin: "inherit",
      stdout: "inherit",
      stderr: "inherit",
    });
    const forward = (signal: NodeJS.Signals) => {
      try {
        proc.kill(signal);
      } catch {}
    };
    process.on("SIGINT", () => forward("SIGINT"));
    process.on("SIGTERM", () => forward("SIGTERM"));
    const code = await proc.exited;
    process.exit(code);
  }

  if (homeFlag) {
    console.error("--home is only supported with --demo (or set K9_HOME directly)");
    process.exit(1);
  }

  ensureK9Home();
  let cfg: K9Config;
  try {
    cfg = loadConfig();
  } catch {
    cfg = defaultConfig();
  }

  const host = hostFlag || cfg.web.host;
  const port = portFlag !== undefined ? Number(portFlag) : cfg.web.port;

  const { pid, alreadyRunning } = await startServerDetached();
  if (!alreadyRunning) {
    console.log(`Started K9 server (pid=${pid})`);
  }

  const backend = createIpcWebBackend();
  let handle: ReturnType<typeof startWebConsoleServer>;
  try {
    handle = startWebConsoleServer(backend, { host, port });
  } catch (err) {
    backend.close?.();
    console.error(
      `Failed to start K9 Web Console on ${host}:${port}: ${err instanceof Error ? err.message : String(err)}`
    );
    process.exit(1);
  }

  console.log("");
  console.log(`K9 Web Console (${DEMO_MODE ? "demo mode" : "live"})`);
  console.log(`  Home:    ${collapseHome(K9_HOME)}`);
  console.log(`  Local:   ${handle.localUrl}`);
  for (const lanUrl of handle.lanUrls) {
    console.log(`  Network: ${lanUrl}`);
  }
  if (handle.lanUrls.length === 0 && (host === "127.0.0.1" || host === "localhost")) {
    console.log("  Tip:     pass --host 0.0.0.0 to access from a phone on your local network");
  }
  console.log("Press Ctrl+C to stop.");

  if (openFlag) {
    openInBrowser(handle.localUrl);
  }

  await new Promise<void>((resolveStop) => {
    let stopping = false;
    const stop = () => {
      if (stopping) return;
      stopping = true;
      handle.stop();
      resolveStop();
    };
    process.on("SIGINT", stop);
    process.on("SIGTERM", stop);
  });
}

function runDemoCommand(args: string[]): void {
  if (args.includes("-h") || args.includes("--help")) {
    console.log(DEMO_USAGE);
    return;
  }
  const stop = args[1] === "stop";
  for (let i = stop ? 2 : 1; i < args.length; i++) {
    const token = args[i];
    if (token === "--home" || (!stop && token === "--lang")) {
      i++;
    } else if (stop || token !== "--app") {
      console.error(DEMO_USAGE);
      process.exit(1);
    }
  }
  const home = flagValueOrExit(args, "--home");
  if (stop) {
    stopDemo(home);
    return;
  }
  runDemo({ home, app: args.includes("--app"), lang: flagValueOrExit(args, "--lang") });
}

function resolveCliRepo(args: string[]): RepoScopedConfig {
  const cfg = loadConfig();
  const flagIndex = args.indexOf("--repo");
  if (flagIndex >= 0) {
    const value = args[flagIndex + 1];
    if (!value || value.startsWith("--")) {
      throw new Error("--repo needs a repository key or owner/name");
    }
    return resolveRepoSelector(cfg, value);
  }
  const here = repoForCwd(cfg, process.cwd());
  if (here) {
    return scopeConfig(cfg, here.key);
  }
  const repos = listRepos(cfg);
  if (repos.length > 1) {
    throw new Error(
      `Several repositories are configured (${repos.map((repo) => repo.key).join(", ")}). Pass --repo <key> or run this command inside a repository checkout`
    );
  }
  return resolveRepoSelector(cfg, undefined);
}

function cliRepoOrExit(args: string[]): RepoScopedConfig {
  try {
    return resolveCliRepo(args);
  } catch (err) {
    console.error(err instanceof Error ? err.message : String(err));
    process.exit(1);
  }
}

function documentState(project: ProjectConfig): string {
  try {
    const doc = readProjectInstructions(project);
    if (!doc.exists) return "not created yet";
    if (doc.total_chars === 0) return "empty";
    return doc.truncated
      ? `${doc.total_chars} characters, agents get the first ${PROJECT_DOCUMENT_INLINE_LIMIT}`
      : `${doc.total_chars} characters`;
  } catch (err) {
    return `unreadable: ${err instanceof Error ? err.message : String(err)}`;
  }
}

function printProjects(cfg: K9Config): void {
  if (cfg.projects.length === 0) {
    console.log(
      `No projects are configured. Add one in K9.app Settings > Projects, or write [projects.<id>] tables in ${CONFIG_PATH}`
    );
  }
  for (const project of cfg.projects) {
    console.log(`${project.name} (${project.id})${project.description ? `  ${project.description}` : ""}`);
    console.log(`  document: ${collapseHome(project.instructions_path)} (${documentState(project)})`);
    if (!project.description) {
      console.log("  no description: add one in Settings > Projects so triage and briefs know what the product is");
    }
    if (project.repos.length === 0) {
      console.log("  no repositories");
    }
    const keyWidth = Math.max(0, ...project.repos.map((repo) => repo.key.length));
    const slugWidth = Math.max(0, ...project.repos.map((repo) => repo.repo.length));
    for (const repo of project.repos) {
      console.log(
        `  ${repo.key.padEnd(keyWidth)}  ${repo.repo.padEnd(slugWidth)}  ${repo.platform.padEnd(7)}  ${repo.base_branch}  ${collapseHome(repo.repo_path)}${repo.role ? `  [${repo.role}]` : ""}${!repo.github_sync ? "  (local workflow)" : ""}${repo.legacy_task_ids ? "  (legacy task ids)" : ""}`
      );
      console.log(`  ${" ".repeat(keyWidth)}  worktrees: ${collapseHome(repo.worktree_root)}`);
    }
  }
  if (cfg.config_layout === "legacy") {
    console.log("Layout: root keys (one implicit project). The first project edit in Settings rewrites them as [projects.*] tables.");
  }
  for (const problem of cfg.config_problems) {
    console.log(`Config problem: ${problem}`);
  }
}

const PROJECT_USAGE = `Usage: k9 project list [--json]
       k9 project show <id> [--json]
       k9 project pause <id>
       k9 project resume <id> [--skip-backlog]
       k9 project cloud-test <id> <cloud|local|default>`;

function onOff(value: boolean): string {
  return value ? "on" : "off";
}

function pauseText(project: SettingsProject): string {
  if (!project.paused) return "active";
  if (!project.paused_since) return "paused";
  return `paused since ${new Date(project.paused_since).toLocaleString()} (${formatAge(project.paused_since)})`;
}

function repoPolicyText(repo: RepoPolicy): string {
  return [
    `autonomy ${repo.effective_autonomy_level} (${repo.autonomy_level_source})`,
    `auto-ship ${onOff(repo.effective_auto_ship_after_gates)} (${repo.auto_ship_after_gates_source})`,
    `engine ${repo.effective_engine} (${repo.engine_source})`,
    `cloud-test ${repo.effective_cloud_test} (${repo.cloud_test_source})`,
  ].join(", ");
}

function printProjectList(projects: SettingsProject[]): void {
  if (projects.length === 0) {
    console.log("No projects are configured. Add one in K9.app Settings > Projects");
  }
  for (const project of projects) {
    console.log(`${project.name} (${project.id})  ${pauseText(project)}`);
    if (project.repos.length === 0) {
      console.log("  no repositories");
    }
    for (const repo of project.repos) {
      console.log(`  ${repo.key}  ${repo.repo}  ${repoPolicyText(repo)}`);
    }
  }
}

function printProject(project: SettingsProject): void {
  const own = [
    project.autonomy_level ? `autonomy ${project.autonomy_level}` : "",
    project.auto_ship_after_gates === null ? "" : `auto-ship ${onOff(project.auto_ship_after_gates)}`,
    project.engine ? `engine ${project.engine}` : "",
    project.cloud_test ? `cloud-test ${project.cloud_test}` : "",
  ].filter(Boolean);
  console.log(`${project.name} (${project.id})`);
  console.log(`  state:       ${pauseText(project)}`);
  console.log(`  description: ${project.description || "(none)"}`);
  console.log(`  document:    ${project.instructions_path} (${project.instructions_chars} characters)`);
  console.log(`  policy set:  ${own.join(", ") || "none, everything is inherited"}`);
  for (const repo of project.repos) {
    console.log(`  ${repo.key}  ${repo.repo}${repo.role ? `  [${repo.role}]` : ""}`);
    console.log(`    policy:    ${repoPolicyText(repo)}`);
    console.log(`    platform:  ${repo.platform}, base branch ${repo.base_branch}, GitHub sync ${onOff(repo.github_sync)}`);
    console.log(`    clone:     ${repo.repo_path}${repo.repo_path_ok ? "" : " (not found)"}`);
    console.log(`    worktrees: ${repo.worktree_root}`);
    console.log(`    tasks:     ${repo.open_task_count} open`);
  }
}

async function runProjectCommand(args: string[]): Promise<void> {
  const fail = (message: string): never => {
    console.error(message);
    process.exit(1);
  };
  const sub = args[0];
  const boolFlags = sub === "list" || sub === "show" ? ["--json"] : sub === "resume" ? ["--skip-backlog"] : [];
  let parsed: ReturnType<typeof parseCommandArgs>;
  try {
    parsed = parseCommandArgs(args, [], boolFlags);
  } catch (err) {
    return fail(`${err instanceof Error ? err.message : String(err)}\n${PROJECT_USAGE}`);
  }
  const { positionals, flags } = parsed;
  const expectedArgs = sub === "list" ? 0 : sub === "cloud-test" ? 2 : 1;
  if (!["list", "show", "pause", "resume", "cloud-test"].includes(sub) || positionals.length !== expectedArgs) {
    return fail(PROJECT_USAGE);
  }
  const request = async (action: "settings_get" | "settings_upsert_project", payload: Record<string, unknown>) => {
    const res = await sendIpcRequest(action, payload, 60000).catch((err: Error) => ({ ok: false, error: err.message, data: null }));
    return res.ok ? (res.data as SettingsPayload) : fail(res.error || `${action} failed`);
  };
  const { projects, server } = await request("settings_get", { probe_github: false });
  if (sub === "list") {
    if (flags.has("--json")) {
      console.log(JSON.stringify({ projects }, null, 2));
    } else {
      printProjectList(projects);
    }
    return;
  }
  const id = positionals[0];
  const project = projects.find((entry) => entry.id === id);
  if (!project) {
    return fail(`Unknown project: ${id}. Configured: ${projects.map((entry) => entry.id).join(", ") || "none"}`);
  }
  if (sub === "show") {
    if (flags.has("--json")) {
      console.log(JSON.stringify(project, null, 2));
    } else {
      printProject(project);
    }
    return;
  }
  if (sub === "cloud-test") {
    const mode = positionals[1];
    if (mode !== "cloud" && mode !== "local" && mode !== "default") {
      return fail(`Invalid cloud-test mode "${mode}". Use cloud, local, or default.\n${PROJECT_USAGE}`);
    }
    const updated = await request("settings_upsert_project", {
      id,
      cloud_test: mode === "default" ? null : mode,
    });
    const updatedProject = updated.projects.find((entry) => entry.id === id);
    console.log(
      mode === "default"
        ? `Reset cloud-test for ${project.name} (${id}) to default.`
        : `Set cloud-test for ${project.name} (${id}) to ${mode}.`
    );
    if (updatedProject) {
      for (const repo of updatedProject.repos) {
        console.log(`  ${repo.key}: cloud-test ${repo.effective_cloud_test} (${repo.cloud_test_source})`);
      }
    }
    return;
  }
  const pausing = sub === "pause";
  if (project.paused === pausing) {
    console.log(`${project.name} (${id}) is ${pausing ? `already ${pauseText(project)}` : "not paused"}`);
    return;
  }
  const skipBacklog = flags.has("--skip-backlog");
  await request("settings_upsert_project", {
    id,
    paused: pausing,
    ...(skipBacklog ? { skip_backlog: true } : {}),
  });
  if (pausing) {
    console.log(`Paused ${project.name} (${id}). Only runs you start yourself still run there. Resume it with: k9 project resume ${id}`);
    return;
  }
  const pausedFor = project.paused_since ? ` after ${formatAge(project.paused_since)}` : "";
  const continues = server.paused ? "K9 continues what it held back once you resume polling" : "K9 continues what it held back";
  console.log(`Resumed ${project.name} (${id})${pausedFor}. ${continues}.`);
  console.log(
    skipBacklog
      ? "PRs, issues and comments that came in during the pause are left alone. New commits on PRs K9 already tracks are screened."
      : "It also handles the PRs, issues and comments that came in during the pause. To leave those alone, resume with --skip-backlog."
  );
}

interface ChannelLine {
  name: string;
  type: string;
  model: string;
  ready: boolean;
  status: string;
}

function channelLines(cfg: K9Config): ChannelLine[] {
  const order = getProviderOrder(cfg);
  const names = [...order, ...Object.keys(cfg.dispatcher.providers).filter((name) => !order.includes(name))];
  return names.map((name) => {
    const provider = cfg.dispatcher.providers[name];
    return {
      name,
      type: String(provider.type ?? ""),
      model: String(provider.model ?? ""),
      ready: channelReadiness(provider).ready,
      status: channelStatusText(provider),
    };
  });
}

function formatChannelLines(lines: ChannelLine[], prefix: (line: ChannelLine) => string): string[] {
  const nameWidth = Math.max(0, ...lines.map((line) => line.name.length));
  const typeWidth = Math.max(0, ...lines.map((line) => line.type.length));
  const modelWidth = Math.max(0, ...lines.map((line) => line.model.length));
  return lines.map(
    (line) =>
      `${prefix(line)}${line.name.padEnd(nameWidth)}  ${line.type.padEnd(typeWidth)}  ${line.model.padEnd(modelWidth)}  ${line.status}`
  );
}

const CHECK_MARKS: Record<SetupCheck["status"], string> = { ok: "✓", warning: "!", missing: "✗" };

function printCheck(mark: string, title: string, detail: string | null, fix: string | null, link: string | null): void {
  console.log(`${mark} ${title}${detail ? `  ${detail}` : ""}`);
  if (fix) {
    console.log(`    run: ${fix}`);
  }
  if (link) {
    console.log(`    see: ${link}`);
  }
}

async function runDoctor(): Promise<void> {
  let cfg: K9Config | null = null;
  let configError: string | null = null;
  try {
    cfg = loadConfig();
  } catch (err) {
    configError = err instanceof Error ? err.message : String(err);
  }
  console.log("Checked from this terminal; K9.app starts its server with your login shell's environment.");
  console.log("");
  let missing = 0;
  if (configError !== null) {
    missing += 1;
    printCheck("✗", "config.toml", `${collapseHome(CONFIG_PATH)} could not be read: ${configError}`, null, null);
  }
  const environment = await runEnvironmentCheck(cfg ?? defaultConfig());
  for (const check of environment.checks) {
    if (check.required && check.status === "missing") {
      missing += 1;
    }
    printCheck(CHECK_MARKS[check.status], check.title, check.detail, check.fix, check.link);
  }
  console.log("");
  if (cfg === null) {
    console.log("API channels and repositories are checked once config.toml can be read.");
    console.log("");
    console.log(`${missing} required item(s) missing.`);
    process.exit(1);
  }
  console.log("API channel:");
  const lines = channelLines(cfg);
  if (lines.length === 0) {
    console.log(`✗ No API providers are configured in ${CONFIG_PATH}`);
  }
  for (const line of formatChannelLines(lines, (entry) => `${entry.ready ? "✓" : "✗"} `)) {
    console.log(line);
  }
  if (!apiChannelReady(cfg)) {
    missing += 1;
    console.log("✗ No API provider in the active and fallback order is ready");
    console.log("    run: k9 login");
    console.log(`    or add an API key to ${collapseHome(ENV_PATH)}, or in K9.app Settings > API Providers`);
  }
  console.log("");
  const repoCount = listRepos(cfg).length;
  if (repoCount === 0) {
    printCheck("!", "Repositories", "No repositories yet. Add a project in K9.app Settings > Projects.", null, null);
  } else {
    const projects = cfg.projects.length;
    printCheck(
      "✓",
      "Repositories",
      `${projects} ${projects === 1 ? "project" : "projects"}, ${repoCount} ${repoCount === 1 ? "repository" : "repositories"}`,
      null,
      null
    );
  }
  console.log("");
  console.log(missing === 0 ? "Ready." : `${missing} required item(s) missing.`);
  process.exit(missing === 0 ? 0 : 1);
}

function subscriptionArgs(args: string[], usage: string, flags: string[]): SubscriptionDef {
  const positional = args.slice(1).filter((arg) => !arg.startsWith("-"));
  const unknownFlag = args.slice(1).find((arg) => arg.startsWith("-") && !flags.includes(arg));
  if (positional.length > 1 || unknownFlag) {
    console.error(usage);
    process.exit(1);
  }
  try {
    return requireSubscription(positional[0] ?? "chatgpt");
  } catch (err) {
    console.error(err instanceof Error ? err.message : String(err));
    process.exit(1);
  }
}

function readStdinLine(resolve: (value: string) => void): () => void {
  let buffer = "";
  const onData = (chunk: Buffer | string) => {
    buffer += chunk.toString();
    let end: number;
    while ((end = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, end).trim();
      buffer = buffer.slice(end + 1);
      if (line) {
        resolve(line);
        return;
      }
    }
  };
  const stop = () => {
    process.stdin.off("data", onData);
    process.stdin.off("end", stop);
    process.stdin.pause();
  };
  process.stdin.on("data", onData);
  process.stdin.on("end", stop);
  process.stdin.resume();
  return stop;
}

function openInBrowser(url: string): void {
  try {
    Bun.spawn(["open", url], { stdin: "ignore", stdout: "ignore", stderr: "ignore" });
  } catch {}
}

async function runLogin(args: string[]): Promise<void> {
  if (DEMO_MODE) {
    console.error(demoUnavailableMessage("sign-in"));
    process.exit(1);
  }
  const def = subscriptionArgs(args, "Usage: k9 login [chatgpt] [--activate]", ["--activate"]);
  const storeProblem = credentialStore.problemSync();
  if (storeProblem) {
    console.error(`Sign-in failed: ${storeProblem}`);
    process.exit(1);
  }
  const control = loginControl();
  const onInterrupt = () => {
    if (control.cancelled()) {
      process.exit(130);
    }
    control.cancel();
  };
  process.on("SIGINT", onInterrupt);
  let browserShown = false;
  const interaction: AuthInteraction = {
    signal: control.signal,
    notify: (event) => {
      if (event.type === "auth_url") {
        browserShown = true;
        console.log("Opening your browser. If it does not open, visit:");
        console.log(`  ${event.url}`);
        console.log("Waiting for the browser... (paste the final redirect URL here if the browser cannot reach this Mac)");
        openInBrowser(event.url);
      } else if (event.type === "device_code") {
        browserShown = true;
        console.log(`Open ${event.verificationUri} and enter the code ${event.userCode}`);
        openInBrowser(event.verificationUri);
      } else {
        console.log(event.message);
      }
    },
    prompt: (prompt: AuthPrompt) => {
      if (prompt.type !== "manual_code" || !browserShown) {
        console.log(prompt.message);
        if (prompt.type === "select") {
          for (const option of prompt.options) {
            console.log(`  ${option.id}  ${option.label}`);
          }
        }
      }
      return abortablePrompt([prompt.signal, control.signal], readStdinLine);
    },
  };
  console.log(`Signing in with ${def.label} (${def.plan}).`);
  try {
    await loginSubscription(def, interaction);
  } catch (err) {
    control.dispose();
    process.off("SIGINT", onInterrupt);
    console.error(control.cancelled() ? "Sign-in cancelled." : `Sign-in failed: ${loginErrorMessage(err, control)}`);
    process.exit(1);
  }
  control.dispose();
  process.off("SIGINT", onInterrupt);
  const account = credentialSummarySync(def.pi_provider).account;
  const who = account ? ` as ${account}` : "";
  try {
    const outcome = ensureSubscriptionChannel(def.id, { activate: args.includes("--activate"), log: () => {} });
    const cfg = loadConfig();
    const model = cfg.dispatcher.providers[outcome.channel]?.model ?? def.default_model;
    console.log(
      outcome.active
        ? `Signed in with ${def.label}${who}. Channel "${outcome.channel}" (${model}) is active.`
        : `Signed in with ${def.label}${who}. Channel "${outcome.channel}" (${model}) is ready; the active channel is still "${cfg.dispatcher.active_provider}".`
    );
  } catch (err) {
    console.error(
      `Signed in with ${def.label}${who}, but the channel could not be set up: ${err instanceof Error ? err.message : String(err)}`
    );
    process.exit(1);
  }
  process.exit(0);
}

async function runLogout(args: string[]): Promise<void> {
  if (DEMO_MODE) {
    console.error(demoUnavailableMessage("sign-out"));
    process.exit(1);
  }
  const def = subscriptionArgs(args, "Usage: k9 logout [chatgpt]", []);
  try {
    await credentialStore.delete(def.pi_provider);
  } catch (err) {
    console.error(`Sign-out failed: ${err instanceof Error ? err.message : String(err)}`);
    process.exit(1);
  }
  console.log(`Signed out of ${def.label}.`);
}

async function runBoard(): Promise<void> {
  const { pid, alreadyRunning } = await startServerDetached();
  if (!alreadyRunning) {
    console.log(`Started K9 server (pid=${pid})`);
  }

  let shutdownReason: string | null = null;
  const instance = render(
    React.createElement(App, {
      onServerExit: (reason: string) => {
        shutdownReason = reason;
      },
    })
  );

  await instance.waitUntilExit();
  if (shutdownReason) {
    console.log(`\n${shutdownReason}. TUI exited.`);
  }
  process.exit(0);
}

function resolveAppPath(rebuild: boolean): string {
  if (SOURCE_ROOT) {
    const appPath = join(SOURCE_ROOT, "macos", "build", "K9.app");
    if (rebuild || !existsSync(appPath)) {
      console.log("Building K9.app...");
      const build = Bun.spawnSync(["make", "app"], {
        cwd: SOURCE_ROOT,
        stdin: "inherit",
        stdout: "inherit",
        stderr: "inherit",
      });
      if (build.exitCode !== 0 || !existsSync(appPath)) {
        console.error("Failed to build K9.app.");
        process.exit(build.exitCode || 1);
      }
    }
    return appPath;
  }
  if (rebuild) {
    console.error("k9 app --rebuild builds K9.app from a source checkout; this k9 is a release build. Run it from the K9 repository instead.");
    process.exit(1);
  }
  if (!APP_BUNDLE_PATH) {
    console.error(`k9 app opens the K9.app that contains this k9, but ${EXECUTABLE_PATH} is not inside K9.app/Contents/Helpers.`);
    process.exit(1);
  }
  return APP_BUNDLE_PATH;
}

async function main(): Promise<void> {
  const args = process.argv.slice(2);
  const cmd = args[0];

  if (cmd === "-v" || cmd === "--version" || cmd === "version") {
    console.log(K9_VERSION);
    return;
  }

  if (cmd === "demo") {
    runDemoCommand(args);
    return;
  }

  if (cmd === "web") {
    await runWebCommand(args);
    return;
  }

  if (cmd === "hub") {
    try {
      await runHubCommand(args.slice(1));
    } catch (err) {
      console.error(err instanceof Error ? err.message : String(err));
      process.exit(1);
    }
    return;
  }

  if (cmd === "cloud-test") {
    let parsed: ReturnType<typeof parseCloudTestArgs>;
    try {
      parsed = parseCloudTestArgs(args.slice(1));
    } catch (err) {
      console.error(err instanceof Error ? err.message : String(err));
      console.error(CLOUD_TEST_USAGE);
      process.exit(1);
    }
    if (parsed.help) {
      console.log(CLOUD_TEST_USAGE);
      return;
    }
    const controller = new AbortController();
    const onSignal = () => controller.abort();
    process.on("SIGINT", onSignal);
    process.on("SIGTERM", onSignal);
    try {
      const result = await runCloudTest({
        repo: parsed.repo,
        cmd: parsed.cmd,
        model: parsed.model,
        dirty: parsed.dirty,
        force: parsed.force,
        maxConcurrency: parsed.maxConcurrency,
        timeoutSec: parsed.timeoutSec,
        pollSec: parsed.pollSec,
        keepBranch: parsed.keepBranch,
        signal: controller.signal,
      });
      if (parsed.json) {
        console.log(JSON.stringify(result, null, 2));
      } else {
        if (result.output) {
          process.stdout.write(result.output.endsWith("\n") ? result.output : `${result.output}\n`);
        }
        if (result.error) {
          console.error(result.error);
        }
      }
      process.exit(result.exitCode);
    } finally {
      process.off("SIGINT", onSignal);
      process.off("SIGTERM", onSignal);
    }
  }

  ensureK9Home();

  if (!cmd) {
    await runBoard();
    return;
  }

  if (cmd === "-h" || cmd === "--help" || cmd === "help") {
    printHelp();
    return;
  }

  if (cmd === "app") {
    const appPath = resolveAppPath(args.includes("--rebuild"));
    try {
      await startServerDetached();
    } catch {}
    const launch = Bun.spawnSync(["open", appPath], {
      stdin: "ignore",
      stdout: "inherit",
      stderr: "inherit",
    });
    if (launch.exitCode !== 0) {
      console.error(`Failed to open ${appPath}`);
      process.exit(launch.exitCode || 1);
    }
    console.log(`Launched ${appPath}`);
    return;
  }

  if (cmd === "server") {
    const sub = args[1];
    if (sub === "__run") {
      await runServerDaemon();
      return;
    }
    if (sub === "start") {
      const webEnabled = args.includes("--web");
      const webHost = flagValueOrExit(args, "--host");
      const webPort = flagValueOrExit(args, "--port");
      if (webPort !== null) {
        const parsedPort = Number(webPort);
        if (!Number.isInteger(parsedPort) || parsedPort < 0 || parsedPort > 65535) {
          console.error(`Invalid --port "${webPort}". Use an integer between 0 and 65535`);
          process.exit(1);
        }
      }
      const extraEnv: Record<string, string> | undefined =
        webEnabled || webHost || webPort
          ? {
              ...(webEnabled ? { K9_WEB_ENABLED: "1" } : {}),
              ...(webHost ? { K9_WEB_HOST: webHost } : {}),
              ...(webPort ? { K9_WEB_PORT: webPort } : {}),
            }
          : undefined;
      const res = await startServerDetached(extraEnv);
      console.log(
        res.alreadyRunning
          ? `K9 server is already running (pid=${res.pid})`
          : `K9 server started (pid=${res.pid})`
      );
      return;
    }
    if (sub === "stop") {
      const stopped = await stopServer();
      console.log(stopped ? "K9 server stopped." : "K9 server was not running.");
      return;
    }
    if (sub === "status") {
      const snap = await getServerStatus();
      if (!snap) {
        console.log("K9 server: STOPPED");
        process.exit(1);
      }
      const activeTasks = snap.tasks.filter((t) => t.status !== "archived");
      const running = activeTasks.filter(
        (t) => t.status === "running" || t.status === "awaiting_input"
      ).length;
      const awaitingInput = activeTasks.filter((t) => t.status === "awaiting_input").length;
      const yours = activeTasks.filter((t) => taskState(t).state_owner === "you").length;
      console.log(`K9 server: RUNNING (pid=${snap.pid})`);
      const projects = snap.projects ?? [];
      if (projects.length === 0) {
        console.log(`Repo: ${snap.repo || "(none configured)"}`);
      }
      for (const project of projects) {
        console.log(
          `Project ${project.id}: ${project.repos.map((repo) => `${repo.key} (${repo.repo})`).join(", ") || "no repositories"}`
        );
      }
      for (const problem of snap.config_problems ?? []) {
        console.log(`Config problem: ${problem}`);
      }
      console.log(`API provider: ${snap.active_provider} (${snap.available_providers.join(", ")})`);
      console.log(`Rex engine: ${snap.active_engine} (${snap.available_engines.join(", ")})`);
      console.log(
        `Tasks: ${activeTasks.length} active (${yours} waiting on you, ${running}/${snap.max_concurrency} running${awaitingInput > 0 ? `, ${awaitingInput} awaiting input` : ""})`
      );
      console.log(`Pending drafts: ${snap.drafts.length}`);
      console.log(`Simulators: ${snap.simulators.map((s) => `${s.name}(${s.task_id || "idle"})`).join(", ") || "none"}`);
      console.log(
        formatCloudTestsStatusLine(
          snap.cloud_tests ?? [],
          snap.cloud_test_limit ?? DEFAULT_CLOUD_TEST_MAX_CONCURRENCY
        )
      );
      console.log(`Last sync: ${snap.last_tick_at || "never"}`);
      return;
    }
    if (sub === "logs") {
      if (!existsSync(LOG_PATH)) {
        console.log(`No server logs yet at ${LOG_PATH}`);
        return;
      }
      const lines = readFileSync(LOG_PATH, "utf8").split("\n").slice(-60);
      console.log(lines.join("\n"));
      return;
    }
    console.error(`Unknown server subcommand: ${sub || "(missing)"}`);
    printHelp();
    process.exit(1);
  }

  if (cmd === "pr") {
    const num = Number(args[1]);
    if (!Number.isInteger(num) || num <= 0) {
      console.error("Usage: k9 pr <number> [--repo KEY] [--engine NAME]");
      process.exit(1);
    }
    const engine = parseFlag(args, "--engine");
    const target = cliRepoOrExit(args);
    await startServerDetached();
    const res = await sendIpcRequest("enqueue_pr", { number: num, engine, repo: target.repo_key }, 60000);
    if (!res.ok) {
      console.error(`Failed to enqueue PR #${num} in ${target.repo_key}: ${res.error}`);
      process.exit(1);
    }
    const taskId = (res.data as { task?: { id?: string } })?.task?.id || "";
    console.log(`Enqueued PR #${num} in ${target.repo_key} (${taskId})`);
    return;
  }

  if (cmd === "issue") {
    const num = Number(args[1]);
    if (!Number.isInteger(num) || num <= 0) {
      console.error("Usage: k9 issue <number> [--repo KEY] [--engine NAME]");
      process.exit(1);
    }
    const engine = parseFlag(args, "--engine");
    const target = cliRepoOrExit(args);
    await startServerDetached();
    const res = await sendIpcRequest("enqueue_issue", { number: num, engine, repo: target.repo_key }, 60000);
    if (!res.ok) {
      console.error(`Failed to enqueue Issue #${num} in ${target.repo_key}: ${res.error}`);
      process.exit(1);
    }
    const taskId = (res.data as { task?: { id?: string } })?.task?.id || "";
    console.log(`Enqueued Issue #${num} in ${target.repo_key} (${taskId})`);
    return;
  }

  if (cmd === "local") {
    const branch = args[1];
    if (!branch) {
      console.error("Usage: k9 local <branch> [--repo KEY] [--engine NAME] [--guidance TEXT]");
      process.exit(1);
    }
    const engine = parseFlag(args, "--engine");
    const guidance = parseFlag(args, "--guidance");
    const target = cliRepoOrExit(args);
    await startServerDetached();
    const res = await sendIpcRequest(
      "enqueue_local_branch",
      { branch, engine, guidance, repo: target.repo_key },
      60000
    );
    if (!res.ok) {
      console.error(`Failed to enqueue local branch ${branch} in ${target.repo_key}: ${res.error}`);
      process.exit(1);
    }
    const taskId = (res.data as { task?: { id?: string } })?.task?.id || "";
    console.log(`Enqueued local branch ${branch} in ${target.repo_key} (${taskId})`);
    return;
  }

  if (cmd === "task" || cmd === "adhoc") {
    const usage =
      "Usage: k9 task <title> [instructions] [--instructions TEXT] [--instructions-file PATH] [--repo KEY] [--engine NAME] [--base BRANCH] [--simulator]";
    if (args.includes("-h") || args.includes("--help")) {
      console.log(usage);
      return;
    }
    let parsed: { positionals: string[]; values: Map<string, string>; flags: Set<string> };
    try {
      parsed = parseCommandArgs(
        args,
        ["--instructions", "--instructions-file", "--repo", "--engine", "--base"],
        ["--simulator"],
        ["--instructions"]
      );
    } catch (err) {
      console.error(err instanceof Error ? err.message : String(err));
      console.error(usage);
      process.exit(1);
    }
    const title = (parsed.positionals[0] || "").trim();
    if (!title || parsed.positionals.length > 2) {
      console.error(usage);
      process.exit(1);
    }
    const positionalInstructions = (parsed.positionals[1] || "").trim();
    const flagInstructions = parsed.values.get("--instructions")?.trim() ?? "";
    const instructionsFile = parsed.values.get("--instructions-file")?.trim() ?? "";
    const sources = [
      Boolean(positionalInstructions),
      parsed.values.has("--instructions"),
      Boolean(instructionsFile),
    ].filter(Boolean).length;
    if (sources > 1) {
      console.error("Pass instructions via only one of positional text, --instructions, or --instructions-file");
      process.exit(1);
    }
    let instructions = title;
    if (instructionsFile) {
      const filePath = expandHome(instructionsFile);
      try {
        instructions = readFileSync(filePath, "utf8").trim();
      } catch (err) {
        console.error(`Failed to read instructions file ${instructionsFile}: ${err instanceof Error ? err.message : String(err)}`);
        process.exit(1);
      }
      if (!instructions) {
        console.error(`Instructions file ${instructionsFile} is empty`);
        process.exit(1);
      }
    } else if (parsed.values.has("--instructions")) {
      if (!flagInstructions) {
        console.error("--instructions cannot be empty");
        process.exit(1);
      }
      instructions = flagInstructions;
    } else if (positionalInstructions) {
      instructions = positionalInstructions;
    }
    const engine = parsed.values.get("--engine");
    const baseBranch = parsed.values.get("--base");
    const needSimulator = parsed.flags.has("--simulator");
    const repoFlag = parsed.values.get("--repo");
    const target = cliRepoOrExit(repoFlag ? [cmd, "--repo", repoFlag] : [cmd]);
    await startServerDetached();
    const res = await sendIpcRequest(
      "dispatch_adhoc",
      {
        title,
        instructions,
        repo: target.repo_key,
        ...(engine ? { engine } : {}),
        ...(baseBranch ? { base_branch: baseBranch } : {}),
        ...(needSimulator ? { need_simulator: true } : {}),
      },
      60000
    );
    if (!res.ok) {
      console.error(`Failed to dispatch task in ${target.repo_key}: ${res.error}`);
      process.exit(1);
    }
    const data = res.data as
      | {
          task?: { id?: string; branch_name?: string | null; worktree_path?: string | null };
          branch?: string;
          worktreePath?: string;
        }
      | undefined;
    const taskId = data?.task?.id || "";
    const branch = data?.branch || data?.task?.branch_name || "";
    const worktreePath = data?.worktreePath || data?.task?.worktree_path || "";
    console.log(`Dispatched task in ${target.repo_key}: ${taskId}`);
    if (branch) {
      console.log(`Branch: ${branch}`);
    }
    if (worktreePath) {
      console.log(`Worktree: ${collapseHome(worktreePath)}`);
    }
    return;
  }

  if (cmd === "merge-local") {
    const usage =
      "Usage: k9 merge-local <task_id> [--method squash|merge|rebase] [--message TEXT] [--delete-branch]";
    if (args.includes("-h") || args.includes("--help")) {
      console.log(usage);
      return;
    }
    let parsed: { positionals: string[]; values: Map<string, string>; flags: Set<string> };
    try {
      parsed = parseCommandArgs(args, ["--method", "--message"], ["--delete-branch"], ["--message"]);
    } catch (err) {
      console.error(err instanceof Error ? err.message : String(err));
      console.error(usage);
      process.exit(1);
    }
    const taskId = (parsed.positionals[0] || "").trim();
    if (!taskId || parsed.positionals.length > 1) {
      console.error(usage);
      process.exit(1);
    }
    const method = parsed.values.get("--method");
    if (method && method !== "squash" && method !== "merge" && method !== "rebase") {
      console.error(`Invalid --method "${method}". Use squash, merge, or rebase`);
      process.exit(1);
    }
    const message = parsed.values.get("--message");
    const deleteBranch = parsed.flags.has("--delete-branch");
    await startServerDetached();
    const res = await sendIpcRequest(
      "merge_local_task",
      {
        task_id: taskId,
        ...(method ? { method } : {}),
        ...(message ? { message } : {}),
        ...(deleteBranch ? { delete_branch: true } : {}),
      },
      60000
    );
    const data = res.data as
      | {
          merged?: boolean;
          base_branch?: string;
          branch_name?: string;
          commit_sha?: string;
          method?: string;
          branch_deleted?: boolean;
          error?: string;
          conflict_files?: string[];
        }
      | undefined;
    if (!res.ok || data?.merged === false) {
      console.error(`Failed to merge ${taskId}: ${res.error || data?.error || "merge failed"}`);
      if (Array.isArray(data?.conflict_files) && data.conflict_files.length > 0) {
        console.error("Conflicting files:");
        for (const file of data.conflict_files) {
          console.error(`  ${file}`);
        }
      }
      process.exit(1);
    }
    const shortSha = (data?.commit_sha || "").slice(0, 8);
    const targetBranch = data?.base_branch || "base branch";
    console.log(
      `Merged ${taskId} into ${targetBranch}${shortSha ? ` (${shortSha})` : ""}${data?.method ? ` via ${data.method}` : ""}`
    );
    return;
  }

  if (cmd === "project") {
    await runProjectCommand(args.slice(1));
    return;
  }

  if (cmd === "projects") {
    const cfg = loadConfig();
    if (args.includes("--json")) {
      console.log(
        JSON.stringify(
          { projects: summarizeProjects(cfg), config_layout: cfg.config_layout, config_problems: cfg.config_problems },
          null,
          2
        )
      );
      return;
    }
    printProjects(cfg);
    return;
  }

  if (cmd === "babysit") {
    const taskId = args[1];
    if (!taskId) {
      console.error("Usage: k9 babysit <task_id>");
      process.exit(1);
    }
    await startServerDetached();
    const res = await sendIpcRequest("babysit_pr", { task_id: taskId }, 60000);
    if (!res.ok) {
      console.error(`Babysit failed for ${taskId}: ${res.error}`);
      process.exit(1);
    }
    console.log(JSON.stringify(res.data, null, 2));
    return;
  }

  if (cmd === "audit-disk") {
    await startServerDetached();
    const res = await sendIpcRequest("audit_disk", undefined, 60000);
    if (!res.ok) {
      console.error(`Disk audit failed: ${res.error}`);
      process.exit(1);
    }
    console.log(JSON.stringify(res.data, null, 2));
    return;
  }

  if (cmd === "memory") {
    const [sub, target] = args.slice(1);
    const id = Number(target?.match(sub === "undo" ? /^(\d+)$/ : /^m?(\d+)$/)?.[1] ?? 0);
    if (sub !== "list" && !((sub === "show" || sub === "undo") && id > 0)) {
      console.error("Usage: k9 memory list [--all] | k9 memory show <id> | k9 memory undo <batch>");
      process.exit(1);
    }
    const request =
      sub === "undo" ? sendIpcRequest("memory_undo", { batch_id: id }) : sendIpcRequest("memory_list", { memory_id: id });
    const res = await request.catch((err: Error) => ({ ok: false, error: err.message, data: null }));
    if (!res.ok) {
      console.error(sub === "undo" ? `Failed to undo batch ${id}: ${res.error}` : `Memory is not available: ${res.error}`);
      process.exit(1);
    }
    if (sub === "undo") {
      printMemoryUndo((res.data as { undo: MemoryUndo }).undo);
      return;
    }
    const { report } = res.data as { report: MemoryReport };
    if (sub === "list") {
      printMemoryReport(report, args.includes("--all"));
    } else if (!printMemoryEntry(report, id)) {
      console.error(`There is no note m${id}`);
      process.exit(1);
    }
    return;
  }

  if (cmd === "run") {
    const taskId = args[1];
    if (!taskId) {
      console.error("Usage: k9 run <task_id> [--engine agy|claude]");
      process.exit(1);
    }
    const engine = parseFlag(args, "--engine");
    await startServerDetached();
    const res = await sendIpcRequest("dispatch_task", { task_id: taskId, engine }, 60000);
    if (!res.ok) {
      console.error(`Failed to dispatch ${taskId}: ${res.error}`);
      process.exit(1);
    }
    console.log(`Dispatched ${taskId} to Rex execution`);
    return;
  }

  if (cmd === "progress") {
    const taskId = args[1];
    const percent = Number(args[2]);
    const step = args.slice(3).join(" ").trim();
    if (!taskId || Number.isNaN(percent) || !step) {
      console.error("Usage: k9 progress <task_id> <0-100> <step message>");
      process.exit(1);
    }
    try {
      const res = await sendIpcRequest("report_progress", { task_id: taskId, percent, step }, 3000);
      if (res.ok) {
        console.log(`Progress updated: ${taskId} ${percent}% (${step})`);
        return;
      }
    } catch {}
    console.error("The K9 server is not running, so this progress is not recorded.");
    return;
  }

  if (cmd === "preview") {
    const sub = args[1];
    const taskId = args[2];
    if (!taskId || (sub !== "start" && sub !== "stop" && sub !== "status")) {
      console.error("Usage: k9 preview start|stop|status <task_id>");
      process.exit(1);
    }
    type PreviewReply = {
      preview: { status: string; url: string; error: string | null; log_path: string } | null;
      log_tail?: string;
    };
    const status = async (): Promise<PreviewReply> => {
      const res = await sendIpcRequest("preview_status", { task_id: taskId }, 5000);
      if (!res.ok) {
        throw new Error(res.error || "preview_status failed");
      }
      return res.data as PreviewReply;
    };
    try {
      if (sub === "stop") {
        const res = await sendIpcRequest("preview_stop", { task_id: taskId }, 15000);
        if (!res.ok) {
          throw new Error(res.error || "preview_stop failed");
        }
        console.log(`Preview stopped: ${taskId}`);
        return;
      }
      if (sub === "start") {
        const res = await sendIpcRequest("preview_start", { task_id: taskId }, 30000);
        if (!res.ok) {
          throw new Error(res.error || "preview_start failed");
        }
        const deadline = Date.now() + 190_000;
        let lostServer = "";
        let misses = 0;
        while (Date.now() < deadline) {
          let reply: PreviewReply;
          try {
            reply = await status();
            misses = 0;
          } catch (error) {
            lostServer = error instanceof Error ? error.message : String(error);
            misses += 1;
            if (misses >= 30) {
              break;
            }
            await Bun.sleep(1000);
            continue;
          }
          const { preview, log_tail } = reply;
          if (preview?.status === "running") {
            console.log(`Preview running: ${preview.url}`);
            console.log(`Log: ${preview.log_path}`);
            return;
          }
          if (!preview || preview.status !== "starting") {
            console.error(`Preview failed: ${preview?.error || "it stopped before its port answered"}`);
            if (log_tail) {
              console.error(log_tail);
            }
            process.exit(1);
          }
          await Bun.sleep(1000);
        }
        console.error(
          misses > 0
            ? `Lost the K9 server while the preview of ${taskId} was starting: ${lostServer}`
            : `Preview of ${taskId} is still starting; check it with \`k9 preview status ${taskId}\``
        );
        process.exit(1);
      }
      const { preview, log_tail } = await status();
      if (!preview) {
        console.log(`${taskId} has no preview`);
        return;
      }
      console.log(`Status: ${preview.status}`);
      console.log(`URL: ${preview.url}`);
      if (preview.error) {
        console.log(`Error: ${preview.error}`);
      }
      console.log(`Log: ${preview.log_path}`);
      if (log_tail) {
        console.log(log_tail);
      }
      return;
    } catch (error) {
      console.error(error instanceof Error ? error.message : String(error));
      process.exit(1);
    }
  }

  if (cmd === "open") {
    const taskId = args[1];
    if (!taskId) {
      console.error("Usage: k9 open <task_id>");
      process.exit(1);
    }
    const reportPath = `${RUNS_DIR}/${taskId}/index.html`;
    if (!existsSync(reportPath)) {
      console.error(`Report not found: ${reportPath}`);
      process.exit(1);
    }
    Bun.spawn(["open", reportPath], { stdin: "ignore", stdout: "ignore", stderr: "ignore" });
    console.log(`Opened ${reportPath}`);
    return;
  }

  if (cmd === "approve") {
    const id = Number(args[1]);
    if (!Number.isInteger(id) || id <= 0) {
      console.error("Usage: k9 approve <draft_id>");
      process.exit(1);
    }
    await startServerDetached();
    const res = await sendIpcRequest("approve_draft", { id }, 30000);
    if (!res.ok) {
      console.error(`Failed to approve draft #${id}: ${res.error}`);
      process.exit(1);
    }
    console.log(`Approved and published draft #${id}`);
    return;
  }

  if (cmd === "cache" || cmd === "base-app") {
    const subArgs = cmd === "cache" ? args.slice(1) : args;
    const sub = subArgs[0];
    const usage =
      "Usage: k9 cache base-app --repo <repo-root> --base <ref-or-sha> [--sim-destination <dest> | --udid <udid>] [--scheme <name>] [--max-entries <n>]";
    if (sub !== "base-app" || subArgs.includes("-h") || subArgs.includes("--help")) {
      console.log(usage);
      if (sub !== "base-app") {
        process.exit(1);
      }
      return;
    }
    let parsed: { positionals: string[]; values: Map<string, string>; flags: Set<string> };
    try {
      parsed = parseCommandArgs(
        subArgs,
        ["--repo", "--base", "--sim-destination", "--udid", "--scheme", "--max-entries"],
        []
      );
    } catch (err) {
      console.error(err instanceof Error ? err.message : String(err));
      console.error(usage);
      process.exit(1);
    }
    const repo = parsed.values.get("--repo")?.trim() || process.cwd();
    const base = parsed.values.get("--base")?.trim() || "";
    const udid = parsed.values.get("--udid")?.trim() || "";
    const simDestination =
      parsed.values.get("--sim-destination")?.trim() ||
      (udid ? `platform=iOS Simulator,id=${udid}` : undefined);
    const scheme = parsed.values.get("--scheme")?.trim() || undefined;
    const rawMax = parsed.values.get("--max-entries")?.trim();
    const maxEntries = rawMax ? Number(rawMax) : undefined;
    if (!base) {
      console.error("--base is required");
      console.error(usage);
      process.exit(1);
    }
    if (rawMax && (!Number.isInteger(maxEntries) || (maxEntries ?? 0) < 1)) {
      console.error("--max-entries must be a positive integer");
      process.exit(1);
    }
    try {
      const cfg = loadConfig();
      const result = await ensureBaseApp({
        config: cfg,
        repo,
        base,
        simDestination,
        scheme,
        maxEntries,
      });
      console.log(result.appPath);
    } catch (err) {
      console.error(err instanceof Error ? err.message : String(err));
      process.exit(1);
    }
    return;
  }

  if (cmd === "export") {
    const target = args[1]?.trim();
    if (!target) {
      console.error("Usage: k9 export <file>");
      process.exit(1);
    }
    try {
      const file = resolve(expandHome(target));
      const rows = await exportState(file);
      console.log(`Wrote ${rows} rows to ${file}.`);
    } catch (err) {
      console.error(err instanceof Error ? err.message : String(err));
      process.exit(1);
    }
    return;
  }

  if (cmd === "import") {
    const source = args[1]?.trim();
    if (!source) {
      console.error("Usage: k9 import <file>");
      process.exit(1);
    }
    if (await getServerStatus()) {
      console.error('Stop the K9 server first with "k9 server stop". An import replaces every task it has.');
      process.exit(1);
    }
    try {
      const rows = await importState(resolve(expandHome(source)), (message) => console.log(message));
      console.log(`K9 now has the ${rows} rows of that file, in place of what it had.`);
    } catch (err) {
      console.error(err instanceof Error ? err.message : String(err));
      process.exit(1);
    }
    return;
  }

  if (cmd === "gc") {
    const snap = await getServerStatus();
    if (snap) {
      const res = await sendIpcRequest("gc", undefined, 60000);
      if (!res.ok) {
        console.error(`GC failed: ${res.error}`);
        process.exit(1);
      }
      const cleaned = ((res.data as { cleaned?: string[] })?.cleaned || []) as string[];
      console.log(cleaned.length > 0 ? `Cleaned: ${cleaned.join(", ")}` : "Nothing to clean.");
      return;
    }
    const cfg = loadConfig();
    const state = await openState((message) => console.error(message));
    try {
      const legacy = legacyRepo(cfg);
      if (legacy) {
        state.db.backfillRepoKeys(legacy.key, repoUrlMarker(legacy));
      }
      const cleaned = await runGC(cfg, state.db, (m) => console.log(m));
      console.log(cleaned.length > 0 ? `Cleaned: ${cleaned.join(", ")}` : "Nothing to clean.");
    } finally {
      await state.close();
    }
    return;
  }

  if (cmd === "login") {
    await runLogin(args);
    return;
  }

  if (cmd === "logout") {
    await runLogout(args);
    return;
  }

  if (cmd === "doctor") {
    await runDoctor();
    return;
  }

  if (cmd === "config") {
    const cfg = loadConfig();
    console.log(`Config file: ${CONFIG_PATH}`);
    console.log(`Secrets file: ${ENV_PATH} (chmod 600, never passed to Rex)`);
    console.log(`Sign-in file: ${AUTH_PATH} (chmod 600, written by k9 login)`);
    printProjects(cfg);
    console.log(
      `Active API provider: ${cfg.dispatcher.active_provider} (effort: ${cfg.dispatcher.effort}, fallback: ${cfg.dispatcher.fallback_providers.join(", ") || "none"})`
    );
    for (const line of formatChannelLines(channelLines(cfg), () => "  ")) {
      console.log(line);
    }
    console.log(
      `Active Rex engine: ${cfg.executor.active_engine} (effort: ${cfg.executor.effort}, fallback: ${cfg.executor.fallback_engines.join(", ") || "none"})`
    );
    console.log(
      `Build cache: ${cfg.build_cache.enabled ? `enabled (${cfg.build_cache.root})` : "disabled"}`
    );
    console.log(`Device DerivedData: ${resolveDeviceDerivedPath(cfg)}`);
    const casPath = resolveXcodeCasPath(cfg);
    console.log(
      `Xcode CAS: ${cfg.build_cache.enabled && cfg.build_cache.enable_cas ? casPath || "repo default" : "disabled"}`
    );
    return;
  }

  console.error(`Unknown command: ${cmd}`);
  printHelp();
  process.exit(1);
}

await main();
