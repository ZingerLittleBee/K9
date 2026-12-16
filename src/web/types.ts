import type {
  AutonomyConfig,
  DraftRecord,
  FollowupMessage,
  IpcAction,
  RunCheckItem,
  RunResult,
  ServerSnapshot,
  TaskCommentsResponse,
  TaskRecord,
} from "../core/types";

export interface WebActionResponse {
  ok: boolean;
  data?: unknown;
  error?: string;
  snapshot?: ServerSnapshot;
}

export type WebStreamEvent =
  | { type: "snapshot"; snapshot: ServerSnapshot }
  | { type: "log"; message: string }
  | { type: "status"; connected: boolean; message?: string };

export interface WebConsoleBackend {
  demoMode: boolean;
  runsDir: string;
  getSnapshot: () => Promise<ServerSnapshot>;
  subscribe: (listener: (event: WebStreamEvent) => void) => () => void;
  request: (action: IpcAction, payload?: Record<string, unknown>) => Promise<WebActionResponse>;
  close?: () => void;
}

export interface WebConsoleOptions {
  host: string;
  port: number;
  log?: (message: string) => void;
}

export interface WebConsoleHandle {
  host: string;
  port: number;
  localUrl: string;
  lanUrls: string[];
  stop: () => void;
}

export interface WebSettingsSummary {
  demo_mode: boolean;
  active_provider: string;
  fallback_providers: string[];
  available_providers: string[];
  active_engine: string;
  fallback_engines: string[];
  available_engines: string[];
  max_concurrency: number;
  poll_interval_seconds: number;
  poll_interval_effective_seconds: number;
  api_channel_ready: boolean;
  autonomy: AutonomyConfig;
  project_count: number;
  repo_count: number;
}

export interface WebScreenshotItem {
  path: string;
  filename: string;
  url: string;
  phase: "before" | "after" | "other";
  caption?: string;
  notes?: string;
  run_id?: number;
  run_kind?: string;
}

export interface WebScreenshotPair {
  before: string;
  after: string;
  before_url: string;
  after_url: string;
  label: string;
  run_id?: number;
  run_kind?: string;
}

export interface WebCheckItem extends RunCheckItem {
  screenshot_url?: string;
}

export interface WebTaskScreenshots {
  pairs: WebScreenshotPair[];
  items: WebScreenshotItem[];
  checks: WebCheckItem[];
  visual_change_false: boolean;
  visual_skip_reason: string;
  baseline_skip_reason: string;
  missing_baseline: boolean;
}

export interface WebDecisionLogEntry {
  ts?: string;
  phase?: string;
  decision?: string;
  why?: string;
  evidence?: string;
  result?: string;
}

export interface WebTaskDetailPayload {
  ok: true;
  demo_mode: boolean;
  task: TaskRecord;
  drafts: DraftRecord[];
  run_result: Partial<RunResult> | null;
  screenshots: WebTaskScreenshots;
  has_report: boolean;
  report_url: string | null;
  comments: TaskCommentsResponse | null;
  conversation: FollowupMessage[];
  decision_log: WebDecisionLogEntry[];
}
