export type ProviderType = "anthropic" | "gemini" | "openai";

export type ProviderAuth = "api_key" | "subscription";

export interface ProviderConfig {
  type: ProviderType;
  auth?: ProviderAuth;
  model: string;
  api_key_env?: string;
  base_url?: string;
  monthly_budget_usd?: number;
  input_usd_per_mtok?: number;
  output_usd_per_mtok?: number;
  cache_read_usd_per_mtok?: number;
  cache_write_usd_per_mtok?: number;
}

export type ApiUsagePurpose =
  | "issue_triage"
  | "issue_brief"
  | "pr_screen"
  | "draft_comment"
  | "decision_summary"
  | "k9_agent"
  | "project_draft"
  | "comment_translation"
  | "comment_summary"
  | "comment_compose"
  | "memory"
  | "connection_test";

export type ApiPriceSource = "custom" | "catalog" | "unknown" | "subscription";

export interface ApiUsageInsert {
  created_at: string;
  provider: string;
  provider_type: ProviderType;
  model: string;
  purpose: ApiUsagePurpose;
  project_id: string | null;
  task_id: string | null;
  session_id: string | null;
  input_tokens: number;
  output_tokens: number;
  cache_read_tokens: number;
  cache_write_tokens: number;
  reasoning_tokens: number;
  cost_usd: number | null;
  price_source: ApiPriceSource;
  ok: boolean;
}

export interface ApiUsageRecord extends Omit<ApiUsageInsert, "ok"> {
  id: number;
  ok: number;
}

export interface ApiUsageTotals {
  cost_usd: number;
  calls: number;
  unpriced_calls: number;
  subscription_calls: number;
  input_tokens: number;
  output_tokens: number;
  cache_read_tokens: number;
  cache_write_tokens: number;
}

export interface ApiPriceRates {
  input: number;
  output: number;
  cache_read: number;
  cache_write: number;
}

export interface ApiChannelPricing {
  source: ApiPriceSource;
  rates: ApiPriceRates | null;
  catalog: ApiPriceRates | null;
}

export interface ApiUsageChannelReport {
  provider: string;
  configured: boolean;
  today: ApiUsageTotals;
  month: ApiUsageTotals;
  total: ApiUsageTotals;
  monthly_budget_usd: number | null;
  budget_exhausted: boolean;
  pricing: ApiChannelPricing | null;
}

export interface ApiUsageDay {
  date: string;
  provider: string;
  cost_usd: number;
  calls: number;
}

export interface ApiUsagePurposeTotal {
  purpose: ApiUsagePurpose;
  cost_usd: number;
  calls: number;
  subscription_calls: number;
}

export interface ApiUsageReport {
  generated_at: string;
  today_start: string;
  month_start: string;
  today: ApiUsageTotals;
  month: ApiUsageTotals;
  total: ApiUsageTotals;
  channels: ApiUsageChannelReport[];
  days: ApiUsageDay[];
  purposes: ApiUsagePurposeTotal[];
}

export interface ApiUsageEntry {
  id: number;
  created_at: string;
  provider: string;
  model: string;
  purpose: ApiUsagePurpose;
  input_tokens: number;
  output_tokens: number;
  cache_read_tokens: number;
  cache_write_tokens: number;
  cost_usd: number | null;
  price_source: ApiPriceSource;
  ok: boolean;
}

export interface TaskApiUsage {
  task_id: string;
  totals: ApiUsageTotals;
  entries: ApiUsageEntry[];
}

export interface ProviderTestResult {
  ok: boolean;
  latency_ms: number;
  error: string | null;
  model: string;
}

export type SubscriptionLoginStatus = "running" | "succeeded" | "failed" | "cancelled";

export type SubscriptionLoginPromptType = "text" | "secret" | "select" | "manual_code";

export interface SubscriptionLoginPrompt {
  prompt_id: string;
  type: SubscriptionLoginPromptType;
  message: string;
  placeholder: string | null;
  options: { id: string; label: string; description: string | null }[];
}

export interface SubscriptionLoginFlow {
  flow_id: string;
  subscription: string;
  status: SubscriptionLoginStatus;
  auth_url: string | null;
  instructions: string | null;
  device_code: { user_code: string; verification_uri: string; expires_at: string | null } | null;
  prompt: SubscriptionLoginPrompt | null;
  progress: string | null;
  error: string | null;
  channel: string | null;
  activated: boolean;
  account: string | null;
  started_at: string;
  finished_at: string | null;
}

