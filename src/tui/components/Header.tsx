import React from "react";
import { Box, Text } from "ink";
import type { ServerSnapshot } from "../../core/types";
import { formatAge, truncate } from "../format";

export function Header(props: { snapshot: ServerSnapshot; columns: number }): React.ReactElement {
  const { snapshot, columns } = props;
  const activeTasks = snapshot.tasks.filter((t) => t.status !== "archived");
  const runningCount = activeTasks.filter((t) => t.status === "running" || t.status === "awaiting_input").length;
  const inputCount = activeTasks.filter((t) => t.status === "awaiting_input").length;
  const decisionCount = activeTasks.filter((t) => t.status === "needs_decision").length;
  const readyCount = activeTasks.filter(
    (t) => t.status === "ready_to_merge" || t.status === "took_over_and_fixed" || t.status === "reproduced"
  ).length;
  const blockedCount = activeTasks.filter(
    (t) => t.status === "security_blocked" || t.status === "stalled" || t.status === "failed"
  ).length;

  const providerChain = [snapshot.active_provider, ...snapshot.fallback_providers.filter((p) => p !== snapshot.active_provider)].join("→");
  const engineChain = [snapshot.active_engine, ...snapshot.fallback_engines.filter((e) => e !== snapshot.active_engine)].join("→");
  const simSummary =
    snapshot.simulators.length > 0
      ? snapshot.simulators
          .map((s) => `${truncate(s.name, 18)}:${s.task_id || "idle"}`)
          .join("  ")
      : "none";

  return (
    <Box borderStyle="round" borderColor="blue" paddingX={1} flexDirection="column">
      <Box justifyContent="space-between">
        <Box gap={2}>
          <Text bold color="blueBright">
            K9 · {snapshot.repo}
          </Text>
          <Text color="cyan">
            ● Run {runningCount}/{snapshot.max_concurrency}
          </Text>
          {inputCount > 0 && <Text bold color="yellow">⏸ Input {inputCount}</Text>}
          <Text color={decisionCount > 0 ? "magenta" : "gray"}>◆ Decision {decisionCount}</Text>
          <Text color={readyCount > 0 ? "green" : "gray"}>✓ Ready {readyCount}</Text>
          <Text color={snapshot.drafts.length > 0 ? "yellow" : "gray"}>
            ✉ Drafts {snapshot.drafts.length}
          </Text>
          {blockedCount > 0 && <Text color="red">⊘ Alert {blockedCount}</Text>}
        </Box>
        <Text dimColor>
          PID {snapshot.pid} · Sync {formatAge(snapshot.last_tick_at)}
        </Text>
      </Box>

      <Box justifyContent="space-between">
        <Text>
          <Text dimColor>API </Text>
          <Text color="cyan">{providerChain}</Text>
          <Text dimColor>({snapshot.provider_effort})</Text>
          <Text dimColor>  Rex </Text>
          <Text color="green">{engineChain}</Text>
          <Text dimColor>({snapshot.engine_effort})</Text>
          <Text dimColor>  Poll </Text>
          <Text color={snapshot.paused ? "yellow" : "green"}>
            {snapshot.paused ? "PAUSED" : `${snapshot.poll_interval_seconds}s`}
          </Text>
        </Text>
        {columns >= 100 && <Text dimColor>Sim: {truncate(simSummary, Math.max(24, columns - 68))}</Text>}
      </Box>
    </Box>
  );
}
