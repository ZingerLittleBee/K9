import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  statSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import { isAbsolute, join, posix, relative, resolve, sep } from "node:path";
import type { RunCheckItem, RunKind, RunResult } from "./types";

const IMAGE_EXT_RE = /\.(png|jpe?g)$/i;
const BEFORE_PREFIX_RE = /^(before|repro)[-_]/i;
const HISTORY_ENTRY_RE = /^(\d+)-(.+)$/;
const LEGACY_CLUSTER_WINDOW_MS = 15 * 60 * 1000;
const CONTENT_CACHE_LIMIT = 4096;
const PRIMARY_VISUAL_RESULT_KINDS = new Set<string>([
  "pr_qa",
  "pr_verify",
  "issue_fix",
  "issue_repro",
]);
const EMPTY_SCREENSHOT_CONTEXT = "(none: no before-state screenshots or recorded pairs exist yet)";
const RESULT_KIND_RUN_LABELS: Record<string, string> = {
  issue_repro: "repro",
  issue_fix: "implement",
  issue_feature: "implement",
  pr_qa: "qa",
  local_qa: "qa",
  pr_verify: "verify",
  pr_fix_ci: "fix_ci",
  pr_babysit_threads: "threads",
  pr_interrogate: "interrogate",
};

export type DisplayScreenshotPhase = "before" | "after" | "other";

export interface DisplayScreenshot {
  path: string;
  filename: string;
  phase: DisplayScreenshotPhase;
  caption?: string;
  notes?: string;
  run_id?: number;
  run_kind?: string;
}

export interface DisplayScreenshotPair {
  before: string;
  after: string;
  label: string;
  run_id?: number;
  run_kind?: string;
}

export interface ScreenshotManifest {
  version: 1;
  visual_change: boolean | null;
  visual_skip_reason: string;
  baseline_skip_reason: string;
  missing_baseline: boolean;
  screenshots: DisplayScreenshot[];
  pairs: DisplayScreenshotPair[];
  checks: RunCheckItem[];
}

export const SCREENSHOT_MANIFEST_FILENAME = "screenshots.json";

export interface ResolveDisplayScreenshotsOptions {
  currentRunKind?: RunKind | string | null;
  currentResult?: RunResult | null;
}

export interface ResolvedDisplayScreenshots {
  before: string[];
  after: string[];
  other: string[];
  all: string[];
  screenshots: DisplayScreenshot[];
  pairs: DisplayScreenshotPair[];
  checks: RunCheckItem[];
  latestVisualResult: RunResult | null;
  visualChangeFalse: boolean;
  visualSkipReason: string;
  baselineSkipReason: string;
  missingBaseline: boolean;
}

interface ParsedResultEntry {
  result: RunResult;
  raw: string;
}

interface HistoryResultEntry extends ParsedResultEntry {
  runId: number;
  runKind: string;
  dirName: string;
}

interface ResultCandidate {
  result: RunResult;
  runKind: string | null;
  runId: number | null;
  archiveDir: string | null;
}

interface CandidateSet {
  current: ResultCandidate | null;
  candidates: ResultCandidate[];
  repro: ResultCandidate | null;
  hasResults: boolean;
}

interface ShotReference {
  name: string;
  subpath: string | null;
}

interface SourcedPair {
  pair: DisplayScreenshotPair;
  source: ResultCandidate;
}

interface ShotResolver {
  topLevel: Set<string>;
  resolve(candidate: ResultCandidate | null, raw: unknown): string | null;
}

interface Resolution {
  resolved: ResolvedDisplayScreenshots;
  set: CandidateSet;
  resolver: ShotResolver;
  sources: Map<string, ResultCandidate>;
  pairSources: ResultCandidate[];
}

const contentEqualityCache = new Map<string, boolean>();

function asArray<T>(value: T[] | null | undefined): T[] {
  return Array.isArray(value) ? value : [];
}

