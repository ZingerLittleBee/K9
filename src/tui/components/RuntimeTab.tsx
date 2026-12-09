import React from "react";
import { Box, Text } from "ink";
import type { ServerSnapshot } from "../../core/types";
import { formatAge, truncate } from "../format";

export function RuntimeTab(props: {
  snapshot: ServerSnapshot;
  width: number;
  height: number;
}): React.ReactElement {
  const { snapshot, width, height } = props;
  const wide = width >= 96;
  const leftWidth = wide ? Math.floor((width - 1) * 0.42) : width;
  const rightWidth = wide ? width - leftWidth - 1 : width;
  const leftInner = Math.max(20, leftWidth - 4);
  const rightInner = Math.max(24, rightWidth - 4);

  const leftHeight = wide ? height : Math.max(8, Math.floor(height * 0.48));
  const simHeight = Math.min(Math.max(4, snapshot.simulators.length + 3), Math.max(4, Math.floor(leftHeight * 0.45)));
  const rexHeight = Math.max(4, leftHeight - simHeight);
  const logHeight = wide ? height : Math.max(6, height - leftHeight);

  const maxSims = Math.max(1, simHeight - 3);
  const maxRex = Math.max(1, rexHeight - 3);
  const maxLogs = Math.max(2, logHeight - 3);

  return (
    <Box flexDirection={wide ? "row" : "column"} gap={wide ? 1 : 0} width={width} height={height} flexShrink={0}>
      <Box flexDirection="column" width={leftWidth} height={leftHeight} flexShrink={0}>
        <Box
          borderStyle="single"
          borderColor="cyan"
          paddingX={1}
          flexDirection="column"
          width={leftWidth}
          height={simHeight}
          flexShrink={0}
        >
          <Text bold color="cyan" wrap="truncate-end">
            SIMULATOR POOL ({snapshot.simulators.length})
          </Text>
          {snapshot.simulators.length === 0 ? (
            <Text dimColor wrap="truncate-end">
              No available iOS simulators discovered.
            </Text>
          ) : (
            snapshot.simulators.slice(0, maxSims).map((sim) => {
              const statusText = sim.task_id ? `${sim.task_id} (${formatAge(sim.leased_at)})` : "idle";
              const nameBudget = Math.max(8, leftInner - statusText.length - 3);
              return (
                <Box key={sim.udid} justifyContent="space-between" width={leftInner}>
                  <Text color={sim.task_id ? "yellow" : "green"} wrap="truncate-end">
                    {sim.task_id ? "●" : "○"} {truncate(sim.name, nameBudget)}
                  </Text>
                  <Text dimColor wrap="truncate-end">
                    {statusText}
                  </Text>
                </Box>
              );
            })
          )}
        </Box>

        <Box
          borderStyle="single"
          borderColor="green"
          paddingX={1}
          flexDirection="column"
          width={leftWidth}
          height={rexHeight}
          flexShrink={0}
        >
          <Text bold color="green" wrap="truncate-end">
            REX SESSIONS ({snapshot.rex_sessions.length})
          </Text>
          {snapshot.rex_sessions.length === 0 ? (
            <Text dimColor wrap="truncate-end">
              No active Rex sessions reported.
            </Text>
          ) : (
            snapshot.rex_sessions.slice(0, maxRex).map((s) => {
              const idText = truncate(s.session_id, 12);
              const labelBudget = Math.max(8, leftInner - idText.length - 1);
              return (
                <Box key={s.session_id} justifyContent="space-between" width={leftInner}>
                  <Text wrap="truncate-end">{truncate(s.label || s.session_id, labelBudget)}</Text>
                  <Text dimColor wrap="truncate-end">
                    {idText}
                  </Text>
                </Box>
              );
            })
          )}
        </Box>
      </Box>

      <Box
        borderStyle="single"
        borderColor="gray"
        paddingX={1}
        flexDirection="column"
        width={rightWidth}
        height={logHeight}
        flexShrink={0}
      >
        <Text bold wrap="truncate-end">
          SERVER EVENT LOG (LIVE)
        </Text>
        {snapshot.recent_logs.length === 0 ? (
          <Text dimColor wrap="truncate-end">
            No logs recorded yet.
          </Text>
        ) : (
          snapshot.recent_logs.slice(-maxLogs).map((line, i) => (
            <Text
              key={i}
              color={/error|fail|block/i.test(line) ? "red" : undefined}
              dimColor={!/error|fail|block/i.test(line)}
              wrap="truncate-end"
            >
              {truncate(line, rightInner)}
            </Text>
          ))
        )}
      </Box>
    </Box>
  );
}
