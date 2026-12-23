import { agentModelMissing, resolveAgentModel } from "./agent-model";
import type { K9Database } from "./db";
import { DEMO_MODE } from "./demo";
import { listRepos } from "./projects";
import type { K9Config, MemoryHold } from "./types";
import { aheadOfBudget, formatUsd, memoryLimitReached } from "./usage";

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
  const channel = resolveAgentModel(config).name;
  if (aheadOfBudget(config, db, channel)) {
    return { reason: "budget", text: `This month's budget for ${channel} is being saved for other work.` };
  }
  if (memoryLimitReached(config, db)) {
    const limit = formatUsd(config.memory.daily_limit_usd);
    return { reason: "limit", text: `Today's limit of ${limit} for agent memory is reached. Learning goes on tomorrow.` };
  }
  return paused ? { reason: "paused", text: "Polling is paused." } : null;
}
