import { networkInterfaces } from "node:os";
import { DEMO_MODE } from "../core/demo";
import { getServerStatus, sendIpcRequest, subscribeToServer, type ServerSubscription } from "../core/ipc";
import { RUNS_DIR } from "../core/paths";
import type {
  FollowupMessage,
  IpcAction,
  ServerSnapshot,
  TaskCommentsResponse,
} from "../core/types";
import { K9_VERSION } from "../core/version";
import {
  encodeRunAssetUrl,
  hasSafeTaskReport,
  isValidTaskId,
  readSafeTaskRunResult,
  resolveSafeTaskScreenshots,
  serveSafeRunAsset,
} from "./assets";
import type {
  WebActionResponse,
  WebConsoleBackend,
  WebConsoleHandle,
  WebConsoleOptions,
  WebDecisionLogEntry,
  WebSettingsSummary,
  WebStreamEvent,
  WebTaskDetailPayload,
} from "./types";
import { WEB_MANIFEST_JSON, renderConsoleHtml } from "./ui";

const SSE_ENCODER = new TextEncoder();

const LONG_ACTIONS = new Set<IpcAction>([
  "dispatch_task",
  "rerun_task",
  "approve_draft",
  "regenerate_draft",
  "implement_issue",
  "approve_evaluation",
  "reject_evaluation",
  "followup_task",
  "fix_ci",
  "babysit_pr",
  "run_independent_verify",
  "run_interrogate",
  "preview_start",
]);

function formatHostForUrl(host: string): string {
  if (host.includes(":") && !host.startsWith("[")) {
    return `[${host}]`;
  }
  return host;
}

export function discoverAccessibleUrls(host: string, port: number): { localUrl: string; lanUrls: string[] } {
  const isWildcard = host === "0.0.0.0" || host === "::" || host === "" || host === "*";
  if (!isWildcard) {
    return {
      localUrl: `http://${formatHostForUrl(host)}:${port}`,
      lanUrls: [],
    };
  }
  const lanSet = new Set<string>();
  const interfaces = networkInterfaces();
  for (const entries of Object.values(interfaces)) {
    if (!entries) continue;
    for (const entry of entries) {
      if (entry.family === "IPv4" && !entry.internal && entry.address) {
        lanSet.add(`http://${entry.address}:${port}`);
      }
    }
  }
  return {
    localUrl: `http://127.0.0.1:${port}`,
    lanUrls: [...lanSet].sort(),
  };
}

export function buildSettingsSummary(snapshot: ServerSnapshot, demoMode: boolean): WebSettingsSummary {
  const repoCount = snapshot.projects.reduce((sum, project) => sum + project.repos.length, 0);
  return {
    demo_mode: demoMode,
    active_provider: snapshot.active_provider,
    fallback_providers: snapshot.fallback_providers,
    available_providers: snapshot.available_providers,
    active_engine: snapshot.active_engine,
    fallback_engines: snapshot.fallback_engines,
    available_engines: snapshot.available_engines,
    max_concurrency: snapshot.max_concurrency,
    poll_interval_seconds: snapshot.poll_interval_seconds,
    poll_interval_effective_seconds: snapshot.poll_interval_effective_seconds,
    api_channel_ready: snapshot.api_channel_ready,
    autonomy: snapshot.autonomy,
    project_count: snapshot.projects.length,
    repo_count: repoCount,
  };
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

function checkSameOrigin(req: Request): boolean {
  const origin = req.headers.get("origin");
  if (!origin) {
    return true;
  }
  const host = req.headers.get("host");
  if (!host) {
    return false;
  }
  try {
    return new URL(origin).host.toLowerCase() === host.toLowerCase();
  } catch {
    return false;
  }
}

async function readJsonBody(req: Request): Promise<Record<string, unknown>> {
  try {
    const raw = await req.text();
    if (!raw.trim()) {
      return {};
    }
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      throw new Error("Request body must be a JSON object");
    }
    return parsed as Record<string, unknown>;
  } catch (err) {
    throw new Error(err instanceof Error ? err.message : "Invalid JSON body");
  }
}

