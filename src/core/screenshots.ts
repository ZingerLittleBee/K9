import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  statSync,
  unlinkSync,
} from "node:fs";
import { basename, join } from "node:path";
import type { RunKind, RunResult } from "./types";

const IMAGE_EXT_RE = /\.(png|jpe?g)$/i;
const BEFORE_PREFIX_RE = /^(before|repro)[-_]/i;
const HISTORY_ENTRY_RE = /^(\d+)-(.+)$/;
const LEGACY_CLUSTER_WINDOW_MS = 15 * 60 * 1000;
const PRIMARY_VISUAL_RESULT_KINDS = new Set<string>([
  "pr_qa",
  "pr_verify",
  "issue_fix",
  "issue_repro",
]);

export interface DisplayScreenshot {
  filename: string;
  phase: "before" | "after";
  caption?: string;
}

export interface DisplayScreenshotPair {
  before: string;
  after: string;
  label: string;
}

export interface ResolveDisplayScreenshotsOptions {
  currentRunKind?: RunKind | string | null;
  currentResult?: RunResult | null;
}

export interface ResolvedDisplayScreenshots {
  before: string[];
  after: string[];
  all: string[];
  screenshots: DisplayScreenshot[];
  pairs: DisplayScreenshotPair[];
  latestVisualResult: RunResult | null;
  visualChangeFalse: boolean;
  visualSkipReason: string;
}

interface ParsedResultEntry {
  result: RunResult;
  raw: string;
}

interface HistoryResultEntry extends ParsedResultEntry {
  runId: number;
  runKind: string;
}

function isImageFilename(name: string): boolean {
  return Boolean(name) && !name.startsWith(".") && IMAGE_EXT_RE.test(name);
}

function isBeforeFilename(name: string): boolean {
  return BEFORE_PREFIX_RE.test(name);
}

function compareNatural(a: string, b: string): number {
  return a.localeCompare(b, undefined, { numeric: true, sensitivity: "base" });
}

function normalizeShotName(raw: string | undefined | null): string | null {
  if (typeof raw !== "string") {
    return null;
  }
  const trimmed = raw.trim();
  if (!trimmed) {
    return null;
  }
  const name = basename(trimmed);
  return isImageFilename(name) ? name : null;
}

function listTopLevelImages(runDir: string): string[] {
  if (!existsSync(runDir)) {
    return [];
  }
  try {
    return readdirSync(runDir, { withFileTypes: true })
      .filter((entry) => entry.isFile() && isImageFilename(entry.name))
      .map((entry) => entry.name);
  } catch {
    return [];
  }
}

function readResultEntry(path: string): ParsedResultEntry | null {
  if (!existsSync(path)) {
    return null;
  }
  try {
    const raw = readFileSync(path, "utf8");
    const parsed = JSON.parse(raw) as RunResult;
    if (!parsed || typeof parsed !== "object") {
      return null;
    }
    return { result: parsed, raw: raw.trim() };
  } catch {
    return null;
  }
}

function readHistoryCandidates(runDir: string): HistoryResultEntry[] {
  const historyDir = join(runDir, "history");
  if (!existsSync(historyDir)) {
    return [];
  }
  try {
    const dirs = readdirSync(historyDir, { withFileTypes: true })
      .filter((entry) => entry.isDirectory())
      .map((entry) => {
        const match = HISTORY_ENTRY_RE.exec(entry.name);
        if (!match) {
          return null;
        }
        return {
          name: entry.name,
          runId: Number(match[1]),
          runKind: match[2],
        };
      })
      .filter((item): item is { name: string; runId: number; runKind: string } =>
        Boolean(item && Number.isFinite(item.runId))
      )
      .sort((a, b) => b.runId - a.runId);

    const out: HistoryResultEntry[] = [];
    for (const dir of dirs) {
      const entry = readResultEntry(join(historyDir, dir.name, "result.json"));
      if (entry) {
        out.push({ ...entry, runId: dir.runId, runKind: dir.runKind });
      }
    }
    return out;
  } catch {
    return [];
  }
}

function inferRunKind(
  result: RunResult,
  raw: string | null,
  historyCandidates: HistoryResultEntry[],
  explicitRunKind?: RunKind | string | null
): string | null {
  if (explicitRunKind) {
    return explicitRunKind;
  }
  if (raw) {
    const matched = historyCandidates.find((entry) => entry.raw === raw);
    if (matched) {
      return matched.runKind;
    }
  }
  if (result.kind === "pr_interrogate") {
    return "interrogate";
  }
  if (result.kind === "pr_fix_ci") {
    return "fix_ci";
  }
  if (result.kind === "pr_babysit_threads") {
    return "threads";
  }
  if (typeof result.reply === "string" && result.reply.trim().length > 0) {
    return "followup";
  }
  return null;
}

