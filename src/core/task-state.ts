import { isParkedAfterRun } from "./requirements";
import type { TaskOwner, TaskRecord, TaskState, TaskStateInfo, TaskStatus, TaskStep } from "./types";

export type TaskStateInput = Pick<TaskRecord, "kind" | "status"> &
  Partial<
    Pick<
      TaskRecord,
      | "archive_reason"
      | "auto_merge_method"
      | "ci_fix_loop_active"
      | "ci_fix_watched_sha"
      | "head_sha"
      | "accepted_head_sha"
      | "decision_after_run_status"
      | "fixed_by_pr"
      | "local_merge_clean"
      | "mergeable"
      | "merge_state_status"
    >
  >;

export const TASK_STATE_LABELS: Record<TaskState, string> = {
  stuck: "Stuck",
  ready: "Ready to Merge",
  results: "Check the Results",
  proposal: "Needs a Go-Ahead",
  running: "Running",
  queued: "Queued",
  merging: "Auto-Merge",
  waiting: "Waiting for a Reply",
  tracking: "Tracking Only",
  on_hold: "On Hold",
  merged: "Merged",
  closed: "Closed",
  archived: "Archived",
};

export const TASK_STATE_LABELS_ZH: Record<TaskState, string> = {
  stuck: "卡住了",
  ready: "可以合并",
  results: "看结果",
  proposal: "要不要做",
  running: "运行中",
  queued: "排队中",
  merging: "已开启自动合并",
  waiting: "等回复",
  tracking: "仅跟踪",
  on_hold: "已搁置",
  merged: "已合并",
  closed: "已关闭",
  archived: "已归档",
};

export const TASK_OWNER_LABELS: Record<TaskOwner, string> = {
  you: "Your Turn",
  k9: "K9 Is on It",
  others: "Waiting on Others",
};

const STATE_OWNERS: Record<TaskState, TaskOwner | null> = {
  stuck: "you",
  ready: "you",
  results: "you",
  proposal: "you",
  running: "k9",
  queued: "k9",
  merging: "k9",
  waiting: "others",
  tracking: "others",
  on_hold: null,
  merged: null,
  closed: null,
  archived: null,
};

export const TASK_STATES = Object.keys(STATE_OWNERS) as TaskState[];

const STEP_STATES: Record<TaskStep, TaskState> = {
  answer: "stuck",
  resolve_conflicts: "stuck",
  handle_failure: "stuck",
  merge: "ready",
  open_pr: "ready",
  accept_run: "results",
  test_on_device: "results",
  review_result: "results",
  approve_run: "proposal",
  choose_direction: "proposal",
  review_evaluation: "proposal",
  check_security: "proposal",
  confirm_close: "proposal",
  work: "running",
  fix_ci: "running",
  wait_for_slot: "queued",
  auto_merge: "merging",
  wait_for_info: "waiting",
  confirm_fix: "waiting",
  track: "tracking",
};

export const TASK_STEP_TEXT: Record<TaskStep, string> = {
  answer: "The agent is waiting for your answer.",
  resolve_conflicts: "Merge conflicts block this PR. Resolve them before merging.",
  handle_failure: "The run stopped. Rerun it or close it.",
  merge: "Ready to merge.",
  open_pr: "The change is ready. Create a PR or merge it locally.",
  accept_run: "K9 finished the run. Decide whether to accept it.",
  test_on_device: "Check this on a physical device.",
  review_result: "Review the result.",
  approve_run: "Approve before K9 runs it.",
  choose_direction: "Choose a direction for this issue.",
  review_evaluation: "Review the evaluation.",
  check_security: "K9 found a security risk. Check the change before you let K9 run it.",
  confirm_close: "K9 recommends closing this.",
  work: "K9 is working on it. Nothing for you to do.",
  fix_ci: "K9 is fixing CI and waiting for the new checks.",
  wait_for_slot: "Queued. K9 starts it when a slot frees up.",
  auto_merge: "K9 merges it as soon as GitHub allows.",
  wait_for_info: "Waiting for the author to reply.",
  confirm_fix: "The fix is merged. Waiting for the author to confirm it.",
  track: "Tracking only. K9 does not run it.",
};

