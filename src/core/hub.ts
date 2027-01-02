import { createHmac } from "node:crypto";
import { hostname } from "node:os";
import { resolveSecret } from "./config";
import { DEMO_MODE } from "./demo";
import { scrubOutput } from "./repo-reader";
import type { HubConfig, K9Config } from "./types";

export const HUB_TOKEN_ENV = "K9_HUB_TOKEN";
export const HUB_MAX_FILE_BYTES = 5_000_000;
export const HUB_MAX_FILES = 60;
const MAX_LOG_CHARS = 32_000;
const MAX_ANSWER_BYTES = 64_000;
const REQUEST_TIMEOUT_MS = 15_000;
const UPLOAD_TIMEOUT_MS = 90_000;
const REFUSALS = [400, 403, 404, 409, 410, 413, 429];
const MACHINE_NAME = /^[a-z0-9][a-z0-9-]{0,39}$/;

export interface HubAccess {
  url: string;
  token: string;
  machine: string;
}

export interface HubRunInfo {
  title: string;
  repo?: string | null;
  task?: string | null;
  kind?: string | null;
  branch?: string | null;
  commit?: string | null;
  started_at?: number;
}

export interface HubProgress {
  percent?: number | null;
  step?: string | null;
}

export interface HubOutcome {
  label: string;
  tone: "green" | "red" | "grey";
  exit_code?: number | null;
  summary?: string | null;
  log?: string;
  finished_at?: number;
}

export class HubError extends Error {
  constructor(
    message: string,
    readonly status: number | null,
    readonly refused = false
  ) {
    super(message);
  }
}

function sign(ownerToken: string, text: string): string {
  return createHmac("sha256", ownerToken).update(text).digest("hex").slice(0, 32);
}

export function isOwnerToken(token: string): boolean {
  return /^[0-9a-f]{64}$/.test(token);
}

export function hubViewLink(hub: HubAccess): string {
  return `${hub.url}/#token=v.${sign(hub.token, "view")}`;
}

export function hubMachineLink(hub: HubAccess, machine: string): string {
  if (!MACHINE_NAME.test(machine)) {
    throw new Error("A machine name uses lowercase letters, digits and dashes, and has at most 40 characters");
  }
  return `${hub.url}/#join=m.${machine}.${sign(hub.token, `machine:${machine}`)}`;
}

export function parseMachineLink(link: string): HubAccess | null {
  const match = /^(https?:\/\/[^/#\s]+)\/#join=(m\.([a-z0-9][a-z0-9-]{0,39})\.[0-9a-f]{32})$/.exec(link.trim());
  return match ? { url: match[1], token: match[2], machine: match[3] } : null;
}

function localMachineName(): string {
  const name = hostname().split(".")[0].toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 40);
  return MACHINE_NAME.test(name) ? name : "mac";
}

export function hubAccess(config: { hub?: HubConfig } | null): HubAccess | null {
  const url = config?.hub?.url;
  const token = url && !DEMO_MODE ? resolveSecret(HUB_TOKEN_ENV) : null;
  if (!url || !token) {
    return null;
  }
  return { url, token, machine: /^m\.([a-z0-9-]+)\./.exec(token)?.[1] ?? config.hub?.machine ?? localMachineName() };
}

export function hubText(config: K9Config | null, text: string, roots: string[] = []): string {
  const repos = Object.values(config?.projects ?? {}).flatMap((project) => Object.values(project.repos).map((repo) => repo.repo_path));
  return scrubOutput(text, [...roots, ...repos].filter((root) => root.length > 1).sort((a, b) => b.length - a.length));
}

async function readAnswer(response: Response): Promise<Record<string, unknown> | null> {
  const chunks: Uint8Array[] = [];
  let size = 0;
  for await (const chunk of response.body ?? []) {
    size += chunk.byteLength;
    if (size > MAX_ANSWER_BYTES) {
      return null;
    }
    chunks.push(chunk);
  }
  try {
    const parsed: unknown = JSON.parse(Buffer.concat(chunks).toString("utf8"));
    return parsed && typeof parsed === "object" ? (parsed as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

export async function hubRequest(
  hub: HubAccess,
  method: string,
  path: string,
  body?: object | Uint8Array<ArrayBuffer>,
  signal?: AbortSignal
): Promise<Record<string, unknown>> {
  const binary = body instanceof Uint8Array;
  const timeout = AbortSignal.timeout(binary ? UPLOAD_TIMEOUT_MS : REQUEST_TIMEOUT_MS);
  let response: Response;
  let answer: Record<string, unknown> | null;
  try {
    response = await fetch(`${hub.url}/v1/${path}`, {
      method,
      headers: {
        authorization: `Bearer ${hub.token}`,
        ...(body ? { "content-type": binary ? "application/octet-stream" : "application/json" } : {}),
      },
      body: binary ? body : body && JSON.stringify(body),
      redirect: "error",
      signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
    });
    answer = await readAnswer(response);
  } catch (err) {
    throw new HubError(err instanceof Error ? err.message : String(err), null);
  }
  if (!response.ok || !answer) {
    const reason = typeof answer?.error === "string" ? answer.error : null;
    throw new HubError(reason ?? `HTTP ${response.status}`, response.status, reason !== null && REFUSALS.includes(response.status));
  }
  return answer;
}

export function hubRunLink(hub: HubAccess, id: string): string {
  return `${hub.url}/#/${id}`;
}

export async function openHubRun(hub: HubAccess, id: string, info: HubRunInfo, signal?: AbortSignal): Promise<void> {
  await hubRequest(hub, "POST", "runs", { ...info, id, machine: hub.machine }, signal);
}

export async function updateHubRun(hub: HubAccess, id: string, progress: HubProgress): Promise<void> {
  await hubRequest(hub, "PUT", `runs/${id}/progress`, progress);
}

export async function uploadHubFile(hub: HubAccess, id: string, name: string, bytes: Uint8Array<ArrayBuffer>): Promise<void> {
  await hubRequest(hub, "PUT", `runs/${id}/files/${encodeURIComponent(name)}`, bytes);
}

export async function finishHubRun(hub: HubAccess, id: string, outcome: HubOutcome, signal?: AbortSignal): Promise<void> {
  await hubRequest(hub, "POST", `runs/${id}/finish`, { ...outcome, log: outcome.log?.slice(-MAX_LOG_CHARS) }, signal);
}
