import React, { useEffect, useMemo, useRef, useState } from "react";
import { Box, Text, useApp, useInput } from "ink";
import { existsSync } from "node:fs";
import { subscribeToServer, type ServerSubscription } from "../core/ipc";
import type { DraftRecord, ServerSnapshot, TaskRecord } from "../core/types";

type TabKey = "prs" | "issues" | "inbox";

function statusColor(status: string): string {
  switch (status) {
    case "ready_to_merge":
    case "took_over_and_fixed":
    case "reproduced":
      return "green";
    case "running":
    case "queued":
    case "triaging":
      return "cyan";
    case "needs_decision":
      return "magenta";
    case "skipped":
      return "gray";
    case "needs_device":
    case "needs_info":
    case "needs_review":
      return "yellow";
    case "close_recommended":
    case "security_blocked":
    case "stalled":
    case "failed":
      return "red";
    default:
      return "white";
  }
}

function formatAge(iso: string | null): string {
  if (!iso) return "-";
  const diffSec = Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 1000));
  if (diffSec < 60) return `${diffSec}s`;
  const mins = Math.floor(diffSec / 60);
  if (mins < 60) return `${mins}m${diffSec % 60}s`;
  const hrs = Math.floor(mins / 60);
  return `${hrs}h${mins % 60}m`;
}

function truncate(text: string, maxLen: number): string {
  if (text.length <= maxLen) return text;
  return `${text.slice(0, Math.max(1, maxLen - 1))}…`;
}

function parseFixes(json: string | null): string[] {
  if (!json) return [];
  try {
    const parsed = JSON.parse(json) as unknown;
    return Array.isArray(parsed) ? parsed.map(String) : [];
  } catch {
    return [];
  }
}