export type SetupCheckId = "git" | "gh" | "gh_auth" | "rex" | "engine" | "ripgrep" | "xcode";

export type SetupCheckStatus = "ok" | "missing" | "warning";

export interface SetupCheck {
  id: SetupCheckId;
  required: boolean;
  status: SetupCheckStatus;
  title: string;
  detail: string | null;
  fix: string | null;
  link: string | null;
}

export interface SetupEnvironment {
  checked_at: string;
  checks: SetupCheck[];
}

export type PromptMode = "flag_i" | "positional";

export interface EngineConfig {
  command: string;
  args: string[];
  prompt_mode: PromptMode;
}

export type AgentCli = "agy" | "claude" | "codex";

export type EffortLevel = "low" | "medium" | "high" | "xhigh" | "max";

export interface BuildCacheConfig {
  enabled: boolean;
  root: string;
  device_derived_path: string;
  enable_cas: boolean;
  cas_path?: string;
}

export interface WebConsoleConfig {
  enabled: boolean;
  host: string;
  port: number;
}

export interface HubConfig {
  url: string;
  machine?: string;
  runs: boolean;
  screenshots: boolean;
}

export type SelfPRMode = "track_only" | "ignore" | "auto";
export type AutonomyLevel = "manual" | "babysit" | "autopilot";
export type BlockerTier = "merge-conflicts" | "review-threads" | "failing-checks" | "merge-gate" | "ready";
export type VerifierVerdict = "PASS" | "PASS+NOTES" | "FAIL";
export type RequirementStatus = "done" | "partial" | "missing" | "deferred";

export interface RequirementCheck {
  text: string;
  core: boolean;
  status: RequirementStatus;
  accepted: boolean;
  evidence: string;
}

export interface AutonomyConfig {
  default_level: AutonomyLevel;
  auto_fix_ci_and_conflicts: boolean;
  auto_triage_review_threads: boolean;
  auto_advance_reproduced_issue: boolean;
  auto_followup_new_comments: boolean;
  auto_verify_after_qa: boolean;
  auto_interrogate_high_risk: boolean;
  comment_gate: boolean;
  auto_fix_gate_findings: boolean;
  auto_ship_after_gates: boolean;
  require_independent_verifier: boolean;
  verifier_harness: string;
  auto_restack_children: boolean;
}

export interface MemoryConfig {
  enabled: boolean;
  daily_limit_usd: number;
}

export interface SkillsConfig {
  disabled: string[];
}

export interface K9AgentConfig {
  shell: boolean;
}

export interface PRPolicyConfig {
  self_authors: string[];
  self_pr_mode: SelfPRMode;
}

export type RepoPlatform = "ios" | "generic" | "web";
export type CloudTestSetting = "cloud" | "local";
export type EffectiveCloudTest = "cloud" | "local" | "off";
export type ConfigLayout = "legacy" | "projects" | "empty";

export interface RepoConfig {
  key: string;
  project_id: string;
  repo: string;
  repo_path: string;
  worktree_root: string;
  base_branch: string;
  role: string;
  description: string;
  platform: RepoPlatform;
  github_sync: boolean;
  legacy_task_ids: boolean;
  device_install_command: string;
  preview_command: string;
  autonomy_level?: AutonomyLevel;
  engine?: string;
  cloud_test?: CloudTestSetting;
}

export interface ProjectConfig {
  id: string;
  name: string;
  description: string;
  paused: boolean;
  autonomy_level?: AutonomyLevel;
  auto_ship_after_gates?: boolean;
  engine?: string;
  cloud_test?: CloudTestSetting;
  instructions_path: string;
  repos: RepoConfig[];
}

export interface K9Config {
  projects: ProjectConfig[];
  config_layout: ConfigLayout;
  config_problems: string[];
  max_concurrency: number;
  cloud_test_max_concurrency?: number;
  poll_interval_seconds: number;
  stall_timeout_minutes: number;
  finished_tab_close_minutes: number;
  draft_only: boolean;
  auto_poll_github: boolean;
  report_language: string;
  github_language: string;
  notifications: {
    macos_popup: boolean;
  };
  pr_policy: PRPolicyConfig;
  autonomy: AutonomyConfig;
  memory: MemoryConfig;
  skills: SkillsConfig;
  k9_agent: K9AgentConfig;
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
    max_in_use: number;
  };
  build_cache: BuildCacheConfig;
  web: WebConsoleConfig;
  hub?: HubConfig;
}

