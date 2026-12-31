import React from "react";
import { Box, Text } from "ink";
import { isParkedAfterRun } from "../../core/requirements";
import { TASK_STATE_LABELS, TASK_STEP_TEXT, taskState } from "../../core/task-state";
import type { DraftRecord, TaskRecord } from "../../core/types";
import {
  COMMENT_GLYPH,
  formatAge,
  hasUnreadComments,
  kindShortLabel,
  parseFixes,
  readTaskRunResult,
  renderProgressBar,
  stateColor,
  stateGlyph,
  stripAnsi,
  truncate,
  visibleDecisionAfterRun,
  wrapLines,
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
  const { target, width, height, liveRexMode, liveRexOutput, liveRexLoading } = props;
  const innerWidth = Math.max(24, width - 4);
  const maxLines = Math.max(4, height - 2);

  if (!target) {
    return (
      <Box
        borderStyle="single"
        borderColor="gray"
        paddingX={1}
        flexDirection="column"
        width={width}
        height={height}
        flexShrink={0}
      >
        <Text bold dimColor wrap="truncate-end">
          INSPECTOR
        </Text>
        <Text dimColor wrap="truncate-end">
          {truncate("Select an item on the left to view checks, fixes, drafts, or live Rex output.", innerWidth)}
        </Text>
        {maxLines >= 4 && (
          <Text dimColor wrap="truncate-end">
            {truncate("Press [n] to add a task, [t] to sync GitHub, or [?] for help.", innerWidth)}
          </Text>
        )}
      </Box>
    );
  }

  if (target.kind === "draft") {
    const { draft, task } = target;
    const headerRight = `${formatAge(draft.created_at)} ago`;
    const headerLeft = `▪ DRAFT #${draft.id} · ${draft.kind.toUpperCase()} (${draft.target_type} #${draft.target_number})`;
    const reserved = 2 + (task ? 1 : 0) + (task?.report_path ? 1 : 0);
    const bodyMaxLines = Math.max(2, maxLines - reserved - 2);
    const bodyLines = stripAnsi(draft.body)
      .split("\n")
      .slice(0, bodyMaxLines)
      .map((l) => truncate(l, innerWidth - 4));

    return (
      <Box
        borderStyle="single"
        borderColor="yellow"
        paddingX={1}
        flexDirection="column"
        width={width}
        height={height}
        flexShrink={0}
      >
        <Box justifyContent="space-between" width={innerWidth}>
          <Text bold color="yellow" wrap="truncate-end">
            {truncate(headerLeft, Math.max(12, innerWidth - headerRight.length - 1))}
          </Text>
          <Text dimColor wrap="truncate-end">
            {headerRight}
          </Text>
        </Box>
        {task && (
          <Text bold wrap="truncate-end">
            {truncate(task.title, innerWidth)}
          </Text>
        )}
        <Text dimColor wrap="truncate-end">
          {truncate("Press [a] confirm & publish, [d] dismiss, [v] full view", innerWidth)}
        </Text>
        <Box borderStyle="round" borderColor="gray" paddingX={1} flexDirection="column" width={innerWidth}>
          {bodyLines.map((line, i) => (
            <Text key={i} wrap="truncate-end">
              {line || " "}
            </Text>
          ))}
        </Box>
        {task?.report_path && maxLines >= reserved + 3 && (
          <Text color="cyan" wrap="truncate-end">
            {truncate(`Report [o]: ${task.report_path}`, innerWidth)}
          </Text>
        )}
      </Box>
    );
  }

  const { task } = target;
  const result = readTaskRunResult(task.id);
  const fixes = parseFixes(task.fixes_json);
  const checks = result?.checks || [];
  const { state, state_owner, state_step } = taskState(task);
  const isActive = task.status === "running" || task.status === "awaiting_input";
  const showProgress = isActive || task.progress_percent > 0;
  const showLiveLine = isActive && Boolean(task.live_activity);

  const headerRight = `${task.engine || "-"} · ${formatAge(task.started_at || task.updated_at)}`;
  const headerLeft = `${stateGlyph(task)} ${task.id.toUpperCase()} [${kindShortLabel(task.kind)}] · ${TASK_STATE_LABELS[state]}`;

  const metaLines: string[] = [];
  metaLines.push(`Author: ${task.author} · ${task.url}`);
  if (task.head_sha || task.branch_name) {
    metaLines.push(`SHA: ${task.head_sha ? task.head_sha.slice(0, 10) : "-"} · Branch: ${task.branch_name || "-"}`);
  }
  metaLines.push(
    `Rex: ${task.rex_session_label || "-"} · Sim: ${task.simulator_udid ? task.simulator_udid.slice(0, 13) : "-"}`
  );
  if (task.worktree_path && maxLines >= 14) {
    metaLines.push(`Worktree: ${task.worktree_path}`);
  }

  const commentAuthor = task.latest_comment_author ? ` @${task.latest_comment_author}` : "";
  const commentCandidate = !task.latest_comment_at
    ? null
    : hasUnreadComments(task)
      ? {
          unread: true,
          text: `${COMMENT_GLYPH} ${task.unread_comment_count} new comment${task.unread_comment_count === 1 ? "" : "s"} · latest${commentAuthor} ${formatAge(task.latest_comment_at)}`,
        }
      : { unread: false, text: `Last comment${commentAuthor} ${formatAge(task.latest_comment_at)}` };

  const reportReserved = task.report_path ? 1 : 0;
  const decisionReason = visibleDecisionAfterRun(task).join(" · ");
  const parkedForDecision = isParkedAfterRun(task);
  const alertLine =
    task.status === "awaiting_input"
      ? { color: "yellow" as const, text: `! Action Needed: switch to Rex "${task.rex_session_label || task.id}" to confirm prompt.` }
      : parkedForDecision
        ? { color: "yellow" as const, text: "◆ Decide after the run: [y] approve & continue · [x] skip/archive · [o] report" }
        : task.status === "needs_decision"
          ? { color: "yellow" as const, text: "◆ Decision: [y] approve & run in Rex · [x] skip/archive · [o] report" }
          : state_owner === "you" && state_step
            ? { color: "yellow" as const, text: `${stateGlyph(task)} ${TASK_STEP_TEXT[state_step]}` }
            : null;
  const decisionLine = decisionReason
    ? parkedForDecision
      ? `  ${decisionReason}`
      : `◇ Decide after the run: ${decisionReason}`
    : null;

  const baseLines =
    2 +
    metaLines.length +
    (showProgress ? 1 : 0) +
    (showLiveLine ? 1 : 0) +
    reportReserved +
    2 +
    (alertLine ? 1 : 0) +
    (decisionLine ? 1 : 0);
  const commentLine = commentCandidate && maxLines - baseLines >= 1 ? commentCandidate : null;
  let linesUsed =
    2 + metaLines.length + (commentLine ? 1 : 0) + (showProgress ? 1 : 0) + (showLiveLine ? 1 : 0) + reportReserved;
  const summaryMaxLines = maxLines - linesUsed >= 6 ? 2 : 1;
  const summaryLines = wrapLines(task.summary || "-", innerWidth, summaryMaxLines);
  linesUsed += 1 + summaryLines.length;
  if (alertLine) {
    linesUsed += 1;
  }
  if (decisionLine) {
    linesUsed += 1;
  }

  let remaining = Math.max(0, maxLines - linesUsed);

  const rexLines: string[] = [];
  if (liveRexMode && remaining >= 2) {
    const cleanRex = stripAnsi(liveRexOutput)
      .split("\n")
      .map((l) => l.trimEnd())
      .filter((l) => l.trim().length > 0);
    const rexLimit = Math.max(1, remaining - 1);
    const sliced = cleanRex.slice(-rexLimit);
    for (const l of sliced) {
      rexLines.push(truncate(l, innerWidth));
    }
  }

  let visibleFixes: string[] = [];
  let visibleChecks = [] as typeof checks;
  if (!liveRexMode && remaining >= 2) {
    if (fixes.length > 0 && remaining >= 2) {
      const fixLimit = Math.min(fixes.length, Math.max(1, checks.length > 0 ? Math.min(3, Math.floor(remaining / 2) - 1) : remaining - 1));
      visibleFixes = fixes.slice(0, fixLimit);
      remaining -= 1 + visibleFixes.length;
    }
    if (checks.length > 0 && remaining >= 2) {
      const checkLimit = Math.min(checks.length, remaining - 1);
      visibleChecks = checks.slice(0, checkLimit);
      remaining -= 1 + visibleChecks.length;
    }
  }

  const barWidth = innerWidth >= 56 ? 16 : 10;
  const shotsLabel = task.screenshot_count > 0 ? ` Shots:${task.screenshot_count}` : "";
  const barPrefix = renderProgressBar(task.progress_percent || 0, barWidth);
  const stepBudget = Math.max(8, innerWidth - barPrefix.length - shotsLabel.length - 1);

  return (
    <Box
      borderStyle="single"
      borderColor={stateColor(task)}
      paddingX={1}
      flexDirection="column"
      width={width}
      height={height}
      flexShrink={0}
    >
      <Box justifyContent="space-between" width={innerWidth}>
        <Text bold color={stateColor(task)} wrap="truncate-end">
          {truncate(headerLeft, Math.max(12, innerWidth - headerRight.length - 1))}
        </Text>
        <Text dimColor wrap="truncate-end">
          {headerRight}
        </Text>
      </Box>

      <Text bold wrap="truncate-end">
        {truncate(task.title, innerWidth)}
      </Text>

      {metaLines.map((line, i) => (
        <Text key={`meta-${i}`} dimColor wrap="truncate-end">
          {truncate(line, innerWidth)}
        </Text>
      ))}

      {commentLine && (
        <Text
          color={commentLine.unread ? "blueBright" : undefined}
          dimColor={!commentLine.unread}
          wrap="truncate-end"
        >
          {truncate(commentLine.text, innerWidth)}
        </Text>
      )}

      {showProgress && (
        <Box justifyContent="space-between" width={innerWidth}>
          <Text color={task.status === "awaiting_input" ? "yellow" : "cyan"} bold wrap="truncate-end">
            {barPrefix} {truncate(task.progress_step || "Working…", stepBudget)}
          </Text>
          {task.screenshot_count > 0 && (
            <Text dimColor wrap="truncate-end">
              Shots:{task.screenshot_count}
            </Text>
          )}
        </Box>
      )}

      {showLiveLine && task.live_activity && (
        <Text dimColor wrap="truncate-end">
          {truncate(`▸ ${stripAnsi(task.live_activity)} (${formatAge(task.last_activity_at)} ago)`, innerWidth)}
        </Text>
      )}

      <Text bold color="white" wrap="truncate-end">
        Summary
      </Text>
      {summaryLines.map((line, i) => (
        <Text key={`sum-${i}`} wrap="truncate-end">
          {line}
        </Text>
      ))}

      {alertLine && (
        <Text bold color={alertLine.color} wrap="truncate-end">
          {truncate(alertLine.text, innerWidth)}
        </Text>
      )}

      {decisionLine && (
        <Text color={parkedForDecision ? "yellow" : undefined} dimColor={!parkedForDecision} wrap="truncate-end">
          {truncate(decisionLine, innerWidth)}
        </Text>
      )}

      {liveRexMode ? (
        remaining >= 2 ? (
          <>
            <Text bold color="cyan" wrap="truncate-end">
              {truncate("Live Rex Output ([l] toggle · [v] full screen)", innerWidth)}
            </Text>
            {liveRexLoading && rexLines.length === 0 ? (
              <Text dimColor wrap="truncate-end">
                Capturing Rex pane…
              </Text>
            ) : rexLines.length > 0 ? (
              rexLines.map((line, i) => (
                <Text key={`rex-${i}`} dimColor wrap="truncate-end">
                  {line}
                </Text>
              ))
            ) : (
              <Text dimColor wrap="truncate-end">
                {truncate(`No active Rex output for ${task.id}.`, innerWidth)}
              </Text>
            )}
          </>
        ) : null
      ) : (
        <>
          {visibleFixes.length > 0 && (
            <>
              <Text bold color="green" wrap="truncate-end">
                {truncate(`Agent Fixes Applied (${fixes.length})`, innerWidth)}
              </Text>
              {visibleFixes.map((fix, i) => (
                <Text key={`fix-${i}`} color="green" wrap="truncate-end">
                  {truncate(`+ ${fix}`, innerWidth)}
                </Text>
              ))}
            </>
          )}

          {visibleChecks.length > 0 && (
            <>
              <Text bold wrap="truncate-end">
                {truncate(`Checks (${checks.filter((c) => c.passed).length}/${checks.length} passed)`, innerWidth)}
              </Text>
              {visibleChecks.map((check, i) => (
                <Text key={`chk-${i}`} color={check.passed ? "green" : "red"} wrap="truncate-end">
                  {truncate(
                    `${check.passed ? "✓" : "✗"} ${check.name}${check.screenshot ? ` [${check.screenshot}]` : ""}`,
                    innerWidth
                  )}
                </Text>
              ))}
            </>
          )}
        </>
      )}

      {task.report_path && (
        <Text color="cyan" wrap="truncate-end">
          {truncate(`Report [o]: ${task.report_path}`, innerWidth)}
        </Text>
      )}
    </Box>
  );
}
