import { randomUUID } from "node:crypto";
import type { AuthEvent, AuthInteraction, AuthPrompt } from "@earendil-works/pi-ai";
import { resolveSecret } from "./config";
import { credentialStore, credentialSummarySync, installationId, redactCredentials } from "./credentials";
import { models } from "./pi-models";
import type { ProviderConfig, ProviderType, SubscriptionLoginFlow, SubscriptionLoginPrompt } from "./types";

export interface SubscriptionDef {
  id: "chatgpt";
  pi_provider: "openai";
  provider_type: ProviderType;
  label: string;
  plan: string;
  default_model: string;
  default_channel: string;
}

export const SUBSCRIPTIONS: Record<string, SubscriptionDef> = {
  chatgpt: {
    id: "chatgpt",
    pi_provider: "openai",
    provider_type: "openai",
    label: "ChatGPT",
    plan: "ChatGPT Plus or Pro",
    default_model: "gpt-6.1-sol",
    default_channel: "chatgpt",
  },
};

export interface ChannelReadiness {
  ready: boolean;
  reason: string | null;
}

export const LOGIN_TIMEOUT_MS = 10 * 60 * 1000;
const LOGIN_TIMEOUT_MESSAGE = "Sign-in timed out after 10 minutes";
const LOGIN_START_WAIT_MS = 5000;
const FINISHED_FLOW_TTL_MS = 10 * 60 * 1000;
const FLOW_CHANGE_DEBOUNCE_MS = 250;
const ERROR_LIMIT = 400;
const PASTED_URL_ERRORS: Record<string, string> = {
  "OAuth state mismatch":
    "This URL belongs to a different sign-in attempt. Sign in again and paste the URL from the new attempt.",
  "Missing authorization code":
    "This URL does not contain the sign-in result. Paste the full address from the browser after you sign in.",
  "Missing OAuth state":
    "This URL does not contain the sign-in result. Paste the full address from the browser after you sign in.",
};

export function subscriptionForType(type: string): SubscriptionDef | null {
  return Object.values(SUBSCRIPTIONS).find((def) => def.provider_type === type) ?? null;
}

export function channelSubscription(provider: ProviderConfig): SubscriptionDef | null {
  return provider.auth === "subscription" ? subscriptionForType(provider.type) : null;
}

export function requireSubscription(id: string): SubscriptionDef {
  if (!Object.hasOwn(SUBSCRIPTIONS, id)) {
    throw new Error(`Unknown subscription: ${id || "(empty)"}. Available: ${Object.keys(SUBSCRIPTIONS).join(", ")}`);
  }
  return SUBSCRIPTIONS[id];
}

export function channelApiKey(provider: ProviderConfig): string | null {
  if (provider.auth === "subscription" || typeof provider.api_key_env !== "string" || !provider.api_key_env) {
    return null;
  }
  return resolveSecret(provider.api_key_env);
}

export function channelReadiness(provider: ProviderConfig): ChannelReadiness {
  if (provider.auth === "subscription") {
    const def = subscriptionForType(provider.type);
    if (!def) {
      return { ready: false, reason: `${String(provider.type)} has no subscription sign-in` };
    }
    const summary = credentialSummarySync(def.pi_provider);
    if (summary.problem) {
      return { ready: false, reason: summary.problem };
    }
    return summary.signed_in
      ? { ready: true, reason: null }
      : { ready: false, reason: `not signed in to ${def.label} (run "k9 login")` };
  }
  if (typeof provider.api_key_env !== "string" || !provider.api_key_env) {
    return { ready: false, reason: "missing api_key_env" };
  }
  return channelApiKey(provider)
    ? { ready: true, reason: null }
    : { ready: false, reason: `missing secret ${provider.api_key_env}` };
}

export function channelStatusText(provider: ProviderConfig): string {
  const readiness = channelReadiness(provider);
  const def = channelSubscription(provider);
  if (def && readiness.ready) {
    const account = credentialSummarySync(def.pi_provider).account;
    return account ? `signed in as ${account}` : "signed in";
  }
  return readiness.ready ? "ready" : readiness.reason || "not ready";
}