export interface RepoScopedConfig extends K9Config {
  project: ProjectConfig;
  current_repo: RepoConfig;
  repo_key: string;
  repo: string;
  repo_path: string;
  worktree_root: string;
  base_branch: string;
  platform: RepoPlatform;
}

export type PolicySource = "global" | "project" | "repo" | "default";

export interface RepoPolicy {
  effective_autonomy_level: AutonomyLevel;
  autonomy_level_source: PolicySource;
  effective_auto_ship_after_gates: boolean;
  auto_ship_after_gates_source: PolicySource;
  effective_engine: string;
  engine_source: PolicySource;
  effective_cloud_test: EffectiveCloudTest;
  cloud_test_source: PolicySource;
}

export interface RepoSummary extends RepoPolicy {
  key: string;
  project_id: string;
  repo: string;
  repo_path: string;
  worktree_root: string;
  base_branch: string;
  role: string;
  description: string;
  platform: RepoPlatform;
  github_sync: boolean;
  legacy_task_ids: boolean;
  device_install_command: string;
  preview_command: string;
  autonomy_level: AutonomyLevel | null;
  engine: string | null;
  cloud_test: CloudTestSetting | null;
  label_suffix: string;
}

export interface ProjectSummary {
  id: string;
  name: string;
  description: string;
  paused: boolean;
  paused_since: string | null;
  autonomy_level: AutonomyLevel | null;
  auto_ship_after_gates: boolean | null;
  engine: string | null;
  cloud_test: CloudTestSetting | null;
  instructions_path: string;
  repos: RepoSummary[];
}

export interface ProjectDocumentPayload {
  project_id: string;
  path: string;
  exists: boolean;
  text: string;
  inline_chars: number;
  inline_limit: number;
  max_chars: number;
  truncated: boolean;
  revision: string;
}

export type ProjectDraftStatus = "running" | "ready" | "failed" | "stopped";

export type ProjectDraftWarning = "truncated_output" | "budget_reached" | "redacted_secrets";

export type ProjectDraftErrorCode =
  | "timeout"
  | "budget"
  | "refused"
  | "empty"
  | "not_a_document"
  | "too_long"
  | "provider";

export interface ProjectDraftState {
  project_id: string;
  job_id: string;
  status: ProjectDraftStatus;
  mode: "draft" | "revise";
  provider: string;
  started_at: string;
  finished_at: string | null;
  base_revision: string;
  activity: WorkbenchActivity | null;
  steps: number;
  max_steps: number;
  tool_calls: number;
  max_tool_calls: number;
  chars: number | null;
  review_notes_count: number;
  warnings: ProjectDraftWarning[];
  usage: { input_tokens: number; cached_input_tokens: number; output_tokens: number } | null;
  error: string | null;
  error_code: ProjectDraftErrorCode | null;
}

export type TaskKind = "pr" | "issue_bug" | "issue_feature" | "issue_question" | "feature_eval" | "local";

export type EvalStage = "evaluating" | "reviewed" | "testing" | "implementing";
export type EvalRecommendation = "accept" | "defer" | "reject";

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
  | "needs_info"
  | "needs_review"
  | "close_recommended"
  | "security_blocked"
  | "stalled"
  | "failed"
  | "on_hold"
  | "archived";

export type TaskOwner = "you" | "k9" | "others";

export type TaskState =
  | "stuck"
  | "ready"
  | "results"
  | "proposal"
  | "running"
  | "queued"
  | "merging"
  | "waiting"
  | "tracking"
  | "on_hold"
  | "merged"
  | "closed"
  | "archived";

export type TaskStep =
  | "answer"
  | "resolve_conflicts"
  | "handle_failure"
  | "merge"
  | "open_pr"
  | "accept_run"
  | "test_on_device"
  | "review_result"
  | "approve_run"
  | "choose_direction"
  | "review_evaluation"
  | "check_security"
  | "confirm_close"
  | "work"
  | "fix_ci"
  | "wait_for_slot"
  | "auto_merge"
  | "wait_for_info"
  | "confirm_fix"
  | "track";

export interface TaskStateInfo {
  state: TaskState;
  state_owner: TaskOwner | null;
  state_step: TaskStep | null;
}

export type CIStatus = "passing" | "pending" | "failing" | "action_required" | "none";
export type MergeableStatus = "MERGEABLE" | "CONFLICTING" | "UNKNOWN";

