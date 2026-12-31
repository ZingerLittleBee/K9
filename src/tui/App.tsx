import React, { useEffect, useMemo, useRef, useState } from "react";
import { Box, Text, useApp, useInput, useStdout } from "ink";
import { existsSync } from "node:fs";
import wrapAnsi from "wrap-ansi";
import { subscribeToServer, type ServerSubscription } from "../core/ipc";
import { isParkedAfterRun } from "../core/requirements";
import { TASK_OWNER_LABELS, TASK_STATES, taskState, taskStateLabel } from "../core/task-state";
import type {
  CommentActivityEntry,
  DraftRecord,
  ServerSnapshot,
  TaskCommentsResponse,
  TaskRecord,
} from "../core/types";
import { Header } from "./components/Header";
import { Inspector, type InspectorTarget } from "./components/Inspector";
import {
  ApproveModal,
  EnqueueModal,
  HelpModal,
  ReaderModal,
  readerInnerWidth,
  type ReaderLine,
} from "./components/Modals";
import { RuntimeTab } from "./components/RuntimeTab";
import {
  formatAge,
  kindShortLabel,
  parseFixes,
  readTaskRunResult,
  snapshotRepos,
  stateColor,
  stateGlyph,
  stateShortLabel,
  taskBaseId,
  taskRepoEngine,
  truncate,
  unreadCommentMarker,
  visibleDecisionAfterRun,
} from "./format";

type TabKey = "prs" | "issues" | "inbox" | "runtime";
type FilterMode = "active" | "you" | "k9" | "others" | "comments" | "archived";

type InboxRow =
  | { rowType: "draft"; key: string; draft: DraftRecord; task: TaskRecord | null }
  | { rowType: "task"; key: string; task: TaskRecord };

type ModalState =
  | { type: "none" }
  | { type: "help" }
  | { type: "enqueue"; kind: "pr" | "issue"; value: string; repoIndex: number }
  | { type: "approve"; draft: DraftRecord }
  | { type: "reader"; title: string; lines: string[]; offset: number; commentsTaskId: string | null; commentsAt: number };

type ReaderComments =
  | { taskId: string; status: "loading" }
  | { taskId: string; status: "ready"; data: TaskCommentsResponse }
  | { taskId: string; status: "error"; error: string };

const FILTER_ORDER: FilterMode[] = ["active", "you", "k9", "others", "comments", "archived"];

const FILTER_LABELS: Record<FilterMode, string> = {
  active: "Active",
  you: TASK_OWNER_LABELS.you,
  k9: TASK_OWNER_LABELS.k9,
  others: TASK_OWNER_LABELS.others,
  comments: "Comments",
  archived: "Archived",
};

function matchesFilter(task: TaskRecord, filter: FilterMode): boolean {
  switch (filter) {
    case "active":
      return task.status !== "archived" && task.status !== "on_hold";
    case "comments":
      return task.status !== "archived" && Boolean(task.latest_comment_at);
    case "you":
    case "k9":
    case "others":
      return taskState(task).state_owner === filter;
    case "archived":
      return task.status === "archived";
  }
}

function matchesSearch(haystack: string, query: string): boolean {
  if (!query.trim()) return true;
  return haystack.toLowerCase().includes(query.trim().toLowerCase());
}

function latestCommentTime(task: TaskRecord): number {
  return task.latest_comment_at ? Date.parse(task.latest_comment_at) || 0 : 0;
}

function tasksWaitingForYou(tasks: TaskRecord[]): TaskRecord[] {
  return tasks
    .map((task) => ({ task, info: taskState(task) }))
    .filter(({ info }) => info.state_owner === "you")
    .sort((a, b) => TASK_STATES.indexOf(a.info.state) - TASK_STATES.indexOf(b.info.state))
    .map(({ task }) => task);
}

function sortForFilter(tasks: TaskRecord[], filter: FilterMode): TaskRecord[] {
  return filter === "comments" ? tasks.sort((a, b) => latestCommentTime(b) - latestCommentTime(a)) : tasks;
}

