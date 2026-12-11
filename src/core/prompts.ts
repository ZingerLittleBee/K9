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

export function getImplementRequestPath(taskId: string): string {
  return join(getRunDir(taskId), "implement_request.json");
}

export function getFollowupRequestPath(taskId: string): string {
  return join(getRunDir(taskId), "followup_request.json");
}

export function getFollowupHistoryPath(taskId: string): string {
  return join(getRunDir(taskId), "followup-history.json");
}

export function getFixCIRequestPath(taskId: string): string {
  return join(getRunDir(taskId), "fix_ci_request.json");
}

export function getThreadsRequestPath(taskId: string): string {
  return join(getRunDir(taskId), "threads_request.json");
}

export function getVerifyRequestPath(taskId: string): string {
  return join(getRunDir(taskId), "verify_request.json");
}

export function getInterrogateRequestPath(taskId: string): string {
  return join(getRunDir(taskId), "interrogate_request.json");
}

export function getRexFinalLogPath(taskId: string): string {
  return join(getRunDir(taskId), "rex-final.log");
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
    | "local-qa.md",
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
