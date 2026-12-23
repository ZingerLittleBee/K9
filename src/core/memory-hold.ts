import { agentModelMissing, resolveAgentModel } from "./agent-model";
import type { K9Database } from "./db";
import { DEMO_MODE } from "./demo";
import { listRepos } from "./projects";
import type { K9Config, MemoryHold } from "./types";
import { aheadOfBudget } from "./usage";

export function memoryHold(config: K9Config, db: K9Database, paused: boolean): MemoryHold | null {
  if (DEMO_MODE) {
    return null;
  }
  const missing = agentModelMissing(config);
  if (missing !== null) {
    return { reason: "model", text: missing };
  }
  if (listRepos(config).length === 0) {
    return { reason: "repository", text: "No project has a repository yet." };
  }
  if (paused) {
    return { reason: "paused", text: "Polling is paused." };
  }
  const channel = resolveAgentModel(config).name;
  return aheadOfBudget(config, db, channel)
    ? { reason: "budget", text: `This month's spending on ${channel} is ahead of its monthly budget.` }
    : null;
}
