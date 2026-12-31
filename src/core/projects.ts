import { existsSync, mkdirSync, readFileSync, realpathSync, renameSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { basename, dirname, join, resolve, sep } from "node:path";
import { collapseHome } from "./paths";
import type {
  EffectiveCloudTest,
  K9Config,
  PolicySource,
  ProjectConfig,
  ProjectDocumentPayload,
  ProjectSummary,
  RepoConfig,
  RepoPolicy,
  RepoScopedConfig,
  TaskRecord,
} from "./types";

export const SLUG_PATTERN = /^[a-z0-9][a-z0-9-]{0,31}$/;
export const REPO_SLUG_PATTERN = /^(?!.*\.\.)(?!.*(?:^|\/)\.(?:\/|$))[A-Za-z0-9_][A-Za-z0-9._-]{0,99}(?:\/[A-Za-z0-9._-]{1,100})+$/;
export const BRANCH_NAME_PATTERN = /^(?!-)(?!.*\.\.)[A-Za-z0-9._\/-]{1,100}$/;
export const TASK_ID_SEPARATOR = "@";
export const PROJECT_DOCUMENT_INLINE_LIMIT = 16000;
export const PROJECT_DOCUMENT_MAX_CHARS = 262144;
export const SCOPED_ONLY_KEYS = ["repo", "repo_path", "worktree_root", "base_branch", "platform", "repo_key", "project"] as const;

const INSTANCE_CONFIG = Symbol("k9.instanceConfig");

export type RepoTarget = RepoConfig | RepoScopedConfig;

export function slugify(value: string): string {
  return value
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 32)
    .replace(/-+$/g, "");
}

export function repoNameOf(repo: string): string {
  return repo.split("/").filter(Boolean).pop() ?? "";
}

export function repoOwnerOf(repo: string): string {
  const parts = repo.split("/").filter(Boolean);
  if (parts.length < 2) {
    return "";
  }
  if (parts.length === 2) {
    return parts[0];
  }
  const first = parts[0];
  const hasHost = first.includes(".") || first.toLowerCase() === "localhost";
  return (hasHost ? parts.slice(1, -1) : parts.slice(0, -1)).join("/");
}

function normalizeRepoSlug(value: string): string {
  const parts = value
    .trim()
    .replace(/^\/+|\/+$/g, "")
    .split("/")
    .filter(Boolean)
    .map((part) => part.toLowerCase());
  if (parts.length >= 3 && parts[0] === "github.com") {
    return parts.slice(1).join("/");
  }
  return parts.join("/");
}

export function sameRepoSlug(a: string, b: string): boolean {
  return normalizeRepoSlug(a) === normalizeRepoSlug(b);
}

export function isPathInside(child: string, parent: string): boolean {
  return child === parent || child.startsWith(`${parent}${sep}`);
}

export function pathsOverlap(a: string, b: string): boolean {
  return isPathInside(a, b) || isPathInside(b, a);
}

export function isLocalClone(path: string): boolean {
  try {
    return statSync(path).isDirectory() && existsSync(join(path, ".git"));
  } catch {
    return false;
  }
}

export function guardInstanceConfig<T extends object>(config: T): T {
  if (Object.hasOwn(config, "current_repo")) {
    return config;
  }
  for (const key of SCOPED_ONLY_KEYS) {
    Object.defineProperty(config, key, {
      enumerable: false,
      configurable: true,
      get() {
        throw new Error(
          `repo-scoped config required: "${key}" was read from the instance config. Use scopeConfig(), scopeConfigForTask() or resolveRepoSelector() first`
        );
      },
    });
  }
  return config;
}

export function isRepoScoped(config: K9Config): config is RepoScopedConfig {
  return Object.hasOwn(config, "current_repo");
}

export function listRepos(config: K9Config): RepoConfig[] {
  return config.projects.flatMap((project) => project.repos);
}

export function findRepo(config: K9Config, repoKey: string): RepoConfig | null {
  return listRepos(config).find((repo) => repo.key === repoKey) ?? null;
}

export function findProject(config: K9Config, projectId: string): ProjectConfig | null {
  return config.projects.find((project) => project.id === projectId) ?? null;
}

export function legacyRepo(config: K9Config): RepoConfig | null {
  return listRepos(config).find((repo) => repo.legacy_task_ids) ?? null;
}

