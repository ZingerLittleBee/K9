import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { PROMPTS_DIR, RUNS_DIR } from "./paths";
import { renderProjectContext, requireRepoScope } from "./projects";
import type { RepoPlatform, RepoScopedConfig } from "./types";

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
const PROJECT_CONTEXT_TOKEN = "{{PROJECT_CONTEXT}}";
const PROJECT_CONTEXT_LINE = `\n${PROJECT_CONTEXT_TOKEN}\n`;
const TEMPLATE_TOKEN_PATTERN = /\{\{([A-Z][A-Z0-9_]*)\}\}/g;

export function resolvePromptTemplatePath(platform: RepoPlatform, templateName: PromptTemplateName): string {
  if (!(PROMPT_TEMPLATE_NAMES as readonly string[]).includes(templateName)) {
    throw new Error(`Unknown prompt template: ${String(templateName)}`);
  }
  if (platform !== "ios" && platform !== "generic") {
    throw new Error(`Unknown repository platform: ${String(platform)}`);
  }
  const genericPath = join(GENERIC_PROMPTS_DIR, templateName);
  return platform === "generic" && existsSync(genericPath) ? genericPath : join(PROMPTS_DIR, templateName);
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
    RUN_DIR: runDir,
    RESULT_PATH: resultPath,
    ENGINE: input.engine,
    REPORT_LANGUAGE: input.reportLanguage,
    INSTRUCTIONS: input.instructions,
  });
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
  if (Object.hasOwn(vars, "PROJECT_CONTEXT")) {
    throw new Error("PROJECT_CONTEXT is rendered by renderPromptFile and cannot be passed as a variable");
  }
  if (vars.REPO !== config.repo) {
    throw new Error(`Prompt for ${taskId}: REPO is ${String(vars.REPO)} but the task's repository is ${config.repo}`);
  }
  const templatePath = resolvePromptTemplatePath(config.platform, templateName);
  const template = readFileSync(templatePath, "utf8");
  const at = template.indexOf(PROJECT_CONTEXT_LINE);
  if (at < 0 || template.split(PROJECT_CONTEXT_TOKEN).length !== 2) {
    throw new Error(`Prompt template ${templatePath} must contain exactly one line that reads ${PROJECT_CONTEXT_TOKEN}`);
  }
  const head = template.slice(0, at + 1);
  const tail = template.slice(at + PROJECT_CONTEXT_LINE.length);
  for (const match of `${head}${tail}`.matchAll(TEMPLATE_TOKEN_PATTERN)) {
    if (typeof vars[match[1]] !== "string") {
      throw new Error(
        `Prompt template ${templatePath} uses {{${match[1]}}} but no value was provided for a ${config.platform} repository`
      );
    }
  }
  const block = renderProjectContext(config);
  const content = `${substituteVars(head, vars)}${block ? `${block}\n\n` : ""}${substituteVars(tail, vars)}`;
  const promptPath = getPromptPath(taskId);
  writeFileSync(promptPath, content, "utf8");
  return promptPath;
}