function commentKindLabel(entry: CommentActivityEntry): string {
  if (entry.kind === "review_comment") return "review comment";
  if (entry.kind === "review") {
    if (entry.state === "APPROVED") return "approved";
    if (entry.state === "CHANGES_REQUESTED") return "requested changes";
    return "reviewed";
  }
  return "commented";
}

function wrapCommentBody(body: string, width: number): string[] {
  const lines: string[] = [];
  for (const raw of body.split("\n")) {
    if (!raw.trim()) {
      if (lines.length > 0 && lines[lines.length - 1] !== "") lines.push("");
      continue;
    }
    lines.push(...wrapAnsi(raw, Math.max(8, width), { hard: true, trim: true }).split("\n"));
  }
  while (lines.length > 0 && lines[lines.length - 1] === "") lines.pop();
  return lines;
}

function buildCommentLines(comments: ReaderComments | null, width: number): ReaderLine[] {
  const lines: ReaderLine[] = ["", "--- Comments (newest first) ---"];
  if (!comments || comments.status === "loading") {
    lines.push({ text: "Loading comments…", dim: true });
    return lines;
  }
  if (comments.status === "error") {
    lines.push({ text: `Could not load comments: ${comments.error}`, color: "red" });
    return lines;
  }
  if (comments.data.comments.length === 0) {
    lines.push({ text: "(none)", dim: true });
    return lines;
  }
  comments.data.comments.forEach((entry, index) => {
    if (index > 0) lines.push("");
    const header = [
      `@${entry.author}`,
      commentKindLabel(entry),
      entry.path,
      entry.source,
      `${formatAge(entry.created_at)} ago`,
      entry.mine ? "you" : null,
      entry.k9_state ? `K9 ${entry.k9_state}` : null,
      entry.unread ? "NEW" : null,
    ]
      .filter(Boolean)
      .join(" · ");
    lines.push({ text: header, bold: true, color: entry.unread ? "blueBright" : undefined });
    lines.push(...wrapCommentBody(entry.body, width - 2).map((line) => (line ? `  ${line}` : "")));
    if (entry.url) lines.push({ text: `  ${entry.url}`, dim: true });
  });
  return lines;
}

function buildReaderLines(target: InspectorTarget, liveRexMode: boolean, liveRexOutput: string): {
  title: string;
  lines: string[];
  commentsTaskId: string | null;
  commentsAt: number;
} {
  if (!target) {
    return { title: "Details", lines: ["Nothing selected."], commentsTaskId: null, commentsAt: 0 };
  }
  if (target.kind === "draft") {
    return {
      title: `Draft #${target.draft.id} (${target.draft.kind} on ${target.draft.target_type} #${target.draft.target_number})`,
      lines: target.draft.body.split("\n"),
      commentsTaskId: null,
      commentsAt: 0,
    };
  }
  const { task } = target;
  if (liveRexMode && liveRexOutput.trim()) {
    return {
      title: `Live Rex Terminal · ${task.id}`,
      lines: liveRexOutput.split("\n"),
      commentsTaskId: null,
      commentsAt: 0,
    };
  }
  const result = readTaskRunResult(task.id);
  const fixes = parseFixes(task.fixes_json);
  const header = [
    `${task.id.toUpperCase()} · ${task.title}`,
    `State: ${taskStateLabel(task)} | Engine: ${task.engine || "-"} | Author: ${task.author}`,
    `URL: ${task.url}`,
    `Repository: ${task.repo_key || "-"}`,
    `Worktree: ${task.worktree_path || "-"}`,
    `Rex Session: ${task.rex_session_label || "-"} (${task.rex_session_id || "-"})`,
    `Simulator: ${task.simulator_udid || "-"}`,
  ];
  const lines: string[] = [...header, "", "--- Summary ---", task.summary || "(none)"];
  const decisionReasons = visibleDecisionAfterRun(task);
  if (decisionReasons.length > 0) {
    lines.push("", "--- Decide After the Run ---", ...decisionReasons);
  }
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
  return {
    title: `${task.id.toUpperCase()} Details`,
    lines,
    commentsTaskId: task.latest_comment_at ? task.id : null,
    commentsAt: header.length,
  };
}