export function unscopeConfig(config: K9Config): K9Config {
  return (config as { [INSTANCE_CONFIG]?: K9Config })[INSTANCE_CONFIG] ?? config;
}

export type ProjectOverrides = Pick<ProjectConfig, "autonomy_level" | "auto_ship_after_gates" | "engine" | "cloud_test">;
export type RepoOverrides = Pick<RepoConfig, "autonomy_level" | "engine" | "cloud_test"> & Partial<Pick<RepoConfig, "platform">>;

export function repoPolicy(
  config: K9Config,
  project?: ProjectOverrides | null,
  repo?: RepoOverrides | null
): RepoPolicy {
  const base = unscopeConfig(config);
  const pick = <T>(repoValue: T | undefined, projectValue: T | undefined, globalValue: T): [T, PolicySource] =>
    repoValue !== undefined
      ? [repoValue, "repo"]
      : projectValue !== undefined
        ? [projectValue, "project"]
        : [globalValue, "global"];
  const [level, levelSource] = pick(repo?.autonomy_level, project?.autonomy_level, base.autonomy.default_level);
  const [ship, shipSource] = pick(undefined, project?.auto_ship_after_gates, base.autonomy.auto_ship_after_gates);
  const [engine, engineSource] = pick(repo?.engine, project?.engine, base.executor.active_engine);
  let cloudTest: EffectiveCloudTest;
  let cloudTestSource: PolicySource;
  if (repo?.cloud_test !== undefined) {
    cloudTest = repo.cloud_test;
    cloudTestSource = "repo";
  } else if (project?.cloud_test !== undefined) {
    cloudTest = project.cloud_test;
    cloudTestSource = "project";
  } else {
    cloudTest = repo?.platform === "ios" ? "cloud" : "off";
    cloudTestSource = "default";
  }
  return {
    effective_autonomy_level: level,
    autonomy_level_source: levelSource,
    effective_auto_ship_after_gates: ship,
    auto_ship_after_gates_source: shipSource,
    effective_engine: engine,
    engine_source: engineSource,
    effective_cloud_test: cloudTest,
    cloud_test_source: cloudTestSource,
  };
}

function scopedExecutor(base: K9Config, project: ProjectConfig, engine: string): K9Config["executor"] {
  const executor = base.executor;
  if (engine === executor.active_engine) {
    return executor;
  }
  const fallbacks = [project.engine, executor.active_engine, ...executor.fallback_engines].filter(
    (name): name is string => Boolean(name) && name !== engine && Object.hasOwn(executor.engines, name as string)
  );
  return { ...executor, active_engine: engine, fallback_engines: [...new Set(fallbacks)] };
}

export function scopeConfig(config: K9Config, repoKey: string): RepoScopedConfig {
  if (isRepoScoped(config) && config.repo_key === repoKey) {
    return config;
  }
  const base = unscopeConfig(config);
  const repo = findRepo(base, repoKey);
  const project = repo ? findProject(base, repo.project_id) : null;
  if (!repo || !project) {
    throw new Error(`Repository "${repoKey}" is not configured`);
  }
  const policy = repoPolicy(base, project, repo);
  const scoped: RepoScopedConfig & { [INSTANCE_CONFIG]: K9Config } = {
    ...base,
    [INSTANCE_CONFIG]: base,
    autonomy: {
      ...base.autonomy,
      default_level: policy.effective_autonomy_level,
      auto_ship_after_gates: policy.effective_auto_ship_after_gates,
    },
    executor: scopedExecutor(base, project, policy.effective_engine),
    project,
    current_repo: repo,
    repo_key: repo.key,
    repo: repo.repo,
    repo_path: repo.repo_path,
    worktree_root: repo.worktree_root,
    base_branch: repo.base_branch,
    platform: repo.platform,
  };
  return scoped;
}

export function hasGitHubItem(task: Pick<TaskRecord, "kind" | "number">): boolean {
  return task.kind !== "local" && task.number > 0;
}

export function taskUrlSlug(url: string | null | undefined): string | null {
  const match = /^https?:\/\/([^/]+)\/([^/]+\/[^/]+)\/(?:pull|issues)\/\d+/.exec(url || "");
  if (!match) {
    return null;
  }
  const host = match[1].toLowerCase().replace(/:\d+$/, "");
  return host === "github.com" ? match[2] : `${host}/${match[2]}`;
}