export interface CICheckItem {
  name: string;
  status: string;
  conclusion: string | null;
  url: string | null;
  workflow?: string | null;
  required?: boolean;
}

export type MergeCIWait = "required" | "all" | "none";

export interface FollowupMessage {
  id: string;
  role: "user" | "assistant";
  content: string;
  attachments: string[];
  createdAt: string;
  status?: "queued" | "running" | "done" | "failed" | "cancelled";
  commitSha?: string | null;
  newScreenshots?: string[];
  engine?: string | null;
  source?: RunRequester;
  typed?: boolean;
  runId?: number;
  runKind?: string;
}

export interface IssueBrief {
  headline: string;
  request: string;
  motivation: string;
  key_points: string[];
  open_questions: string[];
  source_hash: string;
  provider: string;
  generated_at: string;
}

export interface RelatedPRRecord {
  number: number;
  title: string;
  url: string;
  state: "OPEN" | "MERGED" | "CLOSED";
  is_draft: boolean;
  merged_at: string | null;
  author: string | null;
}

export type ArchiveReason =
  | "manual"
  | "skipped"
  | "rejected"
  | "closed_k9"
  | "external_closed"
  | "merged_k9"
  | "auto_merged_k9"
  | "external_merged"
  | "linked_pr_merged"
  | "handed_to_pr"
  | "merged_local";

export type PRScreenCoverage = "full" | "since_accepted" | "parts" | "unscreened";

export interface PRScreenRecord {
  head_sha: string;
  screened_at: string;
  provider: string;
  coverage: PRScreenCoverage;
  since_head: string | null;
  parts: number;
  decision: string;
  summary: string;
  purpose: string;
  reason: string;
  findings: string[];
  files: string[];
  screened_files: string[];
  oversized_files: string[];
  build_files: string[];
  decision_after_run?: string;
}

export interface TaskRecord {
  id: string;
  repo_key: string | null;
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
  auto_merge_ci_wait: MergeCIWait | null;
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
  archive_reason: ArchiveReason | null;
  archive_note: string | null;
  eval_stage: EvalStage | null;
  eval_recommendation: EvalRecommendation | null;
  eval_needs_hands_on_test: number;
  eval_hands_on_test_plan: string | null;
  eval_tested_at: string | null;
  eval_auto_pr: number;
  linked_pr_number: number | null;
  linked_pr_url: string | null;
  related_prs_json: string | null;
  comments_seen_at: string | null;
  comments_read_at: string | null;
  comments_scanned_at: string | null;
  latest_comment_at: string | null;
  latest_comment_author: string | null;
  unread_comment_count: number;
  comment_activity_json: string | null;
  github_synced_at: string | null;
  screen_json: string | null;
  decision_after_run: string | null;
  decision_after_run_status: TaskStatus | null;
  base_branch: string | null;
  head_ref_name: string | null;
  parent_task_id: string | null;
  stack_id: string | null;
  stack_order: number | null;
  stack_total: number | null;
  review_decision: string | null;
  unresolved_threads_count: number;
  review_threads_json: string | null;
  blocker_tier: BlockerTier | null;
  rebase_attempts: number;
  autonomy_level: AutonomyLevel | null;
  existing_fix_ref: string | null;
  verified_patch_id: string | null;
  verified_head_sha: string | null;
  accepted_head_sha: string | null;
  restack_onto_sha: string | null;
  restack_onto_base: string | null;
  is_cross_repository: number | null;
  additions: number | null;
  deletions: number | null;
  changed_files: number | null;
  verifier_verdict: VerifierVerdict | null;
  verifier_engine: string | null;
  verifier_summary: string | null;
  requirements_json: string | null;
  merged_fix_checked: string | null;
  fixed_by_pr: number | null;
  archived_at: string | null;
  interrogate_report_json: string | null;
  decision_brief_json: string | null;
  comment_slop_json: string | null;
  followup_messages_json: string | null;
  issue_body: string | null;
  issue_brief_json: string | null;
  last_activity_at: string | null;
  created_at: string;
  updated_at: string;
  started_at: string | null;
  finished_at: string | null;
}

export type CommentActivityKind = "comment" | "review" | "review_comment";

export interface CommentActivityEntry {
  id: string;
  kind: CommentActivityKind;
  author: string;
  created_at: string;
  url: string | null;
  body: string;
  state: "APPROVED" | "CHANGES_REQUESTED" | "COMMENTED" | null;
  path: string | null;
  source: string | null;
  mine?: boolean;
}

