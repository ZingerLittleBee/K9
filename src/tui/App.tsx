import React, { useEffect, useMemo, useRef, useState } from "react";
import { Box, Text, useApp, useInput, useStdout } from "ink";
import { existsSync } from "node:fs";
import { subscribeToServer, type ServerSubscription } from "../core/ipc";
import type { DraftRecord, ServerSnapshot, TaskRecord } from "../core/types";
import { Header } from "./components/Header";
import { Inspector, type InspectorTarget } from "./components/Inspector";
import { ApproveModal, EnqueueModal, HelpModal, ReaderModal } from "./components/Modals";
import { RuntimeTab } from "./components/RuntimeTab";
import {
  formatAge,
  kindShortLabel,
  parseFixes,
  readTaskRunResult,
  statusColor,
  statusGlyph,
  statusShortLabel,
  truncate,
} from "./format";

type TabKey = "prs" | "issues" | "inbox" | "runtime";
type FilterMode = "active" | "needs_decision" | "running" | "ready" | "archived";

type InboxRow =
  | { rowType: "draft"; key: string; draft: DraftRecord; task: TaskRecord | null }
  | { rowType: "decision"; key: string; task: TaskRecord };

type ModalState =
  | { type: "none" }
  | { type: "help" }
  | { type: "enqueue"; kind: "pr" | "issue"; value: string }
  | { type: "approve"; draft: DraftRecord }
  | { type: "reader"; title: string; lines: string[]; offset: number };

const FILTER_ORDER: FilterMode[] = ["active", "needs_decision", "running", "ready", "archived"];

function matchesFilter(task: TaskRecord, filter: FilterMode): boolean {
  switch (filter) {
    case "active":
      return task.status !== "archived";
    case "needs_decision":
      return task.status === "needs_decision" || task.status === "needs_review";
    case "running":
      return task.status === "running" || task.status === "awaiting_input" || task.status === "queued";
    case "ready":
      return (
        task.status === "ready_to_merge" ||
        task.status === "took_over_and_fixed" ||
        task.status === "reproduced"
      );
    case "archived":
      return task.status === "archived";
  }
}

function matchesSearch(haystack: string, query: string): boolean {
  if (!query.trim()) return true;
  return haystack.toLowerCase().includes(query.trim().toLowerCase());
}

function buildReaderLines(target: InspectorTarget, liveRexMode: boolean, liveRexOutput: string): {
  title: string;
  lines: string[];
} {
  if (!target) {
    return { title: "Details", lines: ["Nothing selected."] };
  }
  if (target.kind === "draft") {
    return {
      title: `Draft #${target.draft.id} (${target.draft.kind} on ${target.draft.target_type} #${target.draft.target_number})`,
      lines: target.draft.body.split("\n"),
    };
  }
  const { task } = target;
  if (liveRexMode && liveRexOutput.trim()) {
    return {
      title: `Live Rex Terminal · ${task.id}`,
      lines: liveRexOutput.split("\n"),
    };
  }
  const result = readTaskRunResult(task.id);
  const fixes = parseFixes(task.fixes_json);
  const lines: string[] = [
    `${task.id.toUpperCase()} · ${task.title}`,
    `Status: ${task.status} | Engine: ${task.engine || "-"} | Author: ${task.author}`,
    `URL: ${task.url}`,
    `Worktree: ${task.worktree_path || "-"}`,
    `Rex Session: ${task.rex_session_label || "-"} (${task.rex_session_id || "-"})`,
    `Simulator: ${task.simulator_udid || "-"}`,
    "",
    "--- Summary ---",
    task.summary || "(none)",
  ];
  if (fixes.length > 0) {
    lines.push("", "--- Agent Fixes Applied ---", ...fixes.map((f) => `+ ${f}`));
  }
  if (result?.checks && result.checks.length > 0) {
    lines.push(
      "",
      "--- Verification Checks ---",
      ...result.checks.map(
        (c) =>
          `${c.passed ? "[PASS]" : "[FAIL]"} ${c.name}${c.screenshot ? ` (${c.screenshot})` : ""}${c.notes ? ` - ${c.notes}` : ""}`
      )
    );
  }
  if (result?.details_markdown) {
    lines.push("", "--- Detailed Notes ---", ...result.details_markdown.split("\n"));
  }
  if (result?.draft_github_comment) {
    lines.push("", "--- Draft GitHub Comment ---", ...result.draft_github_comment.split("\n"));
  }
  return { title: `${task.id.toUpperCase()} Details`, lines };
}