function trimmedString(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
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

function shotReference(runDir: string, raw: unknown): ShotReference | null {
  if (typeof raw !== "string") {
    return null;
  }
  const trimmed = raw.trim().replace(/\\/g, "/");
  if (!trimmed) {
    return null;
  }
  const name = posix.basename(trimmed);
  if (!isImageFilename(name)) {
    return null;
  }
  let rel: string | null = null;
  if (isAbsolute(trimmed)) {
    const fromRunDir = relative(runDir, trimmed).split(sep).join("/");
    if (fromRunDir && !fromRunDir.startsWith("..") && !isAbsolute(fromRunDir)) {
      rel = fromRunDir;
    }
  } else {
    rel = posix.normalize(trimmed);
  }
  const subpath = rel && rel !== name && rel !== ".." && !rel.startsWith("../") ? rel : null;
  return { name, subpath };
}

function normalizeShotName(raw: unknown): string | null {
  if (typeof raw !== "string") {
    return null;
  }
  const trimmed = raw.trim().replace(/\\/g, "/");
  if (!trimmed) {
    return null;
  }
  const name = posix.basename(trimmed);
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

function sameFileContent(a: string, b: string): boolean {
  try {
    const statA = statSync(a);
    const statB = statSync(b);
    if (!statA.isFile() || !statB.isFile() || statA.size !== statB.size) {
      return false;
    }
    const key = `${a}\0${b}\0${statA.size}\0${statA.mtimeMs}\0${statB.mtimeMs}`;
    const cached = contentEqualityCache.get(key);
    if (cached !== undefined) {
      return cached;
    }
    const same = readFileSync(a).equals(readFileSync(b));
    if (contentEqualityCache.size >= CONTENT_CACHE_LIMIT) {
      contentEqualityCache.clear();
    }
    contentEqualityCache.set(key, same);
    return same;
  } catch {
    return false;
  }
}

function createShotResolver(runDir: string, topLevelImages: string[]): ShotResolver {
  const topLevel = new Set<string>(topLevelImages);
  const fileCache = new Map<string, boolean>();
  const isFile = (rel: string): boolean => {
    const cached = fileCache.get(rel);
    if (cached !== undefined) {
      return cached;
    }
    let found = false;
    try {
      found = statSync(join(runDir, rel)).isFile();
    } catch {}
    fileCache.set(rel, found);
    return found;
  };
  const canonical = (rel: string): string => {
    const name = posix.basename(rel);
    return topLevel.has(name) && sameFileContent(join(runDir, name), join(runDir, rel))
      ? name
      : rel;
  };
  return {
    topLevel,
    resolve(candidate, raw) {
      const ref = shotReference(runDir, raw);
      if (!ref) {
        return null;
      }
      if (ref.subpath && isFile(ref.subpath)) {
        return canonical(ref.subpath);
      }
      if (candidate?.archiveDir) {
        const archived = `${candidate.archiveDir}/${ref.name}`;
        if (isFile(archived)) {
          return canonical(archived);
        }
      }
      return topLevel.has(ref.name) ? ref.name : null;
    },
  };
}

function readResultEntry(path: string): ParsedResultEntry | null {
  if (!existsSync(path)) {
    return null;
  }
  try {
    const raw = readFileSync(path, "utf8");
    const parsed = JSON.parse(raw) as RunResult;
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return null;
    }
    return { result: parsed, raw: raw.trim() };
  } catch {
    return null;
  }
}

function readHistoryEntries(runDir: string): HistoryResultEntry[] {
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
          dirName: entry.name,
          runId: Number(match[1]),
          runKind: match[2],
        };
      })
      .filter((item): item is { dirName: string; runId: number; runKind: string } =>
        Boolean(item && Number.isFinite(item.runId))
      )
      .sort((a, b) => b.runId - a.runId || compareNatural(b.dirName, a.dirName));

    const out: HistoryResultEntry[] = [];
    for (const dir of dirs) {
      const entry = readResultEntry(join(historyDir, dir.dirName, "result.json"));
      if (entry) {
        out.push({ ...entry, ...dir });
      }
    }
    return out;
  } catch {
    return [];
  }
}