export function renamedTaskUrl(url: string, from: string, to: string): string | null {
  const slug = taskUrlSlug(url);
  if (!slug || !sameRepoSlug(slug, from)) {
    return null;
  }
  const name = to.split("/").slice(-2).join("/");
  return url.replace(/^(https?:\/\/[^/]+\/)[^/]+\/[^/]+/, (_match, origin: string) => `${origin}${name}`);
}

export function taskMatchesRepo(task: Pick<TaskRecord, "url">, repo: RepoConfig): boolean {
  const slug = taskUrlSlug(task.url);
  return !slug || sameRepoSlug(slug, repo.repo);
}

export function repoUrlMarker(repo: RepoConfig): string {
  return `/${repoOwnerOf(repo.repo)}/${repoNameOf(repo.repo)}/`.toLowerCase();
}

export function scopeConfigForTask(
  config: K9Config,
  task: Pick<TaskRecord, "id" | "repo_key" | "url">
): RepoScopedConfig {
  if (!task.repo_key) {
    throw new Error(
      `Task ${task.id} has no repository assigned: it was created before projects and its URL does not belong to the repository flagged legacy_task_ids. Archive it, or fix legacy_task_ids in config.toml and restart K9`
    );
  }
  const repo = findRepo(config, task.repo_key);
  if (!repo) {
    throw new Error(
      `Task ${task.id} belongs to repository "${task.repo_key}", which is not configured. Add it back in Settings > Projects or archive the task`
    );
  }
  if (!taskMatchesRepo(task, repo)) {
    const slug = taskUrlSlug(task.url);
    throw new Error(
      `Task ${task.id} was created for ${slug}, but repository "${repo.key}" now points at ${repo.repo}. Set "repo" of "${repo.key}" back to ${slug} in config.toml, then change the name in Settings > Projects if the repository was renamed on GitHub: that moves its tasks along. Otherwise archive the task`
    );
  }
  return scopeConfig(config, repo.key);
}

export function tryScopeConfigForTask(
  config: K9Config,
  task: Pick<TaskRecord, "id" | "repo_key" | "url">
): RepoScopedConfig | null {
  const repo = task.repo_key ? findRepo(config, task.repo_key) : null;
  return repo && taskMatchesRepo(task, repo) ? scopeConfig(config, repo.key) : null;
}

export function requireRepoScope(config: K9Config, where: string): RepoScopedConfig {
  if (!config || typeof config !== "object" || !isRepoScoped(config)) {
    throw new Error(`${where} requires a repo-scoped config`);
  }
  return config;
}

export function repoScopes(config: K9Config): RepoScopedConfig[] {
  return listRepos(config).map((repo) => scopeConfig(config, repo.key));
}

export function resolveRepoSelector(config: K9Config, selector?: unknown): RepoScopedConfig {
  const repos = listRepos(config);
  if (repos.length === 0) {
    throw new Error("No repositories are configured. Add one in Settings > Projects");
  }
  const keys = repos.map((repo) => repo.key).join(", ");
  if (selector === undefined || selector === null || selector === "") {
    if (repos.length > 1) {
      throw new Error(`Several repositories are configured (${keys}). Say which one with "repo"`);
    }
    return scopeConfig(config, repos[0].key);
  }
  if (typeof selector !== "string") {
    throw new Error("repo must be a repository key or owner/name");
  }
  const wanted = selector.trim();
  const match =
    repos.find((repo) => repo.key === wanted) ??
    repos.find((repo) => wanted.includes("/") && sameRepoSlug(repo.repo, wanted));
  if (!match) {
    throw new Error(`Unknown repository: ${wanted}. Configured: ${keys}`);
  }
  return scopeConfig(config, match.key);
}

export function repoForCwd(config: K9Config, cwd: string): RepoConfig | null {
  const real = (path: string) => {
    try {
      return realpathSync(path);
    } catch {
      return resolve(path);
    }
  };
  const here = real(cwd);
  let best: { repo: RepoConfig; length: number } | null = null;
  for (const repo of listRepos(config)) {
    for (const candidate of [repo.repo_path, repo.worktree_root]) {
      const rootPath = real(candidate);
      const inside = here === rootPath || here.startsWith(`${rootPath}${sep}`);
      if (inside && (!best || rootPath.length > best.length)) {
        best = { repo, length: rootPath.length };
      }
    }
  }
  return best ? best.repo : null;
}

