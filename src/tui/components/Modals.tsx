import React from "react";
import { Box, Text } from "ink";
import type { DraftRecord, RepoSummary } from "../../core/types";
import { stripAnsi, truncate } from "../format";

export function EnqueueModal(props: {
  kind: "pr" | "issue";
  value: string;
  activeEngine: string;
  maxWidth: number;
  repos: RepoSummary[];
  repoIndex: number;
}): React.ReactElement {
  const modalWidth = Math.min(props.maxWidth, 72);
  return (
    <Box
      borderStyle="double"
      borderColor="cyan"
      paddingX={2}
      paddingY={1}
      flexDirection="column"
      width={modalWidth}
    >
      <Text bold color="cyan" wrap="truncate-end">
        Enqueue Task into K9
      </Text>
      <Box marginTop={1}>
        <Text wrap="truncate-end">
          Type:{" "}
          <Text bold color={props.kind === "pr" ? "blueBright" : "gray"}>
            [PR]
          </Text>{" "}
          <Text bold color={props.kind === "issue" ? "blueBright" : "gray"}>
            [Issue]
          </Text>{" "}
          <Text dimColor>(Tab to switch · Engine: {props.activeEngine})</Text>
        </Text>
      </Box>
      {props.repos.length > 1 && props.repos[props.repoIndex] && (
        <Box marginTop={1}>
          <Text wrap="truncate-end">
            Repo: <Text bold color="blueBright">{props.repos[props.repoIndex].key}</Text>{" "}
            <Text dimColor>
              {props.repos[props.repoIndex].repo} ({props.repoIndex + 1}/{props.repos.length})
            </Text>
          </Text>
        </Box>
      )}
      <Box marginTop={1}>
        <Text wrap="truncate-end">
          Number: <Text bold color="white">{props.value || ""}</Text>
          <Text color="cyan">█</Text>
        </Text>
      </Box>
      <Box marginTop={1}>
        <Text dimColor wrap="truncate-end">
          {props.repos.length > 1
            ? "[Enter] Screen & Enqueue  [Tab] Toggle PR/Issue  [←/→] Repository  [Esc] Cancel"
            : "[Enter] Screen & Enqueue  [Tab] Toggle PR/Issue  [Esc] Cancel"}
        </Text>
      </Box>
    </Box>
  );
}

export function ApproveModal(props: {
  draft: DraftRecord;
  maxWidth: number;
  maxHeight: number;
  repoLabel?: string;
}): React.ReactElement {
  const { draft, maxWidth, maxHeight } = props;
  const modalWidth = Math.min(maxWidth, 88);
  const innerWidth = Math.max(24, modalWidth - 8);
  const maxBodyLines = Math.max(3, maxHeight - 9);
  const bodyLines = stripAnsi(draft.body)
    .split("\n")
    .slice(0, maxBodyLines)
    .map((l) => truncate(l, innerWidth));

  return (
    <Box
      borderStyle="double"
      borderColor="yellow"
      paddingX={2}
      paddingY={1}
      flexDirection="column"
      width={modalWidth}
    >
      <Text bold color="yellow" wrap="truncate-end">
        {truncate(
          `Confirm Publish to GitHub (${draft.kind.toUpperCase()} on ${props.repoLabel ? `${props.repoLabel} ` : ""}${draft.target_type} #${draft.target_number})`,
          modalWidth - 6
        )}
      </Text>
      <Box marginTop={1} borderStyle="round" borderColor="gray" paddingX={1} flexDirection="column">
        {bodyLines.map((line, i) => (
          <Text key={i} wrap="truncate-end">
            {line || " "}
          </Text>
        ))}
      </Box>
      <Box marginTop={1}>
        <Text bold color="green">
          [y] Publish to GitHub now
        </Text>
        <Text>   </Text>
        <Text dimColor>[Esc / n] Cancel</Text>
      </Box>
    </Box>
  );
}

export type ReaderLine = string | { text: string; color?: string; dim?: boolean; bold?: boolean };

export function readerInnerWidth(maxWidth: number): number {
  return Math.max(30, Math.max(40, maxWidth) - 6);
}