export type CommentK9State = "read" | "reading" | "queued" | "skipped";

export type CommentK9Reason =
  | "after_run"
  | "next_sync"
  | "needs_decision"
  | "on_hold"
  | "failed"
  | "manual_autonomy"
  | "status";

export interface CommentPending {
  state: "queued" | "skipped";
  reason: CommentK9Reason;
}

export interface TaskCommentsResponse {
  task_id: string;
  read_at: string;
  latest_comment_at: string | null;
  unread_count: number;
  comments: Array<
    CommentActivityEntry & { unread: boolean; k9_state?: CommentK9State; k9_reason?: CommentK9Reason }
  >;
}

export type CommentFeedEntry = TaskCommentsResponse["comments"][number] & { task_id: string };

export interface CommentFeedResponse {
  entries: CommentFeedEntry[];
}

export type CommentLanguage = "en" | "zh-Hans";

export interface CommentTranslation {
  comment_id: string;
  same_language: boolean;
  text: string;
}

export interface CommentTranslationsResponse {
  language: CommentLanguage;
  translations: CommentTranslation[];
}

export interface CommentSummary {
  language: CommentLanguage;
  summary: string;
  points: string[];
  comment_count: number;
  latest_comment_at: string | null;
  generated_at: string;
  provider: string;
}

export interface CommentSummaryResponse {
  summary: CommentSummary | null;
}

export interface GitHubCommentComposeResponse {
  language: string;
  body: string;
  provider: string;
}

export interface GitHubCommentPostResponse {
  url: string | null;
  comments: TaskCommentsResponse;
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

export type SimulatorFamily = "iphone" | "ipad";

export interface SimulatorLease {
  udid: string;
  name: string;
  family: SimulatorFamily | null;
  task_id: string | null;
  last_task_id?: string | null;
  leased_at: string | null;
  released_at: string | null;
}

export interface SimulatorSnapshot extends SimulatorLease {
  booted: boolean | null;
}

export type CloudTestSlotRunStatus = "starting" | "running";

export interface CloudTestSlotStatus {
  slot: number;
  pid: number;
  started_at: string;
  repo: string;
  cmd: string;
  task_id: string | null;
  project_id: string | null;
  repo_key: string | null;
  bc_id: string | null;
  url: string | null;
  status: CloudTestSlotRunStatus;
}

export type WebPreviewStatus = "stopped" | "starting" | "running" | "failed";

export interface WebPreviewRecord {
  task_id: string;
  port: number;
  pid: number | null;
  status: WebPreviewStatus;
  command: string | null;
  error: string | null;
  started_at: string | null;
  updated_at: string;
}

export interface WebPreviewSnapshot extends WebPreviewRecord {
  url: string;
  log_path: string;
  log_tail: string;
}

export interface RepoBaselineRecord {
  repo_key: string;
  repo: string | null;
  baseline_at: string | null;
  created_at: string;
  missing_since: string | null;
  missing_until: string | null;
}

export type ScreenshotPhase = "before" | "after";

export interface ScreenshotPair {
  before: string;
  after: string;
  label?: string;
}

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
  risk_reason?: string;
  problem_solved: string;
  solution_summary: string;
  problem_and_impact: string;
  scope_summary: string;
  files_changed: string[];
  verified_highlights: string[];
  unverified_gaps: string[];
  review_caveats: string[];
}

export interface RunThreadAction {
  thread_id: string;
  action: "fix" | "dismiss" | "ask";
  reply?: string;
  resolve?: boolean;
}

export interface InterrogateFinding {
  severity?: string;
  title: string;
  command: string;
  output?: string;
  file?: string;
  line?: number;
  recommendation?: string;
  exit_code?: number;
}

export interface RunResult {
  task_id: string;
  kind:
    | "pr_qa"
    | "pr_fix_ci"
    | "issue_repro"
    | "issue_feature"
    | "eval_test"
    | "issue_fix"
    | "pr_verify"
    | "pr_interrogate"
    | "pr_babysit_threads"
    | "local_qa"
    | "adhoc";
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
  visual_change?: boolean;
  visual_skip_reason?: string;
  baseline_skip_reason?: string;
  screenshot_pairs?: ScreenshotPair[];
  reply?: string;
  summary: string;
  fix_summary?: string;
  local_commit_sha?: string;
  fix_commit?: string;
  screenshots?: string[];
  details_markdown?: string;
  draft_github_comment?: string;
  recommendation?: "accept" | "defer" | "reject";
  needs_hands_on_test?: boolean;
  hands_on_test_plan?: string;
  hold_reason?: string;
  risk?: DecisionRiskLevel | string;
  decision_card?: DecisionCard;
  verifier_verdict?: VerifierVerdict;
  requirements?: RequirementCheck[];
  interrogate_findings?: InterrogateFinding[];
  thread_actions?: RunThreadAction[];
  existing_fix_verified?: boolean;
}