function repoOf(target: RepoTarget): RepoConfig {
  const repo = Object.hasOwn(target, "current_repo")
    ? (target as RepoScopedConfig).current_repo
    : (target as RepoConfig);
  if (!repo || typeof repo.key !== "string" || !SLUG_PATTERN.test(repo.key) || typeof repo.legacy_task_ids !== "boolean") {
    throw new Error("repo-scoped config required: a task id or tab label needs a repository");
  }
  return repo;
}

function positiveNumber(value: number, what: string): number {
  if (!Number.isSafeInteger(value) || value <= 0) {
    throw new Error(`Invalid ${what}: ${String(value)}`);
  }
  return value;
}

function idSlug(value: string): string {
  if (!/^[a-z0-9-]+$/.test(value)) {
    throw new Error(`Invalid task id slug: ${value || "(empty)"}`);
  }
  return value;
}

export function taskIdSuffix(target: RepoTarget): string {
  const repo = repoOf(target);
  return repo.legacy_task_ids ? "" : `${TASK_ID_SEPARATOR}${repo.key}`;
}

export function taskIdFor(target: RepoTarget, base: string): string {
  return `${base}${taskIdSuffix(target)}`;
}

export function prTaskId(target: RepoTarget, prNumber: number): string {
  return taskIdFor(target, `pr-${positiveNumber(prNumber, "PR number")}`);
}

export function issueTaskId(target: RepoTarget, issueNumber: number): string {
  return taskIdFor(target, `issue-${positiveNumber(issueNumber, "issue number")}`);
}

export function localTaskId(target: RepoTarget, branchSlug: string): string {
  return taskIdFor(target, `local-${idSlug(branchSlug)}`);
}

export function adhocTaskId(target: RepoTarget, titleSlug: string, sequence: number): string {
  return taskIdFor(target, `local-adhoc-${idSlug(titleSlug)}-${positiveNumber(sequence, "ad-hoc sequence")}`);
}

export function featureEvalTaskId(target: RepoTarget, titleSlug: string, sequence: number): string {
  return taskIdFor(target, `eval-${idSlug(titleSlug)}-${positiveNumber(sequence, "feature evaluation sequence")}`);
}

export function parseTaskId(taskId: string): { base: string; repo_key: string | null } {
  const at = taskId.lastIndexOf(TASK_ID_SEPARATOR);
  const suffix = at > 0 ? taskId.slice(at + 1) : "";
  return SLUG_PATTERN.test(suffix) ? { base: taskId.slice(0, at), repo_key: suffix } : { base: taskId, repo_key: null };
}

export function isGitHubSyncEnabled(target: RepoTarget): boolean {
  return repoOf(target).github_sync !== false;
}

export function hasAnyGitHubSyncRepo(config: K9Config): boolean {
  return listRepos(config).some((repo) => repo.github_sync);
}

export function rexLabelSuffix(target: RepoTarget): string {
  const repo = repoOf(target);
  return repo.legacy_task_ids ? "" : ` ${TASK_ID_SEPARATOR}${repo.key}`;
}

export function summarizeProjects(
  config: K9Config,
  pausedSince: (projectId: string) => string | null = () => null
): ProjectSummary[] {
  return config.projects.map((project) => ({
    id: project.id,
    name: project.name,
    description: project.description,
    paused: project.paused,
    paused_since: project.paused ? pausedSince(project.id) : null,
    autonomy_level: project.autonomy_level ?? null,
    auto_ship_after_gates: project.auto_ship_after_gates ?? null,
    engine: project.engine ?? null,
    cloud_test: project.cloud_test ?? null,
    instructions_path: collapseHome(project.instructions_path),
    repos: project.repos.map((repo) => ({
      key: repo.key,
      project_id: repo.project_id,
      repo: repo.repo,
      repo_path: collapseHome(repo.repo_path),
      worktree_root: collapseHome(repo.worktree_root),
      base_branch: repo.base_branch,
      role: repo.role,
      description: repo.description,
      platform: repo.platform,
      github_sync: repo.github_sync,
      legacy_task_ids: repo.legacy_task_ids,
      device_install_command: repo.device_install_command,
      preview_command: repo.preview_command,
      autonomy_level: repo.autonomy_level ?? null,
      engine: repo.engine ?? null,
      cloud_test: repo.cloud_test ?? null,
      ...repoPolicy(config, project, repo),
      label_suffix: rexLabelSuffix(repo),
    })),
  }));
}

