import React from "react";
import { Box, Text } from "ink";
import type { ServerSnapshot } from "../../core/types";
import { COMMENT_GLYPH, formatAge, headerScopeLabel, truncate } from "../format";

const API_NOT_CONNECTED = "API not connected (run k9 login or k9 doctor)";

export function Header(props: { snapshot: ServerSnapshot; width: number }): React.ReactElement {
  const { snapshot, width } = props;
  const innerWidth = Math.max(40, width - 4);
  const compact = innerWidth < 108;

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
  const unreadCommentCount = activeTasks.filter((t) => t.unread_comment_count > 0).length;

  const providerChain = [
    snapshot.active_provider,
    ...snapshot.fallback_providers.filter((p) => p !== snapshot.active_provider),
  ].join("→");
  const engineChain = [
    snapshot.active_engine,
    ...snapshot.fallback_engines.filter((e) => e !== snapshot.active_engine),
  ].join("→");

  const metaRight = `PID ${snapshot.pid} · Sync ${formatAge(snapshot.last_tick_at)}`;
  const repoLabel = headerScopeLabel(snapshot, compact);

  const pollSeconds = snapshot.poll_interval_effective_seconds ?? snapshot.poll_interval_seconds;
  const apiConnected = snapshot.api_channel_ready !== false;
  const apiPlain = apiConnected ? `API ${providerChain}(${snapshot.provider_effort})` : API_NOT_CONNECTED;
  const leftLine2Plain = `${apiPlain}  Rex ${engineChain}(${snapshot.engine_effort})  Poll ${snapshot.paused ? "PAUSED" : `${pollSeconds}s`}`;
  const simBudget = innerWidth - leftLine2Plain.length - 7;
  const simSummary =
    snapshot.simulators.length > 0
      ? snapshot.simulators
          .map((s) => `${truncate(s.name, compact ? 12 : 16)}:${s.task_id || "idle"}`)
          .join(" ")
      : "none";

  return (
    <Box
      borderStyle="round"
      borderColor="blue"
      paddingX={1}
      flexDirection="column"
      width={width}
      height={4}
      flexShrink={0}
    >
      <Box justifyContent="space-between" width={innerWidth}>
        <Box gap={compact ? 1 : 2} flexShrink={1}>
          <Text bold color="blueBright" wrap="truncate-end">
            K9 · {truncate(repoLabel, compact ? 16 : 28)}
          </Text>
          <Text color="cyan" wrap="truncate-end">
            ● Run {runningCount}/{snapshot.max_concurrency}
          </Text>
          {inputCount > 0 && (
            <Text bold color="yellow" wrap="truncate-end">
              ! Input {inputCount}
            </Text>
          )}
          {(!compact || decisionCount > 0) && (
            <Text color={decisionCount > 0 ? "magenta" : "gray"} wrap="truncate-end">
              ◆ {compact ? "Dec" : "Decision"} {decisionCount}
            </Text>
          )}
          {(!compact || readyCount > 0) && (
            <Text color={readyCount > 0 ? "green" : "gray"} wrap="truncate-end">
              ✓ Ready {readyCount}
            </Text>
          )}
          {(!compact || snapshot.drafts.length > 0) && (
            <Text color={snapshot.drafts.length > 0 ? "yellow" : "gray"} wrap="truncate-end">
              ▪ {compact ? "Drf" : "Drafts"} {snapshot.drafts.length}
            </Text>
          )}
          {unreadCommentCount > 0 && (
            <Text color="blueBright" wrap="truncate-end">
              {COMMENT_GLYPH} {compact ? "" : "New "}{unreadCommentCount}
            </Text>
          )}
          {blockedCount > 0 && (
            <Text color="red" wrap="truncate-end">
              ⊘ Alert {blockedCount}
            </Text>
          )}
        </Box>
        <Text dimColor wrap="truncate-end">
          {metaRight}
        </Text>
      </Box>

      <Box justifyContent="space-between" width={innerWidth}>
        <Text wrap="truncate-end">
          {apiConnected ? (
            <>
              <Text dimColor>API </Text>
              <Text color="cyan">{providerChain}</Text>
              <Text dimColor>({snapshot.provider_effort})</Text>
            </>
          ) : (
            <Text color="yellow">{API_NOT_CONNECTED}</Text>
          )}
          <Text dimColor>  Rex </Text>
          <Text color="green">{engineChain}</Text>
          <Text dimColor>({snapshot.engine_effort})</Text>
          <Text dimColor>  Poll </Text>
          <Text color={snapshot.paused ? "yellow" : "green"}>
            {snapshot.paused ? "PAUSED" : `${pollSeconds}s`}
          </Text>
        </Text>
        {simBudget >= 14 && (
          <Text dimColor wrap="truncate-end">
            Sim: {truncate(simSummary, simBudget)}
          </Text>
        )}
      </Box>
    </Box>
  );
}
