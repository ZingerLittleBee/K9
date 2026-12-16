import { existsSync, readFileSync, realpathSync, statSync } from "node:fs";
import { basename, extname, isAbsolute, join, relative, resolve, sep } from "node:path";
import { resolveDisplayScreenshots } from "../core/screenshots";
import type { RunResult } from "../core/types";
import type { WebCheckItem, WebScreenshotItem, WebScreenshotPair, WebTaskScreenshots } from "./types";

const TASK_ID_RE = /^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}$/;

const IMAGE_MIME_TYPES: Record<string, string> = {
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".webp": "image/webp",
  ".gif": "image/gif",
};

export function isValidTaskId(taskId: string): boolean {
  return Boolean(
    taskId &&
      TASK_ID_RE.test(taskId) &&
      taskId !== "." &&
      taskId !== ".." &&
      !taskId.includes("..") &&
      basename(taskId) === taskId
  );
}

function isStrictlyInside(parentReal: string, childReal: string): boolean {
  const rel = relative(parentReal, childReal);
  return Boolean(rel && rel !== ".." && !rel.startsWith(`..${sep}`) && !isAbsolute(rel));
}

export function resolveSafeTaskRunDir(runsDir: string, taskId: string): string | null {
  if (!isValidTaskId(taskId) || !existsSync(runsDir)) {
    return null;
  }
  let realRuns: string;
  try {
    realRuns = realpathSync(runsDir);
  } catch {
    return null;
  }
  const candidate = resolve(realRuns, taskId);
  if (!existsSync(candidate)) {
    return null;
  }
  try {
    const realCandidate = realpathSync(candidate);
    if (!isStrictlyInside(realRuns, realCandidate)) {
      return null;
    }
    return statSync(realCandidate).isDirectory() ? realCandidate : null;
  } catch {
    return null;
  }
}

function decodeRelativeAssetPath(rawPath: string): string[] | null {
  if (!rawPath || rawPath.includes("\0") || rawPath.includes("\\")) {
    return null;
  }
  const rawSegments = rawPath.split("/").filter((seg) => seg.length > 0);
  if (rawSegments.length === 0 || rawSegments.length > 16) {
    return null;
  }
  const decoded: string[] = [];
  for (const seg of rawSegments) {
    let value: string;
    try {
      value = decodeURIComponent(seg);
    } catch {
      return null;
    }
    if (
      !value ||
      value === "." ||
      value === ".." ||
      value.includes("/") ||
      value.includes("\\") ||
      value.includes("\0") ||
      value.startsWith(".")
    ) {
      return null;
    }
    decoded.push(value);
  }
  return decoded;
}

function allowedMimeForAsset(segments: string[]): string | null {
  if (segments.length === 1 && segments[0] === "index.html") {
    return "text/html; charset=utf-8";
  }
  const ext = extname(segments[segments.length - 1]).toLowerCase();
  return IMAGE_MIME_TYPES[ext] ?? null;
}

export interface SafeRunAsset {
  filePath: string;
  mimeType: string;
  isHtml: boolean;
}

export function resolveSafeRunAsset(
  runsDir: string,
  taskId: string,
  rawRelPath: string
): SafeRunAsset | null {
  const taskDir = resolveSafeTaskRunDir(runsDir, taskId);
  if (!taskDir) {
    return null;
  }
  const segments = decodeRelativeAssetPath(rawRelPath);
  if (!segments) {
    return null;
  }
  const mimeType = allowedMimeForAsset(segments);
  if (!mimeType) {
    return null;
  }
  const candidate = resolve(taskDir, ...segments);
  if (!existsSync(candidate)) {
    return null;
  }
  try {
    const realFile = realpathSync(candidate);
    if (!isStrictlyInside(taskDir, realFile)) {
      return null;
    }
    if (!statSync(realFile).isFile()) {
      return null;
    }
    return {
      filePath: realFile,
      mimeType,
      isHtml: segments.length === 1 && segments[0] === "index.html",
    };
  } catch {
    return null;
  }
}

export function hasSafeTaskReport(runsDir: string, taskId: string): boolean {
  return resolveSafeRunAsset(runsDir, taskId, "index.html") !== null;
}

export function encodeRunAssetUrl(taskId: string, relPath: string): string {
  const parts = relPath
    .replace(/\\/g, "/")
    .split("/")
    .filter(Boolean)
    .map((segment) => encodeURIComponent(segment));
  return `/runs/${encodeURIComponent(taskId)}/${parts.join("/")}`;
}

