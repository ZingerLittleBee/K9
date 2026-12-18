import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, extname, join } from "node:path";
import { readDecisionLog } from "./decision-log";
import { runCommand } from "./exec";
import type { RunResult } from "./types";
import { requireBaseRef } from "./worktree";

export type CommentSlopKind = "suppression" | "comment" | "todo_marker";
export type CommentSlopSeverity = "must_kill" | "warn";

export interface CommentSlopFinding {
  file: string;
  line: number;
  kind: CommentSlopKind;
  severity: CommentSlopSeverity;
  rule: string;
  snippet: string;
}

export interface CommentSlopReport {
  baseRef: string;
  scannedFiles: number;
  mustKillCount: number;
  totalFindings: number;
  passed: boolean;
  findings: CommentSlopFinding[];
  scannedAt: string;
}

export type LessonConfidence = "candidate" | "recurring" | "strong";
export type EnforcementTier =
  | "architecture"
  | "ci_or_invariant"
  | "test"
  | "prompt_prose";

export interface LessonCandidate {
  id: string;
  patternKey: string;
  title: string;
  summary: string;
  recommendedFix: string;
  occurrences: number;
  taskIds: string[];
  confidence: LessonConfidence;
  enforcementTier: EnforcementTier;
  evidence: string[];
}

export interface ReflectReport {
  generatedAt: string;
  tasksAnalyzed: number;
  decisionRowsAnalyzed: number;
  lessonsPath: string;
  commentGate: boolean;
  summary: {
    totalLessons: number;
    strongCount: number;
    recurringCount: number;
    candidateCount: number;
    byEnforcementTier: Record<EnforcementTier, number>;
  };
  lessons: LessonCandidate[];
}

const C_STYLE_EXTENSIONS = new Set([
  ".swift",
  ".ts",
  ".tsx",
  ".js",
  ".jsx",
  ".rs",
  ".go",
]);

const HASH_STYLE_EXTENSIONS = new Set([".py", ".sh"]);