const PROJECT_DOCUMENT_SCAFFOLD = `<!--
Shared project document for "<name>".

K9 adds this document to every agent prompt for this project, together with a generated table of its repositories (key, role, GitHub slug, local path, platform). Do not repeat that table here.
Text inside HTML comments, like this block, is left out of agent prompts. Agents receive the first 16,000 characters inline and the path of this file for the rest.

Write what an agent cannot learn from a single repository. Keep build, test and style rules in each repository's own AGENTS.md or CLAUDE.md.

To start, delete the two marker lines around the outline below, then fill it in:
- What the product is: what it does and who uses it, in a few sentences.
- Repositories and how they relate: what each one owns, and which one calls or generates code for which.
- Cross-repository contracts: APIs, schemas, shared types, generated clients, environment variables, and the order in which changes ship.
- Conventions: rules that apply to every repository, such as naming, versioning, branching and review.
-->

<!--
## What the product is

## Repositories and how they relate

## Cross-repository contracts

## Conventions
-->
`;

function documentRevision(path: string): string {
  try {
    const stat = statSync(path);
    return `${Math.trunc(stat.mtimeMs)}:${stat.size}`;
  } catch {
    return "";
  }
}

export function ensureProjectInstructions(project: ProjectConfig): string {
  const path = project.instructions_path;
  const name = project.name.replace(/-{2,}/g, "-");
  mkdirSync(dirname(path), { recursive: true });
  try {
    writeFileSync(path, PROJECT_DOCUMENT_SCAFFOLD.replace("<name>", () => name), { encoding: "utf8", flag: "wx" });
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code !== "EEXIST") {
      throw err;
    }
  }
  return path;
}

export function readProjectDocument(project: ProjectConfig): ProjectDocumentPayload {
  const path = project.instructions_path;
  const revision = documentRevision(path);
  let exists = true;
  let text = "";
  try {
    text = readFileSync(path, "utf8");
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code !== "ENOENT") {
      throw new Error(`Cannot read the project document ${path}: ${err instanceof Error ? err.message : String(err)}`);
    }
    exists = false;
  }
  const inlineChars = inlineProjectText(text).length;
  return {
    project_id: project.id,
    path: collapseHome(path),
    exists,
    text,
    inline_chars: inlineChars,
    inline_limit: PROJECT_DOCUMENT_INLINE_LIMIT,
    max_chars: PROJECT_DOCUMENT_MAX_CHARS,
    truncated: inlineChars > PROJECT_DOCUMENT_INLINE_LIMIT,
    revision,
  };
}

export function writeProjectInstructions(
  project: ProjectConfig,
  text: string,
  baseRevision?: string | null
): ProjectDocumentPayload {
  if (typeof text !== "string") {
    throw new Error("Project document text must be a string");
  }
  if (text.length > PROJECT_DOCUMENT_MAX_CHARS) {
    throw new Error("The project document can be at most 262,144 characters");
  }
  const path = project.instructions_path;
  if (typeof baseRevision === "string" && baseRevision !== documentRevision(path)) {
    throw new Error("The project document changed on disk. Reload it before saving");
  }
  mkdirSync(dirname(path), { recursive: true });
  const tempPath = join(dirname(path), `.${basename(path)}.${process.pid}.${Date.now()}.tmp`);
  try {
    writeFileSync(tempPath, text, "utf8");
    renameSync(tempPath, path);
  } catch (err) {
    try {
      unlinkSync(tempPath);
    } catch {}
    throw err;
  }
  return readProjectDocument(project);
}

export interface ProjectInstructions {
  path: string;
  exists: boolean;
  text: string;
  total_chars: number;
  truncated: boolean;
}

export function inlineProjectText(raw: string): string {
  return raw
    .replace(/\r\n?/g, "\n")
    .replace(/<!--[\s\S]*?-->/g, "")
    .trim();
}