export interface LoginControl {
  signal: AbortSignal;
  cancel: () => void;
  dispose: () => void;
  cancelled: () => boolean;
  timedOut: () => boolean;
}

export function loginControl(): LoginControl {
  const cancelController = new AbortController();
  const timeoutController = new AbortController();
  const timer = setTimeout(() => timeoutController.abort(new Error(LOGIN_TIMEOUT_MESSAGE)), LOGIN_TIMEOUT_MS);
  return {
    signal: AbortSignal.any([cancelController.signal, timeoutController.signal]),
    cancel: () => cancelController.abort(new Error("Sign-in cancelled")),
    dispose: () => clearTimeout(timer),
    cancelled: () => cancelController.signal.aborted,
    timedOut: () => timeoutController.signal.aborted,
  };
}

export function abortablePrompt(
  signals: Array<AbortSignal | undefined>,
  start: (resolve: (value: string) => void) => () => void
): Promise<string> {
  return new Promise<string>((resolve, reject) => {
    const active = signals.filter((signal): signal is AbortSignal => Boolean(signal));
    if (active.some((signal) => signal.aborted)) {
      reject(new Error("Sign-in prompt dismissed"));
      return;
    }
    let settled = false;
    let cleanup: (() => void) | null = null;
    const finish = () => {
      settled = true;
      for (const signal of active) {
        signal.removeEventListener("abort", onAbort);
      }
      const done = cleanup;
      cleanup = null;
      done?.();
    };
    const onAbort = () => {
      if (settled) return;
      finish();
      reject(new Error("Sign-in prompt dismissed"));
    };
    for (const signal of active) {
      signal.addEventListener("abort", onAbort, { once: true });
    }
    cleanup = start((value) => {
      if (settled) return;
      finish();
      resolve(value);
    });
    if (settled) {
      const done = cleanup;
      cleanup = null;
      done?.();
    }
  });
}

export async function loginSubscription(def: SubscriptionDef, interaction: AuthInteraction): Promise<void> {
  await models.login(def.pi_provider, "oauth", interaction, { getDeviceId: installationId, agentName: "K9" });
}

export function loginErrorMessage(error: unknown, control: LoginControl): string {
  if (control.timedOut()) {
    return LOGIN_TIMEOUT_MESSAGE;
  }
  if (control.cancelled()) {
    return "Sign-in cancelled";
  }
  let message = error instanceof Error ? error.message : String(error);
  if (PASTED_URL_ERRORS[message]) {
    return PASTED_URL_ERRORS[message];
  }
  const cause = error instanceof Error ? error.cause : undefined;
  if (cause instanceof Error && cause.message && !message.includes(cause.message)) {
    message = `${message}: ${cause.message}`;
  }
  message = redactCredentials(message).replace("another pi session", "another app");
  return message.length > ERROR_LIMIT ? `${message.slice(0, ERROR_LIMIT - 1)}…` : message;
}

export interface SubscriptionLoginResult {
  channel: string;
  active: boolean;
}

export interface SubscriptionLoginHost {
  log: (message: string) => void;
  changed: () => void;
  completed: (def: SubscriptionDef, activate: boolean) => SubscriptionLoginResult;
}

interface LoginJob {
  flow: SubscriptionLoginFlow;
  def: SubscriptionDef;
  host: SubscriptionLoginHost;
  control: LoginControl;
  activate: boolean;
  pending: { id: string; resolve: (value: string) => void } | null;
  finishedAt: number | null;
  firstStep: Promise<void>;
  markFirstStep: () => void;
}

const jobs = new Map<string, LoginJob>();
let changeTimer: ReturnType<typeof setTimeout> | null = null;
let stopping = false;

function copyFlow(flow: SubscriptionLoginFlow): SubscriptionLoginFlow {
  return {
    ...flow,
    device_code: flow.device_code ? { ...flow.device_code } : null,
    prompt: flow.prompt
      ? { ...flow.prompt, options: flow.prompt.options.map((option) => ({ ...option })) }
      : null,
  };
}