export function serveSafeRunAsset(
  runsDir: string,
  taskId: string,
  rawRelPath: string
): Response {
  const asset = resolveSafeRunAsset(runsDir, taskId, rawRelPath);
  if (!asset) {
    return new Response("Not Found", {
      status: 404,
      headers: {
        "Content-Type": "text/plain; charset=utf-8",
        "X-Content-Type-Options": "nosniff",
      },
    });
  }
  const headers: Record<string, string> = {
    "Content-Type": asset.mimeType,
    "X-Content-Type-Options": "nosniff",
    "Cache-Control": asset.isHtml ? "no-cache" : "private, max-age=60",
  };
  if (asset.isHtml) {
    headers["Referrer-Policy"] = "same-origin";
  }
  return new Response(Bun.file(asset.filePath), { status: 200, headers });
}

export function readSafeTaskRunResult(runsDir: string, taskId: string): Partial<RunResult> | null {
  const taskDir = resolveSafeTaskRunDir(runsDir, taskId);
  if (!taskDir) {
    return null;
  }
  const candidate = join(taskDir, "result.json");
  if (!existsSync(candidate)) {
    return null;
  }
  try {
    const realFile = realpathSync(candidate);
    if (!isStrictlyInside(taskDir, realFile) || !statSync(realFile).isFile()) {
      return null;
    }
    const parsed = JSON.parse(readFileSync(realFile, "utf8")) as Partial<RunResult>;
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return null;
    }
    return {
      task_id: parsed.task_id,
      kind: parsed.kind,
      engine: parsed.engine,
      status: parsed.status,
      summary: parsed.summary,
      fix_summary: parsed.fix_summary,
      fixes_applied_by_agent: Array.isArray(parsed.fixes_applied_by_agent) ? parsed.fixes_applied_by_agent : undefined,
      checks: Array.isArray(parsed.checks) ? parsed.checks : undefined,
      needs_physical_device: parsed.needs_physical_device,
      visual_change: parsed.visual_change,
      visual_skip_reason: parsed.visual_skip_reason,
      baseline_skip_reason: parsed.baseline_skip_reason,
      details_markdown: parsed.details_markdown,
      draft_github_comment: parsed.draft_github_comment,
      recommendation: parsed.recommendation,
      needs_hands_on_test: parsed.needs_hands_on_test,
      hands_on_test_plan: parsed.hands_on_test_plan,
      hold_reason: parsed.hold_reason,
      risk: parsed.risk,
      decision_card: parsed.decision_card,
      verifier_verdict: parsed.verifier_verdict,
      interrogate_findings: Array.isArray(parsed.interrogate_findings) ? parsed.interrogate_findings : undefined,
      local_commit_sha: parsed.local_commit_sha,
      fix_commit: parsed.fix_commit,
    };
  } catch {
    return null;
  }
}

export function resolveSafeTaskScreenshots(runsDir: string, taskId: string): WebTaskScreenshots {
  const empty: WebTaskScreenshots = {
    pairs: [],
    items: [],
    checks: [],
    visual_change_false: false,
    visual_skip_reason: "",
    baseline_skip_reason: "",
    missing_baseline: false,
  };
  const taskDir = resolveSafeTaskRunDir(runsDir, taskId);
  if (!taskDir) {
    return empty;
  }
  const resolved = resolveDisplayScreenshots(taskDir);
  const safeUrl = (relPath: string | undefined): string | null => {
    if (!relPath) return null;
    return resolveSafeRunAsset(runsDir, taskId, relPath) ? encodeRunAssetUrl(taskId, relPath) : null;
  };
  const items: WebScreenshotItem[] = [];
  for (const shot of resolved.screenshots) {
    const url = safeUrl(shot.path);
    if (!url) continue;
    items.push({
      path: shot.path,
      filename: shot.filename,
      url,
      phase: shot.phase,
      ...(shot.caption ? { caption: shot.caption } : {}),
      ...(shot.notes ? { notes: shot.notes } : {}),
      ...(shot.run_id !== undefined ? { run_id: shot.run_id } : {}),
      ...(shot.run_kind ? { run_kind: shot.run_kind } : {}),
    });
  }
  const pairs: WebScreenshotPair[] = [];
  for (const pair of resolved.pairs) {
    const beforeUrl = safeUrl(pair.before);
    const afterUrl = safeUrl(pair.after);
    if (!beforeUrl || !afterUrl) continue;
    pairs.push({
      before: pair.before,
      after: pair.after,
      before_url: beforeUrl,
      after_url: afterUrl,
      label: pair.label,
      ...(pair.run_id !== undefined ? { run_id: pair.run_id } : {}),
      ...(pair.run_kind ? { run_kind: pair.run_kind } : {}),
    });
  }
  const checks: WebCheckItem[] = resolved.checks.map((check) => {
    const shotUrl = safeUrl(check.screenshot);
    return {
      ...check,
      ...(shotUrl ? { screenshot_url: shotUrl } : {}),
    };
  });
  return {
    pairs,
    items,
    checks,
    visual_change_false: resolved.visualChangeFalse,
    visual_skip_reason: resolved.visualSkipReason,
    baseline_skip_reason: resolved.baselineSkipReason,
    missing_baseline: resolved.missingBaseline,
  };
}
