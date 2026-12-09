import React from "react";
import { Box, Text } from "ink";
import type { DraftRecord, TaskRecord } from "../../core/types";
import {
  formatAge,
  kindShortLabel,
  parseFixes,
  readTaskRunResult,
  renderProgressBar,
  statusColor,
  statusGlyph,
  truncate,
} from "../format";

export type InspectorTarget =
  | { kind: "task"; task: TaskRecord }
  | { kind: "draft"; draft: DraftRecord; task?: TaskRecord | null }
  | null;

export function Inspector(props: {
  target: InspectorTarget;
  width: number;
  height: number;
  liveRexMode: boolean;
  liveRexOutput: string;
  liveRexLoading: boolean;
}): React.ReactElement {
  const { target, width, liveRexMode, liveRexOutput, liveRexLoading } = props;
  const innerWidth = Math.max(28, width - 4);

  if (!target) {
    return (
      <Box borderStyle="single" borderColor="gray" paddingX={1} flexDirection="column" flexGrow={1}>
        <Text bold dimColor>
          INSPECTOR
        </Text>
        <Box marginTop={1}>
          <Text dimColor>Select an item on the left to view checks, fixes, drafts, or live Rex output.</Text>
        </Box>
        <Box marginTop={1}>
          <Text dimColor>Press [n] to enqueue a PR or Issue, [t] to sync GitHub, or [?] for help.</Text>
        </Box>
      </Box>
    );
  }

  if (target.kind === "draft") {
    const { draft, task } = target;
    return (
      <Box borderStyle="single" borderColor="yellow" paddingX={1} flexDirection="column" flexGrow={1}>
        <Box justifyContent="space-between">
          <Text bold color="yellow">
            ✉ DRAFT #{draft.id} · {draft.kind.toUpperCase()} ({draft.target_type} #{draft.target_number})
          </Text>
          <Text dimColor>{formatAge(draft.created_at)} ago</Text>
        </Box>
        {task && (
          <Text bold>{truncate(task.title, innerWidth)}</Text>
        )}
        <Box marginTop={1} flexDirection="column">
          <Text dimColor>Draft Comment Preview (press [a] to confirm & publish, [d] to dismiss, [v] full view):</Text>
          <Box borderStyle="round" borderColor="gray" paddingX={1} marginTop={0} flexDirection="column">
            <Text>{truncate(draft.body, Math.max(240, innerWidth * 8))}</Text>
          </Box>
        </Box>
        {task?.report_path && (
          <Box marginTop={1}>
            <Text color="cyan">Report: {truncate(task.report_path, innerWidth - 8)}</Text>
          </Box>
        )}
      </Box>
    );
  }

  const { task } = target;
  const result = readTaskRunResult(task.id);
  const fixes = parseFixes(task.fixes_json);
  const checks = result?.checks || [];

  return (
    <Box borderStyle="single" borderColor={statusColor(task.status)} paddingX={1} flexDirection="column" flexGrow={1}>
      <Box justifyContent="space-between">
        <Text bold color={statusColor(task.status)}>
          {statusGlyph(task.status)} {task.id.toUpperCase()} [{kindShortLabel(task.kind)}] · {task.status}
        </Text>
        <Text dimColor>
          {task.engine || "-"} · {formatAge(task.started_at || task.updated_at)}
        </Text>
      </Box>

      <Text bold>{truncate(task.title, innerWidth)}</Text>

      <Box flexDirection="column" marginTop={1}>
        <Text dimColor>
          Author: {task.author} · {truncate(task.url, Math.max(20, innerWidth - 20))}
        </Text>
        {task.head_sha && (
          <Text dimColor>
            SHA: {task.head_sha.slice(0, 10)} · Branch: {task.branch_name || "-"}
          </Text>
        )}
        <Text dimColor>
          Rex: {task.rex_session_label || "-"} · Sim: {task.simulator_udid ? task.simulator_udid.slice(0, 13) : "-"}
        </Text>
        {task.worktree_path && (
          <Text dimColor>Worktree: {truncate(task.worktree_path, innerWidth - 10)}</Text>
        )}
      </Box>

      <Box marginTop={1} flexDirection="column">
        {(task.status === "running" || task.status === "awaiting_input" || task.progress_percent > 0) && (
          <Box flexDirection="column" marginBottom={1}>
            <Box justifyContent="space-between">
              <Text color={task.status === "awaiting_input" ? "yellow" : "cyan"} bold>
                {renderProgressBar(task.progress_percent || 0, 16)}{" "}
                {truncate(task.progress_step || "Working...", Math.max(16, innerWidth - 26))}
              </Text>
              {task.screenshot_count > 0 && <Text color="green">Shots: {task.screenshot_count}</Text>}
            </Box>
            {task.live_activity && (
              <Text dimColor>
                ▸ {truncate(task.live_activity, Math.max(20, innerWidth - 18))} (
                {formatAge(task.last_activity_at)} ago)
              </Text>
            )}
          </Box>
        )}
        <Text bold color="white">
          Summary
        </Text>
        <Text>{truncate(task.summary || "-", innerWidth * 3)}</Text>
      </Box>

      {task.status === "awaiting_input" && (
        <Box marginTop={1} borderStyle="round" borderColor="yellow" paddingX={1} flexDirection="column">
          <Text bold color="yellow">
            ⏸ Action Needed in Rex
          </Text>
          <Text>
            Switch to Rex session "{task.rex_session_label || task.id}" and confirm the folder trust or prompt.
          </Text>
        </Box>
      )}

      {task.status === "needs_decision" && (
        <Box marginTop={1} borderStyle="round" borderColor="magenta" paddingX={1} flexDirection="column">
          <Text bold color="magenta">
            Maintainer Decision Needed
          </Text>
          <Text>Press [y] to approve & dispatch to Rex, [x] to skip/archive, [o] for report.</Text>
        </Box>
      )}

      {task.needs_device === 1 && (
        <Box marginTop={1} borderStyle="round" borderColor="yellow" paddingX={1} flexDirection="column">
          <Text bold color="yellow">
            ▲ Physical Device Check Recommended
          </Text>
          <Text dimColor>cd {task.worktree_path || "."} && make install</Text>
        </Box>
      )}

      {liveRexMode ? (
        <Box marginTop={1} borderStyle="round" borderColor="cyan" paddingX={1} flexDirection="column">
          <Text bold color="cyan">
            Live Rex Output ([l] toggle · [v] full screen)
          </Text>
          {liveRexLoading ? (
            <Text dimColor>Capturing Rex pane...</Text>
          ) : liveRexOutput.trim() ? (
            <Text dimColor>{liveRexOutput.split("\n").slice(-10).join("\n")}</Text>
          ) : (
            <Text dimColor>No active Rex output for {task.id}.</Text>
          )}
        </Box>
      ) : (
        <>
          {fixes.length > 0 && (
            <Box marginTop={1} flexDirection="column">
              <Text bold color="green">
                Agent Fixes Applied ({fixes.length})
              </Text>
              {fixes.slice(0, 4).map((fix, i) => (
                <Text key={i} color="green">
                  + {truncate(fix, innerWidth - 2)}
                </Text>
              ))}
            </Box>
          )}

          {checks.length > 0 && (
            <Box marginTop={1} flexDirection="column">
              <Text bold>
                Checks ({checks.filter((c) => c.passed).length}/{checks.length} passed)
              </Text>
              {checks.slice(0, 6).map((check, i) => (
                <Text key={i} color={check.passed ? "green" : "red"}>
                  {check.passed ? "✓" : "✗"} {truncate(check.name, innerWidth - 14)}
                  {check.screenshot ? ` [${check.screenshot}]` : ""}
                </Text>
              ))}
            </Box>
          )}
        </>
      )}

      {task.report_path && (
        <Box marginTop={1}>
          <Text color="cyan">Report [o]: {truncate(task.report_path, innerWidth - 12)}</Text>
        </Box>
      )}
    </Box>
  );
}
