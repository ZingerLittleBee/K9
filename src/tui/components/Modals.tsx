import React from "react";
import { Box, Text } from "ink";
import type { DraftRecord } from "../../core/types";

export function EnqueueModal(props: {
  kind: "pr" | "issue";
  value: string;
  activeEngine: string;
}): React.ReactElement {
  return (
    <Box borderStyle="double" borderColor="cyan" paddingX={2} paddingY={1} flexDirection="column">
      <Text bold color="cyan">
        Enqueue Task into K9
      </Text>
      <Box marginTop={1}>
        <Text>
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
      <Box marginTop={1}>
        <Text>
          Number: <Text bold color="white">{props.value || ""}</Text>
          <Text color="cyan">█</Text>
        </Text>
      </Box>
      <Box marginTop={1}>
        <Text dimColor>[Enter] Screen & Enqueue   [Tab] Toggle PR/Issue   [Esc] Cancel</Text>
      </Box>
    </Box>
  );
}

export function ApproveModal(props: { draft: DraftRecord }): React.ReactElement {
  const { draft } = props;
  return (
    <Box borderStyle="double" borderColor="yellow" paddingX={2} paddingY={1} flexDirection="column">
      <Text bold color="yellow">
        Confirm Publish to GitHub ({draft.kind.toUpperCase()} on {draft.target_type} #{draft.target_number})
      </Text>
      <Box marginTop={1} borderStyle="round" borderColor="gray" paddingX={1} flexDirection="column">
        <Text>{draft.body.slice(0, 1200)}</Text>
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

export function ReaderModal(props: {
  title: string;
  lines: string[];
  offset: number;
  pageSize: number;
}): React.ReactElement {
  const visible = props.lines.slice(props.offset, props.offset + props.pageSize);
  const total = props.lines.length;
  const endLine = Math.min(total, props.offset + props.pageSize);
  return (
    <Box borderStyle="double" borderColor="blueBright" paddingX={2} paddingY={1} flexDirection="column">
      <Box justifyContent="space-between">
        <Text bold color="blueBright">
          {props.title}
        </Text>
        <Text dimColor>
          Lines {props.offset + 1}-{endLine} / {total}
        </Text>
      </Box>
      <Box marginTop={1} flexDirection="column" minHeight={props.pageSize}>
        {visible.length === 0 ? (
          <Text dimColor>(empty)</Text>
        ) : (
          visible.map((line, i) => <Text key={i}>{line}</Text>)
        )}
      </Box>
      <Box marginTop={1}>
        <Text dimColor>[↑/↓ or j/k] Scroll   [PgUp/PgDn] Page   [Esc / q] Close</Text>
      </Box>
    </Box>
  );
}

export function HelpModal(): React.ReactElement {
  const rows: Array<[string, string]> = [
    ["1 / 2 / 3 / 4 / Tab", "Switch tabs: PRs, Issues, Decisions & Inbox, Runtime & Logs"],
    ["↑ / ↓ or j / k", "Move selection (auto-scrolls long lists)"],
    ["/", "Live search filter by ID, title, author, or status (Esc to clear)"],
    ["f", "Cycle status filter (active / needs_decision / running / ready / archived)"],
    ["n", "Open modal to enqueue a PR or Issue number directly"],
    ["v or Enter", "Open scrollable full-screen reader (details, checks, draft, or Rex output)"],
    ["l", "Toggle live Rex terminal preview inside Inspector"],
    ["y", "Approve needs_decision / skipped / failed task and dispatch to Rex"],
    ["r", "Re-run selected task in Rex with current active engine"],
    ["K (Shift+k)", "Stop running Rex session and release simulator lock"],
    ["x", "Skip and archive selected task"],
    ["a / d", "Approve (with confirmation modal) or dismiss pending GitHub draft"],
    ["o / b", "Open HTML verification report [o] or GitHub URL [b] in browser"],
    ["p / e", "Cycle active API provider [p] or active Rex execution engine [e]"],
    ["Space / t / g", "Pause/resume polling [Space], Sync now [t], Run GC [g]"],
    ["? / q", "Toggle help [?], Quit TUI [q] (k9 server keeps running in background)"],
  ];

  return (
    <Box borderStyle="double" borderColor="blueBright" paddingX={2} paddingY={1} flexDirection="column">
      <Text bold color="blueBright">
        K9 Keyboard Shortcuts
      </Text>
      <Box marginTop={1} flexDirection="column">
        {rows.map(([k, desc]) => (
          <Box key={k}>
            <Box width={22}>
              <Text bold color="cyan">
                {k}
              </Text>
            </Box>
            <Text>{desc}</Text>
          </Box>
        ))}
      </Box>
      <Box marginTop={1}>
        <Text dimColor>Press [Esc] or [?] to close</Text>
      </Box>
    </Box>
  );
}
