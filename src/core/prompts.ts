import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { PROMPTS_DIR, RUNS_DIR } from "./paths";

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
  repo: string;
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

export function renderAdhocPromptFile(input: AdhocPromptInput): string {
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

  return renderPromptFile(input.taskId, "adhoc-task.md", {
    TASK_ID: input.taskId,
    TITLE: input.title,
    REPO: input.repo,
    BRANCH_NAME: input.branchName,
    BASE_REF: input.baseRef,
    WORKTREE_PATH: input.worktreePath,
    SIMULATOR_SECTION: simulatorLines,
    RUN_DIR: runDir,
    RESULT_PATH: resultPath,
    ENGINE: input.engine,
    REPORT_LANGUAGE: input.reportLanguage,
    INSTRUCTIONS: input.instructions,
  });
}

export function renderPromptFile(
  taskId: string,
  templateName:
    | "pr-qa.md"
    | "pr-fix-ci.md"
    | "issue-repro.md"
    | "issue-feature.md"
    | "issue-fix.md"
    | "task-followup.md"
    | "pr-babysit-threads.md"
    | "pr-verify.md"
    | "pr-interrogate.md"
    | "local-qa.md"
    | "adhoc-task.md",
  vars: Record<string, string>
): string {
  const templatePath = join(PROMPTS_DIR, templateName);
  let content = readFileSync(templatePath, "utf8");
  for (const [key, value] of Object.entries(vars)) {
    content = content.replaceAll(`{{${key}}}`, value);
  }
  const promptPath = getPromptPath(taskId);
  writeFileSync(promptPath, content, "utf8");
  return promptPath;
}
