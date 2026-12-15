import { existsSync, readdirSync, readFileSync, realpathSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { basename, isAbsolute, join, resolve } from "node:path";
import { runCommand } from "./exec";
import { expandHome } from "./paths";
import {
  BRANCH_NAME_PATTERN,
  REPO_SLUG_PATTERN,
  SLUG_PATTERN,
  isPathInside,
  listRepos,
  sameRepoSlug,
  slugify,
} from "./projects";
import type { K9Config, RepoConfig, RepoPlatform } from "./types";

export interface DiscoveredGitRepo {
  path: string;
  name: string;
  suggested_key: string;
  origin_url: string | null;
  repo: string | null;
  base_branch: string;
  platform: RepoPlatform;
  github_sync: boolean;
  already_configured: boolean;
  configured_key: string | null;
  configured_project_id: string | null;
  can_add: boolean;
  skip_reason: string | null;
}

export interface DiscoverGitReposOptions {
  maxDepth?: number;
  maxEntries?: number;
}

export interface DiscoverGitReposResult {
  root_path: string;
  max_depth: number;
  truncated: boolean;
  scanned_directories: number;
  repositories: DiscoveredGitRepo[];
  non_git_directories: string[];
}

const DEFAULT_MAX_DEPTH = 2;
const HARD_MAX_DEPTH = 3;
const DEFAULT_MAX_ENTRIES = 200;
const HARD_MAX_ENTRIES = 500;
const MAX_NON_GIT_DIRS = 30;
const GIT_TIMEOUT_MS = 5000;

const SKIPPED_DIR_NAMES = new Set([
  ".git",
  "node_modules",
  ".build",
  "DerivedData",
  "dist",
  "build",
  "target",
  ".venv",
  "venv",
  "__pycache__",
  "Pods",
  "Carthage",
  ".next",
  ".nuxt",
  ".turbo",
  ".cache",
  "vendor",
  "coverage",
  "out",
  ".output",
  ".gradle",
  ".idea",
  ".vscode",
  ".k9",
]);

const WEB_PACKAGES = new Set([
  "react",
  "react-dom",
  "next",
  "vite",
  "vue",
  "nuxt",
  "svelte",
  "@sveltejs/kit",
  "astro",
  "webpack",
  "parcel",
  "remix",
  "@remix-run/react",
  "gatsby",
  "solid-js",
  "angular",
  "@angular/core",
  "umi",
  "@umijs/max",
  "dumi",
  "rspack",
  "@rsbuild/core",
  "tailwindcss",
  "qiankun",
  "antd",
  "element-plus",
]);

const WEB_CONFIG_PATTERNS: RegExp[] = [
  /^next\.config\./i,
  /^vite\.config\./i,
  /^nuxt\.config\./i,
  /^svelte\.config\./i,
  /^astro\.config\./i,
  /^webpack\.config\./i,
  /^rsbuild\.config\./i,
  /^\.umirc\./i,
  /^angular\.json$/i,
];

const WEB_SCRIPT_KEYS = ["dev", "start", "build", "preview", "serve"];

const BLOCKED_EXACT_ROOTS = new Set(["/", "/Users", "/Volumes", "/private", "/var", "/usr"]);

function tryRealpath(path: string): string | null {
  try {
    return realpathSync(path);
  } catch {
    return null;
  }
}

function blockedSubtrees(): string[] {
  const home = homedir();
  const candidates = [
    "/etc",
    "/private/etc",
    "/System",
    "/Library",
    "/private/var/db",
    "/private/var/root",
    "/var/root",
    "/dev",
    "/sbin",
    "/usr/sbin",
    "/bin",
    "/usr/bin",
    join(home, ".ssh"),
    join(home, ".aws"),
    join(home, ".gnupg"),
    join(home, ".kube"),
    join(home, ".docker"),
    join(home, ".config", "gcloud"),
    join(home, ".azure"),
    join(home, ".npm"),
    join(home, ".k9"),
    join(home, "Library"),
  ];
  const resolved: string[] = [];
  for (const candidate of candidates) {
    resolved.push(candidate);
    const real = tryRealpath(candidate);
    if (real && !resolved.includes(real)) {
      resolved.push(real);
    }
  }
  return resolved;
}

function isSensitivePath(lexicalPath: string, realPath: string, blocked: string[]): boolean {
  if (BLOCKED_EXACT_ROOTS.has(lexicalPath) || BLOCKED_EXACT_ROOTS.has(realPath)) {
    return true;
  }
  return blocked.some((root) => isPathInside(lexicalPath, root) || isPathInside(realPath, root));
}

export function slugifyRepositoryKey(name: string): string {
  const candidate = slugify(name);
  if (candidate && SLUG_PATTERN.test(candidate)) {
    return candidate;
  }
  return "repo";
}

export function uniqueRepositoryKey(
  baseName: string,
  usedKeys: ReadonlySet<string>,
  isReserved?: (candidate: string) => boolean
): string {
  const base = slugifyRepositoryKey(baseName);
  const taken = (candidate: string) => usedKeys.has(candidate) || Boolean(isReserved?.(candidate));
  if (!taken(base)) {
    return base;
  }
  for (let i = 2; i < 1000; i += 1) {
    const suffix = `-${i}`;
    const trimmed = base.slice(0, 32 - suffix.length).replace(/-+$/g, "") || "r";
    const candidate = `${trimmed}${suffix}`;
    if (SLUG_PATTERN.test(candidate) && !taken(candidate)) {
      return candidate;
    }
  }
  throw new Error(`Could not derive a unique repository key for "${baseName}"`);
}

function hasWebPackageJson(repoPath: string, entries: string[]): boolean {
  if (!entries.includes("package.json")) {
    return false;
  }
  let parsed: Record<string, unknown>;
  try {
    const raw = readFileSync(join(repoPath, "package.json"), "utf8");
    const json = JSON.parse(raw);
    if (!json || typeof json !== "object" || Array.isArray(json)) {
      return false;
    }
    parsed = json as Record<string, unknown>;
  } catch {
    return false;
  }
  for (const field of ["dependencies", "devDependencies", "peerDependencies"]) {
    const bag = parsed[field];
    if (bag && typeof bag === "object" && !Array.isArray(bag)) {
      for (const dep of Object.keys(bag as Record<string, unknown>)) {
        if (WEB_PACKAGES.has(dep)) {
          return true;
        }
      }
    }
  }
  const scripts = parsed.scripts;
  const hasWebScript =
    scripts &&
    typeof scripts === "object" &&
    !Array.isArray(scripts) &&
    WEB_SCRIPT_KEYS.some((key) => typeof (scripts as Record<string, unknown>)[key] === "string");
  if (hasWebScript) {
    if (
      entries.includes("index.html") ||
      existsSync(join(repoPath, "public", "index.html")) ||
      existsSync(join(repoPath, "src", "index.html"))
    ) {
      return true;
    }
  }
  return false;
}

export function inferRepositoryPlatform(repoPath: string): RepoPlatform {
  let entries: string[];
  try {
    entries = readdirSync(repoPath);
  } catch {
    return "generic";
  }
  if (
    entries.some(
      (entry) =>
        entry.endsWith(".xcodeproj") ||
        entry.endsWith(".xcworkspace") ||
        entry === "Package.swift" ||
        entry === "Podfile"
    )
  ) {
    return "ios";
  }
  if (
    entries.some((entry) => WEB_CONFIG_PATTERNS.some((pattern) => pattern.test(entry))) ||
    hasWebPackageJson(repoPath, entries) ||
    (entries.includes("tsconfig.json") &&
      (entries.includes("index.html") ||
        existsSync(join(repoPath, "src", "index.html")) ||
        existsSync(join(repoPath, "public", "index.html"))))
  ) {
    return "web";
  }
  return "generic";
}

async function gitQuery(repoPath: string, args: string[]): Promise<string | null> {
  try {
    const res = await runCommand(["git", "-C", repoPath, ...args], {
      timeoutMs: GIT_TIMEOUT_MS,
      env: { ...process.env, GIT_TERMINAL_PROMPT: "0", GIT_PAGER: "cat" },
    });
    return res.exitCode === 0 ? res.stdout.trim() || null : null;
  } catch {
    return null;
  }
}

function parseOriginUrl(originUrl: string): { host: string; path: string } | null {
  const cleaned = originUrl.trim().replace(/\/+$/, "").replace(/\.git$/i, "").replace(/\/+$/, "");
  if (!cleaned) {
    return null;
  }
  if (cleaned.includes("://")) {
    const schemeMatch = /^[A-Za-z][A-Za-z0-9+.-]*:\/\/(?:[^@/\s]+@)?([^/:\s]+)(?::\d+)?\/(.+)$/.exec(cleaned);
    return schemeMatch ? { host: schemeMatch[1].toLowerCase(), path: schemeMatch[2] } : null;
  }
  const scpMatch = /^(?:[^@/\s]+@)?([A-Za-z0-9.-]+):\/?(.+)$/.exec(cleaned);
  if (scpMatch) {
    return { host: scpMatch[1].toLowerCase(), path: scpMatch[2] };
  }
  return null;
}

export function isGitHubOriginUrl(originUrl: string): boolean {
  const parsed = parseOriginUrl(originUrl);
  if (!parsed) {
    return false;
  }
  return parsed.host === "github.com" || parsed.host.endsWith(".github.com");
}

export function parseOriginSlug(originUrl: string): string | null {
  const parsed = parseOriginUrl(originUrl);
  if (!parsed) {
    return null;
  }
  const segments = parsed.path.split("/").filter(Boolean);
  if (segments.length < 2) {
    return null;
  }
  const candidate = parsed.host === "github.com" ? segments.join("/") : `${parsed.host}/${segments.join("/")}`;
  return REPO_SLUG_PATTERN.test(candidate) ? candidate : null;
}

export async function detectGitOrigin(repoPath: string): Promise<{ origin_url: string | null; repo: string | null }> {
  const originUrl = await gitQuery(repoPath, ["remote", "get-url", "origin"]);
  if (!originUrl) {
    return { origin_url: null, repo: null };
  }
  return { origin_url: originUrl.replace(/^(https?:\/\/)[^@\/\s]*@/i, "$1"), repo: parseOriginSlug(originUrl) };
}

export async function detectGitBaseBranch(repoPath: string): Promise<string> {
  const originHead = await gitQuery(repoPath, ["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"]);
  const fromOrigin = originHead?.replace(/^origin\//, "") ?? "";
  if (fromOrigin && BRANCH_NAME_PATTERN.test(fromOrigin)) {
    return fromOrigin;
  }
  const current = await gitQuery(repoPath, ["symbolic-ref", "--quiet", "--short", "HEAD"]);
  if (current && BRANCH_NAME_PATTERN.test(current)) {
    return current;
  }
  return "main";
}

export function listImmediateChildGitRepos(dirPath: string, limit = 50): string[] {
  let entries;
  try {
    entries = readdirSync(dirPath, { withFileTypes: true });
  } catch {
    return [];
  }
  const found: string[] = [];
  for (const entry of entries) {
    if (found.length >= limit) {
      break;
    }
    if (entry.name.startsWith(".") || SKIPPED_DIR_NAMES.has(entry.name)) {
      continue;
    }
    const child = join(dirPath, entry.name);
    try {
      if ((entry.isDirectory() || (entry.isSymbolicLink() && statSync(child).isDirectory())) && existsSync(join(child, ".git"))) {
        found.push(entry.name);
      }
    } catch {}
  }
  return found.sort((a, b) => a.localeCompare(b));
}

function findConfiguredMatch(
  realRepoPath: string,
  slug: string | null,
  configured: Array<{ repo: RepoConfig; realPath: string | null }>
): RepoConfig | null {
  for (const entry of configured) {
    if (entry.realPath && entry.realPath === realRepoPath) {
      return entry.repo;
    }
    if (slug && sameRepoSlug(entry.repo.repo, slug)) {
      return entry.repo;
    }
  }
  return null;
}

export async function discoverGitRepos(
  rawPath: string,
  config: K9Config,
  options?: DiscoverGitReposOptions
): Promise<DiscoverGitReposResult> {
  const trimmed = rawPath.trim();
  if (!trimmed || trimmed.includes("\0")) {
    throw new Error("path is required");
  }
  const expanded = expandHome(trimmed);
  if (!isAbsolute(expanded)) {
    throw new Error("path must be an absolute path or start with ~/");
  }
  const rootLexical = resolve(expanded);
  if (!existsSync(rootLexical)) {
    throw new Error(`Path does not exist: ${trimmed}`);
  }
  let stat;
  try {
    stat = statSync(rootLexical);
  } catch {
    throw new Error(`Cannot access path: ${trimmed}`);
  }
  if (!stat.isDirectory()) {
    throw new Error(`Not a directory: ${trimmed}`);
  }
  const rootReal = tryRealpath(rootLexical);
  if (!rootReal) {
    throw new Error(`Cannot resolve path: ${trimmed}`);
  }
  const blocked = blockedSubtrees();
  if (isSensitivePath(rootLexical, rootReal, blocked)) {
    throw new Error(`Refusing to scan sensitive or system directory: ${trimmed}`);
  }

  const maxDepth = Math.min(
    HARD_MAX_DEPTH,
    Math.max(0, options?.maxDepth !== undefined && Number.isFinite(options.maxDepth) ? Math.floor(options.maxDepth) : DEFAULT_MAX_DEPTH)
  );
  const maxEntries = Math.min(
    HARD_MAX_ENTRIES,
    Math.max(1, options?.maxEntries !== undefined && Number.isFinite(options.maxEntries) ? Math.floor(options.maxEntries) : DEFAULT_MAX_ENTRIES)
  );

  const visitedReal = new Set<string>();
  const repoCandidates: Array<{ lexicalPath: string; realPath: string }> = [];
  const nonGitImmediate: string[] = [];
  let scannedDirectories = 0;
  let truncated = false;

  const queue: Array<{ lexicalPath: string; realPath: string; depth: number }> = [
    { lexicalPath: rootLexical, realPath: rootReal, depth: 0 },
  ];
  visitedReal.add(rootReal);

  while (queue.length > 0) {
    const current = queue.shift()!;
    scannedDirectories += 1;
    if (existsSync(join(current.realPath, ".git"))) {
      repoCandidates.push({ lexicalPath: current.lexicalPath, realPath: current.realPath });
      continue;
    }
    if (current.depth >= maxDepth) {
      continue;
    }
    let entries;
    try {
      entries = readdirSync(current.realPath, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name));
    } catch {
      continue;
    }
    for (const entry of entries) {
      if (entry.name.startsWith(".") || SKIPPED_DIR_NAMES.has(entry.name)) {
        continue;
      }
      const childLexical = join(current.lexicalPath, entry.name);
      let isDir = entry.isDirectory();
      if (!isDir && entry.isSymbolicLink()) {
        try {
          isDir = statSync(childLexical).isDirectory();
        } catch {
          isDir = false;
        }
      }
      if (!isDir) {
        continue;
      }
      const childReal = tryRealpath(childLexical);
      if (!childReal || visitedReal.has(childReal) || isSensitivePath(childLexical, childReal, blocked)) {
        continue;
      }
      if (scannedDirectories + queue.length >= maxEntries) {
        truncated = true;
        break;
      }
      visitedReal.add(childReal);
      if (current.depth === 0 && !existsSync(join(childReal, ".git")) && nonGitImmediate.length < MAX_NON_GIT_DIRS) {
        nonGitImmediate.push(entry.name);
      }
      queue.push({ lexicalPath: childLexical, realPath: childReal, depth: current.depth + 1 });
    }
    if (truncated) {
      break;
    }
  }

  const configured = listRepos(config).map((repo) => ({
    repo,
    realPath: tryRealpath(expandHome(repo.repo_path)),
  }));

  const repositories: DiscoveredGitRepo[] = await Promise.all(
    repoCandidates.map(async ({ lexicalPath, realPath }) => {
      const name = basename(lexicalPath);
      const [{ origin_url, repo }, base_branch] = await Promise.all([
        detectGitOrigin(realPath),
        detectGitBaseBranch(realPath),
      ]);
      const platform = inferRepositoryPlatform(realPath);
      const github_sync = origin_url ? isGitHubOriginUrl(origin_url) : false;
      const existing = findConfiguredMatch(realPath, repo, configured);
      const suggested_key = existing ? existing.key : slugifyRepositoryKey(name);
      let skip_reason: string | null = null;
      if (existing) {
        skip_reason = `Already configured as ${existing.key} in project ${existing.project_id}`;
      } else if (!origin_url) {
        skip_reason = "No origin remote configured";
      } else if (!repo) {
        skip_reason = "Origin remote does not contain a valid repository slug";
      }
      return {
        path: lexicalPath,
        name,
        suggested_key,
        origin_url,
        repo,
        base_branch,
        platform,
        github_sync,
        already_configured: existing !== null,
        configured_key: existing?.key ?? null,
        configured_project_id: existing?.project_id ?? null,
        can_add: existing === null && repo !== null,
        skip_reason,
      };
    })
  );

  repositories.sort((a, b) => a.path.localeCompare(b.path));

  return {
    root_path: rootLexical,
    max_depth: maxDepth,
    truncated,
    scanned_directories: scannedDirectories,
    repositories,
    non_git_directories: nonGitImmediate,
  };
}