export type RunKind =
  | "default"
  | "followup"
  | "threads"
  | "verify"
  | "interrogate"
  | "fix_ci"
  | "resolve_conflicts"
  | "implement"
  | "eval_test";

export type RunStatus = "pending" | "running" | "done" | "failed" | "cancelled";

export type RunRequester = "operator" | "autonomy" | "system" | "k9_agent";

export interface RunRecord {
  id: number;
  task_id: string;
  kind: RunKind;
  status: RunStatus;
  requested_by: RunRequester;
  engine: string | null;
  request_json: string | null;
  head_sha: string | null;
  patch_id: string | null;
  verdict: VerifierVerdict | null;
  result_json: string | null;
  created_at: string;
  started_at: string | null;
  finished_at: string | null;
}

export type AgentSessionKind = "claude" | "agy";

export interface AgentSessionRecord {
  engine: string;
  kind: AgentSessionKind | null;
  id: string | null;
  cwd: string;
  resumed: boolean;
  resumed_from_run_id?: string;
}

export type TaskRexConversationRunKind = RunKind | "adhoc";

export interface TaskRexConversation {
  run_id: number;
  primary_run_kind: TaskRexConversationRunKind;
  latest_run_kind: TaskRexConversationRunKind;
  run_count: number;
  engine: string;
  status: RunStatus;
  started_at: string | null;
  finished_at: string | null;
  agent_session_id: string | null;
  resumable: boolean;
  is_active: boolean;
  is_current_rex: boolean;
  is_default: boolean;
  is_review: boolean;
}