export function App(props: { onServerExit?: (reason: string) => void }): React.ReactElement {
  const { exit } = useApp();
  const { stdout } = useStdout();
  const columns = stdout?.columns || 120;
  const rows = stdout?.rows || 32;

  const [snapshot, setSnapshot] = useState<ServerSnapshot | null>(null);
  const [tab, setTab] = useState<TabKey>("prs");
  const [filterMode, setFilterMode] = useState<FilterMode>("active");
  const [searchMode, setSearchMode] = useState(false);
  const [searchQuery, setSearchQuery] = useState("");
  const [selectedIndex, setSelectedIndex] = useState(0);
  const [notice, setNotice] = useState("Connected to K9 server");
  const [modal, setModal] = useState<ModalState>({ type: "none" });
  const [liveRexMode, setLiveRexMode] = useState(false);
  const [liveRexOutput, setLiveRexOutput] = useState("");
  const [liveRexLoading, setLiveRexLoading] = useState(false);

  const subRef = useRef<ServerSubscription | null>(null);

  useEffect(() => {
    const sub = subscribeToServer({
      onSnapshot: (snap) => setSnapshot(snap),
      onLog: (msg) => setNotice(msg),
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

  const taskById = useMemo(() => {
    const map = new Map<string, TaskRecord>();
    for (const t of snapshot?.tasks || []) {
      map.set(t.id, t);
    }
    return map;
  }, [snapshot]);

  const prTasks = useMemo(
    () =>
      (snapshot?.tasks || []).filter(
        (t) =>
          t.kind === "pr" &&
          matchesFilter(t, filterMode) &&
          matchesSearch(`${t.id} ${t.title} ${t.author} ${t.status} ${t.summary || ""}`, searchQuery)
      ),
    [snapshot, filterMode, searchQuery]
  );

  const issueTasks = useMemo(
    () =>
      (snapshot?.tasks || []).filter(
        (t) =>
          t.kind !== "pr" &&
          matchesFilter(t, filterMode) &&
          matchesSearch(`${t.id} ${t.title} ${t.author} ${t.status} ${t.summary || ""}`, searchQuery)
      ),
    [snapshot, filterMode, searchQuery]
  );

  const inboxRows = useMemo<InboxRow[]>(() => {
    const list: InboxRow[] = [];
    for (const t of snapshot?.tasks || []) {
      if (t.status === "needs_decision") {
        if (matchesSearch(`${t.id} ${t.title} ${t.summary || ""}`, searchQuery)) {
          list.push({ rowType: "decision", key: `dec-${t.id}`, task: t });
        }
      }
    }
    for (const d of snapshot?.drafts || []) {
      const task = taskById.get(d.task_id) || null;
      if (matchesSearch(`${d.task_id} ${d.body} ${task?.title || ""}`, searchQuery)) {
        list.push({ rowType: "draft", key: `draft-${d.id}`, draft: d, task });
      }
    }
    return list;
  }, [snapshot, taskById, searchQuery]);

  const listLength =
    tab === "prs" ? prTasks.length : tab === "issues" ? issueTasks.length : tab === "inbox" ? inboxRows.length : 0;

  const safeIndex = Math.min(selectedIndex, Math.max(0, listLength - 1));

  const inspectorTarget = useMemo<InspectorTarget>(() => {
    if (tab === "prs") {
      const task = prTasks[safeIndex];
      return task ? { kind: "task", task } : null;
    }
    if (tab === "issues") {
      const task = issueTasks[safeIndex];
      return task ? { kind: "task", task } : null;
    }
    if (tab === "inbox") {
      const row = inboxRows[safeIndex];
      if (!row) return null;
      if (row.rowType === "draft") {
        return { kind: "draft", draft: row.draft, task: row.task };
      }
      return { kind: "task", task: row.task };
    }
    return null;
  }, [tab, prTasks, issueTasks, inboxRows, safeIndex]);

  const selectedTask =
    inspectorTarget?.kind === "task"
      ? inspectorTarget.task
      : inspectorTarget?.kind === "draft"
        ? inspectorTarget.task || null
        : null;

  const refreshLiveRex = async (taskId: string) => {
    if (!subRef.current) return;
    setLiveRexLoading(true);
    try {
      const res = await subRef.current.send("capture_rex", { task_id: taskId });
      if (res.ok) {
        const output = String((res.data as { output?: string })?.output || "");
        setLiveRexOutput(output);
      }
    } catch {
      setLiveRexOutput("");
    } finally {
      setLiveRexLoading(false);
    }
  };

  useEffect(() => {
    if (!liveRexMode || !selectedTask) {
      return;
    }
    void refreshLiveRex(selectedTask.id);
    const timer = setInterval(() => {
      void refreshLiveRex(selectedTask.id);
    }, 3000);
    return () => clearInterval(timer);
  }, [liveRexMode, selectedTask?.id]);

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

  const readerPageSize = Math.max(10, rows - 10);

  useInput((input, key) => {
    if (modal.type === "help") {
      if (key.escape || input === "?" || input === "q") {
        setModal({ type: "none" });
      }
      return;
    }

    if (modal.type === "reader") {
      if (key.escape || input === "q" || input === "v") {
        setModal({ type: "none" });
        return;
      }
      const maxOffset = Math.max(0, modal.lines.length - readerPageSize);
      if (key.upArrow || input === "k") {
        setModal({ ...modal, offset: Math.max(0, modal.offset - 1) });
      } else if (key.downArrow || input === "j") {
        setModal({ ...modal, offset: Math.min(maxOffset, modal.offset + 1) });
      } else if (key.pageUp) {
        setModal({ ...modal, offset: Math.max(0, modal.offset - readerPageSize) });
      } else if (key.pageDown) {
        setModal({ ...modal, offset: Math.min(maxOffset, modal.offset + readerPageSize) });
      }
      return;
    }

    if (modal.type === "approve") {
      if (key.escape || input === "n" || input === "q") {
        setModal({ type: "none" });
        setNotice("Cancelled draft publish");
      } else if (input === "y") {
        const draft = modal.draft;
        setModal({ type: "none" });
        void fireAction("approve_draft", { id: draft.id }, `Published draft #${draft.id} to GitHub`);
      }
      return;
    }

    if (modal.type === "enqueue") {
      if (key.escape) {
        setModal({ type: "none" });
        return;
      }
      if (key.tab) {
        setModal({ ...modal, kind: modal.kind === "pr" ? "issue" : "pr" });
        return;
      }
      if (key.backspace || key.delete) {
        setModal({ ...modal, value: modal.value.slice(0, -1) });
        return;
      }
      if (key.return) {
        const num = Number(modal.value.trim());
        if (!Number.isInteger(num) || num <= 0) {
          setNotice("Enter a valid positive PR or Issue number");
          return;
        }
        const kind = modal.kind;
        setModal({ type: "none" });
        const action = kind === "pr" ? "enqueue_pr" : "enqueue_issue";
        setNotice(`Screening ${kind} #${num}...`);
        void fireAction(action, { number: num }, `Processed ${kind} #${num}`);
        return;
      }
      if (/^[0-9]$/.test(input)) {
        setModal({ ...modal, value: modal.value + input });
      }
      return;
    }

    if (searchMode) {
      if (key.escape) {
        setSearchMode(false);
        setSearchQuery("");
        return;
      }
      if (key.return) {
        setSearchMode(false);
        return;
      }
      if (key.backspace || key.delete) {
        setSearchQuery((q) => q.slice(0, -1));
        setSelectedIndex(0);
        return;
      }
      if (input && !key.ctrl && !key.meta) {
        setSearchQuery((q) => q + input);
        setSelectedIndex(0);
      }
      return;
    }

    if (input === "q" || (key.ctrl && input === "c")) {
      subRef.current?.close();
      exit();
      return;
    }

    if (input === "?") {
      setModal({ type: "help" });
      return;
    }

    if (input === "/") {
      setSearchMode(true);
      return;
    }

    if (key.escape && searchQuery) {
      setSearchQuery("");
      return;
    }

    if (key.tab) {
      const order: TabKey[] = ["prs", "issues", "inbox", "runtime"];
      setTab(order[(order.indexOf(tab) + 1) % order.length]);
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
    if (input === "4") {
      setTab("runtime");
      setSelectedIndex(0);
      return;
    }

    if (key.upArrow || input === "k") {
      setSelectedIndex((i) => Math.max(0, i - 1));
      return;
    }
    if (key.downArrow || input === "j") {
      setSelectedIndex((i) => Math.min(Math.max(0, listLength - 1), i + 1));
      return;
    }

    if (input === "f") {
      const next = FILTER_ORDER[(FILTER_ORDER.indexOf(filterMode) + 1) % FILTER_ORDER.length];
      setFilterMode(next);
      setSelectedIndex(0);
      setNotice(`Filter: ${next}`);
      return;
    }

    if (input === "n") {
      setModal({ type: "enqueue", kind: tab === "issues" ? "issue" : "pr", value: "" });
      return;
    }

    if (input === "v" || key.return) {
      if (inspectorTarget) {
        const reader = buildReaderLines(inspectorTarget, liveRexMode, liveRexOutput);
        setModal({ type: "reader", title: reader.title, lines: reader.lines, offset: 0 });
      }
      return;
    }

    if (input === "l") {
      setLiveRexMode((v) => !v);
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

    if (input === "o" && selectedTask) {
      if (selectedTask.report_path && existsSync(selectedTask.report_path)) {
        Bun.spawn(["open", selectedTask.report_path], { stdin: "ignore", stdout: "ignore", stderr: "ignore" });
        setNotice(`Opened ${selectedTask.report_path}`);
      } else {
        setNotice(`No HTML report yet for ${selectedTask.id}`);
      }
      return;
    }

    if (input === "b" && selectedTask?.url) {
      Bun.spawn(["open", selectedTask.url], { stdin: "ignore", stdout: "ignore", stderr: "ignore" });
      setNotice(`Opened ${selectedTask.url}`);
      return;
    }

    if (input === "y" && selectedTask && inspectorTarget?.kind === "task") {
      void fireAction(
        "dispatch_task",
        { task_id: selectedTask.id },
        `Approved ${selectedTask.id} -> Rex (${snapshot?.active_engine})`
      );
      return;
    }

    if (input === "r" && selectedTask && inspectorTarget?.kind === "task") {
      void fireAction(
        "rerun_task",
        { task_id: selectedTask.id },
        `Re-running ${selectedTask.id} with ${snapshot?.active_engine}`
      );
      return;
    }

    if (input === "K" && selectedTask && inspectorTarget?.kind === "task") {
      void fireAction("kill_task", { task_id: selectedTask.id }, `Stopped Rex session for ${selectedTask.id}`);
      return;
    }

    if (input === "x" && selectedTask && inspectorTarget?.kind === "task") {
      void fireAction("skip_task", { task_id: selectedTask.id }, `Archived ${selectedTask.id}`);
      return;
    }

    if (input === "a" && inspectorTarget?.kind === "draft") {
      setModal({ type: "approve", draft: inspectorTarget.draft });
      return;
    }

    if (input === "d" && inspectorTarget?.kind === "draft") {
      void fireAction("dismiss_draft", { id: inspectorTarget.draft.id }, `Dismissed draft #${inspectorTarget.draft.id}`);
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

  const wide = columns >= 108;
  const listHeight = Math.max(8, rows - 13);
  const leftWidth = wide ? Math.floor(columns * 0.48) : columns - 2;
  const rightWidth = wide ? columns - leftWidth - 3 : columns - 2;

  const scrollStart = Math.max(0, Math.min(safeIndex - Math.floor(listHeight / 2), Math.max(0, listLength - listHeight)));

  const activePRCount = snapshot.tasks.filter((t) => t.kind === "pr" && t.status !== "archived").length;
  const activeIssueCount = snapshot.tasks.filter((t) => t.kind !== "pr" && t.status !== "archived").length;

  return (
    <Box flexDirection="column" paddingX={1} height={rows - 1}>
      <Header snapshot={snapshot} columns={columns} />

      <Box marginTop={0} justifyContent="space-between" paddingX={1}>
        <Box gap={2}>
          <Text bold={tab === "prs"} color={tab === "prs" ? "blueBright" : "gray"} underline={tab === "prs"}>
            [1] PRs ({activePRCount})
          </Text>
          <Text bold={tab === "issues"} color={tab === "issues" ? "blueBright" : "gray"} underline={tab === "issues"}>
            [2] Issues ({activeIssueCount})
          </Text>
          <Text bold={tab === "inbox"} color={tab === "inbox" ? "magentaBright" : "gray"} underline={tab === "inbox"}>
            [3] Decisions & Inbox ({inboxRows.length})
          </Text>
          <Text bold={tab === "runtime"} color={tab === "runtime" ? "cyanBright" : "gray"} underline={tab === "runtime"}>
            [4] Runtime & Logs
          </Text>
        </Box>

        <Box gap={2}>
          {tab !== "runtime" && tab !== "inbox" && (
            <Text dimColor>
              Filter[f]: <Text color="cyan">{filterMode}</Text>
            </Text>
          )}
          {(searchMode || searchQuery) && (
            <Text color="yellow">
              /{searchQuery}
              {searchMode ? "█" : ""}
            </Text>
          )}
        </Box>
      </Box>

      {modal.type !== "none" ? (
        <Box flexGrow={1} justifyContent="center" alignItems="center">
          {modal.type === "help" && <HelpModal />}
          {modal.type === "enqueue" && (
            <EnqueueModal
              kind={modal.kind}
              value={modal.value}
              activeEngine={snapshot.active_engine}
            />
          )}
          {modal.type === "approve" && <ApproveModal draft={modal.draft} />}
          {modal.type === "reader" && (
            <ReaderModal
              title={modal.title}
              lines={modal.lines}
              offset={modal.offset}
              pageSize={readerPageSize}
            />
          )}
        </Box>
      ) : tab === "runtime" ? (
        <RuntimeTab snapshot={snapshot} columns={columns} />
      ) : (
        <Box flexDirection={wide ? "row" : "column"} gap={1} flexGrow={1}>
          <Box
            borderStyle="single"
            borderColor="gray"
            paddingX={1}
            flexDirection="column"
            width={wide ? leftWidth : "100%"}
          >
            <Box justifyContent="space-between">
              <Text bold dimColor>
                {tab === "prs"
                  ? "PR VERIFICATION QUEUE"
                  : tab === "issues"
                    ? "ISSUE TRIAGE & REPRO"
                    : "NEEDS DECISION & PENDING DRAFTS"}
              </Text>
              <Text dimColor>
                {listLength > 0 ? `${safeIndex + 1}/${listLength}` : "0/0"}
              </Text>
            </Box>

            {listLength === 0 ? (
              <Box paddingY={1} flexDirection="column">
                <Text dimColor>
                  {searchQuery
                    ? `No matches for "${searchQuery}". Press Esc to clear.`
                    : tab === "inbox"
                      ? "All clear! No pending decisions or GitHub drafts."
                      : `No ${filterMode} items. Press [n] to enqueue, [t] to sync, or [f] to change filter.`}
                </Text>
              </Box>
            ) : tab === "inbox" ? (
              inboxRows.slice(scrollStart, scrollStart + listHeight).map((row, idx) => {
                const absIdx = scrollStart + idx;
                const active = absIdx === safeIndex;
                const titleWidth = Math.max(16, leftWidth - 28);
                if (row.rowType === "decision") {
                  return (
                    <Box key={row.key} justifyContent="space-between">
                      <Text color={active ? "magentaBright" : "magenta"} bold={active}>
                        {active ? "▸ " : "  "}◆ {row.task.id.padEnd(9)} {truncate(row.task.title, titleWidth)}
                      </Text>
                      <Text dimColor>{formatAge(row.task.updated_at)}</Text>
                    </Box>
                  );
                }
                return (
                  <Box key={row.key} justifyContent="space-between">
                    <Text color={active ? "yellowBright" : "yellow"} bold={active}>
                      {active ? "▸ " : "  "}✉ #{row.draft.id} {row.draft.task_id}{" "}
                      {truncate(row.draft.body.replace(/\s+/g, " "), Math.max(12, titleWidth - 8))}
                    </Text>
                    <Text dimColor>{formatAge(row.draft.created_at)}</Text>
                  </Box>
                );
              })
            ) : (
              (tab === "prs" ? prTasks : issueTasks)
                .slice(scrollStart, scrollStart + listHeight)
                .map((task, idx) => {
                  const absIdx = scrollStart + idx;
                  const active = absIdx === safeIndex;
                  const titleWidth = Math.max(14, leftWidth - 36);
                  const fixes = parseFixes(task.fixes_json);
                  return (
                    <Box key={task.id} justifyContent="space-between">
                      <Box>
                        <Text color={active ? "blueBright" : undefined} bold={active}>
                          {active ? "▸ " : "  "}
                        </Text>
                        <Text color={statusColor(task.status)}>
                          {statusGlyph(task.status)}{" "}
                        </Text>
                        <Text color={active ? "blueBright" : undefined} bold={active}>
                          {task.id.padEnd(9)}
                        </Text>
                        {tab === "issues" && (
                          <Text dimColor>{kindShortLabel(task.kind).padEnd(5)}</Text>
                        )}
                        <Text color={active ? "white" : undefined} bold={active}>
                          {truncate(task.title, titleWidth).padEnd(titleWidth + 1)}
                        </Text>
                      </Box>
                      <Box gap={1}>
                        {fixes.length > 0 && <Text color="green">+{fixes.length}</Text>}
                        {task.status === "running" ? (
                          <Text color="cyan">{`${task.progress_percent || 0}%`}</Text>
                        ) : (
                          <Text color={statusColor(task.status)} bold={task.status === "awaiting_input"}>
                            {statusShortLabel(task.status)}
                          </Text>
                        )}
                        <Text dimColor>{formatAge(task.last_activity_at || task.started_at || task.updated_at)}</Text>
                      </Box>
                    </Box>
                  );
                })
            )}
          </Box>

          <Inspector
            target={inspectorTarget}
            width={rightWidth}
            height={listHeight}
            liveRexMode={liveRexMode}
            liveRexOutput={liveRexOutput}
            liveRexLoading={liveRexLoading}
          />
        </Box>
      )}

      <Box justifyContent="space-between" paddingX={1}>
        <Text color={snapshot.last_error ? "red" : "gray"}>
          {snapshot.last_error
            ? `Error: ${truncate(snapshot.last_error, Math.max(30, columns - 28))}`
            : truncate(notice, Math.max(30, columns - 28))}
        </Text>
        <Text dimColor>Archived: {snapshot.archived_count}</Text>
      </Box>

      <Box paddingX={1}>
        <Text dimColor>
          [n] New  [/] Search  [f] Filter  [Enter/v] Expand  [l] Live Rex  [y] Run  [r] Rerun  [K] Kill  [o/b] Report/GH  [a/d] Draft  [p/e] API/Eng  [t/g] Sync/GC  [?] Help  [q] Quit
        </Text>
      </Box>
    </Box>
  );
}
