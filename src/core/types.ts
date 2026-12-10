export type ProviderType = "anthropic" | "gemini" | "openai";

export interface ProviderConfig {
  type: ProviderType;
  model: string;
  api_key_env: string;
  base_url?: string;
}

export type PromptMode = "flag_i" | "positional";

export interface EngineConfig {
  command: string;
  args: string[];
  prompt_mode: PromptMode;
}

export type EffortLevel = "low" | "medium" | "high" | "xhigh" | "max";

export interface BuildCacheConfig {
  enabled: boolean;
  root: string;
  device_derived_path: string;
  enable_cas: boolean;
}

export type SelfPRMode = "track_only" | "ignore" | "auto";

export interface PRPolicyConfig {
  self_authors: string[];
  self_pr_mode: SelfPRMode;
}

export interface K9Config {
  repo: string;
  repo_path: string;
  worktree_root: string;
  max_concurrency: number;
  poll_interval_seconds: number;
  stall_timeout_minutes: number;
  draft_only: boolean;
  auto_poll_github: boolean;
  report_language: string;
  notifications: {
    macos_popup: boolean;
  };
  pr_policy: PRPolicyConfig;
  dispatcher: {
    active_provider: string;
    fallback_providers: string[];
    effort: EffortLevel;
    providers: Record<string, ProviderConfig>;
  };
  executor: {
    active_engine: string;
    fallback_engines: string[];
    effort: EffortLevel;
    engines: Record<string, EngineConfig>;
  };
  simulators: {
    udids: string[];
    names: string[];
  };
  build_cache: BuildCacheConfig;
}

export type TaskKind = "pr" | "issue_bug" | "issue_feature" | "issue_question";

export type TaskStatus =
  | "queued"
  | "triaging"
  | "tracking"
  | "running"
  | "awaiting_input"
  | "needs_decision"
  | "ready_to_merge"
  | "took_over_and_fixed"
  | "needs_device"
  | "reproduced"
  | "fix_ready_for_pr"
  | "pr_created"
  | "needs_info"
  | "needs_review"
  | "close_recommended"
  | "security_blocked"
  | "stalled"
  | "failed"
  | "on_hold"
  | "archived";

export type CIStatus = "passing" | "pending" | "failing" | "none";
export type MergeableStatus = "MERGEABLE" | "CONFLICTING" | "UNKNOWN";

export interface CICheckItem {
  name: string;
  status: string;
  conclusion: string | null;
  url: string | null;
  workflow?: string | null;
}

export interface TaskRecord {
  id: string;
  kind: TaskKind;
  number: number;
  title: string;
  url: string;
  author: string;
  head_sha: string | null;
  status: TaskStatus;
  engine: string | null;
  worktree_path: string | null;
  branch_name: string | null;
  rex_session_id: string | null;
  rex_window_id: string | null;
  rex_session_label: string | null;
  simulator_udid: string | null;
  summary: string | null;
  report_path: string | null;
  fixes_json: string | null;
  needs_device: number;
  progress_percent: number;
  progress_step: string | null;
  live_activity: string | null;
  screenshot_count: number;
  ci_status: CIStatus | null;
  ci_checks_json: string | null;
  mergeable: MergeableStatus | null;
  merge_state_status: string | null;
  local_merge_clean: number | null;
  conflict_files_json: string | null;
  auto_merge_method: "squash" | "merge" | "rebase" | null;
  auto_merge_sha: string | null;
  ci_fix_loop_active: number;
  ci_fix_attempt: number;
  ci_fix_max_attempts: number;
  ci_fix_watched_sha: string | null;
  ci_fix_pushed_at: string | null;
  retry_count: number;
  max_retries: number;
  last_retry_at: string | null;
  last_error: string | null;
  hold_by: "ai" | "manual" | null;
  hold_reason: string | null;
  hold_previous_status: string | null;
  hold_comment_count: number | null;
  linked_pr_number: number | null;
  linked_pr_url: string | null;
  last_activity_at: string | null;
  created_at: string;
  updated_at: string;
  started_at: string | null;
  finished_at: string | null;
}

export type DraftKind = "comment" | "close" | "merge";
export type DraftStatus = "pending" | "approved" | "dismissed";