export function ReaderModal(props: {
  title: string;
  lines: ReaderLine[];
  offset: number;
  pageSize: number;
  maxWidth: number;
}): React.ReactElement {
  const modalWidth = Math.max(40, props.maxWidth);
  const innerWidth = readerInnerWidth(props.maxWidth);
  const visible = props.lines.slice(props.offset, props.offset + props.pageSize);
  const total = props.lines.length;
  const endLine = Math.min(total, props.offset + props.pageSize);
  const countLabel = `Lines ${total === 0 ? 0 : props.offset + 1}-${endLine} / ${total}`;

  return (
    <Box
      borderStyle="double"
      borderColor="blueBright"
      paddingX={2}
      paddingY={0}
      flexDirection="column"
      width={modalWidth}
    >
      <Box justifyContent="space-between" width={innerWidth}>
        <Text bold color="blueBright" wrap="truncate-end">
          {truncate(props.title, Math.max(14, innerWidth - countLabel.length - 1))}
        </Text>
        <Text dimColor wrap="truncate-end">
          {countLabel}
        </Text>
      </Box>
      <Box marginTop={1} flexDirection="column" height={props.pageSize}>
        {visible.length === 0 ? (
          <Text dimColor>(empty)</Text>
        ) : (
          visible.map((line, i) => {
            const item = typeof line === "string" ? { text: line } : line;
            return (
              <Text key={i} color={item.color} dimColor={item.dim} bold={item.bold} wrap="truncate-end">
                {truncate(stripAnsi(item.text), innerWidth) || " "}
              </Text>
            );
          })
        )}
      </Box>
      <Box marginTop={1}>
        <Text dimColor wrap="truncate-end">
          [↑/↓ or j/k] Scroll   [PgUp/PgDn] Page   [Esc / q] Close
        </Text>
      </Box>
    </Box>
  );
}

export function HelpModal(props: { maxWidth: number; maxHeight: number }): React.ReactElement {
  const modalWidth = Math.min(props.maxWidth, 94);
  const descWidth = Math.max(24, modalWidth - 28);
  const rows: Array<[string, string]> = [
    ["1 / 2 / 3 / 4 / Tab", "Switch tabs: PRs, Issues, Decisions & Inbox, Runtime & Logs"],
    ["↑ / ↓ or j / k", "Move selection (auto-scrolls long lists)"],
    ["/", "Live search filter by ID, title, author, or status (Esc to clear)"],
    ["f", "Filter: active, comments, needs_decision, running, ready, archived"],
    ["n", "Open modal to enqueue a PR or Issue number (←/→ picks the repository when several exist)"],
    ["v or Enter", "Open full-screen reader (details, comments, draft, or Rex output)"],
    ["l", "Toggle live Rex terminal preview inside Inspector"],
    ["y", "Approve needs_decision / on_hold / failed task and dispatch to Rex"],
    ["y (parked PR)", "Approve after the run: a parked PR continues without a new run"],
    ["r", "Re-run selected task in Rex with current active engine"],
    ["K (Shift+k)", "Stop running Rex session and release simulator lock"],
    ["x", "Skip and archive selected task"],
    ["a / d", "Approve (with confirmation modal) or dismiss pending GitHub draft"],
    ["o / b", "Open HTML verification report [o] or GitHub URL [b] in browser"],
    ["p / e", "Cycle active API provider [p] or active Rex execution engine [e]"],
    ["Space / t / g", "Pause/resume polling [Space], Sync now [t], Run GC [g]"],
    ["? / q", "Toggle help [?], Quit TUI [q] (k9 server keeps running in background)"],
  ];
  const visibleRows = rows.slice(0, Math.max(6, props.maxHeight - 5));

  return (
    <Box
      borderStyle="double"
      borderColor="blueBright"
      paddingX={2}
      paddingY={0}
      flexDirection="column"
      width={modalWidth}
    >
      <Text bold color="blueBright" wrap="truncate-end">
        K9 Keyboard Shortcuts
      </Text>
      <Box marginTop={1} flexDirection="column">
        {visibleRows.map(([k, desc]) => (
          <Box key={k}>
            <Box width={22} flexShrink={0}>
              <Text bold color="cyan" wrap="truncate-end">
                {k}
              </Text>
            </Box>
            <Text wrap="truncate-end">{truncate(desc, descWidth)}</Text>
          </Box>
        ))}
      </Box>
      <Box marginTop={1}>
        <Text dimColor wrap="truncate-end">
          Press [Esc] or [?] to close
        </Text>
      </Box>
    </Box>
  );
}
