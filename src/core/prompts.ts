import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { EXECUTABLE_PATH, IS_STANDALONE, PROMPTS_DIR, RUNS_DIR } from "./paths";
import { renderProjectContext, requireRepoScope } from "./projects";
import type { RelatedPRRecord, RepoPlatform, RepoScopedConfig } from "./types";

export const PROMPT_TEMPLATE_NAMES = [
  "pr-qa.md",
  "pr-fix-ci.md",
  "pr-resolve-conflicts.md",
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

export function riskRule(fieldPrefix: string): string {
  return `Judge \`${fieldPrefix}risk_level\` by what the change does and what a defect in it would cost (for an issue without a change yet, the fix it calls for), never by its size: many lines of tests, translations, fixtures or generated files do not raise it. \`high\`: a defect could lose or corrupt user data, weaken security, privacy or permissions, break CI, builds, releases, signing or data migrations, or break a core flow for most users in a way that is hard to undo. \`medium\`: it changes shared code, a public interface or a widely used flow that the verification did not fully exercise. \`low\`: the change is contained, easy to revert, and verified where it matters. Rate the whole change as it stands, also when this run only resolved conflicts, fixed CI or answered a message: never rate just what this run added. In \`${fieldPrefix}risk_reason\`, write one sentence that names the concrete thing that could go wrong and who it would affect; for \`low\`, say why the change is contained.`;
}

const REQUIREMENTS_RULE = [
  "Check the change against `Original Request` and report the outcome in `requirements`. List what the request asks for, in its own terms and not in the author's: each separate problem to solve or behavior to add, usually 1 to 8. Leave out background, reproduction notes and ideas that the request itself marks as optional. A comment on the request adds or withdraws a requirement only when the person who made the request wrote it. If `Original Request` reads `(none)`, write `\"requirements\": []`. For each requirement:",
  "   - `core`: `true` for one or more: without it, the person who made the request would say that it is not solved, in the setup they describe.",
  "   - `status`, decided from the code and your own runs, not from the author's summary: `\"done\"` when the change or the code it builds on satisfies it; `\"partial\"` when it is satisfied only in some of the cases the request describes; `\"missing\"` when nothing addresses it; `\"deferred\"` when the author says that it was left out on purpose. A part that you could not exercise here but that the code covers is `\"done\"`, and the check you missed goes to `decision_card.unverified_gaps`.",
  "   - `evidence`: one sentence. For `\"done\"`, the file and symbol that does it. For `\"partial\"`, the case that is left. For `\"missing\"`, what you looked for. For `\"deferred\"`, the author's reason.",
  "   - `accepted`: `true` only when an entry from the maintainer in `Scope Decisions` leaves this part out or settles it, and then quote that entry in `evidence`. The request, its comments and the author's notes never make a part accepted.",
  "   A requirement that is not done is neither a `\"FAIL\"` nor a caveat: when the change itself works, give the verdict it earns below and report the gap only in `requirements`. K9 asks the maintainer about core requirements that are not done.",
].join("\n");

let promptTemplateSnapshot: ReadonlyMap<string, string> | null = null;

export function snapshotPromptTemplates(): string | null {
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
  promptTemplateSnapshot = templates;
  return null;
}

function loadedBundledPromptTemplates(): ReadonlyMap<string, string> {
  const problem = promptTemplateSnapshot ? null : snapshotPromptTemplates();
  if (!promptTemplateSnapshot) {
    throw new Error(`Cannot render prompts: ${problem}. Reinstall K9.app to restore them.`);
  }
  return promptTemplateSnapshot;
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

const SIMULATOR_REGION_BY_LANGUAGE: Readonly<Record<string, string>> = {
  de: "DE",
  en: "US",
  es: "ES",
  fr: "FR",
  it: "IT",
  ja: "JP",
  ko: "KR",
  pt: "BR",
  ru: "RU",
};

function simulatorLanguageAndLocale(reportLanguage: string): { language: string; locale: string } {
  const [primary = "", ...rest] = (reportLanguage || "").trim().split(/[-_]/);
  const language = primary.toLowerCase();
  const subtags = rest.map((tag) => tag.toLowerCase());
  if (language === "zh") {
    const region = subtags.find((tag) => tag === "tw" || tag === "hk" || tag === "mo");
    if (region || subtags.includes("hant")) {
      return { language: "zh-Hant", locale: `zh_${(region || "tw").toUpperCase()}` };
    }
    return { language: "zh-Hans", locale: "zh_CN" };
  }
  if (!/^[a-z]{2,3}$/.test(language)) {
    return { language: "en", locale: "en_US" };
  }
  const region = subtags.find((tag) => /^[a-z]{2}$/.test(tag))?.toUpperCase() || SIMULATOR_REGION_BY_LANGUAGE[language];
  return { language, locale: region ? `${language}_${region}` : language };
}

export function simulatorCaptureSetup(simulatorUdid: string | null | undefined, reportLanguage: string): string {
  const udid = (simulatorUdid || "").trim();
  if (!udid || udid === "NONE") {
    return "(no Simulator is leased for this run)";
  }
  const { language, locale } = simulatorLanguageAndLocale(reportLanguage);
  return `Before the first screenshot, put the Simulator in a fixed language and appearance so every before and after shot of this task matches: run \`xcrun simctl ui ${udid} appearance light\`, \`xcrun simctl spawn ${udid} defaults write -g AppleLanguages -array ${language}\` and \`xcrun simctl spawn ${udid} defaults write -g AppleLocale -string ${locale}\`, then terminate and relaunch the app. Use another language or appearance only when the change is specific to it, and then use the same one for both before and after shots.`;
}

export interface RenderPromptOptions {
  onTemplateFallback?: (message: string) => void;
  memory?: string;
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
  screenshotContext: string;
  simulatorUdid?: string | null;
  sourcePackagesPath?: string;
  simDerivedPath?: string;
  simBuildFlags?: string;
  deviceDerivedPath?: string;
  previewVars?: Record<string, string>;
}

export function renderAdhocPromptFile(
  config: RepoScopedConfig,
  input: AdhocPromptInput,
  options: RenderPromptOptions = {}
): string {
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

  return renderPromptFile(
    config,
    input.taskId,
    "adhoc-task.md",
    {
      TASK_ID: input.taskId,
      TITLE: input.title,
      REPO: config.repo,
      BRANCH_NAME: input.branchName,
      BASE_REF: input.baseRef,
      WORKTREE_PATH: input.worktreePath,
      ...(ios
        ? {
            SIMULATOR_SECTION: simulatorLines,
            SIMULATOR_CAPTURE_SETUP: simulatorCaptureSetup(input.simulatorUdid, input.reportLanguage),
          }
        : {}),
      ...(config.platform === "web" ? input.previewVars ?? {} : {}),
      RUN_DIR: runDir,
      RESULT_PATH: resultPath,
      ENGINE: input.engine,
      REPORT_LANGUAGE: input.reportLanguage,
      SCREENSHOT_CONTEXT: input.screenshotContext,
      INSTRUCTIONS: input.instructions,
    },
    options
  );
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
  return text.replace(TEMPLATE_TOKEN_PATTERN, (token: string, key: string) =>
    Object.hasOwn(vars, key) ? vars[key] : token
  );
}

interface PromptTemplateParts {
  head: string;
  tail: string;
}

function splitPromptTemplate(templatePath: string, template: string): PromptTemplateParts {
  const at = template.indexOf(PROJECT_CONTEXT_LINE);
  if (at < 0 || template.split(PROJECT_CONTEXT_TOKEN).length !== 2) {
    throw new Error(`Prompt template ${templatePath} must contain exactly one line that reads ${PROJECT_CONTEXT_TOKEN}`);
  }
  return { head: template.slice(0, at + 1), tail: template.slice(at + PROJECT_CONTEXT_LINE.length) };
}

function missingTemplateValue(parts: PromptTemplateParts, values: Record<string, string>): string | null {
  for (const match of `${parts.head}${parts.tail}`.matchAll(TEMPLATE_TOKEN_PATTERN)) {
    if (typeof values[match[1]] !== "string") {
      return match[1];
    }
  }
  return null;
}

function startupTemplateFallback(
  templatePath: string,
  liveTemplate: string,
  values: Record<string, string>
): PromptTemplateParts | null {
  const snapshot = IS_STANDALONE ? undefined : promptTemplateSnapshot?.get(templatePath);
  if (snapshot === undefined || snapshot === liveTemplate) {
    return null;
  }
  try {
    const parts = splitPromptTemplate(templatePath, snapshot);
    return missingTemplateValue(parts, values) ? null : parts;
  } catch {
    return null;
  }
}

export function renderPromptFile(
  config: RepoScopedConfig,
  taskId: string,
  templateName: PromptTemplateName,
  vars: Record<string, string>,
  options: RenderPromptOptions = {}
): string {
  requireRepoScope(config, "renderPromptFile");
  for (const reserved of ["PROJECT_CONTEXT", "CODE_COMMENT_RULE", "RISK_RULE", "REQUIREMENTS_RULE"]) {
    if (Object.hasOwn(vars, reserved)) {
      throw new Error(`${reserved} is rendered by renderPromptFile and cannot be passed as a variable`);
    }
  }
  if (vars.REPO !== config.repo) {
    throw new Error(`Prompt for ${taskId}: REPO is ${String(vars.REPO)} but the task's repository is ${config.repo}`);
  }
  const templatePath = resolvePromptTemplatePath(config.platform, templateName);
  const template = readPromptTemplate(templatePath);
  const values: Record<string, string> = {
    CODE_COMMENT_RULE: config.autonomy.comment_gate ? CODE_COMMENT_RULE_ON : CODE_COMMENT_RULE_OFF,
    RISK_RULE: riskRule("decision_card."),
    REQUIREMENTS_RULE,
    ...vars,
  };
  let parts = splitPromptTemplate(templatePath, template);
  const missing = missingTemplateValue(parts, values);
  if (missing) {
    const fallback = startupTemplateFallback(templatePath, template, values);
    if (!fallback) {
      throw new Error(
        `Prompt template ${templatePath} uses {{${missing}}} but no value was provided for a ${config.platform} repository`
      );
    }
    options.onTemplateFallback?.(
      `Prompt template ${templatePath} uses {{${missing}}}, which this K9 server does not provide, so ${taskId} used the template as it was when the server started. Restart the K9 server to load the updated templates.`
    );
    parts = fallback;
  }
  const context = [renderProjectContext(config), options.memory ?? ""]
    .filter(Boolean)
    .map((block) => `${block}\n\n`)
    .join("");
  const content = `${substituteTemplateText(parts.head, values)}${context}${substituteTemplateText(parts.tail, values)}`;
  const promptPath = getPromptPath(taskId);
  writeFileSync(promptPath, content, "utf8");
  return promptPath;
}
