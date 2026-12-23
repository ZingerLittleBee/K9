import { extname } from "node:path";
import { runCommand } from "./exec";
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