function isInterrogateCandidate(result: RunResult, runKind: string | null): boolean {
  return result.kind === "pr_interrogate" || runKind === "interrogate";
}

function isSecondaryRunCandidate(result: RunResult, runKind: string | null): boolean {
  return (
    runKind === "fix_ci" ||
    runKind === "followup" ||
    runKind === "threads" ||
    result.kind === "pr_fix_ci" ||
    result.kind === "pr_babysit_threads" ||
    (typeof result.reply === "string" && result.reply.trim().length > 0)
  );
}

function extractResultBeforeNames(
  result: RunResult | null,
  existingImages: Set<string>,
  treatAllAsBefore: boolean
): string[] {
  if (!result) {
    return [];
  }
  const out: string[] = [];
  const seen = new Set<string>();
  const push = (raw: string | undefined | null) => {
    const name = normalizeShotName(raw);
    if (!name || !existingImages.has(name) || seen.has(name)) {
      return;
    }
    seen.add(name);
    out.push(name);
  };

  if (treatAllAsBefore) {
    for (const check of result.checks || []) {
      push(check?.screenshot);
    }
    for (const shot of result.screenshots || []) {
      push(shot);
    }
    for (const pair of result.screenshot_pairs || []) {
      push(pair?.before);
    }
    return out;
  }

  for (const check of result.checks || []) {
    if (check?.phase === "before") {
      push(check.screenshot);
    }
  }
  for (const pair of result.screenshot_pairs || []) {
    push(pair?.before);
  }
  return out;
}

function extractResultNonBeforeNames(
  result: RunResult,
  existingImages: Set<string>,
  beforeSet: Set<string>
): string[] {
  if (result.kind === "issue_repro") {
    return [];
  }
  const candidateBefore = new Set<string>(beforeSet);
  for (const check of result.checks || []) {
    if (check?.phase === "before") {
      const name = normalizeShotName(check.screenshot);
      if (name && existingImages.has(name)) {
        candidateBefore.add(name);
      }
    }
  }
  for (const pair of result.screenshot_pairs || []) {
    const name = normalizeShotName(pair?.before);
    if (name && existingImages.has(name)) {
      candidateBefore.add(name);
    }
  }

  const out: string[] = [];
  const seen = new Set<string>();
  const push = (raw: string | undefined | null) => {
    const name = normalizeShotName(raw);
    if (
      !name ||
      !existingImages.has(name) ||
      seen.has(name) ||
      isBeforeFilename(name) ||
      candidateBefore.has(name)
    ) {
      return;
    }
    seen.add(name);
    out.push(name);
  };

  for (const shot of result.screenshots || []) {
    push(shot);
  }
  for (const pair of result.screenshot_pairs || []) {
    push(pair?.after);
  }
  for (const check of result.checks || []) {
    if (check?.phase !== "before") {
      push(check?.screenshot);
    }
  }
  return out;
}

function extractAllDeclaredShotNames(
  result: RunResult,
  existingImages: Set<string>
): string[] {
  const out: string[] = [];
  const seen = new Set<string>();
  const push = (raw: string | undefined | null) => {
    const name = normalizeShotName(raw);
    if (!name || !existingImages.has(name) || seen.has(name)) {
      return;
    }
    seen.add(name);
    out.push(name);
  };

  for (const shot of result.screenshots || []) {
    push(shot);
  }
  for (const pair of result.screenshot_pairs || []) {
    push(pair?.before);
    push(pair?.after);
  }
  for (const check of result.checks || []) {
    push(check?.screenshot);
  }
  return out;
}