export function readProjectInstructions(
  project: ProjectConfig,
  limit = PROJECT_DOCUMENT_INLINE_LIMIT
): ProjectInstructions {
  const path = project.instructions_path;
  let raw: string;
  try {
    raw = readFileSync(path, "utf8");
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code === "ENOENT") {
      return { path, exists: false, text: "", total_chars: 0, truncated: false };
    }
    throw new Error(`Cannot read the project document ${path}: ${err instanceof Error ? err.message : String(err)}`);
  }
  const full = inlineProjectText(raw);
  if (full.length <= limit) {
    return { path, exists: true, text: full, total_chars: full.length, truncated: false };
  }
  let cut = full.slice(0, limit);
  const lastBreak = cut.lastIndexOf("\n");
  if (lastBreak >= limit - 400) {
    cut = cut.slice(0, lastBreak);
  }
  const last = cut.charCodeAt(cut.length - 1);
  if (last >= 0xd800 && last <= 0xdbff) {
    cut = cut.slice(0, -1);
  }
  return { path, exists: true, text: cut.trimEnd(), total_chars: full.length, truncated: true };
}

function cell(value: string): string {
  return value.replace(/\|/g, "\\|").replace(/\s+/g, " ").trim() || "-";
}

function cloudTestContextLine(effective: EffectiveCloudTest): string {
  if (effective === "cloud") {
    return "Runtime test execution policy (`cloud_test = cloud`): prefer `k9 cloud-test --cmd \"<cmd>\"` on a clean pushed branch for heavy or full test suites and CI builds; do not use `--dirty` by default.";
  }
  if (effective === "local") {
    return "Runtime test execution override (`cloud_test = local`): cloud test offload is set to local for this project. Run tests locally and do NOT call `k9 cloud-test` (overrides any cloud-offload guidance in `PROJECT.md`).";
  }
  return "";
}

export function renderProjectContext(config: RepoScopedConfig): string {
  const project = config.project;
  const doc = readProjectInstructions(project);
  const policy = repoPolicy(config, project, config.current_repo);
  const cloudTestLine = cloudTestContextLine(policy.effective_cloud_test);
  if (project.repos.length <= 1 && !doc.text) {
    return cloudTestLine ? ["## Project Context", "", cloudTestLine].join("\n") : "";
  }
  const lines = [
    "## Project Context",
    "",
    `This task belongs to the project **${project.name}**.${project.description ? ` ${project.description}` : ""}`,
    "",
    "| Repository | Role | Remote | Local checkout | Platform | Workflow | Notes |",
    "| --- | --- | --- | --- | --- | --- | --- |",
  ];
  for (const repo of project.repos) {
    const name = repo.key === config.repo_key ? `\`${repo.key}\` (this task)` : `\`${repo.key}\``;
    const workflow = repo.github_sync ? "github" : "local (github_sync: off)";
    lines.push(
      `| ${name} | ${cell(repo.role)} | ${repo.repo} | \`${repo.repo_path}\` | ${repo.platform} | ${workflow} | ${cell(repo.description)} |`
    );
  }
  if (project.repos.length > 1) {
    const privacyRule = isGitHubSyncEnabled(config)
      ? "- This section and the other repositories can be private. Do not name or quote them in text that K9 publishes to GitHub (`pr_title`, `pr_body`, `draft_github_comment`, `thread_actions[].reply`) unless the task instructions ask for it."
      : "- This section and the other repositories can be private. Do not name or quote them in external PR, MR, or issue text unless the task instructions ask for it.";
    lines.push(
      "",
      "Rules for the repositories of this project:",
      "",
      `- Work only in the directory this prompt names as the worktree for \`${config.repo_key}\`. The checkouts of the other repositories listed above are the maintainer's working copies and are read-only reference: do not edit files, install dependencies, run builds or tests, commit, push, stash or switch branches there.`,
      "- Those checkouts can be on any branch and can hold uncommitted changes. Read them to understand contracts; do not assume they match the default branch.",
      `- When the task needs a change in another repository, do not make it. Finish the part that belongs in \`${config.repo_key}\`, then report the rest: add a section \`## Changes needed in other repositories\` to \`details_markdown\` with one bullet per repository (its key, what must change, and whether this task's change is safe to merge first), repeat each as one short entry in \`decision_card.review_caveats\`, and mention it in \`summary\`. The maintainer opens a separate task there.`,
      `- If no part of the change belongs in \`${config.repo_key}\`, make no edits and no commits. For an issue evaluation or reproduction, set \`recommendation\` to \`"defer"\` and start \`hold_reason\` with the key of the repository that has to change. For any other task, explain it in \`summary\` and use the status this prompt lists for work the maintainer has to look at (\`needs_review\` when it is listed, otherwise \`failed\`).`,
      privacyRule,
      "- Build, test and style rules for a repository are in its own `AGENTS.md` or `CLAUDE.md`."
    );
  }
  if (doc.text) {
    lines.push("", "### Shared project document", "", "<project_document>", doc.text, "</project_document>");
    if (doc.truncated) {
      lines.push(
        "",
        `K9 cut the document above at ${PROJECT_DOCUMENT_INLINE_LIMIT} of ${doc.total_chars} characters. The full text is in \`${doc.path}\`; read that file if you need the rest.`
      );
    }
  }
  if (cloudTestLine) {
    lines.push("", cloudTestLine);
  }
  return lines.join("\n");
}

