import { existsSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join, resolve, sep } from "node:path";
import { untrustAgyWorkspace } from "./agy-trust";
import { DEMO_MODE, demoUnavailableMessage } from "./demo";
import { runCommand } from "./exec";

export type WorktreeSafetyBucket =
  | "active-task"
  | "hold-wip"
  | "hold-open-pr"
  | "safe"
  | "review";

export interface WorktreeAuditItem {
  path: string;
  repoKey: string;
  repoPath: string;
  branch: string | null;
  headSha: string | null;
  isMainWorktree: boolean;
  isDetached: boolean;
  isPrunable: boolean;
  exists: boolean;
  sizeBytes: number;
  wipCount: number;
  scratchCount: number;
  isMergedToMain: boolean;
  hasOpenPr: boolean;
  isActiveTask: boolean;
  bucket: WorktreeSafetyBucket;
  reason: string;
}

export interface SimulatorAuditItem {
  udid: string;
  name: string;
  runtime: string;
  state: string;
  isAvailable: boolean;
  isUnavailable: boolean;
  isOrphanedTesting: boolean;
  dataPath: string | null;
  sizeBytes: number;
  bucket: WorktreeSafetyBucket;
  reason: string;
}

export interface DerivedDataAuditItem {
  name: string;
  path: string;
  sizeBytes: number;
  workspacePath: string | null;
  matchedUdid: string | null;
  bucket: WorktreeSafetyBucket;
  reason: string;
}

export interface DiskAuditRepo {
  key: string;
  repoPath: string;
  worktreeRoot: string;
  baseBranch: string;
  openPrBranches: Set<string>;
}

export interface DiskAuditRepoSummary {
  key: string;
  repoPath: string;
  worktreeRoot: string;
  mainRef: string | null;
  error: string | null;
}

export interface DiskAuditReport {
  generatedAt: string;
  repoPath: string;
  worktreeRoot: string;
  derivedDataRoot: string;
  coreSimulatorTotalBytes: number;
  totalBytes: number;
  reclaimableBytes: number;
  repos: DiskAuditRepoSummary[];
  worktrees: WorktreeAuditItem[];
  simulators: SimulatorAuditItem[];
  derivedData: DerivedDataAuditItem[];
}

export interface DiskCleanupResult {
  reclaimedBytes: number;
  removedWorktrees: string[];
  removedSimulatorUdids: string[];
  removedDerivedData: string[];
  removedPaths: string[];
  errors: string[];
}

interface ParsedWorktree {
  path: string;
  headSha: string | null;
  branch: string | null;
  isDetached: boolean;
  isBare: boolean;
  isPrunable: boolean;
}

interface SimctlDevice {
  udid: string;
  name: string;
  state?: string;
  isAvailable?: boolean;
  availabilityError?: string;
  dataPath?: string;
  dataPathSize?: number;
}

