import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { EXECUTABLE_PATH, IS_STANDALONE, PROMPTS_DIR, RUNS_DIR } from "./paths";
import { renderProjectContext, requireRepoScope } from "./projects";
import type { RelatedPRRecord, RepoPlatform, RepoScopedConfig } from "./types";

export const PROMPT_TEMPLATE_NAMES = [
  "pr-qa.md",
  "pr-fix-ci.md",
  "issue-repro.md",
  "issue-feature.md",
  "eval-followup.md",
  "eval-test.md",
  "issue-fix.md",
  "task-followup.md",
  "pr-babysit-threads.md",
  "pr-verify.md",
  "pr-interrogate.md",
  "local-qa.md",
  "adhoc-task.md",
] as const;

export type PromptTemplateName = (typeof PROMPT_TEMPLATE_NAMES)[number];

const GENERIC_PROMPTS_DIR = join(PROMPTS_DIR, "generic");
const WEB_PROMPTS_DIR = join(PROMPTS_DIR, "web");
const PROJECT_CONTEXT_TOKEN = "{{PROJECT_CONTEXT}}";
const PROJECT_CONTEXT_LINE = `\n${PROJECT_CONTEXT_TOKEN}\n`;
const TEMPLATE_TOKEN_PATTERN = /\{\{([A-Z][A-Z0-9_]*)\}\}/g;
const K9_COMMAND_PREFIX = "`k9 ";
const CODE_COMMENT_RULE_ON =
  "Write ZERO code comments (inline comments, block comments, doc comments, TODOs) and ZERO lint/type suppressions.";
const CODE_COMMENT_RULE_OFF = "Match the comment style of the surrounding code, and add no lint or type suppressions.";

let bundledPromptTemplates: ReadonlyMap<string, string> | null = null;

export function loadBundledPromptTemplates(): string | null {
  if (!existsSync(PROMPTS_DIR)) {
    return `the prompt templates directory ${PROMPTS_DIR} does not exist`;
  }
  const missing = PROMPT_TEMPLATE_NAMES.filter((name) => !existsSync(join(PROMPTS_DIR, name)));
  if (missing.length > 0) {
    return `prompt templates are missing from ${PROMPTS_DIR}: ${missing.join(", ")}`;
  }
  const paths = PROMPT_TEMPLATE_NAMES.flatMap((name) => [
    join(PROMPTS_DIR, name),
    join(GENERIC_PROMPTS_DIR, name),
    join(WEB_PROMPTS_DIR, name),
  ]);
  const templates = new Map<string, string>();
  for (const path of paths.filter((candidate) => existsSync(candidate))) {
    try {
      templates.set(path, readFileSync(path, "utf8"));
    } catch (error) {
      return `prompt template ${path} could not be read: ${error instanceof Error ? error.message : String(error)}`;
    }
  }
  bundledPromptTemplates = templates;
  return null;
}

function loadedBundledPromptTemplates(): ReadonlyMap<string, string> {
  const problem = bundledPromptTemplates ? null : loadBundledPromptTemplates();
  if (!bundledPromptTemplates) {
    throw new Error(`Cannot render prompts: ${problem}. Reinstall K9.app to restore them.`);
  }
  return bundledPromptTemplates;
}

function promptTemplateExists(path: string): boolean {
  return IS_STANDALONE ? loadedBundledPromptTemplates().has(path) : existsSync(path);
}

function readPromptTemplate(path: string): string {
  if (!IS_STANDALONE) {
    return readFileSync(path, "utf8");
  }
  const template = loadedBundledPromptTemplates().get(path);
  if (template === undefined) {
    throw new Error(`Prompt template ${path} is not part of this K9.app`);
  }
  return template;
}

export function shellQuote(value: string): string {
  return `'${value.replaceAll("'", `'\\''`)}'`;
}

function substituteTemplateText(text: string, vars: Record<string, string>): string {
  if (!IS_STANDALONE) {
    return substituteVars(text, vars);
  }
  const k9Command = `\`${shellQuote(EXECUTABLE_PATH)} `;
  return text
    .split(K9_COMMAND_PREFIX)
    .map((part) => substituteVars(part, vars))
    .join(k9Command);
}