function isDemoBlockedError(error: string | undefined): boolean {
  return typeof error === "string" && error.startsWith("K9 demo mode:");
}

function actionResultResponse(result: WebActionResponse): Response {
  if (result.ok) {
    return jsonResponse({
      ok: true,
      data: result.data ?? null,
      snapshot: result.snapshot ?? null,
    });
  }
  const demoBlocked = isDemoBlockedError(result.error);
  return jsonResponse(
    {
      ok: false,
      demo_blocked: demoBlocked,
      error: result.error || "Action failed",
      snapshot: result.snapshot ?? null,
    },
    demoBlocked ? 409 : 400
  );
}

function mapTaskAction(
  taskId: string,
  body: Record<string, unknown>
): { ipcAction: IpcAction; payload: Record<string, unknown> } | null {
  const action = typeof body.action === "string" ? body.action.trim() : "";
  switch (action) {
    case "dispatch":
      return {
        ipcAction: "dispatch_task",
        payload: {
          task_id: taskId,
          ...(typeof body.engine === "string" && body.engine.trim() ? { engine: body.engine.trim() } : {}),
        },
      };
    case "rerun":
      return {
        ipcAction: "rerun_task",
        payload: {
          task_id: taskId,
          ...(typeof body.engine === "string" && body.engine.trim() ? { engine: body.engine.trim() } : {}),
        },
      };
    case "cancel":
      return { ipcAction: "kill_task", payload: { task_id: taskId } };
    case "babysit":
      return { ipcAction: "babysit_pr", payload: { task_id: taskId } };
    case "hold":
      return {
        ipcAction: "hold_task",
        payload: {
          task_id: taskId,
          ...(typeof body.reason === "string" && body.reason.trim() ? { reason: body.reason.trim() } : {}),
        },
      };
    case "unhold":
      return { ipcAction: "unhold_task", payload: { task_id: taskId } };
    case "archive":
      return {
        ipcAction: "archive_task",
        payload: {
          task_id: taskId,
          ...(typeof body.reason === "string" && body.reason.trim() ? { reason: body.reason.trim() } : {}),
        },
      };
    case "unarchive":
      return { ipcAction: "unarchive_task", payload: { task_id: taskId } };
    case "skip":
      return { ipcAction: "skip_task", payload: { task_id: taskId } };
    case "fix_ci":
      return { ipcAction: "fix_ci", payload: { task_id: taskId } };
    case "cancel_fix_ci":
      return { ipcAction: "cancel_fix_ci", payload: { task_id: taskId } };
    case "cancel_auto_merge":
      return { ipcAction: "cancel_auto_merge", payload: { task_id: taskId } };
    case "verify":
      return { ipcAction: "run_independent_verify", payload: { task_id: taskId } };
    case "interrogate":
      return { ipcAction: "run_interrogate", payload: { task_id: taskId } };
    case "implement":
      return {
        ipcAction: "implement_issue",
        payload: {
          task_id: taskId,
          ...(typeof body.guidance === "string" && body.guidance.trim() ? { guidance: body.guidance.trim() } : {}),
        },
      };
    case "approve_eval":
      return {
        ipcAction: "approve_evaluation",
        payload: {
          task_id: taskId,
          ...(typeof body.guidance === "string" && body.guidance.trim() ? { guidance: body.guidance.trim() } : {}),
        },
      };
    case "reject_eval":
      return {
        ipcAction: "reject_evaluation",
        payload: {
          task_id: taskId,
          reason: typeof body.reason === "string" ? body.reason.trim() : "",
        },
      };
    case "followup": {
      const message = typeof body.message === "string" ? body.message.trim() : "";
      if (!message) {
        return null;
      }
      return {
        ipcAction: "followup_task",
        payload: { task_id: taskId, message, typed: true },
      };
    }
    case "set_autonomy": {
      const rawLevel = body.level;
      const level =
        rawLevel === "manual" || rawLevel === "babysit" || rawLevel === "autopilot" ? rawLevel : null;
      return {
        ipcAction: "set_task_autonomy",
        payload: { task_id: taskId, level },
      };
    }
    case "mark_comments_read":
      return { ipcAction: "set_comments_read", payload: { task_id: taskId } };
    case "preview_start":
      return { ipcAction: "preview_start", payload: { task_id: taskId } };
    case "preview_stop":
      return { ipcAction: "preview_stop", payload: { task_id: taskId } };
    default:
      return null;
  }
}