function pruneFinished(now = Date.now()): void {
  for (const [id, job] of jobs) {
    if (job.finishedAt !== null && now - job.finishedAt > FINISHED_FLOW_TTL_MS) {
      jobs.delete(id);
    }
  }
}

function scheduleChange(host: SubscriptionLoginHost): void {
  if (changeTimer || stopping) return;
  changeTimer = setTimeout(() => {
    changeTimer = null;
    if (!stopping) {
      host.changed();
    }
  }, FLOW_CHANGE_DEBOUNCE_MS);
}

function changeNow(host: SubscriptionLoginHost): void {
  if (changeTimer) {
    clearTimeout(changeTimer);
    changeTimer = null;
  }
  if (!stopping) {
    host.changed();
  }
}

function isRunning(job: LoginJob): boolean {
  return job.flow.status === "running";
}

function describePrompt(id: string, prompt: AuthPrompt): SubscriptionLoginPrompt {
  return {
    prompt_id: id,
    type: prompt.type,
    message: prompt.message,
    placeholder: prompt.type === "select" ? null : prompt.placeholder ?? null,
    options:
      prompt.type === "select"
        ? prompt.options.map((option) => ({
            id: option.id,
            label: option.label,
            description: option.description ?? null,
          }))
        : [],
  };
}

function applyEvent(job: LoginJob, event: AuthEvent): void {
  const flow = job.flow;
  switch (event.type) {
    case "auth_url":
      flow.auth_url = event.url;
      flow.instructions = event.instructions ?? null;
      break;
    case "device_code":
      flow.device_code = {
        user_code: event.userCode,
        verification_uri: event.verificationUri,
        expires_at: event.expiresInSeconds ? new Date(Date.now() + event.expiresInSeconds * 1000).toISOString() : null,
      };
      break;
    case "progress":
      flow.progress = event.message;
      break;
    case "info":
      flow.instructions = event.message;
      break;
  }
}

function flowInteraction(job: LoginJob): AuthInteraction {
  return {
    signal: job.control.signal,
    notify: (event) => {
      if (!isRunning(job)) return;
      applyEvent(job, event);
      job.markFirstStep();
      scheduleChange(job.host);
    },
    prompt: (prompt) => {
      if (!isRunning(job)) {
        return Promise.reject(new Error("Sign-in prompt dismissed"));
      }
      return abortablePrompt([prompt.signal, job.control.signal], (resolve) => {
        const id = randomUUID();
        job.flow.prompt = describePrompt(id, prompt);
        job.pending = { id, resolve };
        job.markFirstStep();
        scheduleChange(job.host);
        return () => {
          if (job.pending?.id === id) {
            job.pending = null;
          }
          if (job.flow.prompt?.prompt_id === id) {
            job.flow.prompt = null;
            scheduleChange(job.host);
          }
        };
      });
    },
  };
}

function finishJob(job: LoginJob, status: SubscriptionLoginFlow["status"], error: string | null): void {
  job.flow.status = status;
  job.flow.error = error;
  job.flow.prompt = null;
  job.pending = null;
  job.flow.finished_at = new Date().toISOString();
  job.finishedAt = Date.now();
  job.control.dispose();
  job.markFirstStep();
}

async function runJob(job: LoginJob): Promise<void> {
  const label = job.def.label;
  try {
    await loginSubscription(job.def, flowInteraction(job));
  } catch (error) {
    if (!isRunning(job)) {
      return;
    }
    if (job.control.cancelled()) {
      finishJob(job, "cancelled", null);
      job.host.log(`Subscription: ${label} sign-in cancelled`);
    } else {
      const message = loginErrorMessage(error, job.control);
      finishJob(job, "failed", message);
      job.host.log(`Subscription: ${label} sign-in failed: ${message}`);
    }
    changeNow(job.host);
    return;
  }
  job.flow.account = credentialSummarySync(job.def.pi_provider).account;
  try {
    const result = job.host.completed(job.def, job.activate);
    job.flow.channel = result.channel;
    job.flow.activated = result.active;
    finishJob(job, "succeeded", null);
    job.host.log(`Subscription: ${label} sign-in succeeded`);
  } catch (error) {
    const message = loginErrorMessage(error, job.control);
    finishJob(job, "failed", `Signed in, but the channel could not be set up: ${message}`);
    job.host.log(`Subscription: ${label} sign-in failed: channel setup failed: ${message}`);
  }
  changeNow(job.host);
}