const MERGED_REASONS = new Set<string>([
  "merged_k9",
  "auto_merged_k9",
  "external_merged",
  "merged_local",
  "linked_pr_merged",
]);
const CLOSED_REASONS = new Set<string>(["closed_k9", "external_closed", "rejected"]);
const NOT_WAITING_FOR_CHECKS = new Set<TaskStatus>([
  "queued",
  "triaging",
  "running",
  "awaiting_input",
  "failed",
  "stalled",
]);

function hasOpenConflict(task: TaskStateInput): boolean {
  if (task.local_merge_clean === 0) {
    return true;
  }
  const conflictsOnGitHub = task.mergeable === "CONFLICTING" || task.merge_state_status === "DIRTY";
  return conflictsOnGitHub && task.local_merge_clean !== 1;
}

function openTaskStep(task: TaskStateInput): TaskStep {
  const isPR = task.kind === "pr";
  if (isPR && !NOT_WAITING_FOR_CHECKS.has(task.status)) {
    if (task.auto_merge_method) {
      return "auto_merge";
    }
    if (task.ci_fix_loop_active && task.ci_fix_watched_sha) {
      return "fix_ci";
    }
  }
  const mergeStep: TaskStep = isPR && hasOpenConflict(task) ? "resolve_conflicts" : "merge";
  switch (task.status) {
    case "awaiting_input":
      return "answer";
    case "failed":
    case "stalled":
      return "handle_failure";
    case "ready_to_merge":
    case "took_over_and_fixed":
      return isPR ? mergeStep : "open_pr";
    case "fix_ready_for_pr":
      return "open_pr";
    case "reproduced":
      return isPR ? mergeStep : "review_result";
    case "needs_device":
      return "test_on_device";
    case "needs_review":
      return task.kind === "feature_eval" ? "review_evaluation" : "review_result";
    case "needs_decision":
      if (isParkedAfterRun(task)) {
        return "accept_run";
      }
      return task.kind.startsWith("issue_") ? "choose_direction" : "approve_run";
    case "security_blocked":
      return "check_security";
    case "close_recommended":
      return "confirm_close";
    case "running":
    case "triaging":
      return "work";
    case "queued":
      return "wait_for_slot";
    case "needs_info":
      return task.fixed_by_pr ? "confirm_fix" : "wait_for_info";
    default:
      return "track";
  }
}

export function taskState(task: TaskStateInput): TaskStateInfo {
  if (task.status === "archived") {
    const reason = task.archive_reason ?? "";
    const state = MERGED_REASONS.has(reason) ? "merged" : CLOSED_REASONS.has(reason) ? "closed" : "archived";
    return { state, state_owner: null, state_step: null };
  }
  if (task.status === "on_hold") {
    return { state: "on_hold", state_owner: null, state_step: null };
  }
  const step = openTaskStep(task);
  const state = STEP_STATES[step];
  return { state, state_owner: STATE_OWNERS[state], state_step: step };
}

export function taskStateLabel(task: TaskStateInput): string {
  return TASK_STATE_LABELS[taskState(task).state];
}

export function taskStateFields(task: TaskRecord): Record<string, unknown> {
  const { state, state_owner, state_step } = taskState(task);
  return {
    state,
    waiting_on: state_owner === "you" ? "maintainer" : state_owner ?? undefined,
    next: state_step ? TASK_STEP_TEXT[state_step] : undefined,
  };
}

export function groupByOwner<Row>(
  tasks: TaskRecord[],
  row: (task: TaskRecord) => Row
): { waiting_on_maintainer: Partial<Record<TaskState, Row[]>>; waiting_on_others: Row[] } {
  const waiting_on_maintainer: Partial<Record<TaskState, Row[]>> = {};
  const waiting_on_others: Row[] = [];
  for (const task of tasks) {
    const { state, state_owner } = taskState(task);
    if (state_owner === "you") {
      (waiting_on_maintainer[state] ??= []).push(row(task));
    } else if (state_owner === "others") {
      waiting_on_others.push(row(task));
    }
  }
  return { waiting_on_maintainer, waiting_on_others };
}
