import React from "react";
import { Box, Text } from "ink";
import type { ServerSnapshot } from "../../core/types";
import { formatAge, truncate } from "../format";

export function RuntimeTab(props: { snapshot: ServerSnapshot; columns: number }): React.ReactElement {
  const { snapshot, columns } = props;
  const wide = columns >= 100;
  const logWidth = wide ? Math.max(36, Math.floor(columns * 0.56) - 6) : Math.max(40, columns - 6);

  return (
    <Box flexDirection={wide ? "row" : "column"} gap={1} flexGrow={1}>
      <Box flexDirection="column" width={wide ? "42%" : "100%"} gap={1}>
        <Box borderStyle="single" borderColor="cyan" paddingX={1} flexDirection="column">
          <Text bold color="cyan">
            SIMULATOR POOL ({snapshot.simulators.length})
          </Text>
          {snapshot.simulators.length === 0 ? (
            <Text dimColor>No available iOS simulators discovered.</Text>
          ) : (
            snapshot.simulators.map((sim) => (
              <Box key={sim.udid} justifyContent="space-between">
                <Text color={sim.task_id ? "yellow" : "green"}>
                  {sim.task_id ? "●" : "○"} {truncate(sim.name, 26)}
                </Text>
                <Text dimColor>
                  {sim.task_id ? `${sim.task_id} (${formatAge(sim.leased_at)})` : "idle"}
                </Text>
              </Box>
            ))
          )}
        </Box>

        <Box borderStyle="single" borderColor="green" paddingX={1} flexDirection="column" flexGrow={1}>
          <Text bold color="green">
            REX SESSIONS ({snapshot.rex_sessions.length})
          </Text>
          {snapshot.rex_sessions.length === 0 ? (
            <Text dimColor>No active Rex sessions reported.</Text>
          ) : (
            snapshot.rex_sessions.slice(0, 10).map((s) => (
              <Box key={s.session_id} justifyContent="space-between">
                <Text>{truncate(s.label || s.session_id, 26)}</Text>
                <Text dimColor>{truncate(s.session_id, 14)}</Text>
              </Box>
            ))
          )}
        </Box>
      </Box>

      <Box borderStyle="single" borderColor="gray" paddingX={1} flexDirection="column" flexGrow={1}>
        <Text bold>SERVER EVENT LOG (LIVE)</Text>
        {snapshot.recent_logs.length === 0 ? (
          <Text dimColor>No logs recorded yet.</Text>
        ) : (
          snapshot.recent_logs.slice(-16).map((line, i) => (
            <Text key={i} color={/error|fail|block/i.test(line) ? "red" : undefined} dimColor={!/error|fail|block/i.test(line)}>
              {truncate(line, logWidth)}
            </Text>
          ))
        )}
      </Box>
    </Box>
  );
}