export function resolvePromptTemplatePath(platform: RepoPlatform, templateName: PromptTemplateName): string {
  if (!(PROMPT_TEMPLATE_NAMES as readonly string[]).includes(templateName)) {
    throw new Error(`Unknown prompt template: ${String(templateName)}`);
  }
  if (platform !== "ios" && platform !== "generic" && platform !== "web") {
    throw new Error(`Unknown repository platform: ${String(platform)}`);
  }
  const webPath = join(WEB_PROMPTS_DIR, templateName);
  if (platform === "web" && promptTemplateExists(webPath)) {
    return webPath;
  }
  const genericPath = join(GENERIC_PROMPTS_DIR, templateName);
  return platform !== "ios" && promptTemplateExists(genericPath) ? genericPath : join(PROMPTS_DIR, templateName);
}

export function getRunDir(taskId: string): string {
  const dir = join(RUNS_DIR, taskId);
  mkdirSync(dir, { recursive: true });
  return dir;
}

export function getPromptPath(taskId: string): string {
  return join(getRunDir(taskId), "PROMPT.md");
}

export function getResultPath(taskId: string): string {
  return join(getRunDir(taskId), "result.json");
}

export function getProgressPath(taskId: string): string {
  return join(getRunDir(taskId), "progress.json");
}

export function getFollowupHistoryPath(taskId: string): string {
  return join(getRunDir(taskId), "followup-history.json");
}

export function getRexFinalLogPath(taskId: string): string {
  return join(getRunDir(taskId), "rex-final.log");
}

export function getAdhocSpecPath(taskId: string): string {
  return join(getRunDir(taskId), "adhoc-spec.json");
}

export function getRunHistoryDir(taskId: string, runId: number, kind: string): string {
  const dir = join(getRunDir(taskId), "history", `${String(runId).padStart(4, "0")}-${kind}`);
  mkdirSync(dir, { recursive: true });
  return dir;
}

export interface AdhocPromptInput {
  taskId: string;
  title: string;
  branchName: string;
  baseRef: string;
  worktreePath: string;
  instructions: string;
  engine: string;
  reportLanguage: string;
  simulatorUdid?: string | null;
  sourcePackagesPath?: string;
  simDerivedPath?: string;
  simBuildFlags?: string;
  deviceDerivedPath?: string;
  previewVars?: Record<string, string>;
}

export function renderAdhocPromptFile(config: RepoScopedConfig, input: AdhocPromptInput): string {
  requireRepoScope(config, "renderAdhocPromptFile");
  const ios = config.platform === "ios";
  if (!ios && input.simulatorUdid) {
    throw new Error(`Ad-hoc task ${input.taskId}: a simulator was leased for a ${config.platform} repository`);
  }
  const runDir = getRunDir(input.taskId);
  const resultPath = getResultPath(input.taskId);
  const simulatorLines = input.simulatorUdid
    ? [
        `- **Dedicated Simulator UDID:** \`${input.simulatorUdid}\``,
        input.sourcePackagesPath ? `- **Shared SwiftPM Cache:** \`${input.sourcePackagesPath}\`` : "",
        input.simDerivedPath ? `- **Dedicated Simulator DerivedData:** \`${input.simDerivedPath}\`` : "",
        input.simBuildFlags ? `- **Simulator Build Flags:** \`${input.simBuildFlags}\`` : "",
        input.deviceDerivedPath ? `- **Shared Device DerivedData:** \`${input.deviceDerivedPath}\`` : "",
      ]
        .filter(Boolean)
        .join("\n")
    : "- **Simulator:** Not leased (no iOS Simulator required unless requested)";

  return renderPromptFile(config, input.taskId, "adhoc-task.md", {
    TASK_ID: input.taskId,
    TITLE: input.title,
    REPO: config.repo,
    BRANCH_NAME: input.branchName,
    BASE_REF: input.baseRef,
    WORKTREE_PATH: input.worktreePath,
    ...(ios ? { SIMULATOR_SECTION: simulatorLines } : {}),
    ...(config.platform === "web" ? input.previewVars ?? {} : {}),
    RUN_DIR: runDir,
    RESULT_PATH: resultPath,
    ENGINE: input.engine,
    REPORT_LANGUAGE: input.reportLanguage,
    INSTRUCTIONS: input.instructions,
  });
}