export function renderProjectBrief(
  project: ProjectConfig,
  options: { documentLimit?: number; currentRepoKey?: string | null } = {}
): string {
  const limit = options.documentLimit ?? PROJECT_DOCUMENT_INLINE_LIMIT;
  const lines = [`Project "${project.name}" (id ${project.id})${project.description ? `: ${project.description}` : ""}`];
  if (project.repos.length === 0) {
    lines.push("Repositories: none");
  } else {
    lines.push("Repositories:");
    for (const repo of project.repos) {
      const mark = repo.key === options.currentRepoKey ? " (this task)" : "";
      const workflow = repo.github_sync ? "" : " | local workflow (github_sync: off)";
      const note = repo.description ? ` | ${repo.description}` : "";
      lines.push(
        `- ${repo.key}${mark}: ${repo.repo} | role: ${repo.role || "-"} | platform: ${repo.platform}${workflow}${note}`
      );
    }
  }
  if (limit > 0) {
    const doc = readProjectInstructions(project, limit);
    if (doc.text) {
      lines.push("Shared project document:", "<project_document>", doc.text, "</project_document>");
      if (doc.truncated) {
        lines.push(`The document is cut at ${limit} of ${doc.total_chars} characters.`);
      }
    }
  }
  return lines.join("\n");
}

export interface RepoIdForms {
  repo_key: string;
  unsuffixed: number;
  suffixed: number;
}

export function idFormProblems(
  config: K9Config,
  forms: RepoIdForms[],
  unassignedUrls: string[] = []
): Array<{ repo_key: string; message: string }> {
  const problems: Array<{ repo_key: string; message: string }> = [];
  const counted = new Map<string, RepoIdForms>(forms.map((form) => [form.repo_key, { ...form }]));
  for (const url of unassignedUrls) {
    const slug = taskUrlSlug(url);
    const owner = slug ? listRepos(config).find((repo) => sameRepoSlug(repo.repo, slug)) : undefined;
    if (!owner) {
      continue;
    }
    const form = counted.get(owner.key) ?? { repo_key: owner.key, unsuffixed: 0, suffixed: 0 };
    form.unsuffixed += 1;
    counted.set(owner.key, form);
  }
  for (const form of counted.values()) {
    const repo = findRepo(config, form.repo_key);
    if (!repo) {
      continue;
    }
    const table = `[projects.${repo.project_id}.repos.${repo.key}]`;
    if (!repo.legacy_task_ids && form.unsuffixed > 0) {
      problems.push({
        repo_key: repo.key,
        message: `Repository "${repo.key}" has ${form.unsuffixed} open task(s) with pre-project ids, but legacy_task_ids is not set on it. Add legacy_task_ids = true to ${table} and to no other repository. Polling of "${repo.key}" is paused until then`,
      });
    } else if (repo.legacy_task_ids && form.suffixed > 0) {
      problems.push({
        repo_key: repo.key,
        message: `Repository "${repo.key}" is flagged legacy_task_ids but has ${form.suffixed} open task(s) with suffixed ids. Remove the flag from ${table}. Polling of "${repo.key}" is paused until then`,
      });
    }
  }
  return problems;
}