export function resolveDisplayScreenshots(
  runDir: string,
  options?: ResolveDisplayScreenshotsOptions
): ResolvedDisplayScreenshots {
  const topLevelImages = listTopLevelImages(runDir);
  const existingImages = new Set<string>(topLevelImages);
  const historyCandidates = readHistoryCandidates(runDir);
  const candidates: Array<{ result: RunResult; runKind: string | null }> = [];
  const currentEntry = readResultEntry(join(runDir, "result.json"));
  if (options?.currentResult) {
    const runKind = inferRunKind(
      options.currentResult,
      currentEntry ? currentEntry.raw : null,
      historyCandidates,
      options.currentRunKind
    );
    candidates.push({ result: options.currentResult, runKind });
  } else if (currentEntry) {
    const runKind = inferRunKind(
      currentEntry.result,
      currentEntry.raw,
      historyCandidates,
      options?.currentRunKind
    );
    candidates.push({ result: currentEntry.result, runKind });
  }

  const priorEntry = readResultEntry(join(runDir, "result-prior.json"));
  if (priorEntry) {
    const runKind = inferRunKind(priorEntry.result, priorEntry.raw, historyCandidates, null);
    candidates.push({ result: priorEntry.result, runKind });
  }

  for (const entry of historyCandidates) {
    candidates.push({ result: entry.result, runKind: entry.runKind });
  }

  const reproEntry = readResultEntry(join(runDir, "result-repro.json"));
  const reproResult =
    reproEntry?.result ??
    candidates.find((cand) => cand.result.kind === "issue_repro" || cand.runKind === "repro")
      ?.result ??
    null;

  const initialBefore: string[] = [];
  const initialBeforeSet = new Set<string>();
  const addInitialBefore = (name: string) => {
    if (!existingImages.has(name) || initialBeforeSet.has(name)) {
      return;
    }
    initialBeforeSet.add(name);
    initialBefore.push(name);
  };

  for (const name of extractResultBeforeNames(reproResult, existingImages, true)) {
    addInitialBefore(name);
  }
  for (const name of topLevelImages.filter(isBeforeFilename).sort(compareNatural)) {
    addInitialBefore(name);
  }

  let latestVisualResult: RunResult | null = null;
  let after: string[] = [];
  let visualChangeFalse = false;
  let visualSkipReason = "";

  for (const cand of candidates) {
    if (isInterrogateCandidate(cand.result, cand.runKind)) {
      continue;
    }
    const nonBefore = extractResultNonBeforeNames(cand.result, existingImages, initialBeforeSet);
    const secondary = isSecondaryRunCandidate(cand.result, cand.runKind);
    if (secondary && nonBefore.length === 0) {
      continue;
    }
    if (nonBefore.length > 0) {
      latestVisualResult = cand.result;
      after = nonBefore;
      break;
    }
    if (
      !secondary &&
      PRIMARY_VISUAL_RESULT_KINDS.has(cand.result.kind) &&
      cand.result.visual_change === false
    ) {
      latestVisualResult = cand.result;
      visualChangeFalse = true;
      visualSkipReason =
        typeof cand.result.visual_skip_reason === "string"
          ? cand.result.visual_skip_reason.trim()
          : "";
      break;
    }
  }

  if (visualChangeFalse) {
    return {
      before: [],
      after: [],
      all: [],
      screenshots: [],
      pairs: [],
      latestVisualResult,
      visualChangeFalse: true,
      visualSkipReason,
    };
  }

  const before = [...initialBefore];
  const beforeSet = new Set<string>(initialBeforeSet);
  const afterSet = new Set<string>(after);
  const addFinalBefore = (name: string) => {
    if (!existingImages.has(name) || beforeSet.has(name) || afterSet.has(name)) {
      return;
    }
    beforeSet.add(name);
    before.push(name);
  };

  if (latestVisualResult) {
    for (const name of extractResultBeforeNames(latestVisualResult, existingImages, false)) {
      addFinalBefore(name);
    }
  } else {
    const remainingNonBefore = topLevelImages.filter(
      (name) => !beforeSet.has(name) && !isBeforeFilename(name)
    );
    if (remainingNonBefore.length > 0) {
      const withMtime = remainingNonBefore.map((name) => {
        let mtimeMs = 0;
        try {
          mtimeMs = statSync(join(runDir, name)).mtimeMs;
        } catch {}
        return { name, mtimeMs };
      });
      const maxMtimeMs = Math.max(...withMtime.map((item) => item.mtimeMs));
      after = withMtime
        .filter((item) => maxMtimeMs - item.mtimeMs <= LEGACY_CLUSTER_WINDOW_MS)
        .map((item) => item.name)
        .sort(compareNatural);
    }
  }

  const captionByFilename = new Map<string, string>();
  for (const check of reproResult?.checks || []) {
    const name = normalizeShotName(check?.screenshot);
    if (name && check.name && !captionByFilename.has(name)) {
      captionByFilename.set(name, check.name);
    }
  }
  for (const check of latestVisualResult?.checks || []) {
    const name = normalizeShotName(check?.screenshot);
    if (name && check.name) {
      captionByFilename.set(name, check.name);
    }
  }

  const all = [...before, ...after];
  const screenshots: DisplayScreenshot[] = [
    ...before.map((filename) => ({
      filename,
      phase: "before" as const,
      caption: captionByFilename.get(filename),
    })),
    ...after.map((filename) => ({
      filename,
      phase: "after" as const,
      caption: captionByFilename.get(filename),
    })),
  ];

  const pairs: DisplayScreenshotPair[] = [];
  for (const pair of latestVisualResult?.screenshot_pairs || []) {
    const beforeName = normalizeShotName(pair?.before);
    const afterName = normalizeShotName(pair?.after);
    if (!beforeName || !afterName || !existingImages.has(beforeName) || !existingImages.has(afterName)) {
      continue;
    }
    pairs.push({
      before: beforeName,
      after: afterName,
      label: (pair.label || "").trim() || `${beforeName} -> ${afterName}`,
    });
  }

  return {
    before,
    after,
    all,
    screenshots,
    pairs,
    latestVisualResult,
    visualChangeFalse: false,
    visualSkipReason: "",
  };
}