export function App(props: { onServerExit?: (reason: string) => void }): React.ReactElement {
  const { exit } = useApp();
  const [snapshot, setSnapshot] = useState<ServerSnapshot | null>(null);
  const [tab, setTab] = useState<TabKey>("prs");
  const [selectedIndex, setSelectedIndex] = useState(0);
  const [notice, setNotice] = useState<string>("Connected to K9 server");
  const subRef = useRef<ServerSubscription | null>(null);

  useEffect(() => {
    const sub = subscribeToServer({
      onSnapshot: (snap) => {
        setSnapshot(snap);
      },
      onLog: (msg) => {
        setNotice(msg);
      },
      onShutdown: (reason) => {
        props.onServerExit?.(reason);
        exit();
      },
    });
    subRef.current = sub;
    return () => {
      sub.close();
      subRef.current = null;
    };
  }, [exit, props]);

  const prTasks = useMemo(
    () => (snapshot?.tasks || []).filter((t) => t.kind === "pr"),
    [snapshot]
  );
  const issueTasks = useMemo(
    () => (snapshot?.tasks || []).filter((t) => t.kind !== "pr"),
    [snapshot]
  );
  const pendingDrafts = useMemo(() => snapshot?.drafts || [], [snapshot]);

  const currentItems: Array<TaskRecord | DraftRecord> =
    tab === "prs" ? prTasks : tab === "issues" ? issueTasks : pendingDrafts;

  const safeIndex = Math.min(selectedIndex, Math.max(0, currentItems.length - 1));
  const selectedItem = currentItems[safeIndex] || null;

  const fireAction = async (
    action: Parameters<ServerSubscription["send"]>[0],
    payload?: Record<string, unknown>,
    successMsg?: string
  ) => {
    if (!subRef.current) return;
    try {
      const res = await subRef.current.send(action, payload);
      if (res.ok) {
        if (successMsg) setNotice(successMsg);
      } else {
        setNotice(`Error: ${res.error || "action failed"}`);
      }
    } catch (err) {
      setNotice(`Error: ${err instanceof Error ? err.message : String(err)}`);
    }
  };

  useInput((input, key) => {
    if (input === "q" || (key.ctrl && input === "c")) {
      subRef.current?.close();
      exit();
      return;
    }

    if (key.tab) {
      const order: TabKey[] = ["prs", "issues", "inbox"];
      const next = order[(order.indexOf(tab) + 1) % order.length];
      setTab(next);
      setSelectedIndex(0);
      return;
    }

    if (input === "1") {
      setTab("prs");
      setSelectedIndex(0);
      return;
    }
    if (input === "2") {
      setTab("issues");
      setSelectedIndex(0);
      return;
    }
    if (input === "3") {
      setTab("inbox");
      setSelectedIndex(0);
      return;
    }

    if (key.upArrow || input === "k") {
      setSelectedIndex((i) => Math.max(0, i - 1));
      return;
    }
    if (key.downArrow || input === "j") {
      setSelectedIndex((i) => Math.min(Math.max(0, currentItems.length - 1), i + 1));
      return;
    }

    if (input === "t") {
      void fireAction("tick", undefined, "Sync triggered");
      return;
    }
    if (input === "g") {
      void fireAction("gc", undefined, "GC completed");
      return;
    }
    if (input === "p") {
      void fireAction("cycle_provider", undefined, "Switched active API provider");
      return;
    }
    if (input === "e") {
      void fireAction("cycle_engine", undefined, "Switched active Rex engine");
      return;
    }
    if (input === " ") {
      if (snapshot?.paused) {
        void fireAction("resume", undefined, "Resumed polling");
      } else {
        void fireAction("pause", undefined, "Paused polling");
      }
      return;
    }

    if (input === "o" && selectedItem && "report_path" in selectedItem) {
      if (selectedItem.report_path && existsSync(selectedItem.report_path)) {
        Bun.spawn(["open", selectedItem.report_path], { stdin: "ignore", stdout: "ignore", stderr: "ignore" });
        setNotice(`Opened ${selectedItem.report_path}`);
      } else {
        setNotice(`No HTML report yet for ${selectedItem.id}`);
      }
      return;
    }

    if (input === "a" && tab === "inbox" && selectedItem && "body" in selectedItem) {
      void fireAction("approve_draft", { id: selectedItem.id }, `Approved draft #${selectedItem.id}`);
      return;
    }

    if (input === "d" && tab === "inbox" && selectedItem && "body" in selectedItem) {
      void fireAction("dismiss_draft", { id: selectedItem.id }, `Dismissed draft #${selectedItem.id}`);
      return;
    }

    if (input === "y" && tab !== "inbox" && selectedItem && "status" in selectedItem) {
      void fireAction(
        "dispatch_task",
        { task_id: selectedItem.id },
        `Approved ${selectedItem.id} for Rex execution`
      );
      return;
    }

    if (input === "x" && tab !== "inbox" && selectedItem && "status" in selectedItem) {
      void fireAction("skip_task", { task_id: selectedItem.id }, `Skipped ${selectedItem.id}`);
      return;
    }
  });

  if (!snapshot) {
    return (
      <Box padding={1}>
        <Text color="cyan">Connecting to K9 server...</Text>
      </Box>
    );
  }

  const runningCount = snapshot.tasks.filter((t) => t.status === "running").length;
  const simSummary =
    snapshot.simulators.length > 0
      ? snapshot.simulators
          .map((s) => `[${truncate(s.name, 16)}: ${s.task_id || "idle"}]`)
          .join(" ")
      : "[no simulators found]";

  return (
    <Box flexDirection="column" paddingX={1}>
      <Box borderStyle="round" borderColor="blue" paddingX={1} flexDirection="column">
        <Box justifyContent="space-between">
          <Text bold color="blueBright">
            K9 · {snapshot.repo}
          </Text>
          <Text>
            API: <Text color="cyan">{snapshot.active_provider}</Text> | Engine:{" "}
            <Text color="green">{snapshot.active_engine}</Text> | Run:{" "}
            <Text color="yellow">
              {runningCount}/{snapshot.max_concurrency}
            </Text>{" "}
            | Poll:{" "}
            <Text color={snapshot.paused ? "yellow" : "green"}>
              {snapshot.paused ? "PAUSED" : `${snapshot.poll_interval_seconds}s`}
            </Text>
          </Text>
        </Box>
        <Box justifyContent="space-between">
          <Text dimColor>Simulators: {simSummary}</Text>
          <Text dimColor>
            Last sync: {formatAge(snapshot.last_tick_at)} | Server PID: {snapshot.pid}
          </Text>
        </Box>
      </Box>

      <Box marginTop={1} gap={2}>
        <Text bold={tab === "prs"} color={tab === "prs" ? "blueBright" : "gray"} underline={tab === "prs"}>
          [1] PR Queue ({prTasks.length})
        </Text>
        <Text
          bold={tab === "issues"}
          color={tab === "issues" ? "blueBright" : "gray"}
          underline={tab === "issues"}
        >
          [2] Issue Queue ({issueTasks.length})
        </Text>
        <Text bold={tab === "inbox"} color={tab === "inbox" ? "blueBright" : "gray"} underline={tab === "inbox"}>
          [3] Inbox / Drafts ({pendingDrafts.length})
        </Text>
      </Box>

      <Box borderStyle="single" borderColor="gray" paddingX={1} flexDirection="column" minHeight={9}>
        {currentItems.length === 0 ? (
          <Box paddingY={1} flexDirection="column">
            <Text dimColor>
              {tab === "prs"
                ? "No PR tasks tracked yet. Press [t] to sync GitHub or run: k9 pr <number>"
                : tab === "issues"
                  ? "No Issue tasks tracked yet. Press [t] to sync GitHub or run: k9 issue <number>"
                  : "Inbox is empty. Pending GitHub comment and close drafts appear here."}
            </Text>
          </Box>
        ) : tab === "inbox" ? (
          pendingDrafts.slice(0, 10).map((draft, idx) => {
            const active = idx === safeIndex;
            return (
              <Box key={draft.id} justifyContent="space-between">
                <Text color={active ? "blueBright" : undefined} bold={active}>
                  {active ? "▸ " : "  "}#{draft.id} [{draft.kind}] {draft.task_id}{" "}
                  {truncate(draft.body.replace(/\s+/g, " "), 52)}
                </Text>
                <Text dimColor>{formatAge(draft.created_at)}</Text>
              </Box>
            );
          })
        ) : (
          (currentItems as TaskRecord[]).slice(0, 10).map((task, idx) => {
            const active = idx === safeIndex;
            return (
              <Box key={task.id} justifyContent="space-between">
                <Box>
                  <Text color={active ? "blueBright" : undefined} bold={active}>
                    {active ? "▸ " : "  "}
                    {task.id.padEnd(10)} {truncate(task.title, 44).padEnd(46)}
                  </Text>
                  <Text dimColor>{(task.engine || "-").padEnd(8)}</Text>
                  <Text color={statusColor(task.status)}>{task.status.padEnd(20)}</Text>
                </Box>
                <Text dimColor>{formatAge(task.started_at || task.updated_at)}</Text>
              </Box>
            );
          })
        )}
      </Box>

      <Box borderStyle="single" borderColor="gray" paddingX={1} flexDirection="column" minHeight={5}>
        {selectedItem ? (
          "body" in selectedItem ? (
            <Box flexDirection="column">
              <Text bold>
                Draft #{selectedItem.id} ({selectedItem.kind} on {selectedItem.target_type} #
                {selectedItem.target_number})
              </Text>
              <Text>{truncate(selectedItem.body, 320)}</Text>
            </Box>
          ) : (
            <Box flexDirection="column">
              <Text bold>
                {selectedItem.id} · {selectedItem.title} ({selectedItem.author})
              </Text>
              <Text dimColor>
                Rex: {selectedItem.rex_session_label || "-"} | Sim: {selectedItem.simulator_udid || "-"} |
                Worktree: {selectedItem.worktree_path || "-"}
              </Text>
              <Text>Summary: {selectedItem.summary || "-"}</Text>
              {parseFixes(selectedItem.fixes_json).length > 0 && (
                <Text color="green">
                  Agent fixes: {parseFixes(selectedItem.fixes_json).join(" ; ")}
                </Text>
              )}
              {selectedItem.report_path && <Text color="cyan">Report: {selectedItem.report_path}</Text>}
            </Box>
          )
        ) : (
          <Text dimColor>Select an item to inspect details.</Text>
        )}
      </Box>

      <Box justifyContent="space-between" paddingX={1}>
        <Text color={snapshot.last_error ? "red" : "gray"}>
          {snapshot.last_error ? `Last error: ${truncate(snapshot.last_error, 88)}` : truncate(notice, 88)}
        </Text>
      </Box>

      <Box paddingX={1}>
        <Text dimColor>
          [↑/↓] Move [Tab/1-3] View [y] Approve→Rex [x] Skip [o] Report [a/d] Draft [p] API [e] Engine
          [Space] Pause [t] Sync [g] GC [q] Quit
        </Text>
      </Box>
    </Box>
  );
}