export function parseRelatedPRs(raw: string | null | undefined): RelatedPRRecord[] {
  if (!raw) {
    return [];
  }
  try {
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) {
      return [];
    }
    const items: RelatedPRRecord[] = [];
    for (const entry of parsed) {
      if (!entry || typeof entry !== "object") {
        continue;
      }
      const record = entry as Record<string, unknown>;
      const num = Number(record.number);
      const rawState = typeof record.state === "string" ? record.state.trim().toUpperCase() : "";
      if (
        !Number.isInteger(num) ||
        num <= 0 ||
        (rawState !== "OPEN" && rawState !== "MERGED" && rawState !== "CLOSED")
      ) {
        continue;
      }
      items.push({
        number: num,
        title: typeof record.title === "string" && record.title.trim() ? record.title.trim() : `PR #${num}`,
        url: typeof record.url === "string" ? record.url.trim() : "",
        state: rawState,
        is_draft: record.is_draft === true,
        merged_at: typeof record.merged_at === "string" && record.merged_at.trim() ? record.merged_at.trim() : null,
        author: typeof record.author === "string" && record.author.trim() ? record.author.trim() : null,
      });
    }
    return items;
  } catch {
    return [];
  }
}

export function formatRelatedPRs(prs: RelatedPRRecord[]): string {
  if (!Array.isArray(prs) || prs.length === 0) {
    return "(none)";
  }
  return prs
    .map((pr) => {
      const stateLabel = pr.state === "OPEN" && pr.is_draft ? "OPEN (DRAFT)" : pr.state;
      const mergedSuffix = pr.state === "MERGED" && pr.merged_at ? `, merged ${pr.merged_at.slice(0, 10)}` : "";
      const authorSuffix = pr.author ? ` (@${pr.author})` : "";
      const urlSuffix = pr.url ? ` (${pr.url})` : "";
      return `- PR #${pr.number} [${stateLabel}${mergedSuffix}]: ${pr.title}${authorSuffix}${urlSuffix}`;
    })
    .join("\n");
}

function substituteVars(text: string, vars: Record<string, string>): string {
  let content = text;
  for (const [key, value] of Object.entries(vars)) {
    content = content.replaceAll(`{{${key}}}`, value);
  }
  return content;
}

export function renderPromptFile(
  config: RepoScopedConfig,
  taskId: string,
  templateName: PromptTemplateName,
  vars: Record<string, string>
): string {
  requireRepoScope(config, "renderPromptFile");
  for (const reserved of ["PROJECT_CONTEXT", "CODE_COMMENT_RULE"]) {
    if (Object.hasOwn(vars, reserved)) {
      throw new Error(`${reserved} is rendered by renderPromptFile and cannot be passed as a variable`);
    }
  }
  if (vars.REPO !== config.repo) {
    throw new Error(`Prompt for ${taskId}: REPO is ${String(vars.REPO)} but the task's repository is ${config.repo}`);
  }
  const templatePath = resolvePromptTemplatePath(config.platform, templateName);
  const template = readPromptTemplate(templatePath);
  const at = template.indexOf(PROJECT_CONTEXT_LINE);
  if (at < 0 || template.split(PROJECT_CONTEXT_TOKEN).length !== 2) {
    throw new Error(`Prompt template ${templatePath} must contain exactly one line that reads ${PROJECT_CONTEXT_TOKEN}`);
  }
  const head = template.slice(0, at + 1);
  const tail = template.slice(at + PROJECT_CONTEXT_LINE.length);
  const values: Record<string, string> = {
    CODE_COMMENT_RULE: config.autonomy.comment_gate ? CODE_COMMENT_RULE_ON : CODE_COMMENT_RULE_OFF,
    ...vars,
  };
  for (const match of `${head}${tail}`.matchAll(TEMPLATE_TOKEN_PATTERN)) {
    if (typeof values[match[1]] !== "string") {
      throw new Error(
        `Prompt template ${templatePath} uses {{${match[1]}}} but no value was provided for a ${config.platform} repository`
      );
    }
  }
  const block = renderProjectContext(config);
  const content = `${substituteTemplateText(head, values)}${block ? `${block}\n\n` : ""}${substituteTemplateText(tail, values)}`;
  const promptPath = getPromptPath(taskId);
  writeFileSync(promptPath, content, "utf8");
  return promptPath;
}