const SUPPRESSION_RULES: Array<{ rule: string; pattern: RegExp }> = [
  { rule: "swiftlint:disable", pattern: /swiftlint:disable\b/i },
  { rule: "@ts-ignore", pattern: /@ts-ignore\b/ },
  { rule: "@ts-expect-error", pattern: /@ts-expect-error\b/ },
  { rule: "@ts-nocheck", pattern: /@ts-nocheck\b/ },
  { rule: "eslint-disable", pattern: /eslint-disable(?:-next-line|-line)?\b/i },
  { rule: "nonisolated(unsafe)", pattern: /\bnonisolated\s*\(\s*unsafe\s*\)/ },
  { rule: "noinspection", pattern: /\bnoinspection\b/i },
  { rule: "noqa", pattern: /#\s*noqa\b/i },
  { rule: "#pragma", pattern: /^\s*#pragma\b/i },
];

const TODO_MARKER_REGEX = /\b(TODO|FIXME|HACK|XXX)\b/;

function stripStringLiterals(line: string, allowBacktick: boolean): string {
  let out = "";
  let quote: string | null = null;
  let escaped = false;

  for (let i = 0; i < line.length; i++) {
    const ch = line[i];

    if (quote !== null) {
      if (escaped) {
        escaped = false;
        out += " ";
        continue;
      }
      if (ch === "\\") {
        escaped = true;
        out += " ";
        continue;
      }
      if (ch === quote) {
        quote = null;
        out += " ";
        continue;
      }
      out += " ";
      continue;
    }

    if (ch === '"' || ch === "'" || (allowBacktick && ch === "`")) {
      quote = ch;
      out += " ";
      continue;
    }

    out += ch;
  }

  return out;
}

function detectCStyleComment(
  rawLine: string,
  codeWithoutStrings: string
): {
  matched: boolean;
  rule: string;
  commentBody: string;
} {
  let searchPos = 0;
  while (searchPos < codeWithoutStrings.length) {
    const slashSlashIdx = codeWithoutStrings.indexOf("//", searchPos);
    if (slashSlashIdx === -1) {
      break;
    }
    const prev = slashSlashIdx > 0 ? codeWithoutStrings[slashSlashIdx - 1] : "";
    if (prev !== "\\" && prev !== ":") {
      return {
        matched: true,
        rule: "line-comment",
        commentBody: rawLine.slice(slashSlashIdx + 2),
      };
    }
    searchPos = slashSlashIdx + 2;
  }

  const blockStartIdx = codeWithoutStrings.indexOf("/*");
  if (blockStartIdx !== -1) {
    const prev = blockStartIdx > 0 ? codeWithoutStrings[blockStartIdx - 1] : "";
    if (prev !== "\\") {
      return {
        matched: true,
        rule: "block-comment-start",
        commentBody: rawLine.slice(blockStartIdx + 2),
      };
    }
  }

  const blockEndIdx = codeWithoutStrings.indexOf("*/");
  if (blockEndIdx !== -1) {
    const prev = blockEndIdx > 0 ? codeWithoutStrings[blockEndIdx - 1] : "";
    if (prev !== "\\") {
      return {
        matched: true,
        rule: "block-comment-end",
        commentBody: rawLine.slice(0, blockEndIdx),
      };
    }
  }

  if (/^\s*\*(?:\s|$)/.test(codeWithoutStrings)) {
    return {
      matched: true,
      rule: "block-comment-line",
      commentBody: rawLine,
    };
  }

  return { matched: false, rule: "", commentBody: "" };
}

function detectHashStyleComment(
  rawLine: string,
  codeWithoutStrings: string,
  ext: string
): { matched: boolean; rule: string; commentBody: string } {
  if (/^\s*#!/.test(rawLine)) {
    return { matched: false, rule: "", commentBody: "" };
  }

  for (let i = 0; i < codeWithoutStrings.length; i++) {
    if (codeWithoutStrings[i] !== "#") {
      continue;
    }
    const prev = i > 0 ? codeWithoutStrings[i - 1] : "";
    if (ext === ".sh" && (prev === "$" || prev === "{")) {
      continue;
    }
    return {
      matched: true,
      rule: "hash-comment",
      commentBody: rawLine.slice(i + 1),
    };
  }

  return { matched: false, rule: "", commentBody: "" };
}

export async function scanDiffForCommentSlop(
  worktreePath: string,
  baseRef: string
): Promise<CommentSlopReport> {
  const base = requireBaseRef(baseRef, "scanDiffForCommentSlop");
  const diffRes = await runCommand(
    ["git", "-C", worktreePath, "diff", "-U0", `${base}...HEAD`],
    { timeoutMs: 25000 }
  );

  let diffText = "";
  if (diffRes.exitCode === 0) {
    diffText = diffRes.stdout;
  } else {
    const fallbackRes = await runCommand(
      ["git", "-C", worktreePath, "diff", "-U0", "HEAD"],
      { timeoutMs: 25000 }
    );
    diffText = fallbackRes.exitCode === 0 ? fallbackRes.stdout : "";
  }

  const findings: CommentSlopFinding[] = [];
  const scannedFiles = new Set<string>();

  let currentFile: string | null = null;
  let currentLine = 0;

  for (const rawDiffLine of diffText.split(/\r?\n/)) {
    if (rawDiffLine.startsWith("+++ ")) {
      const target = rawDiffLine.slice(4).trim();
      if (target === "/dev/null") {
        currentFile = null;
      } else {
        currentFile = target.startsWith("b/") ? target.slice(2) : target;
      }
      continue;
    }

    if (rawDiffLine.startsWith("@@ ")) {
      const hunkMatch = rawDiffLine.match(/\+(\d+)(?:,\d+)?/);
      currentLine = hunkMatch ? Number.parseInt(hunkMatch[1], 10) : 0;
      continue;
    }

    if (!currentFile || !rawDiffLine.startsWith("+") || rawDiffLine.startsWith("+++ ")) {
      continue;
    }

    const lineNumber = currentLine;
    currentLine += 1;

    const ext = extname(currentFile).toLowerCase();
    const isCStyle = C_STYLE_EXTENSIONS.has(ext);
    const isHashStyle = HASH_STYLE_EXTENSIONS.has(ext);
    if (!isCStyle && !isHashStyle) {
      continue;
    }

    scannedFiles.add(currentFile);
    const addedLine = rawDiffLine.slice(1);
    const trimmedSnippet = addedLine.trim().slice(0, 160);
    if (!trimmedSnippet) {
      continue;
    }

    const allowBacktick = ext === ".ts" || ext === ".tsx" || ext === ".js" || ext === ".jsx" || ext === ".go";
    const codeWithoutStrings = stripStringLiterals(addedLine, allowBacktick);

    const suppressionMatch = SUPPRESSION_RULES.find(({ pattern }) =>
      pattern.test(addedLine)
    );
    if (suppressionMatch) {
      findings.push({
        file: currentFile,
        line: lineNumber,
        kind: "suppression",
        severity: "must_kill",
        rule: suppressionMatch.rule,
        snippet: trimmedSnippet,
      });
      continue;
    }

    const commentCheck = isCStyle
      ? detectCStyleComment(addedLine, codeWithoutStrings)
      : detectHashStyleComment(addedLine, codeWithoutStrings, ext);

    if (commentCheck.matched) {
      const todoMatch = commentCheck.commentBody.match(TODO_MARKER_REGEX);
      findings.push({
        file: currentFile,
        line: lineNumber,
        kind: todoMatch ? "todo_marker" : "comment",
        severity: "must_kill",
        rule: todoMatch ? `marker:${todoMatch[1]}` : commentCheck.rule,
        snippet: trimmedSnippet,
      });
      continue;
    }

    const inlineTodoMatch = codeWithoutStrings.match(TODO_MARKER_REGEX);
    if (inlineTodoMatch) {
      findings.push({
        file: currentFile,
        line: lineNumber,
        kind: "todo_marker",
        severity: "must_kill",
        rule: `marker:${inlineTodoMatch[1]}`,
        snippet: trimmedSnippet,
      });
    }
  }

  const mustKillCount = findings.filter((item) => item.severity === "must_kill").length;

  return {
    baseRef,
    scannedFiles: scannedFiles.size,
    mustKillCount,
    totalFindings: findings.length,
    passed: mustKillCount === 0,
    findings,
    scannedAt: new Date().toISOString(),
  };
}

export type GateLooseningKind =
  | "suppression"
  | "test_skipped"
  | "test_removed"
  | "ci_workflow"
  | "lint_config";

export interface GateLooseningFinding {
  file: string;
  kind: GateLooseningKind;
  rule: string;
  snippet: string;
}

const TEST_SKIP_RULES: Array<{ rule: string; pattern: RegExp }> = [
  { rule: "XCTSkip", pattern: /\bXCTSkip(?:If|Unless)?\b/ },
  { rule: "disabled test trait", pattern: /@(?:Test|Suite)\b.*\.disabled\s*\(/ },
  { rule: "skipped test", pattern: /\b(?:it|test|describe)\.(?:skip|todo)\s*\(/ },
  { rule: "x-prefixed test", pattern: /\b(?:xit|xtest|xdescribe)\s*\(/ },
  { rule: "pytest skip", pattern: /@pytest\.mark\.(?:skip|skipif|xfail)\b/ },
  { rule: "unittest skip", pattern: /@unittest\.skip/ },
  { rule: "t.Skip", pattern: /\bt\.Skip(?:f|Now)?\s*\(/ },
  { rule: "#[ignore]", pattern: /#\[ignore\b/ },
];

const TEST_DECLARATION_REGEX =
  /\bfunc\s+[tT]est\w*\s*\(|@Test\b|\b(?:it|test)\s*\(\s*["'`]|\bdef\s+test_\w+\s*\(/;

const CI_WORKFLOW_REGEX = /^\.github\/workflows\//;

const LINT_CONFIG_REGEX =
  /(?:^|\/)(?:\.swiftlint\.yml|\.swiftformat|\.eslintrc(?:\.\w+)?|eslint\.config\.\w+|biome\.jsonc?|lefthook\.yml|\.pre-commit-config\.yaml|\.flake8|ruff\.toml)$|(?:^|\/)\.husky\//;

function stripDiffPath(raw: string): string | null {
  const target = raw.trim();
  if (target === "/dev/null") {
    return null;
  }
  return target.startsWith("a/") || target.startsWith("b/") ? target.slice(2) : target;
}

export function changedLinesByFile(diff: string): Map<string, string[]> {
  const byFile = new Map<string, string[]>();
  let oldFile: string | null = null;
  let currentFile: string | null = null;
  let inFileHeader = false;

  for (const line of diff.split(/\r?\n/)) {
    if (line.startsWith("diff --git ")) {
      oldFile = null;
      currentFile = null;
      inFileHeader = true;
      continue;
    }
    if (line.startsWith("@@")) {
      inFileHeader = false;
      continue;
    }
    if (inFileHeader) {
      if (line.startsWith("--- ")) {
        oldFile = stripDiffPath(line.slice(4));
      } else if (line.startsWith("+++ ")) {
        currentFile = stripDiffPath(line.slice(4)) || oldFile;
      }
      continue;
    }
    if (!currentFile || (!line.startsWith("+") && !line.startsWith("-"))) {
      continue;
    }
    const lines = byFile.get(currentFile);
    if (lines) {
      lines.push(line);
    } else {
      byFile.set(currentFile, [line]);
    }
  }
  return byFile;
}

export async function scanDiffForGateLoosening(
  worktreePath: string,
  baseRef: string,
  headRef = "HEAD"
): Promise<GateLooseningFinding[]> {
  const diffRes = await runCommand(
    ["git", "-C", worktreePath, "diff", "-U0", `${baseRef}...${headRef}`],
    { timeoutMs: 25000 }
  );
  if (diffRes.exitCode !== 0) {
    throw new Error(
      `Could not diff ${baseRef}...${headRef} for the gate-loosening scan: ${diffRes.stderr.trim()}`
    );
  }

  const findings: GateLooseningFinding[] = [];
  const gateFileDeltas = new Map<string, string[]>();
  const testDeclarationBalance = new Map<string, number>();

  for (const [currentFile, lines] of changedLinesByFile(diffRes.stdout)) {
    if (CI_WORKFLOW_REGEX.test(currentFile) || LINT_CONFIG_REGEX.test(currentFile)) {
      gateFileDeltas.set(currentFile, lines);
      continue;
    }

    const ext = extname(currentFile).toLowerCase();
    if (!C_STYLE_EXTENSIONS.has(ext) && !HASH_STYLE_EXTENSIONS.has(ext)) {
      continue;
    }
    for (const line of lines) {
      const added = line.startsWith("+");
      const content = line.slice(1);
      if (TEST_DECLARATION_REGEX.test(content)) {
        testDeclarationBalance.set(
          currentFile,
          (testDeclarationBalance.get(currentFile) || 0) + (added ? 1 : -1)
        );
      }
      if (!added) {
        continue;
      }
      const snippet = content.trim().slice(0, 160);
      const suppression = SUPPRESSION_RULES.find(({ pattern }) => pattern.test(content));
      if (suppression) {
        findings.push({ file: currentFile, kind: "suppression", rule: suppression.rule, snippet });
        continue;
      }
      const skip = TEST_SKIP_RULES.find(({ pattern }) => pattern.test(content));
      if (skip) {
        findings.push({ file: currentFile, kind: "test_skipped", rule: skip.rule, snippet });
      }
    }
  }

  for (const [file, delta] of gateFileDeltas) {
    const isWorkflow = CI_WORKFLOW_REGEX.test(file);
    findings.push({
      file,
      kind: isWorkflow ? "ci_workflow" : "lint_config",
      rule: isWorkflow ? "workflow changed" : "lint config changed",
      snippet: `delta:${Bun.hash(delta.join("\n")).toString(16)}`,
    });
  }
  for (const [file, balance] of testDeclarationBalance) {
    if (balance < 0) {
      findings.push({
        file,
        kind: "test_removed",
        rule: "net test removal",
        snippet: `${-balance} test declaration(s) removed`,
      });
    }
  }
  return findings;
}

interface PatternSpec {
  patternKey: string;
  title: string;
  summary: string;
  recommendedFix: string;
  enforcementTier: EnforcementTier;
}

const PATTERN_CATALOG: Record<string, PatternSpec> = {
  lint_suppression_added: {
    patternKey: "lint_suppression_added",
    title: "Lint or compiler suppression added",
    summary: "Agent runs introduced lint, type-checker, or concurrency suppressions instead of fixing root causes.",
    recommendedFix: "Enforce a hard CI/pre-merge gate rejecting lint and compiler suppression directives.",
    enforcementTier: "ci_or_invariant",
  },
  code_comments_added: {
    patternKey: "code_comments_added",
    title: "Code comments or TODO markers added",
    summary: "Agent runs added code comments or TODO markers violating the no-comments repository rule.",
    recommendedFix: "Block PR handoff via automated comment-slop diff scanning before verification.",
    enforcementTier: "ci_or_invariant",
  },
  merge_conflict: {
    patternKey: "merge_conflict",
    title: "Recurring merge conflicts during PR lifecycle",
    summary: "Tasks repeatedly hit merge conflicts against moving base branches or stacked parents.",
    recommendedFix: "Run pre-merge merge-tree evaluation and automated parent-to-child restacking in the daemon.",
    enforcementTier: "architecture",
  },
  simulator_failure: {
    patternKey: "simulator_failure",
    title: "iOS Simulator boot or UI harness failure",
    summary: "Verification runs failed due to Simulator runtime state, lease contention, or harness instability.",
    recommendedFix: "Run automated Simulator doctor health checks and isolate Simulator leases per task.",
    enforcementTier: "architecture",
  },
  xcode_build_failure: {
    patternKey: "xcode_build_failure",
    title: "Xcode or Swift build compilation failure",
    summary: "Tasks failed during xcodebuild compilation or missing Xcode project membership.",
    recommendedFix: "Regenerate the Xcode project and check target membership with the repository's own commands before running QA.",
    enforcementTier: "ci_or_invariant",
  },
  ci_check_failure: {
    patternKey: "ci_check_failure",
    title: "Failing CI checks after push",
    summary: "Branches pushed by tasks repeatedly failed remote CI checks.",
    recommendedFix: "Run matching local build and invariant checks before pushing commits.",
    enforcementTier: "ci_or_invariant",
  },
  timeout_or_stall: {
    patternKey: "timeout_or_stall",
    title: "Agent stall or command timeout",
    summary: "Worker sessions timed out or stalled without completing their assigned phase.",
    recommendedFix: "Enforce side-effect liveness probing and bounded step timeouts with automatic recovery.",
    enforcementTier: "architecture",
  },
  git_or_worktree_error: {
    patternKey: "git_or_worktree_error",
    title: "Git worktree or push failure",
    summary: "Tasks encountered worktree corruption, ref lock errors, or rejected pushes.",
    recommendedFix: "Centralize worktree lifecycle hygiene, atomic branch resets, and --force-with-lease pushes.",
    enforcementTier: "architecture",
  },
  security_blocked: {
    patternKey: "security_blocked",
    title: "Security or untrusted-input block",
    summary: "Tasks triggered security blocks due to untrusted input handling or restricted operations.",
    recommendedFix: "Enforce structured JSON payloads and isolated untrusted-data handling at the tool boundary.",
    enforcementTier: "architecture",
  },
  verifier_rejection: {
    patternKey: "verifier_rejection",
    title: "Independent verifier or QA check failure",
    summary: "Changes failed independent verification or recorded failed QA assertions.",
    recommendedFix: "Add regression tests covering the failing behavior and require 2x repro plus post-fix proof.",
    enforcementTier: "test",
  },
  unverified_gap: {
    patternKey: "unverified_gap",
    title: "Recurring unverified acceptance gaps",
    summary: "Completed runs left unverified gaps in decision cards.",
    recommendedFix: "Extend executable verification tests and Simulator feature-map coverage for affected flows.",
    enforcementTier: "test",
  },
  review_caveat: {
    patternKey: "review_caveat",
    title: "Recurring review caveats",
    summary: "Runs repeatedly surfaced caveats requiring manual reviewer attention.",
    recommendedFix: "Tighten task prompt rubrics and checklist requirements for recurring review caveats.",
    enforcementTier: "prompt_prose",
  },
  repeated_retries: {
    patternKey: "repeated_retries",
    title: "High retry churn on tasks",
    summary: "Tasks required multiple retry cycles before converging.",
    recommendedFix: "Inspect retry triggers and add earlier fast-fail checks before full agent execution.",
    enforcementTier: "test",
  },
};

const CONFIDENCE_RANK: Record<LessonConfidence, number> = {
  strong: 3,
  recurring: 2,
  candidate: 1,
};

const TIER_RANK: Record<EnforcementTier, number> = {
  architecture: 4,
  ci_or_invariant: 3,
  test: 2,
  prompt_prose: 1,
};

function classifyErrorText(text: string): string {
  const lower = text.toLowerCase();
  if (/conflict|merge-tree|dirty|rebase/.test(lower)) {
    return "merge_conflict";
  }
  if (/simctl|simulator|coresimulator|booted|device/.test(lower)) {
    return "simulator_failure";
  }
  if (/xcodebuild|swiftc|pbxproj|project\.yml|compile|build failed/.test(lower)) {
    return "xcode_build_failure";
  }
  if (/worktree|git push|non-fast-forward|fetch failed|checkout/.test(lower)) {
    return "git_or_worktree_error";
  }
  if (/timeout|timed out|stalled|stall/.test(lower)) {
    return "timeout_or_stall";
  }
  if (/security|injection|unauthorized|forbidden/.test(lower)) {
    return "security_blocked";
  }
  if (/verifier|verify|qa check|assertion|repro/.test(lower)) {
    return "verifier_rejection";
  }
  if (/ci|check|workflow|github actions/.test(lower)) {
    return "ci_check_failure";
  }
  return "repeated_retries";
}

function scoreConfidence(occurrences: number, uniqueTasks: number): LessonConfidence {
  if (occurrences >= 5 || uniqueTasks >= 4) {
    return "strong";
  }
  if (occurrences >= 2 || uniqueTasks >= 2) {
    return "recurring";
  }
  return "candidate";
}

export function distillLessons(options: {
  tasks: Array<{
    id: string;
    title: string;
    status: string;
    last_error?: string | null;
    result_json?: string | null;
    retry_count?: number;
    comment_slop_json?: string | null;
  }>;
  runsDir: string;
  lessonsPath: string;
  commentGate: boolean;
}): ReflectReport {
  const clusters = new Map<
    string,
    {
      spec: PatternSpec;
      occurrences: number;
      taskIds: Set<string>;
      evidence: string[];
    }
  >();

  const recordSignal = (patternKey: string, taskId: string, evidenceText: string): void => {
    const spec = PATTERN_CATALOG[patternKey] ?? PATTERN_CATALOG.repeated_retries;
    let entry = clusters.get(spec.patternKey);
    if (!entry) {
      entry = {
        spec,
        occurrences: 0,
        taskIds: new Set<string>(),
        evidence: [],
      };
      clusters.set(spec.patternKey, entry);
    }
    entry.occurrences += 1;
    entry.taskIds.add(taskId);
    const trimmed = evidenceText.trim().slice(0, 180);
    if (trimmed && entry.evidence.length < 6 && !entry.evidence.includes(trimmed)) {
      entry.evidence.push(trimmed);
    }
  };

  let decisionRowsAnalyzed = 0;

  for (const task of options.tasks) {
    if (task.status === "security_blocked") {
      recordSignal("security_blocked", task.id, `${task.id}: ${task.title}`);
    } else if (task.status === "stalled") {
      recordSignal("timeout_or_stall", task.id, `${task.id}: stalled (${task.title})`);
    }

    if (task.last_error && task.last_error.trim()) {
      const key = classifyErrorText(task.last_error);
      recordSignal(key, task.id, `${task.id}: ${task.last_error}`);
    }

    if ((task.retry_count ?? 0) >= 2) {
      const key = task.last_error ? classifyErrorText(task.last_error) : "repeated_retries";
      recordSignal(key, task.id, `${task.id}: retried ${task.retry_count} times`);
    }

    if (options.commentGate && task.comment_slop_json) {
      try {
        const slop = JSON.parse(task.comment_slop_json) as CommentSlopReport;
        if (Array.isArray(slop.findings) && slop.findings.length > 0) {
          const suppressions = slop.findings.filter((item) => item.kind === "suppression");
          const comments = slop.findings.filter((item) => item.kind !== "suppression");
          if (suppressions.length > 0) {
            recordSignal(
              "lint_suppression_added",
              task.id,
              `${task.id}: ${suppressions[0].file}:${suppressions[0].line} (${suppressions[0].rule})`
            );
          }
          if (comments.length > 0) {
            recordSignal(
              "code_comments_added",
              task.id,
              `${task.id}: ${comments[0].file}:${comments[0].line} (${comments[0].rule})`
            );
          }
        }
      } catch {}
    }

    if (task.result_json) {
      try {
        const result = JSON.parse(task.result_json) as RunResult;
        if (result.status === "failed") {
          const key = classifyErrorText(result.summary || task.title);
          recordSignal(key, task.id, `${task.id}: ${result.summary || "run failed"}`);
        }
        if (Array.isArray(result.checks)) {
          const failedChecks = result.checks.filter((check) => !check.passed);
          for (const failed of failedChecks.slice(0, 2)) {
            recordSignal(
              "verifier_rejection",
              task.id,
              `${task.id}: check failed (${failed.name})`
            );
          }
        }
        if (
          result.decision_card?.unverified_gaps &&
          result.decision_card.unverified_gaps.length > 0
        ) {
          recordSignal(
            "unverified_gap",
            task.id,
            `${task.id}: ${result.decision_card.unverified_gaps[0]}`
          );
        }
        if (
          result.decision_card?.review_caveats &&
          result.decision_card.review_caveats.length > 0
        ) {
          recordSignal(
            "review_caveat",
            task.id,
            `${task.id}: ${result.decision_card.review_caveats[0]}`
          );
        }
      } catch {}
    }

    const decisionEntries = readDecisionLog(join(options.runsDir, task.id)).filter(
      (row) => options.commentGate || !row.decision.startsWith("comment-slop:")
    );
    decisionRowsAnalyzed += decisionEntries.length;
    for (const row of decisionEntries) {
      const combined = `${row.phase} ${row.decision} ${row.why} ${row.result}`;
      const retried = row.phase === "retry" || row.decision === "launch-retry";
      if (retried || /fail|error|block|halt|reject|conflict|timeout|stall/i.test(combined)) {
        const key = classifyErrorText(combined);
        recordSignal(key, task.id, `${task.id} [${row.phase}]: ${row.decision} -> ${row.result}`);
      }
    }
  }

  const lessons: LessonCandidate[] = Array.from(clusters.values()).map((entry) => {
    const taskIds = Array.from(entry.taskIds).sort();
    return {
      id: `lesson-${entry.spec.patternKey}`,
      patternKey: entry.spec.patternKey,
      title: entry.spec.title,
      summary: entry.spec.summary,
      recommendedFix: entry.spec.recommendedFix,
      occurrences: entry.occurrences,
      taskIds,
      confidence: scoreConfidence(entry.occurrences, taskIds.length),
      enforcementTier: entry.spec.enforcementTier,
      evidence: entry.evidence,
    };
  });

  lessons.sort((a, b) => {
    const confDiff = CONFIDENCE_RANK[b.confidence] - CONFIDENCE_RANK[a.confidence];
    if (confDiff !== 0) {
      return confDiff;
    }
    const tierDiff = TIER_RANK[b.enforcementTier] - TIER_RANK[a.enforcementTier];
    if (tierDiff !== 0) {
      return tierDiff;
    }
    if (b.occurrences !== a.occurrences) {
      return b.occurrences - a.occurrences;
    }
    return a.id.localeCompare(b.id);
  });

  const byEnforcementTier: Record<EnforcementTier, number> = {
    architecture: 0,
    ci_or_invariant: 0,
    test: 0,
    prompt_prose: 0,
  };
  let strongCount = 0;
  let recurringCount = 0;
  let candidateCount = 0;

  for (const lesson of lessons) {
    byEnforcementTier[lesson.enforcementTier] += 1;
    if (lesson.confidence === "strong") {
      strongCount += 1;
    } else if (lesson.confidence === "recurring") {
      recurringCount += 1;
    } else {
      candidateCount += 1;
    }
  }

  const report: ReflectReport = {
    generatedAt: new Date().toISOString(),
    tasksAnalyzed: options.tasks.length,
    decisionRowsAnalyzed,
    lessonsPath: options.lessonsPath,
    commentGate: options.commentGate,
    summary: {
      totalLessons: lessons.length,
      strongCount,
      recurringCount,
      candidateCount,
      byEnforcementTier,
    },
    lessons,
  };

  mkdirSync(dirname(options.lessonsPath), { recursive: true });
  writeFileSync(options.lessonsPath, `${JSON.stringify(report, null, 2)}\n`, "utf8");

  return report;
}