export interface DraftRecord {
  id: number;
  task_id: string;
  target_type: "pr" | "issue";
  target_number: number;
  kind: DraftKind;
  body: string;
  status: DraftStatus;
  created_at: string;
  resolved_at: string | null;
}

export interface SimulatorLease {
  udid: string;
  name: string;
  task_id: string | null;
  leased_at: string | null;
}

export type ScreenshotPhase = "before" | "after";

export interface RunCheckItem {
  name: string;
  passed: boolean;
  notes?: string;
  screenshot?: string;
  phase?: ScreenshotPhase;
}

export type DecisionVerdict = "merge" | "merge_after_device_check" | "needs_review" | "close";
export type DecisionRiskLevel = "low" | "medium" | "high";

export interface DecisionCard {
  verdict: DecisionVerdict;
  risk_level: DecisionRiskLevel;
  problem_solved: string;
  solution_summary: string;
  problem_and_impact: string;
  scope_summary: string;
  files_changed: string[];
  verified_highlights: string[];
  unverified_gaps: string[];
  review_caveats: string[];
}

export interface RunResult {
  task_id: string;
  kind: "pr_qa" | "issue_repro" | "issue_feature" | "issue_fix";
  engine?: string;
  status:
    | "ready_to_merge"
    | "took_over_and_fixed"
    | "fix_ready_for_pr"
    | "needs_device"
    | "reproduced"
    | "needs_info"
    | "needs_review"
    | "close_recommended"
    | "security_blocked"
    | "failed";
  simulator_udid?: string;
  pr_title?: string;
  pr_body?: string;
  fixes_applied_by_agent?: string[];
  checks?: RunCheckItem[];
  needs_physical_device?: boolean;
  summary: string;
  details_markdown?: string;
  draft_github_comment?: string;
  recommendation?: "accept" | "defer" | "reject";
  decision_card?: DecisionCard;
}

export interface RexWindowInfo {
  window_id: string;
  label: string;
  focused_block_id?: string | null;
}

export interface RexSessionInfo {
  session_id: string;
  label: string;
  active_window_id?: string;
  windows?: RexWindowInfo[];
}

export interface ServerSnapshot {
  pid: number;
  started_at: string;
  last_tick_at: string | null;
  paused: boolean;
  poll_interval_seconds: number;
  max_concurrency: number;
  active_provider: string;
  fallback_providers: string[];
  provider_effort: EffortLevel;
  available_providers: string[];
  active_engine: string;
  fallback_engines: string[];
  engine_effort: EffortLevel;
  available_engines: string[];
  repo: string;
  worktree_root: string;
  tasks: TaskRecord[];
  archived_count: number;
  drafts: DraftRecord[];
  simulators: SimulatorLease[];
  rex_sessions: RexSessionInfo[];
  recent_logs: string[];
  last_error: string | null;
}

export interface IpcRequest {
  id: string;
  action:
    | "ping"
    | "status"
    | "subscribe"
    | "tick"
    | "gc"
    | "pause"
    | "resume"
    | "enqueue_pr"
    | "enqueue_issue"
    | "dispatch_task"
    | "rerun_task"
    | "kill_task"
    | "capture_rex"
    | "focus_rex"
    | "report_progress"
    | "skip_task"
    | "hold_task"
    | "unhold_task"
    | "archive_task"
    | "unarchive_task"
    | "cycle_provider"
    | "cycle_engine"
    | "set_provider"
    | "set_engine"
    | "set_worktree_root"
    | "approve_draft"
    | "dismiss_draft"
    | "regenerate_draft"
    | "refresh_decision_summary"
    | "implement_issue"
    | "create_pr_from_issue"
    | "followup_task"
    | "fix_ci"
    | "cancel_fix_ci"
    | "merge_pr"
    | "cancel_auto_merge"
    | "close_task"
    | "install_on_device"
    | "shutdown";
  payload?: Record<string, unknown>;
}

export interface IpcEvent {
  type: "response" | "snapshot" | "shutdown" | "log";
  id?: string;
  ok?: boolean;
  error?: string;
  data?: unknown;
  snapshot?: ServerSnapshot;
  message?: string;
}