function requireJob(flowId: unknown): LoginJob {
  const id = typeof flowId === "string" ? flowId.trim() : "";
  const job = id ? jobs.get(id) : undefined;
  if (!job) {
    throw new Error(`Unknown sign-in: ${id || "(empty)"}`);
  }
  return job;
}

export async function startSubscriptionLogin(
  host: SubscriptionLoginHost,
  subscription: string,
  activate: boolean
): Promise<SubscriptionLoginFlow> {
  const def = requireSubscription(subscription);
  pruneFinished();
  const running = [...jobs.values()].find(isRunning);
  if (running) {
    if (running.def.id !== def.id) {
      throw new Error("Another sign-in is in progress");
    }
    return copyFlow(running.flow);
  }
  const storeProblem = credentialStore.problemSync();
  if (storeProblem) {
    throw new Error(storeProblem);
  }
  let markFirstStep = () => {};
  const firstStep = new Promise<void>((resolve) => {
    markFirstStep = resolve;
  });
  const job: LoginJob = {
    flow: {
      flow_id: randomUUID(),
      subscription: def.id,
      status: "running",
      auth_url: null,
      instructions: null,
      device_code: null,
      prompt: null,
      progress: null,
      error: null,
      channel: null,
      activated: false,
      account: null,
      started_at: new Date().toISOString(),
      finished_at: null,
    },
    def,
    host,
    control: loginControl(),
    activate,
    pending: null,
    finishedAt: null,
    firstStep,
    markFirstStep,
  };
  jobs.set(job.flow.flow_id, job);
  host.log(`Subscription: ${def.label} sign-in started`);
  void runJob(job);
  let timer: ReturnType<typeof setTimeout> | undefined;
  await Promise.race([
    firstStep,
    new Promise<void>((resolve) => {
      timer = setTimeout(resolve, LOGIN_START_WAIT_MS);
    }),
  ]);
  clearTimeout(timer);
  return copyFlow(job.flow);
}

export function respondSubscriptionLogin(flowId: unknown, promptId: unknown, value: unknown): SubscriptionLoginFlow {
  const job = requireJob(flowId);
  if (!isRunning(job)) {
    throw new Error("This sign-in has already finished");
  }
  const id = typeof promptId === "string" ? promptId.trim() : "";
  if (!job.pending || !id || job.pending.id !== id) {
    throw new Error("This sign-in step is no longer waiting for an answer");
  }
  if (typeof value !== "string") {
    throw new Error("The answer must be text");
  }
  job.pending.resolve(value);
  return copyFlow(job.flow);
}

export function cancelSubscriptionLogin(flowId: unknown): SubscriptionLoginFlow {
  const job = requireJob(flowId);
  if (isRunning(job)) {
    job.control.cancel();
    finishJob(job, "cancelled", null);
    job.host.log(`Subscription: ${job.def.label} sign-in cancelled`);
    changeNow(job.host);
  }
  return copyFlow(job.flow);
}

export function getSubscriptionLogin(flowId: unknown): SubscriptionLoginFlow {
  return copyFlow(requireJob(flowId).flow);
}

export function subscriptionLoginsSnapshot(): SubscriptionLoginFlow[] {
  pruneFinished();
  return [...jobs.values()].map((job) => copyFlow(job.flow));
}

export function stopAllSubscriptionLogins(): void {
  stopping = true;
  if (changeTimer) {
    clearTimeout(changeTimer);
    changeTimer = null;
  }
  for (const job of jobs.values()) {
    if (isRunning(job)) {
      job.control.cancel();
    }
  }
}