export interface TaskRexConversationsResponse {
  task_id: string;
  default_run_id: number | null;
  current_rex_run_id: number | null;
  has_live_rex: boolean;
  can_open_terminal: boolean;
  conversations: TaskRexConversation[];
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

export interface OpenRunSummary {
  task_id: string;
  kind: RunKind;
  status: "pending" | "running";
}

export type WorkbenchRole = "user" | "assistant" | "tool" | "error" | "event" | "action" | "question";

export type WorkbenchNoticeCode = "stopped" | "failed" | "step_limit" | "truncated" | "empty" | "refused" | "compacted";

export type WorkbenchEventCode =
  | "finished"
  | "failed"
  | "stalled"
  | "needs_input"
  | "closed"
  | "action_done"
  | "action_failed";

export type WorkbenchActionState = "pending" | "running" | "confirmed" | "cancelled" | "expired" | "failed";

export interface WorkbenchAction {
  id: string;
  tool: string;
  tool_call_id: string;
  input: Record<string, unknown>;
  summary: string;
  label?: string;
  preview?: string;
  detail: string;
  task_id?: string;
  target: Record<string, unknown>;
  state: WorkbenchActionState;
  result?: string;
  created_at: string;
  expires_at: string;
  resolved_at?: string;
}

export type WorkbenchTaskView = "result" | "screenshots" | "changes" | "chat";

export type WorkbenchQuestionState = "open" | "answered" | "superseded" | "closed";

export interface WorkbenchQuestionItem {
  text: string;
  view?: WorkbenchTaskView;
}

export interface WorkbenchQuestionOption {
  label: string;
  recommended?: boolean;
}

export interface WorkbenchQuestionAnswer {
  option: number;
  changes: Array<{ item: number; note: string }>;
}

export interface WorkbenchQuestion {
  id: string;
  title: string;
  note?: string;
  items: WorkbenchQuestionItem[];
  options: WorkbenchQuestionOption[];
  reason?: string;
  task_id?: string;
  state: WorkbenchQuestionState;
  answer?: WorkbenchQuestionAnswer;
  created_at: string;
  resolved_at?: string;
}

export type WorkbenchPlanState = "done" | "current" | "next" | "dropped";

export interface WorkbenchPlanStep {
  title: string;
  state: WorkbenchPlanState;
  task_id?: string;
}

export interface WorkbenchImage {
  path: string;
  name: string;
  width?: number;
  height?: number;
}

export interface WorkbenchMessage {
  id: string;
  role: WorkbenchRole;
  text: string;
  images?: WorkbenchImage[];
  tool_name?: string;
  tool_ok?: boolean;
  task_id?: string;
  task_ids?: string[];
  task_status?: TaskStatus;
  detail?: string;
  duration_ms?: number;
  code?: WorkbenchNoticeCode | WorkbenchEventCode | "interrupted";
  action?: WorkbenchAction;
  question?: WorkbenchQuestion;
  answers?: string;
  engines?: string[];
  rounds?: number;
  created_at: string;
}

export type MemoryStatus = "active" | "watch" | "retired";
export type MemorySource = "maintainer" | "episode";
export type MemoryBatchKind = "learn" | "audit";
export type MemoryOp = "add" | "update" | "seen" | "retire";

export interface MemoryEvidence {
  kind: "line" | "episode";
  proof: boolean;
  task_id: string | null;
  repo_key: string | null;
  at: string;
  text: string;
}

export interface MemoryEntry {
  id: number;
  project_id: string;
  repo_key: string | null;
  status: MemoryStatus;
  source: MemorySource;
  topic: string;
  how_to: boolean;
  text: string;
  detail: string;
  trap: string;
  hold: string;
  evidence: MemoryEvidence[];
  active_since: string | null;
  shown: number;
  recurred: number;
  created_at: string;
  updated_at: string;
}

export interface MemoryChange {
  op: MemoryOp;
  memory_id: number | null;
  same_as: number | null;
  refused: boolean;
  reason: string;
  undone_at: string | null;
  before: MemoryEntry | null;
  after: MemoryEntry | null;
}

export interface MemoryBatch {
  id: number;
  project_id: string;
  kind: MemoryBatchKind;
  session_id: string;
  created_at: string;
  read_until: string;
  episodes: number;
  lines: number;
  changes: MemoryChange[];
  error: string | null;
  undone_at: string | null;
}

export interface MemoryBatchSummary extends Omit<MemoryBatch, "changes"> {
  cost_usd: number;
  stopped: boolean;
  changes: Array<Pick<MemoryChange, "op" | "memory_id" | "refused" | "reason"> & { status: MemoryStatus | null; text: string }>;
}

export interface MemoryUndo {
  batch_id: number;
  restored: number[];
  removed: number[];
  kept: Array<{ memory_id: number; batch_id: number; retired: boolean }>;
}

export interface MemoryHold {
  reason: "model" | "repository" | "budget" | "limit" | "paused";
  text: string;
}

export interface MemoryReport {
  enabled: boolean;
  waiting: MemoryHold | null;
  projects: Array<{ id: string; name: string; entries: MemoryEntry[]; batches: MemoryBatchSummary[] }>;
}

export type WorkbenchSessionStatus = "active" | "archived";

export interface WorkbenchSessionRecord {
  id: string;
  project_id: string | null;
  title: string;
  status: WorkbenchSessionStatus;
  preview: string | null;
  message_count: number;
  pending_action_count?: number;
  open_question_count?: number;
  messages_json: string;
  history_json: string;
  plan_json: string | null;
  created_at: string;
  updated_at: string;
}

export type WorkbenchSessionRow = Omit<WorkbenchSessionRecord, "messages_json" | "history_json" | "plan_json">;

export interface WorkbenchActivity {
  phase: "thinking" | "tool" | "writing" | "compacting";
  tool_name?: string;
  detail?: string;
  step: number;
  started_at: string;
  turn_started_at: string;
}

export interface WorkbenchContextUsage {
  tokens: number;
  trigger_tokens: number;
  window_tokens: number;
}

export interface WorkbenchSessionSummary extends WorkbenchSessionRow {
  busy: boolean;
  activity: WorkbenchActivity | null;
  watching: string[];
  pending_actions: number;
  open_questions: number;
  usage: ApiUsageTotals | null;
  context: WorkbenchContextUsage | null;
}

export interface WorkbenchState {
  provider: string | null;
  provider_budget_blocked: boolean;
  sessions: WorkbenchSessionSummary[];
}

export interface SnapshotTask extends TaskRecord, TaskStateInfo {
  run_needs_approval: boolean;
}

export interface ServerSnapshot {
  pid: number;
  started_at: string;
  last_tick_at: string | null;
  paused: boolean;
  poll_interval_seconds: number;
  poll_interval_effective_seconds: number;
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
  projects: ProjectSummary[];
  project_drafts: ProjectDraftState[];
  project_draft_provider: string | null;
  subscription_logins: SubscriptionLoginFlow[];
  api_channel_ready: boolean;
  config_problems: string[];
  autonomy: AutonomyConfig;
  tasks: SnapshotTask[];
  open_runs: OpenRunSummary[];
  archived_count: number;
  drafts: DraftRecord[];
  simulators: SimulatorSnapshot[];
  simulator_limit: number;
  cloud_tests: CloudTestSlotStatus[];
  cloud_test_limit: number;
  previews: WebPreviewSnapshot[];
  rex_sessions: RexSessionInfo[];
  recent_logs: string[];
  last_error: string | null;
  workbench: WorkbenchState;
}

export const IPC_ACTIONS = [
  "ping",
  "status",
  "subscribe",
  "tick",
  "refresh_task",
  "gc",
  "pause",
  "resume",
  "enqueue_pr",
  "enqueue_issue",
  "dispatch_task",
  "rerun_task",
  "kill_task",
  "capture_rex",
  "focus_rex",
  "report_progress",
  "skip_task",
  "hold_task",
  "unhold_task",
  "archive_task",
  "unarchive_task",
  "cycle_provider",
  "cycle_engine",
  "set_provider",
  "set_engine",
  "approve_draft",
  "dismiss_draft",
  "regenerate_draft",
  "refresh_decision_summary",
  "implement_issue",
  "create_pr_from_issue",
  "create_feature_eval",
  "approve_evaluation",
  "reject_evaluation",
  "test_evaluation",
  "followup_task",
  "get_task_conversation",
  "get_task_rex_conversations",
  "get_followup_transcript",
  "fix_ci",
  "cancel_fix_ci",
  "approve_pr_workflows",
  "merge_pr",
  "merge_local_task",
  "cancel_auto_merge",
  "close_task",
  "install_on_device",
  "preview_start",
  "preview_stop",
  "preview_status",
  "babysit_pr",
  "reply_review_thread",
  "triage_review_threads",
  "set_task_autonomy",
  "run_independent_verify",
  "run_interrogate",
  "get_decision_log",
  "restack_stack",
  "ship_stack",
  "audit_disk",
  "clean_disk",
  "enqueue_local_branch",
  "create_issue",
  "dispatch_adhoc",
  "scan_comment_slop",
  "workbench_send",
  "workbench_get_session",
  "workbench_stop",
  "workbench_compact",
  "workbench_archive",
  "workbench_unarchive",
  "workbench_rename",
  "workbench_confirm_action",
  "workbench_cancel_action",
  "workbench_close_question",
  "settings_get",
  "settings_set",
  "settings_upsert_provider",
  "settings_remove_provider",
  "settings_upsert_engine",
  "settings_remove_engine",
  "settings_create_simulator",
  "settings_upsert_project",
  "settings_remove_project",
  "settings_upsert_repo",
  "settings_add_repos",
  "settings_remove_repo",
  "settings_set_secret",
  "subscription_login_start",
  "subscription_login_respond",
  "subscription_login_cancel",
  "subscription_login_get",
  "subscription_logout",
  "subscription_use",
  "provider_test",
  "environment_check",
  "get_project_document",
  "set_project_document",
  "draft_project_document",
  "get_project_document_draft",
  "stop_project_document_draft",
  "dismiss_project_document_draft",
  "get_api_usage",
  "get_task_api_usage",
  "memory_list",
  "memory_undo",
  "get_task_comments",
  "get_comment_feed",
  "translate_comments",
  "summarize_comments",
  "set_comments_read",
  "compose_github_comment",
  "post_github_comment",
  "shutdown",
] as const;

export type IpcAction = (typeof IPC_ACTIONS)[number];

export interface IpcRequest {
  id: string;
  action: IpcAction;
  payload?: Record<string, unknown>;
}

export interface WorkbenchStreamEvent {
  session_id: string;
  phase: "thinking" | "writing" | "clear";
  text: string;
  thinking?: string;
  step: number;
  persisted_message_id?: string;
}

export interface IpcEvent {
  type: "response" | "snapshot" | "shutdown" | "log" | "settings_updated" | "workbench_stream";
  id?: string;
  ok?: boolean;
  error?: string;
  data?: unknown;
  snapshot?: ServerSnapshot;
  message?: string;
  stream?: WorkbenchStreamEvent;
}