export function App(props: { onServerExit?: (reason: string) => void }): React.ReactElement {
  const { exit } = useApp();
  const { stdout } = useStdout();
  const [termSize, setTermSize] = useState({
    columns: stdout?.columns || 120,
    rows: stdout?.rows || 32,
  });
  const columns = termSize.columns;
  const rows = termSize.rows;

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
  const [readerComments, setReaderComments] = useState<ReaderComments | null>(null);

  const subRef = useRef<ServerSubscription | null>(null);
  const onServerExitRef = useRef(props.onServerExit);
  onServerExitRef.current = props.onServerExit;

  useEffect(() => {
    if (!stdout) return;
    const onResize = () => {
      setTermSize({
        columns: stdout.columns || 120,
        rows: stdout.rows || 32,
      });
    };
    stdout.on("resize", onResize);
    return () => {
      stdout.off("resize", onResize);
    };
  }, [stdout]);

  useEffect(() => {
    const sub = subscribeToServer({
      onSnapshot: (snap) => setSnapshot(snap),
      onLog: (msg) => setNotice(msg),
      onShutdown: (reason) => {
        onServerExitRef.current?.(reason);
        exit();
      },
    });
    subRef.current = sub;
    return () => {
      sub.close();
      subRef.current = null;
    };
  }, [exit]);

  const taskById = useMemo(() => {
    const map = new Map<string, TaskRecord>();
    for (const t of snapshot?.tasks || []) {
      map.set(t.id, t);
    }
    return map;
  }, [snapshot]);

  const repos = useMemo(() => (snapshot ? snapshotRepos(snapshot) : []), [snapshot]);
  const multiRepo = repos.length > 1;
  const repoTagWidth = multiRepo ? Math.min(12, Math.max(...repos.map((repo) => repo.key.length))) : 0;

  const prTasks = useMemo(
    () =>
      sortForFilter(
        (snapshot?.tasks || []).filter(
          (t) =>
            t.kind === "pr" &&
            matchesFilter(t, filterMode) &&
            matchesSearch(
              `${t.id} ${t.title} ${t.author} ${taskStateLabel(t)} ${t.summary || ""} ${t.repo_key || ""}`,
              searchQuery
            )
        ),
        filterMode
      ),
    [snapshot, filterMode, searchQuery]
  );

  const issueTasks = useMemo(
    () =>
      sortForFilter(
        (snapshot?.tasks || []).filter(
          (t) =>
            t.kind !== "pr" &&
            matchesFilter(t, filterMode) &&
            matchesSearch(
              `${t.id} ${t.title} ${t.author} ${taskStateLabel(t)} ${t.summary || ""} ${t.repo_key || ""}`,
              searchQuery
            )
        ),
        filterMode
      ),
    [snapshot, filterMode, searchQuery]
  );

  const inboxRows = useMemo<InboxRow[]>(() => {
    const list: InboxRow[] = [];
    for (const t of tasksWaitingForYou(snapshot?.tasks || [])) {
      if (
        matchesSearch(`${t.id} ${t.title} ${taskStateLabel(t)} ${t.summary || ""} ${t.repo_key || ""}`, searchQuery)
      ) {
        list.push({ rowType: "task", key: `task-${t.id}`, task: t });
      }
    }
    for (const d of snapshot?.drafts || []) {
      const task = taskById.get(d.task_id) || null;
      if (matchesSearch(`${d.task_id} ${d.body} ${task?.title || ""} ${task?.repo_key || ""}`, searchQuery)) {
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

  useEffect(() => {
    if (!liveRexMode || !selectedTask) {
      setLiveRexOutput("");
      setLiveRexLoading(false);
      return;
    }
    let cancelled = false;
    const taskId = selectedTask.id;
    setLiveRexOutput("");

    const capture = async () => {
      if (!subRef.current || cancelled) return;
      setLiveRexLoading(true);
      try {
        const res = await subRef.current.send("capture_rex", { task_id: taskId });
        if (!cancelled && res.ok) {
          const output = String((res.data as { output?: string })?.output || "");
          setLiveRexOutput(output);
        }
      } catch {
        if (!cancelled) {
          setLiveRexOutput("");
        }
      } finally {
        if (!cancelled) {
          setLiveRexLoading(false);
        }
      }
    };

    void capture();
    const timer = setInterval(() => {
      void capture();
    }, 3000);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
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

  const readerBaseLines = modal.type === "reader" ? modal.lines : null;
  const readerCommentsTaskId = modal.type === "reader" ? modal.commentsTaskId : null;
  const readerCommentsAt = modal.type === "reader" ? modal.commentsAt : 0;

  useEffect(() => {
    if (!readerCommentsTaskId) {
      setReaderComments(null);
      return;
    }
    let cancelled = false;
    const taskId = readerCommentsTaskId;
    setReaderComments({ taskId, status: "loading" });

    const load = async () => {
      if (!subRef.current) {
        setReaderComments({ taskId, status: "error", error: "not connected to the K9 server" });
        return;
      }
      try {
        const res = await subRef.current.send("get_task_comments", { task_id: taskId });
        if (cancelled) return;
        const data = res.data as TaskCommentsResponse | undefined;
        if (res.ok && data && Array.isArray(data.comments)) {
          setReaderComments({ taskId, status: "ready", data });
        } else {
          setReaderComments({ taskId, status: "error", error: res.error || "request failed" });
        }
      } catch (err) {
        if (!cancelled) {
          setReaderComments({ taskId, status: "error", error: err instanceof Error ? err.message : String(err) });
        }
      }
    };

    void load();
    return () => {
      cancelled = true;
    };
  }, [readerCommentsTaskId]);

  const contentWidth = Math.max(40, columns - 2);
  const bodyHeight = Math.max(8, rows - 8);
  const readerPageSize = Math.max(4, bodyHeight - 6);
  const readerWidth = readerInnerWidth(contentWidth - 4);

  const readerLines = useMemo<ReaderLine[]>(() => {
    if (!readerBaseLines) return [];
    if (!readerCommentsTaskId) return readerBaseLines;
    const comments = readerComments?.taskId === readerCommentsTaskId ? readerComments : null;
    return [
      ...readerBaseLines.slice(0, readerCommentsAt),
      ...buildCommentLines(comments, readerWidth),
      ...readerBaseLines.slice(readerCommentsAt),
    ];
  }, [readerBaseLines, readerCommentsTaskId, readerCommentsAt, readerComments, readerWidth]);

  const readerOffset = modal.type === "reader" ? modal.offset : 0;
  const markedReadRef = useRef<string | null>(null);
  useEffect(() => {
    if (!readerComments || readerComments.status !== "ready" || readerComments.taskId !== readerCommentsTaskId) return;
    const { data } = readerComments;
    const newest = data.comments[0];
    if (!newest || (data.unread_count <= 0 && !data.comments.some((entry) => entry.unread))) return;
    if (readerOffset + readerPageSize <= readerCommentsAt + 3) return;
    const key = `${readerComments.taskId}|${newest.created_at}`;
    if (markedReadRef.current === key) return;
    markedReadRef.current = key;
    void fireAction("set_comments_read", { task_id: readerComments.taskId, through: newest.created_at });
  }, [readerComments, readerCommentsTaskId, readerOffset, readerPageSize, readerCommentsAt]);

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
      const maxOffset = Math.max(0, readerLines.length - readerPageSize);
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
      if ((key.leftArrow || key.rightArrow) && repos.length > 1) {
        const step = key.rightArrow ? 1 : repos.length - 1;
        setModal({ ...modal, repoIndex: (modal.repoIndex + step) % repos.length });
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
        const repo = repos[Math.min(modal.repoIndex, repos.length - 1)];
        if (!repo) {
          setModal({ type: "none" });
          setNotice("No repositories are configured. Add one in K9.app Settings > Projects");
          return;
        }
        const kind = modal.kind;
        const where = multiRepo ? ` in ${repo.key}` : "";
        setModal({ type: "none" });
        const action = kind === "pr" ? "enqueue_pr" : "enqueue_issue";
        setNotice(`Screening ${kind} #${num}${where}…`);
        void fireAction(action, { number: num, repo: repo.key }, `Processed ${kind} #${num}${where}`);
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
      setNotice(`Filter: ${FILTER_LABELS[next]}`);
      return;
    }

    if (input === "n") {
      if (repos.length === 0) {
        setNotice("No repositories are configured. Add one in K9.app Settings > Projects");
        return;
      }
      const selectedRepoIndex = repos.findIndex((repo) => repo.key === selectedTask?.repo_key);
      setModal({
        type: "enqueue",
        kind: tab === "issues" ? "issue" : "pr",
        value: "",
        repoIndex: Math.max(0, selectedRepoIndex),
      });
      return;
    }

    if (input === "v" || key.return) {
      if (inspectorTarget) {
        const reader = buildReaderLines(inspectorTarget, liveRexMode, liveRexOutput);
        setModal({
          type: "reader",
          title: reader.title,
          lines: reader.lines,
          offset: 0,
          commentsTaskId: reader.commentsTaskId,
          commentsAt: reader.commentsAt,
        });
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
        isParkedAfterRun(selectedTask)
          ? `Approved ${selectedTask.id} after its run`
          : `Approved ${selectedTask.id} -> Rex (${taskRepoEngine(snapshot, selectedTask)})`
      );
      return;
    }

    if (input === "r" && selectedTask && inspectorTarget?.kind === "task") {
      void fireAction(
        "rerun_task",
        { task_id: selectedTask.id },
        `Re-running ${selectedTask.id} with ${taskRepoEngine(snapshot, selectedTask)}`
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
        <Text color="cyan">Connecting to the K9 server…</Text>
      </Box>
    );
  }

  const wide = columns >= 108;
  const compactTabs = contentWidth < 102;
  const leftWidth = wide ? Math.floor((contentWidth - 1) * 0.48) : contentWidth;
  const rightWidth = wide ? contentWidth - leftWidth - 1 : contentWidth;
  const listPaneHeight = wide ? bodyHeight : Math.max(6, Math.floor(bodyHeight * 0.42));
  const inspectorPaneHeight = wide ? bodyHeight : Math.max(8, bodyHeight - listPaneHeight);
  const listHeight = Math.max(2, listPaneHeight - 3);
  const innerLeftWidth = Math.max(24, leftWidth - 4);

  const scrollStart = Math.max(
    0,
    Math.min(safeIndex - Math.floor(listHeight / 2), Math.max(0, listLength - listHeight))
  );

  const activePRCount = snapshot.tasks.filter((t) => t.kind === "pr" && t.status !== "archived").length;
  const activeIssueCount = snapshot.tasks.filter((t) => t.kind !== "pr" && t.status !== "archived").length;
  const totalInboxCount = tasksWaitingForYou(snapshot.tasks).length + snapshot.drafts.length;

  const fullFooter =
    "[n] New  [/] Search  [f] Filter  [Enter/v] View  [l] Rex  [y] Run  [r] Rerun  [K] Kill  [o/b] Open  [a/d] Draft  [p/e] API/Eng  [t/g] Sync/GC  [?] Help  [q] Quit";
  const compactFooter =
    "[n] New [/] Find [f] Flt [v] View [l] Rex [y] Run [r] Rerun [K] Kill [o/b] Open [a/d] Draft [p/e] Sw [t/g] Sync [?] Help [q] Quit";
  const narrowFooter =
    "[n] New [/] Find [f] Flt [v] View [l] Rex [y/r/K] Act [o/b] Open [a/d] Draft [?] Help [q] Quit";
  const footerText = truncate(
    contentWidth >= fullFooter.length + 2
      ? fullFooter
      : contentWidth >= compactFooter.length + 2
        ? compactFooter
        : narrowFooter,
    Math.max(20, contentWidth - 2)
  );
  const configProblems = snapshot.config_problems ?? [];
  const archivedText = `${configProblems.length > 0 ? `⚠ ${configProblems.length} config problem(s), run k9 server status · ` : ""}Archived: ${snapshot.archived_count}`;
  const noticeBudget = Math.max(16, contentWidth - archivedText.length - 4);

  return (
    <Box flexDirection="column" paddingX={1} width={columns} height={rows - 1}>
      <Header snapshot={snapshot} width={contentWidth} />

      <Box justifyContent="space-between" paddingX={1} width={contentWidth} height={1} flexShrink={0}>
        <Box gap={compactTabs ? 1 : 2}>
          <Text bold={tab === "prs"} color={tab === "prs" ? "blueBright" : "gray"} underline={tab === "prs"}>
            [1] PRs ({activePRCount})
          </Text>
          <Text bold={tab === "issues"} color={tab === "issues" ? "blueBright" : "gray"} underline={tab === "issues"}>
            [2] Issues ({activeIssueCount})
          </Text>
          <Text bold={tab === "inbox"} color={tab === "inbox" ? "blueBright" : "gray"} underline={tab === "inbox"}>
            {`[3] ${compactTabs ? TASK_OWNER_LABELS.you : `${TASK_OWNER_LABELS.you} & Drafts`} (${totalInboxCount})`}
          </Text>
          <Text bold={tab === "runtime"} color={tab === "runtime" ? "blueBright" : "gray"} underline={tab === "runtime"}>
            {compactTabs ? "[4] Runtime" : "[4] Runtime & Logs"}
          </Text>
        </Box>

        <Box gap={1} flexShrink={0}>
          {tab !== "runtime" && tab !== "inbox" && (
            <Text dimColor wrap="truncate-end">
              {compactTabs ? "F:" : "Filter[f]: "}
              <Text color="cyan">{FILTER_LABELS[filterMode]}</Text>
            </Text>
          )}
          {(searchMode || searchQuery) && (
            <Text color="yellow" wrap="truncate-end">
              {`/${truncate(searchQuery, 16)}${searchMode ? "█" : ""}`}
            </Text>
          )}
        </Box>
      </Box>

      {modal.type !== "none" ? (
        <Box width={contentWidth} height={bodyHeight} justifyContent="center" alignItems="center" flexShrink={0}>
          {modal.type === "help" && <HelpModal maxWidth={contentWidth - 4} maxHeight={bodyHeight} />}
          {modal.type === "enqueue" && (
            <EnqueueModal
              kind={modal.kind}
              value={modal.value}
              activeEngine={
                repos[Math.min(modal.repoIndex, repos.length - 1)]?.effective_engine ?? snapshot.active_engine
              }
              maxWidth={contentWidth - 4}
              repos={repos}
              repoIndex={Math.min(modal.repoIndex, repos.length - 1)}
            />
          )}
          {modal.type === "approve" && (
            <ApproveModal
              draft={modal.draft}
              maxWidth={contentWidth - 4}
              maxHeight={bodyHeight}
              repoLabel={
                multiRepo
                  ? repos.find((repo) => repo.key === taskById.get(modal.draft.task_id)?.repo_key)?.repo
                  : undefined
              }
            />
          )}
          {modal.type === "reader" && (
            <ReaderModal
              title={modal.title}
              lines={readerLines}
              offset={modal.offset}
              pageSize={readerPageSize}
              maxWidth={contentWidth - 4}
            />
          )}
        </Box>
      ) : tab === "runtime" ? (
        <RuntimeTab snapshot={snapshot} width={contentWidth} height={bodyHeight} />
      ) : (
        <Box
          flexDirection={wide ? "row" : "column"}
          gap={wide ? 1 : 0}
          width={contentWidth}
          height={bodyHeight}
          flexShrink={0}
        >
          <Box
            borderStyle="single"
            borderColor="gray"
            paddingX={1}
            flexDirection="column"
            width={leftWidth}
            height={listPaneHeight}
            flexShrink={0}
          >
            <Box justifyContent="space-between" width={innerLeftWidth}>
              <Text bold dimColor wrap="truncate-end">
                {tab === "prs"
                  ? "PR VERIFICATION QUEUE"
                  : tab === "issues"
                    ? "ISSUE TRIAGE & REPRO"
                    : "YOUR TURN & PENDING DRAFTS"}
              </Text>
              <Text dimColor wrap="truncate-end">
                {listLength > 0 ? `${safeIndex + 1}/${listLength}` : "0/0"}
              </Text>
            </Box>

            {listLength === 0 ? (
              <Box paddingY={1} flexDirection="column" width={innerLeftWidth}>
                {!searchQuery && repos.length === 0 ? (
                  <Text dimColor wrap="wrap">
                    {'No repositories yet. Run "k9 doctor" to check this Mac, then add a project in K9.app Settings > Projects.'}
                  </Text>
                ) : (
                  <Text dimColor wrap="truncate-end">
                    {truncate(
                      searchQuery
                        ? `No matches for "${searchQuery}". Press Esc to clear.`
                        : tab === "inbox"
                          ? "All clear! Nothing waits for you."
                          : `No tasks match the ${FILTER_LABELS[filterMode]} filter. Press [n] to add one, [t] to sync, or [f] to change filter.`,
                      innerLeftWidth
                    )}
                  </Text>
                )}
              </Box>
            ) : tab === "inbox" ? (
              inboxRows.slice(scrollStart, scrollStart + listHeight).map((row, idx) => {
                const absIdx = scrollStart + idx;
                const active = absIdx === safeIndex;
                if (row.rowType === "task") {
                  const ageText = formatAge(row.task.updated_at);
                  const stateText = stateShortLabel(row.task);
                  const commentText = unreadCommentMarker(row.task);
                  const idLabel = (
                    multiRepo ? `${taskBaseId(row.task)} ${row.task.repo_key ?? "-"}` : taskBaseId(row.task)
                  ).padEnd(10);
                  const titleWidth = Math.max(
                    8,
                    innerLeftWidth -
                      4 -
                      idLabel.length -
                      1 -
                      ageText.length -
                      1 -
                      stateText.length -
                      1 -
                      (commentText ? commentText.length + 1 : 0)
                  );
                  return (
                    <Box key={row.key} justifyContent="space-between" width={innerLeftWidth}>
                      <Text color={active ? "yellowBright" : "yellow"} bold={active} wrap="truncate-end">
                        {active ? "▸ " : "  "}{stateGlyph(row.task)} {idLabel} {truncate(row.task.title, titleWidth)}
                      </Text>
                      <Box gap={1} flexShrink={0}>
                        {commentText && (
                          <Text color="blueBright" bold>
                            {commentText}
                          </Text>
                        )}
                        <Text color="yellow">{stateText}</Text>
                        <Text dimColor wrap="truncate-end">
                          {ageText}
                        </Text>
                      </Box>
                    </Box>
                  );
                }
                const ageText = formatAge(row.draft.created_at);
                const commentText = unreadCommentMarker(row.task);
                const draftPrefix = `#${row.draft.id} ${row.draft.task_id} `;
                const bodyWidth = Math.max(
                  8,
                  innerLeftWidth -
                    4 -
                    draftPrefix.length -
                    ageText.length -
                    1 -
                    (commentText ? commentText.length + 1 : 0)
                );
                return (
                  <Box key={row.key} justifyContent="space-between" width={innerLeftWidth}>
                    <Text color={active ? "yellowBright" : "yellow"} bold={active} wrap="truncate-end">
                      {active ? "▸ " : "  "}▪ {draftPrefix}
                      {truncate(row.draft.body.replace(/\s+/g, " "), bodyWidth)}
                    </Text>
                    <Box gap={1} flexShrink={0}>
                      {commentText && (
                        <Text color="blueBright" bold>
                          {commentText}
                        </Text>
                      )}
                      <Text dimColor wrap="truncate-end">
                        {ageText}
                      </Text>
                    </Box>
                  </Box>
                );
              })
            ) : (
              (tab === "prs" ? prTasks : issueTasks)
                .slice(scrollStart, scrollStart + listHeight)
                .map((task, idx) => {
                  const absIdx = scrollStart + idx;
                  const active = absIdx === safeIndex;
                  const fixes = parseFixes(task.fixes_json);
                  const baseId = taskBaseId(task);
                  const idText = baseId.length >= 11 ? `${baseId} ` : baseId.padEnd(11);
                  const repoText = multiRepo
                    ? `${truncate(task.repo_key ?? "-", repoTagWidth).padEnd(repoTagWidth)} `
                    : "";
                  const kindText = tab === "issues" ? kindShortLabel(task.kind).padEnd(5) : "";
                  const commentText = unreadCommentMarker(task);
                  const fixesText = fixes.length > 0 ? `+${fixes.length}` : "";
                  const statusText =
                    task.status === "running" ? `${task.progress_percent || 0}%` : stateShortLabel(task);
                  const ageText = formatAge(task.last_activity_at || task.started_at || task.updated_at);
                  const leftFixedLen = 4 + idText.length + repoText.length + kindText.length;
                  const rightFixedLen =
                    (commentText ? commentText.length + 1 : 0) +
                    (fixesText ? fixesText.length + 1 : 0) +
                    statusText.length +
                    1 +
                    ageText.length;
                  const titleWidth = Math.max(6, innerLeftWidth - leftFixedLen - rightFixedLen - 1);

                  return (
                    <Box key={task.id} justifyContent="space-between" width={innerLeftWidth}>
                      <Box flexShrink={1}>
                        <Text color={active ? "blueBright" : undefined} bold={active}>
                          {active ? "▸ " : "  "}
                        </Text>
                        <Text color={stateColor(task)}>{stateGlyph(task)} </Text>
                        <Text color={active ? "blueBright" : undefined} bold={active}>
                          {idText}
                        </Text>
                        {multiRepo && <Text dimColor>{repoText}</Text>}
                        {tab === "issues" && <Text dimColor>{kindText}</Text>}
                        <Text color={active ? "white" : undefined} bold={active} wrap="truncate-end">
                          {truncate(task.title, titleWidth)}
                        </Text>
                      </Box>
                      <Box gap={1} flexShrink={0}>
                        {commentText && (
                          <Text color="blueBright" bold>
                            {commentText}
                          </Text>
                        )}
                        {fixesText && <Text color="green">{fixesText}</Text>}
                        {task.status === "running" ? (
                          <Text color="cyan">{statusText}</Text>
                        ) : (
                          <Text color={stateColor(task)} bold={task.status === "awaiting_input"}>
                            {statusText}
                          </Text>
                        )}
                        <Text dimColor>{ageText}</Text>
                      </Box>
                    </Box>
                  );
                })
            )}
          </Box>

          <Inspector
            target={inspectorTarget}
            width={rightWidth}
            height={inspectorPaneHeight}
            liveRexMode={liveRexMode}
            liveRexOutput={liveRexOutput}
            liveRexLoading={liveRexLoading}
          />
        </Box>
      )}

      <Box justifyContent="space-between" paddingX={1} width={contentWidth} height={1} flexShrink={0}>
        <Text color={snapshot.last_error ? "red" : "gray"} wrap="truncate-end">
          {snapshot.last_error
            ? `Error: ${truncate(snapshot.last_error, noticeBudget)}`
            : truncate(notice, noticeBudget)}
        </Text>
        <Text dimColor wrap="truncate-end">
          {archivedText}
        </Text>
      </Box>

      <Box paddingX={1} width={contentWidth} height={1} flexShrink={0}>
        <Text dimColor wrap="truncate-end">
          {footerText}
        </Text>
      </Box>
    </Box>
  );
}
