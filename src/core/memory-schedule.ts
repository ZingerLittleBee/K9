import type { K9Database } from "./db";
import type { MemoryHost } from "./memory-agent";
import { auditDue, auditMemory } from "./memory-audit";
import { dueWindow, learnMemory } from "./memory-curator";
import { memoryHold } from "./memory-hold";
import { isProjectPaused } from "./project-pause";
import { describeMemoryBatch, summarizeMemoryBatch } from "./memory-report";
import type { K9Config, MemoryBatch, MemoryUndo, ProjectConfig } from "./types";
import { dayStart } from "./usage";

const UNDONE = "undone";
const DAY_MS = 24 * 60 * 60_000;

type MemoryJob = (config: K9Config, db: K9Database, project: ProjectConfig, host: MemoryHost) => Promise<MemoryBatch | null>;

const learnIfDue: MemoryJob = async (config, db, project, host) => {
  const now = Date.now();
  const span = await dueWindow(config, db, project, now);
  return span ? learnMemory(config, db, project, span, now, host) : null;
};

const auditIfDue: MemoryJob = async (config, db, project, host) => {
  const now = Date.now();
  return auditDue(db, project, now) ? auditMemory(config, db, project, now, host) : null;
};

function jobsOfTheDay(projects: ProjectConfig[]): Array<{ project: ProjectConfig; run: MemoryJob }> {
  const day = Math.floor(dayStart().getTime() / DAY_MS);
  const first = day % projects.length;
  const jobs = Math.floor(day / projects.length) % 2 === 0 ? [learnIfDue, auditIfDue] : [auditIfDue, learnIfDue];
  return [...projects.slice(first), ...projects.slice(0, first)].flatMap((project) => jobs.map((run) => ({ project, run })));
}

export async function runDueMemoryBatch(config: K9Config, db: K9Database, host: MemoryHost): Promise<boolean> {
  for (const { project, run } of jobsOfTheDay(config.projects)) {
    if (host.signal.aborted || !host.enabled() || memoryHold(config, db, false) !== null) {
      return false;
    }
    if (isProjectPaused(config, db, project.id)) {
      continue;
    }
    const batch = await run(config, db, project, host);
    if (batch) {
      host.log(`Memory batch ${batch.id} (${project.id}): ${describeMemoryBatch(summarizeMemoryBatch(db, batch))}`);
      return true;
    }
  }
  return false;
}

export function undoMemoryBatch(db: K9Database, id: number): MemoryUndo {
  return db.undoMemoryBatch(id, new Date().toISOString(), UNDONE);
}