function inferRunKind(
  result: RunResult,
  matched: HistoryResultEntry | null,
  explicitRunKind?: RunKind | string | null
): string | null {
  if (explicitRunKind) {
    return explicitRunKind;
  }
  if (matched) {
    return matched.runKind;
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

function historyCandidate(entry: HistoryResultEntry): ResultCandidate {
  return {
    result: entry.result,
    runKind: entry.runKind,
    runId: entry.runId,
    archiveDir: `history/${entry.dirName}`,
  };
}

function collectCandidates(
  runDir: string,
  options?: ResolveDisplayScreenshotsOptions
): CandidateSet {
  const history = readHistoryEntries(runDir);
  const matchHistory = (raw: string | null | undefined): HistoryResultEntry | null =>
    raw ? history.find((entry) => entry.raw === raw) ?? null : null;

  const currentEntry = readResultEntry(join(runDir, "result.json"));
  const currentResult = options?.currentResult ?? currentEntry?.result ?? null;
  const currentMatch = currentResult ? matchHistory(currentEntry?.raw) : null;
  const current: ResultCandidate | null = currentResult
    ? {
        result: currentResult,
        runKind: inferRunKind(currentResult, currentMatch, options?.currentRunKind),
        runId: currentMatch?.runId ?? null,
        archiveDir: currentMatch ? `history/${currentMatch.dirName}` : null,
      }
    : null;

  const candidates: ResultCandidate[] = current ? [current] : [];
  const priorEntry = readResultEntry(join(runDir, "result-prior.json"));
  if (priorEntry && !matchHistory(priorEntry.raw)) {
    candidates.push({
      result: priorEntry.result,
      runKind: inferRunKind(priorEntry.result, null, null),
      runId: null,
      archiveDir: null,
    });
  }
  for (const entry of history) {
    if (entry !== currentMatch) {
      candidates.push(historyCandidate(entry));
    }
  }

  const reproEntry = readResultEntry(join(runDir, "result-repro.json"));
  let repro: ResultCandidate | null = null;
  if (reproEntry) {
    const reproMatch = matchHistory(reproEntry.raw);
    repro = reproMatch
      ? historyCandidate(reproMatch)
      : {
          result: reproEntry.result,
          runKind: inferRunKind(reproEntry.result, null, null),
          runId: null,
          archiveDir: null,
        };
  } else {
    repro =
      candidates.find((cand) => cand.result.kind === "issue_repro" || cand.runKind === "repro") ??
      null;
  }

  return {
    current,
    candidates,
    repro,
    hasResults: Boolean(currentResult || priorEntry || reproEntry || history.length > 0),
  };
}

function isInterrogateCandidate(cand: ResultCandidate): boolean {
  return cand.result.kind === "pr_interrogate" || cand.runKind === "interrogate";
}

function isSecondaryRunCandidate(cand: ResultCandidate): boolean {
  const { result, runKind } = cand;
  return (
    runKind === "fix_ci" ||
    runKind === "resolve_conflicts" ||
    runKind === "followup" ||
    runKind === "threads" ||
    result.kind === "pr_fix_ci" ||
    result.kind === "pr_babysit_threads" ||
    (typeof result.reply === "string" && result.reply.trim().length > 0)
  );
}

function reproBeforeRefs(result: RunResult | null | undefined): unknown[] {
  if (!result) {
    return [];
  }
  const refs: unknown[] = [];
  for (const check of asArray(result.checks)) {
    refs.push(check?.screenshot);
  }
  for (const shot of asArray(result.screenshots)) {
    refs.push(shot);
  }
  for (const pair of asArray(result.screenshot_pairs)) {
    refs.push(pair?.before);
  }
  return refs;
}

function resultBeforeRefs(result: RunResult): unknown[] {
  const refs: unknown[] = [];
  for (const check of asArray(result.checks)) {
    if (check?.phase === "before") {
      refs.push(check.screenshot);
    }
  }
  for (const pair of asArray(result.screenshot_pairs)) {
    refs.push(pair?.before);
  }
  return refs;
}

function declaredRefs(result: RunResult): unknown[] {
  const refs: unknown[] = [];
  for (const shot of asArray(result.screenshots)) {
    refs.push(shot);
  }
  for (const pair of asArray(result.screenshot_pairs)) {
    refs.push(pair?.before, pair?.after);
  }
  for (const check of asArray(result.checks)) {
    refs.push(check?.screenshot);
  }
  return refs;
}

function resultAfterPaths(
  cand: ResultCandidate,
  resolver: ShotResolver,
  knownBeforeNames: Set<string>
): string[] {
  const { result } = cand;
  if (result.kind === "issue_repro") {
    return [];
  }
  const beforeNames = new Set<string>(knownBeforeNames);
  for (const raw of resultBeforeRefs(result)) {
    const name = normalizeShotName(raw);
    if (name) {
      beforeNames.add(name);
    }
  }
  const out: string[] = [];
  const seen = new Set<string>();
  const push = (raw: unknown) => {
    const path = resolver.resolve(cand, raw);
    if (!path || seen.has(path)) {
      return;
    }
    const name = posix.basename(path);
    if (isBeforeFilename(name) || beforeNames.has(name)) {
      return;
    }
    seen.add(path);
    out.push(path);
  };
  for (const shot of asArray(result.screenshots)) {
    push(shot);
  }
  for (const pair of asArray(result.screenshot_pairs)) {
    push(pair?.after);
  }
  for (const check of asArray(result.checks)) {
    if (check?.phase !== "before") {
      push(check?.screenshot);
    }
  }
  return out;
}

function runAttribution(cand: ResultCandidate | null | undefined): {
  run_id?: number;
  run_kind?: string;
} {
  const out: { run_id?: number; run_kind?: string } = {};
  if (cand?.runId !== null && cand?.runId !== undefined) {
    out.run_id = cand.runId;
  }
  if (cand?.runKind) {
    out.run_kind = cand.runKind;
  }
  return out;
}

function mergePairs(candidates: ResultCandidate[], resolver: ShotResolver): SourcedPair[] {
  const out: SourcedPair[] = [];
  const pairedBeforeNames = new Set<string>();
  for (const cand of candidates) {
    const seen = new Set<string>();
    const beforeNames = new Set<string>();
    for (const pair of asArray(cand.result.screenshot_pairs)) {
      if (!pair || typeof pair !== "object") {
        continue;
      }
      const beforePath = resolver.resolve(cand, pair.before);
      const afterPath = resolver.resolve(cand, pair.after);
      if (!beforePath || !afterPath || beforePath === afterPath) {
        continue;
      }
      const beforeName = posix.basename(beforePath);
      if (pairedBeforeNames.has(beforeName)) {
        continue;
      }
      const key = `${beforePath}\n${afterPath}`;
      if (seen.has(key)) {
        continue;
      }
      seen.add(key);
      beforeNames.add(beforeName);
      out.push({
        pair: {
          before: beforePath,
          after: afterPath,
          label:
            trimmedString(pair.label) ||
            `${beforeName} -> ${posix.basename(afterPath)}`,
          ...runAttribution(cand),
        },
        source: cand,
      });
    }
    for (const name of beforeNames) {
      pairedBeforeNames.add(name);
    }
  }
  return out;
}

function sanitizeCheck(
  check: RunCheckItem,
  shown: { path: string; phase: DisplayScreenshotPhase } | null
): RunCheckItem {
  const out: RunCheckItem = {
    name: typeof check.name === "string" ? check.name : String(check.name ?? ""),
    passed: check.passed === true,
  };
  if (typeof check.notes === "string" && check.notes) {
    out.notes = check.notes;
  }
  const shot = shown?.path ?? (typeof check.screenshot === "string" ? check.screenshot : "");
  if (shot) {
    out.screenshot = shot;
  }
  const phase = shown ? shown.phase : check.phase;
  if (phase === "before" || phase === "after") {
    out.phase = phase;
  }
  return out;
}

function isCheckObject(check: unknown): check is RunCheckItem {
  return Boolean(check) && typeof check === "object" && !Array.isArray(check);
}

function emptyResolution(): ResolvedDisplayScreenshots {
  return {
    before: [],
    after: [],
    other: [],
    all: [],
    screenshots: [],
    pairs: [],
    checks: [],
    latestVisualResult: null,
    visualChangeFalse: false,
    visualSkipReason: "",
    baselineSkipReason: "",
    missingBaseline: false,
  };
}

function resolveRunScreenshots(
  runDir: string,
  options: ResolveDisplayScreenshotsOptions | undefined,
  honorVisualChangeFalse: boolean
): Resolution {
  const topLevelImages = listTopLevelImages(runDir);
  const resolver = createShotResolver(runDir, topLevelImages);
  const set = collectCandidates(runDir, options);
  const visualCandidates = set.candidates.filter((cand) => !isInterrogateCandidate(cand));

  const initialBefore: string[] = [];
  const initialBeforeNames = new Set<string>();
  const addInitialBefore = (path: string | null) => {
    if (!path || initialBefore.includes(path)) {
      return;
    }
    initialBefore.push(path);
    initialBeforeNames.add(posix.basename(path));
  };
  for (const raw of reproBeforeRefs(set.repro?.result)) {
    addInitialBefore(resolver.resolve(set.repro, raw));
  }
  for (const name of topLevelImages.filter(isBeforeFilename).sort(compareNatural)) {
    addInitialBefore(name);
  }

  let latest: ResultCandidate | null = null;
  let latestAfter: string[] = [];
  for (const cand of visualCandidates) {
    const nonBefore = resultAfterPaths(cand, resolver, initialBeforeNames);
    const secondary = isSecondaryRunCandidate(cand);
    if (secondary && nonBefore.length === 0) {
      continue;
    }
    if (nonBefore.length > 0) {
      latest = cand;
      latestAfter = nonBefore;
      break;
    }
    if (
      honorVisualChangeFalse &&
      !secondary &&
      PRIMARY_VISUAL_RESULT_KINDS.has(cand.result.kind) &&
      cand.result.visual_change === false
    ) {
      return {
        resolved: {
          ...emptyResolution(),
          checks: asArray(cand.result.checks)
            .filter(isCheckObject)
            .map((check) => sanitizeCheck(check, null)),
          latestVisualResult: cand.result,
          visualChangeFalse: true,
          visualSkipReason: trimmedString(cand.result.visual_skip_reason),
          baselineSkipReason: trimmedString(cand.result.baseline_skip_reason),
        },
        set,
        resolver,
        sources: new Map(),
        pairSources: [],
      };
    }
  }

  const phaseByPath = new Map<string, DisplayScreenshotPhase>();
  const sourceByPath = new Map<string, ResultCandidate>();
  const before: string[] = [];
  const after: string[] = [];
  const other: string[] = [];
  const add = (
    path: string | null,
    phase: DisplayScreenshotPhase,
    source?: ResultCandidate | null
  ) => {
    if (!path || phaseByPath.has(path)) {
      return;
    }
    phaseByPath.set(path, phase);
    (phase === "before" ? before : phase === "after" ? after : other).push(path);
    if (source) {
      sourceByPath.set(path, source);
    }
  };

  for (const path of initialBefore) {
    add(path, "before");
  }
  for (const path of latestAfter) {
    add(path, "after", latest);
  }
  if (latest) {
    for (const raw of resultBeforeRefs(latest.result)) {
      add(resolver.resolve(latest, raw), "before");
    }
  }
  const sourcedPairs = mergePairs(visualCandidates, resolver);
  for (const { pair } of sourcedPairs) {
    add(pair.before, "before");
  }
  for (const { pair, source } of sourcedPairs) {
    add(pair.after, "after", source);
  }

  if (!set.hasResults) {
    const remaining = topLevelImages.filter(
      (name) => !phaseByPath.has(name) && !isBeforeFilename(name)
    );
    if (remaining.length > 0) {
      const withMtime = remaining.map((name) => {
        let mtimeMs = 0;
        try {
          mtimeMs = statSync(join(runDir, name)).mtimeMs;
        } catch {}
        return { name, mtimeMs };
      });
      const maxMtimeMs = Math.max(...withMtime.map((item) => item.mtimeMs));
      for (const item of withMtime
        .filter((entry) => maxMtimeMs - entry.mtimeMs <= LEGACY_CLUSTER_WINDOW_MS)
        .sort((a, b) => compareNatural(a.name, b.name))) {
        add(item.name, "after");
      }
    }
  } else if (!latest) {
    const declaredNames = new Set<string>();
    const allResults = [...set.candidates, ...(set.repro ? [set.repro] : [])];
    for (const cand of allResults) {
      for (const raw of declaredRefs(cand.result)) {
        const name = normalizeShotName(raw);
        if (name) {
          declaredNames.add(name);
        }
      }
    }
    for (const name of [...topLevelImages].sort(compareNatural)) {
      if (!isBeforeFilename(name) && !declaredNames.has(name)) {
        add(name, "other");
      }
    }
  }

  const checkCandidates: ResultCandidate[] = [];
  for (const cand of [set.repro, ...visualCandidates]) {
    if (cand && !checkCandidates.includes(cand)) {
      checkCandidates.push(cand);
    }
  }
  const checks: RunCheckItem[] = [];
  const checkByPath = new Map<string, RunCheckItem>();
  const baseCandidate = latest ?? set.current;
  for (const check of asArray(baseCandidate?.result.checks).filter(isCheckObject)) {
    const path = resolver.resolve(baseCandidate, check.screenshot);
    const phase = path ? phaseByPath.get(path) : undefined;
    const sanitized = sanitizeCheck(check, path && phase ? { path, phase } : null);
    checks.push(sanitized);
    if (path && phase && !checkByPath.has(path)) {
      checkByPath.set(path, sanitized);
    }
  }
  for (const [path, phase] of phaseByPath) {
    if (checkByPath.has(path)) {
      continue;
    }
    for (const cand of checkCandidates) {
      const match = asArray(cand.result.checks)
        .filter(isCheckObject)
        .find((check) => resolver.resolve(cand, check.screenshot) === path);
      if (match) {
        const sanitized = sanitizeCheck(match, { path, phase });
        checks.push(sanitized);
        checkByPath.set(path, sanitized);
        break;
      }
    }
  }

  const declarerOrder: ResultCandidate[] = [];
  for (const cand of [set.repro, ...[...visualCandidates].reverse()]) {
    if (cand && !declarerOrder.includes(cand)) {
      declarerOrder.push(cand);
    }
  }
  for (const cand of declarerOrder) {
    for (const raw of declaredRefs(cand.result)) {
      const path = resolver.resolve(cand, raw);
      if (path && phaseByPath.get(path) === "before" && !sourceByPath.has(path)) {
        sourceByPath.set(path, cand);
      }
    }
  }

  const toScreenshot = (path: string, phase: DisplayScreenshotPhase): DisplayScreenshot => {
    const shot: DisplayScreenshot = { path, filename: posix.basename(path), phase };
    const check = checkByPath.get(path);
    if (check?.name) {
      shot.caption = check.name;
    }
    if (check?.notes) {
      shot.notes = check.notes;
    }
    return { ...shot, ...(phase === "other" ? {} : runAttribution(sourceByPath.get(path))) };
  };
  const screenshots: DisplayScreenshot[] = [
    ...before.map((path) => toScreenshot(path, "before")),
    ...after.map((path) => toScreenshot(path, "after")),
    ...other.map((path) => toScreenshot(path, "other")),
  ];
  const pairs = sourcedPairs.map(({ pair }) => pair);
  const baselineSkipReason = trimmedString(latest?.result.baseline_skip_reason);
  const baselineRuleApplies = Boolean(
    latest &&
      latest.result.visual_change !== false &&
      Object.prototype.hasOwnProperty.call(latest.result, "baseline_skip_reason")
  );

  return {
    resolved: {
      before,
      after,
      other,
      all: [...new Set<string>([...before, ...after, ...other])],
      screenshots,
      pairs,
      checks,
      latestVisualResult: latest?.result ?? null,
      visualChangeFalse: false,
      visualSkipReason: "",
      baselineSkipReason,
      missingBaseline:
        baselineRuleApplies &&
        after.length > 0 &&
        before.length === 0 &&
        pairs.length === 0 &&
        !baselineSkipReason,
    },
    set,
    resolver,
    sources: sourceByPath,
    pairSources: sourcedPairs.map(({ source }) => source),
  };
}

export function resolveDisplayScreenshots(
  runDir: string,
  options?: ResolveDisplayScreenshotsOptions
): ResolvedDisplayScreenshots {
  return resolveRunScreenshots(runDir, options, true).resolved;
}

function manifestVisualChange(resolved: ResolvedDisplayScreenshots): boolean | null {
  if (resolved.visualChangeFalse) {
    return false;
  }
  return resolved.latestVisualResult?.visual_change === true ? true : null;
}

export function writeScreenshotManifest(
  runDir: string,
  options?: ResolveDisplayScreenshotsOptions
): ResolvedDisplayScreenshots {
  if (!existsSync(runDir)) {
    return emptyResolution();
  }
  const resolved = resolveDisplayScreenshots(runDir, options);
  const manifest: ScreenshotManifest = {
    version: 1,
    visual_change: manifestVisualChange(resolved),
    visual_skip_reason: resolved.visualSkipReason,
    baseline_skip_reason: resolved.baselineSkipReason,
    missing_baseline: resolved.missingBaseline,
    screenshots: resolved.screenshots,
    pairs: resolved.pairs,
    checks: resolved.checks,
  };
  const content = `${JSON.stringify(manifest, null, 2)}\n`;
  const manifestPath = join(runDir, SCREENSHOT_MANIFEST_FILENAME);
  let existing: string | null = null;
  try {
    existing = readFileSync(manifestPath, "utf8");
  } catch {}
  if (existing !== content) {
    const tmpPath = `${manifestPath}.${process.pid}.tmp`;
    try {
      writeFileSync(tmpPath, content, "utf8");
      renameSync(tmpPath, manifestPath);
    } catch {
      try {
        unlinkSync(tmpPath);
      } catch {}
    }
  }
  return resolved;
}

function promptSafeText(value: string): string {
  return value
    .replace(/\s+/g, " ")
    .replace(/\{\{/g, "{ {")
    .replace(/\}\}/g, "} }")
    .trim();
}

function runKindLabel(cand: ResultCandidate): string {
  if (cand.runKind && cand.runKind !== "default") {
    return cand.runKind;
  }
  return RESULT_KIND_RUN_LABELS[cand.result.kind] ?? cand.runKind ?? "";
}

function describeRun(cand: ResultCandidate | null | undefined): string {
  if (!cand) {
    return "";
  }
  const kind = runKindLabel(cand);
  if (cand.runId !== null) {
    return kind ? `run ${cand.runId}, ${kind}` : `run ${cand.runId}`;
  }
  return kind ? `${kind} run` : "";
}

function baseStateBeforePaths(resolution: Resolution): Set<string> {
  const { resolved, set, resolver } = resolution;
  const before = new Set<string>(resolved.before);
  const out = new Set<string>();
  const addIfBefore = (path: string | null) => {
    if (path && before.has(path)) {
      out.add(path);
    }
  };
  for (const path of resolved.before) {
    if (isBeforeFilename(posix.basename(path))) {
      out.add(path);
    }
  }
  for (const raw of reproBeforeRefs(set.repro?.result)) {
    addIfBefore(resolver.resolve(set.repro, raw));
  }
  for (const cand of set.candidates) {
    if (isInterrogateCandidate(cand)) {
      continue;
    }
    for (const check of asArray(cand.result.checks).filter(isCheckObject)) {
      if (check.phase === "before") {
        addIfBefore(resolver.resolve(cand, check.screenshot));
      }
    }
  }
  return out;
}

function afterShotDeclarer(
  runDir: string,
  resolution: Resolution,
  path: string
): ResultCandidate | null {
  const { set, resolver } = resolution;
  const name = posix.basename(path);
  const oldestFirst = set.candidates.filter((cand) => !isInterrogateCandidate(cand)).reverse();
  for (const cand of oldestFirst) {
    const declared = resultAfterPaths(cand, resolver, new Set<string>()).some(
      (afterPath) =>
        posix.basename(afterPath) === name &&
        (afterPath === path || sameFileContent(join(runDir, afterPath), join(runDir, path)))
    );
    if (declared) {
      return cand;
    }
  }
  return null;
}

function newestPrimaryVisualFalse(set: CandidateSet): ResultCandidate | null {
  for (const cand of set.candidates) {
    if (
      isInterrogateCandidate(cand) ||
      isSecondaryRunCandidate(cand) ||
      !PRIMARY_VISUAL_RESULT_KINDS.has(cand.result.kind)
    ) {
      continue;
    }
    return cand.result.visual_change === false ? cand : null;
  }
  return null;
}

export function describeScreenshotContext(runDir: string): string {
  const resolution = resolveRunScreenshots(runDir, undefined, false);
  const { resolved, set } = resolution;
  const verdict = newestPrimaryVisualFalse(set);
  let verdictLine = "";
  if (verdict) {
    const who = describeRun(verdict);
    const reason = promptSafeText(trimmedString(verdict.result.visual_skip_reason));
    verdictLine = `Newest visual verdict: the ${verdict.result.kind} result${
      who ? ` (${who})` : ""
    } set \`visual_change: false\`${reason ? `: ${reason}` : " and gave no reason."}`;
  }

  const baseState = baseStateBeforePaths(resolution);
  const befores = resolved.screenshots.filter(
    (shot) => shot.phase === "before" && baseState.has(shot.path)
  );
  if (befores.length === 0 && resolved.pairs.length === 0) {
    return verdictLine ? `${EMPTY_SCREENSHOT_CONTEXT}\n${verdictLine}` : EMPTY_SCREENSHOT_CONTEXT;
  }

  const lines: string[] = [
    `Screenshot paths below are relative to the run dir ${resolve(runDir)}; reference them in \`screenshot_pairs\` exactly as written.`,
  ];
  if (befores.length > 0) {
    lines.push("", "Before-state screenshots that already exist:");
    for (const shot of befores) {
      const who = describeRun(resolution.sources.get(shot.path));
      const caption = promptSafeText(shot.caption || "");
      lines.push(
        `- \`${shot.path}\`${who ? ` (${who})` : ""}${caption ? `: ${caption}` : ""}`
      );
    }
  }
  if (resolved.pairs.length > 0) {
    lines.push("", "Before/after pairs recorded by earlier runs:");
    resolved.pairs.forEach((pair, index) => {
      const who = describeRun(resolution.pairSources[index]);
      const declarer = baseState.has(pair.before)
        ? null
        : afterShotDeclarer(runDir, resolution, pair.before);
      const declarerWho = declarer ? describeRun(declarer) : "";
      const note = declarer
        ? ` [the before shot is not the base state: ${
            declarerWho ? `${declarerWho} declared` : "an earlier run declared"
          } it as an after shot]`
        : "";
      lines.push(
        `- \`${pair.before}\` -> \`${pair.after}\`${who ? ` (${who})` : ""}: ${promptSafeText(pair.label)}${note}`
      );
    });
  }
  if (verdictLine) {
    lines.push("", verdictLine);
  }
  return lines.join("\n");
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
  const resolver = createShotResolver(runDir, topLevelImages);
  const set = collectCandidates(runDir);
  const beforeSet = new Set<string>();
  for (const raw of reproBeforeRefs(set.repro?.result)) {
    const path = resolver.resolve(set.repro, raw);
    if (path && resolver.topLevel.has(path)) {
      beforeSet.add(path);
    }
  }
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

function pairReferencedNames(runDir: string, result: RunResult): Set<string> {
  const results: RunResult[] = [result];
  for (const file of ["result.json", "result-prior.json", "result-repro.json"]) {
    const entry = readResultEntry(join(runDir, file));
    if (entry) {
      results.push(entry.result);
    }
  }
  for (const entry of readHistoryEntries(runDir)) {
    results.push(entry.result);
  }
  const names = new Set<string>();
  for (const item of results) {
    for (const pair of asArray(item.screenshot_pairs)) {
      for (const raw of [pair?.before, pair?.after]) {
        const name = normalizeShotName(raw);
        if (name) {
          names.add(name);
        }
      }
    }
  }
  return names;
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
  const resolver = createShotResolver(runDir, topLevelImages);
  const current: ResultCandidate = { result, runKind: null, runId: null, archiveDir: null };
  const topLevelPath = (raw: unknown): string | null => {
    const path = resolver.resolve(current, raw);
    return path && resolver.topLevel.has(path) ? path : null;
  };

  const declaredAll: string[] = [];
  for (const raw of declaredRefs(result)) {
    const name = topLevelPath(raw);
    if (name && !declaredAll.includes(name)) {
      declaredAll.push(name);
    }
  }
  for (const filename of declaredAll) {
    try {
      copyFileSync(join(runDir, filename), join(historyDir, filename));
    } catch {}
  }

  if (result.kind === "pr_interrogate") {
    return;
  }

  const set = collectCandidates(runDir);
  const protectedBefore = new Set<string>();
  for (const raw of reproBeforeRefs(set.repro?.result)) {
    const path = resolver.resolve(set.repro, raw);
    if (path && resolver.topLevel.has(path)) {
      protectedBefore.add(path);
    }
  }
  for (const name of topLevelImages) {
    if (isBeforeFilename(name)) {
      protectedBefore.add(name);
    }
  }
  for (const raw of resultBeforeRefs(result)) {
    const name = topLevelPath(raw);
    if (name) {
      protectedBefore.add(name);
    }
  }

  const declaredNonBefore = resultAfterPaths(current, resolver, protectedBefore).filter((path) =>
    resolver.topLevel.has(path)
  );
  if (declaredNonBefore.length === 0) {
    return;
  }

  const keepSet = new Set<string>([
    ...protectedBefore,
    ...declaredAll,
    ...pairReferencedNames(runDir, result),
  ]);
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