function mapServerAction(
  body: Record<string, unknown>
): { ipcAction: IpcAction; payload?: Record<string, unknown> } | null {
  const action = typeof body.action === "string" ? body.action.trim() : "";
  switch (action) {
    case "pause":
      return { ipcAction: "pause" };
    case "resume":
      return { ipcAction: "resume" };
    case "tick":
      return { ipcAction: "tick" };
    case "set_provider": {
      const provider = typeof body.provider === "string" ? body.provider.trim() : "";
      return provider ? { ipcAction: "set_provider", payload: { provider } } : null;
    }
    case "set_engine": {
      const engine = typeof body.engine === "string" ? body.engine.trim() : "";
      return engine ? { ipcAction: "set_engine", payload: { engine } } : null;
    }
    default:
      return null;
  }
}

function encodeSseEvent(event: string, data: unknown): Uint8Array {
  return SSE_ENCODER.encode(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
}

export function createIpcWebBackend(runsDir = RUNS_DIR, demoMode = DEMO_MODE): WebConsoleBackend {
  let latestSnapshot: ServerSnapshot | null = null;
  let subscription: ServerSubscription | null = null;
  let reconnectTimer: ReturnType<typeof setTimeout> | null = null;
  let closed = false;
  const listeners = new Set<(event: WebStreamEvent) => void>();

  const emit = (event: WebStreamEvent) => {
    for (const listener of listeners) {
      try {
        listener(event);
      } catch {}
    }
  };

  const connect = () => {
    if (closed || subscription) return;
    subscription = subscribeToServer({
      onSnapshot: (snapshot) => {
        latestSnapshot = snapshot;
        emit({ type: "snapshot", snapshot });
      },
      onLog: (message) => {
        emit({ type: "log", message });
      },
      onShutdown: (reason) => {
        subscription = null;
        emit({ type: "status", connected: false, message: reason });
        if (!closed && !reconnectTimer) {
          reconnectTimer = setTimeout(() => {
            reconnectTimer = null;
            connect();
          }, 2000);
        }
      },
    });
  };

  connect();

  return {
    demoMode,
    runsDir,
    async getSnapshot(): Promise<ServerSnapshot> {
      const fresh = await getServerStatus();
      if (fresh) {
        latestSnapshot = fresh;
        return fresh;
      }
      if (latestSnapshot) {
        return latestSnapshot;
      }
      throw new Error("K9 server is not reachable");
    },
    subscribe(listener) {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    async request(action, payload): Promise<WebActionResponse> {
      const timeoutMs = LONG_ACTIONS.has(action) ? 60000 : 15000;
      const res = await sendIpcRequest(action, payload, timeoutMs);
      if (res.snapshot) {
        latestSnapshot = res.snapshot;
      }
      return {
        ok: res.ok === true,
        data: res.data,
        error: res.error,
        snapshot: res.snapshot,
      };
    },
    close() {
      closed = true;
      if (reconnectTimer) {
        clearTimeout(reconnectTimer);
        reconnectTimer = null;
      }
      subscription?.close();
      subscription = null;
      listeners.clear();
    },
  };
}

export function startWebConsoleServer(
  backend: WebConsoleBackend,
  options: WebConsoleOptions
): WebConsoleHandle {
  const html = renderConsoleHtml();
  const sseClients = new Set<ReadableStreamDefaultController<Uint8Array>>();

  const broadcastSse = (chunk: Uint8Array) => {
    for (const controller of sseClients) {
      try {
        controller.enqueue(chunk);
      } catch {
        sseClients.delete(controller);
      }
    }
  };

  const unsubscribeBackend = backend.subscribe((event) => {
    if (sseClients.size === 0) return;
    if (event.type === "snapshot") {
      broadcastSse(
        encodeSseEvent("snapshot", {
          demo_mode: backend.demoMode,
          snapshot: event.snapshot,
          settings_summary: buildSettingsSummary(event.snapshot, backend.demoMode),
          server_time: new Date().toISOString(),
        })
      );
    } else if (event.type === "log") {
      broadcastSse(encodeSseEvent("log", { message: event.message }));
    } else if (event.type === "status") {
      broadcastSse(encodeSseEvent("status", { connected: event.connected, message: event.message }));
    }
  });

  const keepaliveTimer = setInterval(() => {
    if (sseClients.size === 0) return;
    broadcastSse(SSE_ENCODER.encode(": keepalive\n\n"));
  }, 15000);

  const server = Bun.serve({
    hostname: options.host,
    port: options.port,
    idleTimeout: 120,
    async fetch(req): Promise<Response> {
      const url = new URL(req.url);
      const pathname = url.pathname;
      const method = req.method.toUpperCase();

      if (method === "POST" && !checkSameOrigin(req)) {
        return jsonResponse({ ok: false, error: "Cross-origin POST rejected" }, 403);
      }

      if (method === "GET" && (pathname === "/" || pathname === "/index.html")) {
        return new Response(html, {
          status: 200,
          headers: {
            "Content-Type": "text/html; charset=utf-8",
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff",
          },
        });
      }

      if (method === "GET" && pathname === "/manifest.webmanifest") {
        return new Response(WEB_MANIFEST_JSON, {
          status: 200,
          headers: {
            "Content-Type": "application/manifest+json; charset=utf-8",
            "Cache-Control": "public, max-age=3600",
          },
        });
      }

      if (method === "GET" && pathname === "/api/health") {
        return jsonResponse({
          ok: true,
          version: K9_VERSION,
          demo_mode: backend.demoMode,
          host: options.host,
          port: server.port,
        });
      }

      if (method === "GET" && pathname === "/api/snapshot") {
        try {
          const snapshot = await backend.getSnapshot();
          return jsonResponse({
            ok: true,
            demo_mode: backend.demoMode,
            snapshot,
            settings_summary: buildSettingsSummary(snapshot, backend.demoMode),
            server_time: new Date().toISOString(),
          });
        } catch (err) {
          return jsonResponse(
            { ok: false, error: err instanceof Error ? err.message : String(err) },
            503
          );
        }
      }

      if (method === "GET" && pathname === "/api/events") {
        let clientController: ReadableStreamDefaultController<Uint8Array> | null = null;
        const stream = new ReadableStream<Uint8Array>({
          start(controller) {
            clientController = controller;
            sseClients.add(controller);
            controller.enqueue(SSE_ENCODER.encode("retry: 3000\n\n"));
            void backend
              .getSnapshot()
              .then((snapshot) => {
                if (!sseClients.has(controller)) return;
                controller.enqueue(
                  encodeSseEvent("snapshot", {
                    demo_mode: backend.demoMode,
                    snapshot,
                    settings_summary: buildSettingsSummary(snapshot, backend.demoMode),
                    server_time: new Date().toISOString(),
                  })
                );
              })
              .catch(() => {
                if (!sseClients.has(controller)) return;
                controller.enqueue(encodeSseEvent("status", { connected: false }));
              });
          },
          cancel() {
            if (clientController) {
              sseClients.delete(clientController);
              clientController = null;
            }
          },
        });
        return new Response(stream, {
          status: 200,
          headers: {
            "Content-Type": "text/event-stream; charset=utf-8",
            "Cache-Control": "no-cache, no-transform",
            Connection: "keep-alive",
            "X-Accel-Buffering": "no",
          },
        });
      }

      if (method === "POST" && pathname === "/api/server/action") {
        let body: Record<string, unknown>;
        try {
          body = await readJsonBody(req);
        } catch (err) {
          return jsonResponse({ ok: false, error: err instanceof Error ? err.message : "Invalid body" }, 400);
        }
        const mapped = mapServerAction(body);
        if (!mapped) {
          return jsonResponse({ ok: false, error: "Unsupported server action" }, 400);
        }
        try {
          const result = await backend.request(mapped.ipcAction, mapped.payload);
          return actionResultResponse(result);
        } catch (err) {
          return jsonResponse({ ok: false, error: err instanceof Error ? err.message : String(err) }, 500);
        }
      }

      const taskActionMatch = /^\/api\/tasks\/([^/]+)\/action$/.exec(pathname);
      if (method === "POST" && taskActionMatch) {
        let taskId: string;
        try {
          taskId = decodeURIComponent(taskActionMatch[1]);
        } catch {
          return jsonResponse({ ok: false, error: "Invalid task id" }, 400);
        }
        if (!isValidTaskId(taskId)) {
          return jsonResponse({ ok: false, error: "Invalid task id" }, 400);
        }
        let body: Record<string, unknown>;
        try {
          body = await readJsonBody(req);
        } catch (err) {
          return jsonResponse({ ok: false, error: err instanceof Error ? err.message : "Invalid body" }, 400);
        }
        const mapped = mapTaskAction(taskId, body);
        if (!mapped) {
          return jsonResponse({ ok: false, error: "Unsupported or invalid task action" }, 400);
        }
        try {
          const result = await backend.request(mapped.ipcAction, mapped.payload);
          return actionResultResponse(result);
        } catch (err) {
          return jsonResponse({ ok: false, error: err instanceof Error ? err.message : String(err) }, 500);
        }
      }

      const taskDetailMatch = /^\/api\/tasks\/([^/]+)$/.exec(pathname);
      if (method === "GET" && taskDetailMatch) {
        let taskId: string;
        try {
          taskId = decodeURIComponent(taskDetailMatch[1]);
        } catch {
          return jsonResponse({ ok: false, error: "Invalid task id" }, 400);
        }
        if (!isValidTaskId(taskId)) {
          return jsonResponse({ ok: false, error: "Invalid task id" }, 400);
        }
        try {
          const snapshot = await backend.getSnapshot();
          const task = snapshot.tasks.find((item) => item.id === taskId);
          if (!task) {
            return jsonResponse({ ok: false, error: `Task ${taskId} not found` }, 404);
          }
          const drafts = snapshot.drafts.filter((draft) => draft.task_id === taskId);
          const runResult = readSafeTaskRunResult(backend.runsDir, taskId);
          const screenshots = resolveSafeTaskScreenshots(backend.runsDir, taskId);
          const hasReport = hasSafeTaskReport(backend.runsDir, taskId);

          const [commentsRes, convoRes, decisionRes] = await Promise.all([
            backend.request("get_task_comments", { task_id: taskId }).catch(() => null),
            backend.request("get_task_conversation", { task_id: taskId }).catch(() => null),
            backend.request("get_decision_log", { task_id: taskId }).catch(() => null),
          ]);

          const comments =
            commentsRes?.ok && commentsRes.data ? (commentsRes.data as TaskCommentsResponse) : null;
          const conversation =
            convoRes?.ok && convoRes.data && Array.isArray((convoRes.data as { messages?: unknown }).messages)
              ? ((convoRes.data as { messages: FollowupMessage[] }).messages)
              : [];
          const decisionLog =
            decisionRes?.ok &&
            decisionRes.data &&
            Array.isArray((decisionRes.data as { entries?: unknown }).entries)
              ? ((decisionRes.data as { entries: WebDecisionLogEntry[] }).entries)
              : [];

          const payload: WebTaskDetailPayload = {
            ok: true,
            demo_mode: backend.demoMode,
            task,
            drafts,
            run_result: runResult,
            screenshots,
            has_report: hasReport,
            report_url: hasReport ? encodeRunAssetUrl(taskId, "index.html") : null,
            comments,
            conversation,
            decision_log: decisionLog,
          };
          return jsonResponse(payload);
        } catch (err) {
          return jsonResponse({ ok: false, error: err instanceof Error ? err.message : String(err) }, 500);
        }
      }

      const draftActionMatch = /^\/api\/drafts\/(\d+)\/(approve|dismiss|regenerate)$/.exec(pathname);
      if (method === "POST" && draftActionMatch) {
        const draftId = Number(draftActionMatch[1]);
        const actionName = draftActionMatch[2];
        if (!Number.isSafeInteger(draftId) || draftId <= 0) {
          return jsonResponse({ ok: false, error: "Invalid draft id" }, 400);
        }
        let body: Record<string, unknown>;
        try {
          body = await readJsonBody(req);
        } catch (err) {
          return jsonResponse({ ok: false, error: err instanceof Error ? err.message : "Invalid body" }, 400);
        }
        const ipcAction: IpcAction =
          actionName === "approve"
            ? "approve_draft"
            : actionName === "dismiss"
              ? "dismiss_draft"
              : "regenerate_draft";
        const payload: Record<string, unknown> = { id: draftId };
        if (actionName === "approve" && typeof body.body === "string") {
          payload.body = body.body;
        }
        if (actionName === "regenerate" && typeof body.instruction === "string") {
          payload.instruction = body.instruction;
        }
        try {
          const result = await backend.request(ipcAction, payload);
          return actionResultResponse(result);
        } catch (err) {
          return jsonResponse({ ok: false, error: err instanceof Error ? err.message : String(err) }, 500);
        }
      }

      if (method === "GET" && pathname.startsWith("/runs/")) {
        const rest = pathname.slice("/runs/".length);
        const slashIdx = rest.indexOf("/");
        const rawTaskId = slashIdx === -1 ? rest : rest.slice(0, slashIdx);
        let taskId: string;
        try {
          taskId = decodeURIComponent(rawTaskId);
        } catch {
          return new Response("Not Found", { status: 404 });
        }
        if (!isValidTaskId(taskId)) {
          return new Response("Not Found", { status: 404 });
        }
        if (slashIdx === -1 || rest.slice(slashIdx + 1) === "") {
          return Response.redirect(encodeRunAssetUrl(taskId, "index.html"), 302);
        }
        const rawRelPath = rest.slice(slashIdx + 1);
        return serveSafeRunAsset(backend.runsDir, taskId, rawRelPath);
      }

      return jsonResponse({ ok: false, error: "Not Found" }, 404);
    },
  });

  const boundPort = server.port ?? options.port;
  const { localUrl, lanUrls } = discoverAccessibleUrls(options.host, boundPort);
  options.log?.(
    `Web Console listening on ${localUrl}${lanUrls.length > 0 ? ` (LAN: ${lanUrls.join(", ")})` : ""}`
  );

  return {
    host: options.host,
    port: boundPort,
    localUrl,
    lanUrls,
    stop() {
      clearInterval(keepaliveTimer);
      unsubscribeBackend();
      for (const controller of sseClients) {
        try {
          controller.close();
        } catch {}
      }
      sseClients.clear();
      try {
        server.stop(true);
      } catch {}
      backend.close?.();
    },
  };
}