const UUID_REGEX = /[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/i;
const ORPHAN_SIM_NAME_REGEX = /\b(xctest|clone|testing|k9-tmp|ephemeral)\b/i;

function isInsideDirectory(parentDir: string, targetPath: string): boolean {
  const parent = resolve(parentDir);
  const target = resolve(targetPath);
  return target.startsWith(`${parent}${sep}`);
}

function normalizeBranchName(branch: string): string {
  return branch.replace(/^refs\/heads\//, "").trim();
}

function parseWorktreeListPorcelain(stdout: string): ParsedWorktree[] {
  const entries: ParsedWorktree[] = [];
  const blocks = stdout.trim().split(/\r?\n\r?\n/);

  for (const block of blocks) {
    const lines = block
      .split(/\r?\n/)
      .map((line) => line.trim())
      .filter(Boolean);
    if (lines.length === 0) {
      continue;
    }

    let path = "";
    let headSha: string | null = null;
    let branch: string | null = null;
    let isDetached = false;
    let isBare = false;
    let isPrunable = false;

    for (const line of lines) {
      if (line.startsWith("worktree ")) {
        path = line.slice("worktree ".length).trim();
      } else if (line.startsWith("HEAD ")) {
        headSha = line.slice("HEAD ".length).trim();
      } else if (line.startsWith("branch ")) {
        branch = normalizeBranchName(line.slice("branch ".length));
      } else if (line === "detached") {
        isDetached = true;
      } else if (line === "bare") {
        isBare = true;
      } else if (line === "prunable" || line.startsWith("prunable ")) {
        isPrunable = true;
      }
    }

    if (path) {
      entries.push({ path, headSha, branch, isDetached, isBare, isPrunable });
    }
  }

  return entries;
}

async function measureDirectoryBytes(targetPath: string): Promise<number> {
  if (!existsSync(targetPath)) {
    return 0;
  }
  const res = await runCommand(["du", "-sk", targetPath], { timeoutMs: 30000 });
  if (res.exitCode !== 0) {
    return 0;
  }
  const firstToken = res.stdout.trim().split(/\s+/)[0];
  const kb = Number.parseInt(firstToken || "0", 10);
  return Number.isFinite(kb) && kb > 0 ? kb * 1024 : 0;
}

async function measureChildDirectoryBytes(parentDir: string): Promise<Map<string, number>> {
  const sizes = new Map<string, number>();
  if (!existsSync(parentDir)) {
    return sizes;
  }
  const res = await runCommand(["du", "-sk", "-d", "1", parentDir], { timeoutMs: 45000 });
  if (res.exitCode !== 0) {
    return sizes;
  }
  for (const line of res.stdout.split(/\r?\n/)) {
    const match = line.match(/^(\d+)\s+(.+)$/);
    if (!match) {
      continue;
    }
    const kb = Number.parseInt(match[1], 10);
    const dirPath = resolve(match[2].trim());
    if (Number.isFinite(kb) && kb >= 0) {
      sizes.set(dirPath, kb * 1024);
    }
  }
  return sizes;
}

function parseWorkspacePathFromInfoPlist(dirPath: string): string | null {
  const plistPath = join(dirPath, "info.plist");
  if (!existsSync(plistPath)) {
    return null;
  }
  try {
    const xml = readFileSync(plistPath, "utf8");
    const match = xml.match(
      /<key>WorkspacePath<\/key>\s*<string>([^<]+)<\/string>/
    );
    return match && match[1] ? match[1].trim() : null;
  } catch {
    return null;
  }
}

async function resolveMainRef(repoPath: string, baseBranch: string): Promise<string | null> {
  for (const ref of [`origin/${baseBranch}`, baseBranch]) {
    const check = await runCommand(
      ["git", "-C", repoPath, "rev-parse", "--verify", "--quiet", ref],
      { timeoutMs: 10000 }
    );
    if (check.exitCode === 0) {
      return ref;
    }
  }
  return null;
}

export async function auditDiskUsage(options: {
  repos: DiskAuditRepo[];
  derivedDataRoot: string;
  activeWorktreePaths: Set<string>;
}): Promise<DiskAuditReport> {
  if (!Array.isArray(options.repos)) {
    throw new Error("auditDiskUsage requires options.repos");
  }
  const resolvedDerivedDataRoot = resolve(options.derivedDataRoot);

  const normalizedActivePaths = new Set<string>();
  for (const activePath of options.activeWorktreePaths) {
    if (activePath.trim()) {
      normalizedActivePaths.add(resolve(activePath));
    }
  }

  const mainCheckouts = new Set(options.repos.map((repo) => resolve(repo.repoPath)));
  const simctlPromise = runCommand(["xcrun", "simctl", "list", "devices", "-j"], {
    timeoutMs: 25000,
  });
  simctlPromise.catch(() => {});

  const worktrees: WorktreeAuditItem[] = [];
  const worktreeBucketsByPath = new Map<string, WorktreeSafetyBucket>();
  const repoSummaries: DiskAuditRepoSummary[] = [];

  for (const repo of options.repos) {
    const resolvedRepoPath = resolve(repo.repoPath);
    const resolvedWorktreeRoot = resolve(repo.worktreeRoot);
    const summary: DiskAuditRepoSummary = {
      key: repo.key,
      repoPath: resolvedRepoPath,
      worktreeRoot: resolvedWorktreeRoot,
      mainRef: null,
      error: null,
    };
    repoSummaries.push(summary);
    try {
      const normalizedOpenPrBranches = new Set<string>();
      for (const branch of repo.openPrBranches) {
        const normalized = normalizeBranchName(branch);
        if (normalized) {
          normalizedOpenPrBranches.add(normalized);
        }
      }
      const [worktreeListRes, mainRef] = await Promise.all([
        runCommand(["git", "-C", resolvedRepoPath, "worktree", "list", "--porcelain"], {
          timeoutMs: 20000,
        }),
        resolveMainRef(resolvedRepoPath, repo.baseBranch),
      ]);
      summary.mainRef = mainRef;
      if (worktreeListRes.exitCode !== 0) {
        throw new Error(
          worktreeListRes.stderr.trim() || `git worktree list exited ${worktreeListRes.exitCode}`
        );
      }
      for (const wt of parseWorktreeListPorcelain(worktreeListRes.stdout)) {
        const resolvedWtPath = resolve(wt.path);
        const exists = existsSync(resolvedWtPath);
        const isMainWorktree = resolvedWtPath === resolvedRepoPath || mainCheckouts.has(resolvedWtPath);
        const isActiveTask = isMainWorktree || normalizedActivePaths.has(resolvedWtPath);
        const hasOpenPr = Boolean(wt.branch && normalizedOpenPrBranches.has(wt.branch));

        let wipCount = 0;
        let scratchCount = 0;
        let sizeBytes = 0;
        let isMergedToMain = false;

        if (exists) {
          const [statusRes, measuredBytes] = await Promise.all([
            runCommand(["git", "-C", resolvedWtPath, "status", "--porcelain"], {
              timeoutMs: 15000,
            }),
            measureDirectoryBytes(resolvedWtPath),
          ]);
          sizeBytes = measuredBytes;

          if (statusRes.exitCode === 0) {
            for (const line of statusRes.stdout.split(/\r?\n/)) {
              if (!line) {
                continue;
              }
              if (line.startsWith("?? ")) {
                scratchCount += 1;
              } else {
                wipCount += 1;
              }
            }
          }
        }

        const mergeCheckRef = wt.headSha || wt.branch;
        if (mainRef && mergeCheckRef && !isMainWorktree) {
          const ancestorRes = await runCommand(
            ["git", "-C", resolvedRepoPath, "merge-base", "--is-ancestor", mergeCheckRef, mainRef],
            { timeoutMs: 10000 }
          );
          isMergedToMain = ancestorRes.exitCode === 0;
        }

        const insideManagedRoot = isInsideDirectory(resolvedWorktreeRoot, resolvedWtPath);
        let bucket: WorktreeSafetyBucket;
        let reason: string;

        if (isActiveTask) {
          bucket = "active-task";
          reason = isMainWorktree ? "Main repository worktree" : "Active K9 task worktree";
        } else if (wipCount > 0) {
          bucket = "hold-wip";
          reason = `Has ${wipCount} uncommitted tracked change(s)`;
        } else if (hasOpenPr) {
          bucket = "hold-open-pr";
          reason = `Branch ${wt.branch} belongs to an open PR`;
        } else if (wt.isPrunable || !exists) {
          bucket = "safe";
          reason = "Prunable or missing worktree metadata";
        } else if (isMergedToMain && scratchCount === 0 && insideManagedRoot) {
          bucket = "safe";
          reason = `Merged into ${mainRef} with clean working tree`;
        } else if (isMergedToMain && scratchCount > 0) {
          bucket = "review";
          reason = `Merged into ${mainRef} but has ${scratchCount} untracked scratch file(s)`;
        } else if (!insideManagedRoot) {
          bucket = "review";
          reason = "Worktree is outside managed worktree root";
        } else {
          bucket = "review";
          reason = "Unmerged branch with no open PR; review before deleting";
        }

        worktreeBucketsByPath.set(resolvedWtPath, bucket);
        worktrees.push({
          path: resolvedWtPath,
          repoKey: repo.key,
          repoPath: resolvedRepoPath,
          branch: wt.branch,
          headSha: wt.headSha,
          isMainWorktree,
          isDetached: wt.isDetached,
          isPrunable: wt.isPrunable,
          exists,
          sizeBytes,
          wipCount,
          scratchCount,
          isMergedToMain,
          hasOpenPr,
          isActiveTask,
          bucket,
          reason,
        });
      }
    } catch (err) {
      summary.error = err instanceof Error ? err.message : String(err);
    }
  }
  const worktreeScanComplete = repoSummaries.every((repo) => repo.error === null);
  const simctlRes = await simctlPromise;

  const coreSimDevicesRoot = join(
    homedir(),
    "Library",
    "Developer",
    "CoreSimulator",
    "Devices"
  );
  const coreSimSizes = await measureChildDirectoryBytes(coreSimDevicesRoot);
  const coreSimulatorTotalBytes = coreSimSizes.get(resolve(coreSimDevicesRoot)) ?? 0;

  const simulators: SimulatorAuditItem[] = [];
  const availableSimUdids = new Set<string>();

  if (simctlRes.exitCode === 0 && simctlRes.stdout.trim()) {
    try {
      const parsed = JSON.parse(simctlRes.stdout) as {
        devices?: Record<string, SimctlDevice[]>;
      };
      const devicesByRuntime = parsed.devices ?? {};
      for (const [runtime, deviceList] of Object.entries(devicesByRuntime)) {
        if (!Array.isArray(deviceList)) {
          continue;
        }
        for (const device of deviceList) {
          const isAvailable = device.isAvailable !== false;
          const isUnavailable = !isAvailable;
          const state = device.state || "Shutdown";
          const isOrphanedTesting =
            isAvailable && state !== "Booted" && ORPHAN_SIM_NAME_REGEX.test(device.name);
          const dataPath = device.dataPath
            ? resolve(device.dataPath)
            : join(coreSimDevicesRoot, device.udid);
          const sizeBytes =
            typeof device.dataPathSize === "number" && device.dataPathSize > 0
              ? device.dataPathSize
              : (coreSimSizes.get(resolve(dataPath)) ?? 0);

          if (isAvailable) {
            availableSimUdids.add(device.udid.toUpperCase());
          }

          let bucket: WorktreeSafetyBucket;
          let reason: string;

          if (isUnavailable) {
            bucket = "safe";
            reason = device.availabilityError || "Unavailable simulator runtime";
          } else if (state === "Booted") {
            bucket = "active-task";
            reason = "Simulator is currently booted";
          } else if (isOrphanedTesting) {
            bucket = "review";
            reason = "Orphaned testing simulator device";
          } else {
            bucket = "review";
            reason = "Available shutdown simulator";
          }

          simulators.push({
            udid: device.udid,
            name: device.name,
            runtime,
            state,
            isAvailable,
            isUnavailable,
            isOrphanedTesting,
            dataPath: existsSync(dataPath) ? dataPath : null,
            sizeBytes,
            bucket,
            reason,
          });
        }
      }
    } catch {}
  }

  const derivedData: DerivedDataAuditItem[] = [];
  if (existsSync(resolvedDerivedDataRoot)) {
    const derivedSizes = await measureChildDirectoryBytes(resolvedDerivedDataRoot);
    const activeWorktreeNames = new Set(
      Array.from(normalizedActivePaths).map((item) => basename(item))
    );
    const knownWorktreeNames = new Set(worktrees.map((item) => basename(item.path)));

    let dirEntries: Array<{ name: string; isDirectory: () => boolean }> = [];
    try {
      dirEntries = readdirSync(resolvedDerivedDataRoot, { withFileTypes: true });
    } catch {
      dirEntries = [];
    }

    for (const entry of dirEntries) {
      if (!entry.isDirectory()) {
        continue;
      }
      const dirPath = resolve(join(resolvedDerivedDataRoot, entry.name));
      const sizeBytes = derivedSizes.get(dirPath) ?? 0;
      const workspacePath = parseWorkspacePathFromInfoPlist(dirPath);
      const udidMatch = entry.name.match(UUID_REGEX);
      const matchedUdid = udidMatch ? udidMatch[0].toUpperCase() : null;

      let bucket: WorktreeSafetyBucket;
      let reason: string;

      if (matchedUdid) {
        if (availableSimUdids.has(matchedUdid)) {
          bucket = "active-task";
          reason = `Matches available simulator ${matchedUdid}`;
        } else {
          bucket = "safe";
          reason = `Orphaned DerivedData for missing simulator ${matchedUdid}`;
        }
      } else if (workspacePath) {
        const resolvedWorkspace = resolve(workspacePath);
        const matchedWt = worktrees.find(
          (wt) =>
            resolvedWorkspace === wt.path || isInsideDirectory(wt.path, resolvedWorkspace)
        );
        if (matchedWt) {
          bucket = worktreeBucketsByPath.get(matchedWt.path) ?? "review";
          reason = `DerivedData for worktree ${basename(matchedWt.path)}`;
        } else if (!existsSync(resolvedWorkspace)) {
          bucket = "safe";
          reason = `Orphaned DerivedData (workspace missing: ${workspacePath})`;
        } else {
          bucket = "review";
          reason = `DerivedData for existing workspace ${workspacePath}`;
        }
      } else if (activeWorktreeNames.has(entry.name)) {
        bucket = "active-task";
        reason = `Matches active worktree ${entry.name}`;
      } else if (!worktreeScanComplete && /^(pr|issue|local)-/.test(entry.name)) {
        bucket = "review";
        reason = "Worktree scan failed for at least one repository; review before deleting";
      } else if (
        /^(pr|issue|local)-/.test(entry.name) &&
        !knownWorktreeNames.has(entry.name)
      ) {
        bucket = "safe";
        reason = `Orphaned task DerivedData (${entry.name} worktree no longer exists)`;
      } else {
        bucket = "review";
        reason = "DerivedData directory does not match a known orphaned target";
      }

      derivedData.push({
        name: entry.name,
        path: dirPath,
        sizeBytes,
        workspacePath,
        matchedUdid,
        bucket,
        reason,
      });
    }
  }

  worktrees.sort((a, b) => b.sizeBytes - a.sizeBytes);
  simulators.sort((a, b) => b.sizeBytes - a.sizeBytes);
  derivedData.sort((a, b) => b.sizeBytes - a.sizeBytes);

  const worktreeTotalBytes = worktrees
    .filter((item) => !item.isMainWorktree)
    .reduce((sum, item) => sum + item.sizeBytes, 0);
  const derivedTotalBytes = derivedData.reduce((sum, item) => sum + item.sizeBytes, 0);
  const simulatorKnownBytes = simulators.reduce((sum, item) => sum + item.sizeBytes, 0);
  const simulatorTotalBytes = Math.max(coreSimulatorTotalBytes, simulatorKnownBytes);

  const reclaimableBytes =
    worktrees
      .filter((item) => item.bucket === "safe")
      .reduce((sum, item) => sum + item.sizeBytes, 0) +
    simulators
      .filter((item) => item.bucket === "safe")
      .reduce((sum, item) => sum + item.sizeBytes, 0) +
    derivedData
      .filter((item) => item.bucket === "safe")
      .reduce((sum, item) => sum + item.sizeBytes, 0);

  return {
    generatedAt: new Date().toISOString(),
    repoPath: repoSummaries[0]?.repoPath ?? "",
    worktreeRoot: repoSummaries[0]?.worktreeRoot ?? "",
    derivedDataRoot: resolvedDerivedDataRoot,
    coreSimulatorTotalBytes: simulatorTotalBytes,
    totalBytes: worktreeTotalBytes + simulatorTotalBytes + derivedTotalBytes,
    reclaimableBytes,
    repos: repoSummaries,
    worktrees,
    simulators,
    derivedData,
  };
}

export async function cleanSafeDiskItems(
  report: DiskAuditReport,
  options: {
    cleanWorktrees?: boolean;
    cleanUnavailableSimulators?: boolean;
    cleanOrphanDerivedData?: boolean;
  }
): Promise<DiskCleanupResult> {
  if (DEMO_MODE) {
    throw new Error(demoUnavailableMessage("disk cleanup"));
  }
  const cleanWorktrees = options.cleanWorktrees ?? true;
  const cleanUnavailableSimulators = options.cleanUnavailableSimulators ?? true;
  const cleanOrphanDerivedData = options.cleanOrphanDerivedData ?? true;

  const removedWorktrees: string[] = [];
  const removedSimulatorUdids: string[] = [];
  const removedDerivedData: string[] = [];
  const removedPaths: string[] = [];
  const errors: string[] = [];
  let reclaimedBytes = 0;

  if (!Array.isArray(report.repos)) {
    throw new Error("cleanSafeDiskItems requires a report with repos");
  }

  if (cleanWorktrees) {
    const mainCheckouts = new Set(report.repos.map((repo) => resolve(repo.repoPath)));
    const prunedRepoPaths = new Set<string>();
    const safeWorktrees = report.worktrees.filter(
      (item) => item.bucket === "safe" && !item.isMainWorktree
    );

    for (const wt of safeWorktrees) {
      const targetPath = resolve(wt.path);
      const ownerRepoPath = wt.repoPath ? resolve(wt.repoPath) : "";
      if (!ownerRepoPath || !mainCheckouts.has(ownerRepoPath)) {
        errors.push(`Refused to remove worktree of an unknown repository: ${targetPath}`);
        continue;
      }
      if (mainCheckouts.has(targetPath)) {
        continue;
      }
      prunedRepoPaths.add(ownerRepoPath);
      if (existsSync(targetPath)) {
        const res = await runCommand(
          ["git", "-C", ownerRepoPath, "worktree", "remove", "--force", targetPath],
          { timeoutMs: 30000 }
        );
        if (res.exitCode !== 0) {
          errors.push(`Failed to remove worktree ${targetPath}: ${res.stderr.trim()}`);
          continue;
        }
      }
      untrustAgyWorkspace(targetPath);
      removedWorktrees.push(targetPath);
      removedPaths.push(targetPath);
      reclaimedBytes += wt.sizeBytes;
    }

    for (const repoPath of prunedRepoPaths) {
      const pruneRes = await runCommand(["git", "-C", repoPath, "worktree", "prune"], {
        timeoutMs: 20000,
      });
      if (pruneRes.exitCode !== 0) {
        errors.push(`git worktree prune failed in ${repoPath}: ${pruneRes.stderr.trim()}`);
      }
    }
  }

  if (cleanUnavailableSimulators) {
    const unavailableSims = report.simulators.filter(
      (item) => item.bucket === "safe" && item.isUnavailable
    );
    if (unavailableSims.length > 0) {
      const delRes = await runCommand(["xcrun", "simctl", "delete", "unavailable"], {
        timeoutMs: 45000,
      });
      if (delRes.exitCode !== 0) {
        errors.push(`xcrun simctl delete unavailable failed: ${delRes.stderr.trim()}`);
      } else {
        for (const sim of unavailableSims) {
          removedSimulatorUdids.push(sim.udid);
          if (sim.dataPath) {
            removedPaths.push(sim.dataPath);
          }
          reclaimedBytes += sim.sizeBytes;
        }
      }
    }
  }

  if (cleanOrphanDerivedData) {
    const safeDerived = report.derivedData.filter((item) => item.bucket === "safe");
    for (const dd of safeDerived) {
      const targetPath = resolve(dd.path);
      if (!isInsideDirectory(report.derivedDataRoot, targetPath)) {
        errors.push(`Refused to remove DerivedData path outside root: ${targetPath}`);
        continue;
      }
      if (!existsSync(targetPath)) {
        continue;
      }
      try {
        rmSync(targetPath, { recursive: true, force: true });
        removedDerivedData.push(targetPath);
        removedPaths.push(targetPath);
        reclaimedBytes += dd.sizeBytes;
      } catch (err) {
        errors.push(
          `Failed to remove DerivedData ${targetPath}: ${
            err instanceof Error ? err.message : String(err)
          }`
        );
      }
    }
  }

  return {
    reclaimedBytes,
    removedWorktrees,
    removedSimulatorUdids,
    removedDerivedData,
    removedPaths,
    errors,
  };
}
