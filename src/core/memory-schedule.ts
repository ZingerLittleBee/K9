import { agentModelMissing, resolveAgentModel } from "./agent-model";
import type { K9Database } from "./db";
import { overMemoryBudget, type MemoryHost } from "./memory-agent";
import { auditDue, auditMemory } from "./memory-audit";
import { dueWindow, learnMemory } from "./memory-curator";
import { describeMemoryBatch, summarizeMemoryBatch } from "./memory-report";
import type { K9Config, MemoryBatch, MemoryUndo, ProjectConfig } from "./types";
import { aheadOfBudget } from "./usage";

const UNDONE = "undone";

function mayStart(config: K9Config, db: K9Database, host: MemoryHost): boolean {
  if (host.signal.aborted || !host.enabled() || overMemoryBudget(db) || agentModelMissing(config) !== null) {
    return false;
  }
  return !aheadOfBudget(config, db, resolveAgentModel(config).name);
}

async function runNext(config: K9Config, db: K9Database, project: ProjectConfig, host: MemoryHost): Promise<MemoryBatch | null> {
  const now = Date.now();
  const span = await dueWindow(config, db, project, now);
  if (span) {
    return learnMemory(config, db, project, span, now, host);
  }
  return auditDue(db, project, now) ? auditMemory(config, db, project, now, host) : null;
}

export async function runDueMemoryBatch(config: K9Config, db: K9Database, host: MemoryHost): Promise<boolean> {
  for (const project of config.projects) {
    if (!mayStart(config, db, host)) {
      return false;
    }
    const batch = await runNext(config, db, project, host);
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