export function countLiveRunScreenshots(
  runDir: string,
  startedAtIso?: string | null
): number {
  if (!existsSync(runDir)) {
    return 0;
  }
  const curated = resolveDisplayScreenshots(runDir);
  const startedAtMs = startedAtIso ? Date.parse(startedAtIso) : Number.NaN;
  if (!Number.isFinite(startedAtMs)) {
    return curated.all.length;
  }
  const topLevelImages = listTopLevelImages(runDir);
  if (topLevelImages.length === 0) {
    return 0;
  }
  const existingImages = new Set<string>(topLevelImages);
  const reproEntry = readResultEntry(join(runDir, "result-repro.json"));
  const reproSource =
    reproEntry?.result ??
    readHistoryCandidates(runDir).find(
      (entry) => entry.result.kind === "issue_repro" || entry.runKind === "repro"
    )?.result ??
    null;
  const beforeSet = new Set<string>(
    extractResultBeforeNames(reproSource, existingImages, true)
  );
  for (const name of topLevelImages) {
    if (isBeforeFilename(name)) {
      beforeSet.add(name);
    }
  }

  let newNonBeforeCount = 0;
  for (const name of topLevelImages) {
    if (beforeSet.has(name)) {
      continue;
    }
    try {
      const mtimeMs = statSync(join(runDir, name)).mtimeMs;
      if (mtimeMs >= startedAtMs) {
        newNonBeforeCount += 1;
      }
    } catch {}
  }

  if (newNonBeforeCount > 0) {
    return beforeSet.size + newNonBeforeCount;
  }
  return curated.all.length;
}

export function archiveAndSupersedeRunScreenshots(
  runDir: string,
  historyDir: string,
  result: RunResult | null
): void {
  if (!result || !existsSync(runDir)) {
    return;
  }
  const topLevelImages = listTopLevelImages(runDir);
  if (topLevelImages.length === 0) {
    return;
  }
  const existingImages = new Set<string>(topLevelImages);
  const declaredAll = extractAllDeclaredShotNames(result, existingImages);
  for (const filename of declaredAll) {
    try {
      copyFileSync(join(runDir, filename), join(historyDir, filename));
    } catch {}
  }

  if (result.kind === "pr_interrogate") {
    return;
  }

  const reproEntry = readResultEntry(join(runDir, "result-repro.json"));
  const reproSource =
    reproEntry?.result ??
    readHistoryCandidates(runDir).find(
      (entry) => entry.result.kind === "issue_repro" || entry.runKind === "repro"
    )?.result ??
    null;
  const protectedBefore = new Set<string>(
    extractResultBeforeNames(reproSource, existingImages, true)
  );
  for (const name of topLevelImages) {
    if (isBeforeFilename(name)) {
      protectedBefore.add(name);
    }
  }
  for (const name of extractResultBeforeNames(result, existingImages, false)) {
    protectedBefore.add(name);
  }

  const declaredNonBefore = extractResultNonBeforeNames(result, existingImages, protectedBefore);
  if (declaredNonBefore.length === 0) {
    return;
  }

  const keepSet = new Set<string>([...protectedBefore, ...declaredAll]);
  const toSupersede = topLevelImages.filter(
    (name) => !isBeforeFilename(name) && !keepSet.has(name)
  );
  if (toSupersede.length === 0) {
    return;
  }

  const supersededDir = join(runDir, "history", "superseded");
  mkdirSync(supersededDir, { recursive: true });
  for (const name of toSupersede) {
    const src = join(runDir, name);
    const dst = join(supersededDir, name);
    try {
      renameSync(src, dst);
    } catch {
      try {
        copyFileSync(src, dst);
        unlinkSync(src);
      } catch {}
    }
  }
}
