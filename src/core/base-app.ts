import {
  cpSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  realpathSync,
  renameSync,
  rmSync,
  statSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { resolveSimBuildFlags } from "./config";
import { runCommand } from "./exec";
import { listRepos, slugify } from "./projects";
import type { K9Config } from "./types";
import { hydrateWorktreeDefaults, isCommitSha } from "./worktree";

export const DEFAULT_BASE_APP_MAX_ENTRIES = 3;
const LOCK_STALE_MS = 30 * 60 * 1000;
const LOCK_WAIT_MS = 15 * 60 * 1000;
const LOCK_POLL_MS = 250;
const BUILD_TIMEOUT_MS = 20 * 60 * 1000;

export interface BaseAppBuildContext {
  repoRoot: string;
  worktreeDir: string;
  derivedDir: string;
  sha: string;
  simDestination: string;
  simBuildFlags: string;
  scheme?: string;
}

export interface EnsureBaseAppOptions {
  config: K9Config;
  repo: string;
  base: string;
  simDestination?: string;
  scheme?: string;
  maxEntries?: number;
  cacheRoot?: string;
  buildApp?: (ctx: BaseAppBuildContext) => Promise<string>;
}

export interface EnsureBaseAppResult {
  appPath: string;
  sha: string;
  repoKey: string;
  hit: boolean;
  pruned: string[];
}

function normalizeRealPath(target: string): string {
  try {
    return realpathSync(target);
  } catch {
    return resolve(target);
  }
}

async function resolveMainRepoRoot(inputPath: string): Promise<string> {
  const abs = resolve(inputPath);
  const res = await runCommand(["git", "-C", abs, "rev-parse", "--git-common-dir"], {
    timeoutMs: 10000,
  });
  if (res.exitCode !== 0 || !res.stdout.trim()) {
    throw new Error(`Not a git repository or worktree: ${abs}`);
  }
  const commonDir = resolve(abs, res.stdout.trim());
  return basename(commonDir) === ".git" ? dirname(commonDir) : abs;
}

function resolveRepoKey(config: K9Config, mainRepoRoot: string): string {
  const realRoot = normalizeRealPath(mainRepoRoot);
  for (const repo of listRepos(config)) {
    if (normalizeRealPath(repo.repo_path) === realRoot) {
      return repo.key;
    }
  }
  return slugify(basename(mainRepoRoot)) || "repo";
}

async function resolveBaseCommitSha(inputRepo: string, mainRepoRoot: string, base: string): Promise<string> {
  const ref = base.trim();
  if (!ref) {
    throw new Error("--base is required");
  }
  const resolveOnce = async (repoPath: string): Promise<string | null> => {
    const res = await runCommand(
      ["git", "-C", repoPath, "rev-parse", "--verify", "--quiet", `${ref}^{commit}`],
      { timeoutMs: 10000 }
    );
    const out = res.stdout.trim();
    return res.exitCode === 0 && isCommitSha(out) ? out : null;
  };
  const immediate = (await resolveOnce(inputRepo)) ?? (await resolveOnce(mainRepoRoot));
  if (immediate) {
    return immediate;
  }
  if (ref.startsWith("origin/")) {
    const branch = ref.slice("origin/".length);
    await runCommand(["git", "-C", mainRepoRoot, "fetch", "--no-tags", "--no-write-fetch-head", "origin", branch], {
      timeoutMs: 60000,
    });
  } else if (isCommitSha(ref)) {
    await runCommand(["git", "-C", mainRepoRoot, "fetch", "--no-tags", "--no-write-fetch-head", "origin", ref], {
      timeoutMs: 60000,
    });
  }
  const afterFetch = (await resolveOnce(mainRepoRoot)) ?? (await resolveOnce(inputRepo));
  if (!afterFetch) {
    throw new Error(`Could not resolve base commit "${ref}" in ${mainRepoRoot}`);
  }
  return afterFetch;
}

function findAppBundle(dir: string): string | null {
  if (!existsSync(dir)) {
    return null;
  }
  let entries: string[];
  try {
    entries = readdirSync(dir);
  } catch {
    return null;
  }
  const appNames = entries.filter((name) => name.endsWith(".app")).sort();
  for (const name of appNames) {
    const candidate = join(dir, name);
    try {
      if (statSync(candidate).isDirectory()) {
        return candidate;
      }
    } catch {}
  }
  return null;
}

function touchEntry(dir: string): void {
  const now = new Date();
  try {
    utimesSync(dir, now, now);
  } catch {}
}

function isProcessAlive(pid: number): boolean {
  if (!Number.isInteger(pid) || pid <= 0) {
    return false;
  }
  try {
    process.kill(pid, 0);
    return true;
  } catch (err) {
    const code = (err as NodeJS.ErrnoException)?.code;
    return code === "EPERM";
  }
}

async function acquireBuildLock(lockDir: string): Promise<() => void> {
  mkdirSync(dirname(lockDir), { recursive: true });
  const deadline = Date.now() + LOCK_WAIT_MS;
  while (true) {
    try {
      mkdirSync(lockDir);
      writeFileSync(join(lockDir, "pid"), `${process.pid}\n`, "utf8");
      return () => {
        try {
          rmSync(lockDir, { recursive: true, force: true });
        } catch {}
      };
    } catch (err) {
      const code = (err as NodeJS.ErrnoException)?.code;
      if (code !== "EEXIST") {
        throw err;
      }
      let stale = false;
      try {
        const pidText = readFileSync(join(lockDir, "pid"), "utf8").trim();
        const ownerPid = Number(pidText);
        if (ownerPid > 0 && !isProcessAlive(ownerPid)) {
          stale = true;
        }
      } catch {}
      if (!stale) {
        try {
          const age = Date.now() - statSync(lockDir).mtimeMs;
          if (age > LOCK_STALE_MS) {
            stale = true;
          }
        } catch {
          stale = true;
        }
      }
      if (stale) {
        try {
          rmSync(lockDir, { recursive: true, force: true });
        } catch {}
        continue;
      }
      if (Date.now() >= deadline) {
        throw new Error(`Timed out waiting for base-app build lock at ${lockDir}`);
      }
      await Bun.sleep(LOCK_POLL_MS);
    }
  }
}

async function preparePersistentBaseWorktree(
  mainRepoRoot: string,
  worktreeDir: string,
  sha: string
): Promise<void> {
  mkdirSync(dirname(worktreeDir), { recursive: true });
  if (existsSync(join(worktreeDir, ".git"))) {
    await runCommand(["git", "-C", worktreeDir, "reset", "--hard", "--quiet"], { timeoutMs: 20000 });
    await runCommand(["git", "-C", worktreeDir, "clean", "-fdq"], { timeoutMs: 20000 });
    const checkout = await runCommand(
      ["git", "-C", worktreeDir, "checkout", "--detach", "--force", sha],
      { timeoutMs: 30000 }
    );
    if (checkout.exitCode === 0) {
      hydrateWorktreeDefaults(mainRepoRoot, worktreeDir);
      return;
    }
  }
  if (existsSync(worktreeDir)) {
    await runCommand(["git", "-C", mainRepoRoot, "worktree", "remove", "--force", worktreeDir], {
      timeoutMs: 30000,
    });
    rmSync(worktreeDir, { recursive: true, force: true });
  }
  await runCommand(["git", "-C", mainRepoRoot, "worktree", "prune"], { timeoutMs: 15000 });
  const addRes = await runCommand(
    ["git", "-C", mainRepoRoot, "worktree", "add", "--force", "--detach", worktreeDir, sha],
    { timeoutMs: 60000 }
  );
  if (addRes.exitCode !== 0) {
    throw new Error(`Failed to prepare base worktree ${worktreeDir}: ${addRes.stderr.trim() || addRes.stdout.trim()}`);
  }
  hydrateWorktreeDefaults(mainRepoRoot, worktreeDir);
}

async function defaultBuildBaseApp(ctx: BaseAppBuildContext): Promise<string> {
  mkdirSync(ctx.derivedDir, { recursive: true });
  const productsDir = join(ctx.derivedDir, "Build", "Products", "Debug-iphonesimulator");
  const makefilePath = join(ctx.worktreeDir, "Makefile");
  const hasMakeBuildSim =
    existsSync(makefilePath) && /^build-sim\s*:/m.test(readFileSync(makefilePath, "utf8"));

  if (hasMakeBuildSim) {
    const res = await runCommand(
      [
        "make",
        "-C",
        ctx.worktreeDir,
        "build-sim",
        `SIM_DESTINATION=${ctx.simDestination}`,
        `DERIVED=${ctx.derivedDir}`,
        `BUILD_FLAGS=${ctx.simBuildFlags}`,
      ],
      { timeoutMs: BUILD_TIMEOUT_MS, lowPriority: true }
    );
    if (res.exitCode !== 0) {
      throw new Error(
        `make build-sim failed for ${ctx.sha.slice(0, 7)} (exit ${res.exitCode}): ${(res.stderr || res.stdout).trim().slice(-2000)}`
      );
    }
    const appPath = findAppBundle(productsDir);
    if (!appPath) {
      throw new Error(`No .app bundle produced under ${productsDir}`);
    }
    return appPath;
  }

  let rootEntries = readdirSync(ctx.worktreeDir);
  if (
    rootEntries.includes("project.yml") &&
    !rootEntries.some((name) => name.endsWith(".xcodeproj"))
  ) {
    const genRes = await runCommand(["xcodegen", "generate"], {
      cwd: ctx.worktreeDir,
      timeoutMs: 120000,
      lowPriority: true,
    });
    if (genRes.exitCode !== 0) {
      throw new Error(`xcodegen generate failed: ${(genRes.stderr || genRes.stdout).trim().slice(-1000)}`);
    }
    rootEntries = readdirSync(ctx.worktreeDir);
  }

  const workspace = rootEntries.find((name) => name.endsWith(".xcworkspace"));
  const project = rootEntries.find((name) => name.endsWith(".xcodeproj"));
  if (!workspace && !project) {
    throw new Error(`No .xcworkspace or .xcodeproj found in ${ctx.worktreeDir}`);
  }
  const containerArgs = workspace ? ["-workspace", workspace] : ["-project", project!];
  let scheme = ctx.scheme?.trim() || "";
  if (!scheme) {
    const listRes = await runCommand(["xcodebuild", ...containerArgs, "-list", "-json"], {
      cwd: ctx.worktreeDir,
      timeoutMs: 30000,
    });
    if (listRes.exitCode === 0) {
      try {
        const parsed = JSON.parse(listRes.stdout) as {
          workspace?: { schemes?: string[] };
          project?: { schemes?: string[] };
        };
        const schemes = parsed.workspace?.schemes ?? parsed.project?.schemes ?? [];
        scheme = schemes[0] || "";
      } catch {}
    }
  }
  if (!scheme) {
    throw new Error(`Could not determine Xcode scheme in ${ctx.worktreeDir}; pass --scheme <name>`);
  }

  const cmd: string[] = [];
  const buildSlotScript = join(ctx.worktreeDir, "scripts", "build-slot.py");
  if (existsSync(buildSlotScript)) {
    cmd.push("python3", buildSlotScript);
  }
  cmd.push(
    "xcodebuild",
    ...containerArgs,
    "-scheme",
    scheme,
    "-configuration",
    "Debug",
    "-destination",
    ctx.simDestination,
    "-derivedDataPath",
    ctx.derivedDir
  );
  const sourcePackagesDir = join(ctx.worktreeDir, ".ci", "source-packages");
  if (existsSync(sourcePackagesDir)) {
    cmd.push("-clonedSourcePackagesDirPath", sourcePackagesDir);
  }
  for (const flag of ctx.simBuildFlags.split(/\s+/).filter(Boolean)) {
    cmd.push(flag);
  }
  cmd.push("build");

  const buildRes = await runCommand(cmd, {
    cwd: ctx.worktreeDir,
    timeoutMs: BUILD_TIMEOUT_MS,
    lowPriority: true,
  });
  if (buildRes.exitCode !== 0) {
    throw new Error(
      `xcodebuild failed for ${ctx.sha.slice(0, 7)} (exit ${buildRes.exitCode}): ${(buildRes.stderr || buildRes.stdout).trim().slice(-2000)}`
    );
  }
  const appPath = findAppBundle(productsDir);
  if (!appPath) {
    throw new Error(`No .app bundle produced under ${productsDir}`);
  }
  return appPath;
}

export function pruneBaseAppCache(baseAppRoot: string, maxEntries: number, keepSha?: string): string[] {
  if (!existsSync(baseAppRoot) || maxEntries < 1) {
    return [];
  }
  const items: Array<{ name: string; fullPath: string; mtimeMs: number }> = [];
  for (const name of readdirSync(baseAppRoot)) {
    if (name.startsWith(".tmp-")) {
      continue;
    }
    const fullPath = join(baseAppRoot, name);
    try {
      const st = statSync(fullPath);
      if (st.isDirectory()) {
        items.push({ name, fullPath, mtimeMs: st.mtimeMs });
      }
    } catch {}
  }
  items.sort((a, b) => {
    if (keepSha && a.name === keepSha && b.name !== keepSha) {
      return -1;
    }
    if (keepSha && b.name === keepSha && a.name !== keepSha) {
      return 1;
    }
    return b.mtimeMs - a.mtimeMs;
  });
  const pruned: string[] = [];
  for (const item of items.slice(maxEntries)) {
    try {
      rmSync(item.fullPath, { recursive: true, force: true });
      pruned.push(item.name);
    } catch {}
  }
  return pruned;
}

export async function ensureBaseApp(options: EnsureBaseAppOptions): Promise<EnsureBaseAppResult> {
  const mainRepoRoot = await resolveMainRepoRoot(options.repo);
  const repoKey = resolveRepoKey(options.config, mainRepoRoot);
  const sha = await resolveBaseCommitSha(resolve(options.repo), mainRepoRoot, options.base);
  const cacheRoot = options.cacheRoot || options.config.build_cache.root;
  const maxEntries = Math.max(1, Math.floor(options.maxEntries ?? DEFAULT_BASE_APP_MAX_ENTRIES));
  const baseAppRoot = join(cacheRoot, "base-app", repoKey);
  const entryDir = join(baseAppRoot, sha);

  const cachedApp = findAppBundle(entryDir);
  if (cachedApp) {
    touchEntry(entryDir);
    return { appPath: cachedApp, sha, repoKey, hit: true, pruned: [] };
  }

  const worktreeDir = join(cacheRoot, "base-worktrees", repoKey);
  const derivedDir = join(cacheRoot, "base-derived", repoKey);
  const lockDir = join(cacheRoot, "base-worktrees", `${repoKey}.lock`);
  const release = await acquireBuildLock(lockDir);
  try {
    const racedApp = findAppBundle(entryDir);
    if (racedApp) {
      touchEntry(entryDir);
      return { appPath: racedApp, sha, repoKey, hit: true, pruned: [] };
    }

    await preparePersistentBaseWorktree(mainRepoRoot, worktreeDir, sha);
    const simDestination = options.simDestination?.trim() || "generic/platform=iOS Simulator";
    const simBuildFlags = resolveSimBuildFlags(options.config);
    const buildFn = options.buildApp ?? defaultBuildBaseApp;
    const builtAppPath = await buildFn({
      repoRoot: mainRepoRoot,
      worktreeDir,
      derivedDir,
      sha,
      simDestination,
      simBuildFlags,
      scheme: options.scheme,
    });
    if (!existsSync(builtAppPath)) {
      throw new Error(`Built app bundle not found at ${builtAppPath}`);
    }

    mkdirSync(baseAppRoot, { recursive: true });
    const stagingDir = join(baseAppRoot, `.tmp-${sha}-${process.pid}-${Date.now()}`);
    mkdirSync(stagingDir, { recursive: true });
    const appName = basename(builtAppPath);
    try {
      cpSync(builtAppPath, join(stagingDir, appName), { recursive: true, verbatimSymlinks: true });
      rmSync(entryDir, { recursive: true, force: true });
      renameSync(stagingDir, entryDir);
      touchEntry(entryDir);
    } catch (err) {
      rmSync(stagingDir, { recursive: true, force: true });
      throw err;
    }

    const pruned = pruneBaseAppCache(baseAppRoot, maxEntries, sha);
    return {
      appPath: join(entryDir, appName),
      sha,
      repoKey,
      hit: false,
      pruned,
    };
  } finally {
    release();
  }
}
