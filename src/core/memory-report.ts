import type { K9Database } from "./db";
import { stoppedAtLimit } from "./memory-agent";
import { memoryHold } from "./memory-hold";
import type { K9Config, MemoryBatch, MemoryBatchSummary, MemoryEntry, MemoryReport, MemoryUndo } from "./types";
import { formatUsd } from "./usage";

const BATCHES_SHOWN = 30;

export function summarizeMemoryBatch(db: K9Database, { changes, ...batch }: MemoryBatch): MemoryBatchSummary {
  return {
    ...batch,
    cost_usd: db.apiUsageTotals("session_id = ?", batch.session_id).cost_usd,
    stopped: stoppedAtLimit(batch),
    changes: changes.map(({ op, memory_id, refused, reason, after }) => ({
      op,
      memory_id,
      refused,
      reason,
      status: after?.status ?? null,
      text: after?.text ?? "",
    })),
  };
}

export function memoryReport(config: K9Config, db: K9Database, memoryId: number, paused: boolean): MemoryReport {
  const only = db.getMemory(memoryId);
  return {
    enabled: config.memory.enabled,
    waiting: config.memory.enabled ? memoryHold(config, db, paused) : null,
    projects: config.projects
      .filter((project) => !memoryId || project.id === only?.project_id)
      .map((project) => ({
        id: project.id,
        name: project.name,
        entries: only ? [only] : db.listMemories(project.id),
        batches: (only ? db.listMemoryBatchesOf(memoryId) : db.listMemoryBatches(project.id, BATCHES_SHOWN)).map((batch) =>
          summarizeMemoryBatch(db, batch)
        ),
      })),
  };
}

export function describeMemoryBatch(batch: MemoryBatchSummary): string {
  const read = batch.kind === "audit" ? "audit" : `read ${batch.episodes} failed commands and ${batch.lines} typed lines`;
  const applied = batch.changes.filter((change) => !change.refused);
  const count = (op: string, status?: string) =>
    applied.filter((change) => change.op === op && (!status || change.status === status)).length;
  const outcome = batch.error
    ? `failed: ${batch.error}`
    : [
        `${count("add", "active")} added`,
        `${count("add", "watch")} watched`,
        `${count("update")} updated`,
        `${count("retire")} retired`,
        `${batch.changes.length - applied.length} refused`,
      ].join(", ");
  return `${read}, ${outcome} (${formatUsd(batch.cost_usd)})`;
}

function localTime(iso: string): string {
  return new Date(iso).toLocaleString("sv-SE").slice(0, 16);
}

function entryLine(entry: MemoryEntry): string {
  const facts = [entry.topic, entry.repo_key ?? "all repositories", entry.source === "maintainer" ? "your words" : "runs"];
  return `  m${entry.id} [${facts.join(", ")}] ${entry.text}${entry.hold ? `\n      held back: ${entry.hold}` : ""}`;
}

export function printMemoryReport(report: MemoryReport, all: boolean): void {
  console.log(
    report.enabled
      ? "Agent memory is on"
      : "Agent memory is off. Settings > General in K9.app, or [memory] enabled = true in config.toml, turns it on"
  );
  if (report.waiting) {
    console.log(`Nothing new is learned for now. ${report.waiting.text}`);
  }
  for (const project of report.projects) {
    const listed = (status: MemoryEntry["status"]) => project.entries.filter((entry) => entry.status === status);
    const groups: Array<[string, MemoryEntry[]]> = [
      [report.enabled ? "In use" : "Kept, not in use", listed("active")],
      ["Watched, not given to agents", listed("watch")],
      ...(all ? [["Retired", listed("retired")] as [string, MemoryEntry[]]] : []),
    ];
    console.log(`\n${project.name} (${project.id})`);
    for (const [title, entries] of groups) {
      console.log(`${title}: ${entries.length}`);
      for (const entry of entries) {
        console.log(entryLine(entry));
      }
    }
    const batches = project.batches.slice(0, all ? undefined : 1);
    console.log(batches.length > 0 ? (all ? "Batches:" : "Last batch:") : "Nothing learned yet");
    for (const batch of batches) {
      console.log(`  ${batch.id}  ${localTime(batch.created_at)}  ${describeMemoryBatch(batch)}${batch.undone_at ? ", undone" : ""}`);
    }
  }
}

export function printMemoryUndo(undo: MemoryUndo): void {
  const parts = [
    [undo.removed, "removed"],
    [undo.restored, "restored"],
  ] as Array<[number[], string]>;
  const outcome = parts.filter(([ids]) => ids.length > 0).map(([ids, what]) => `${ids.map((id) => `m${id}`).join(", ")} ${what}`);
  console.log(`Undid batch ${undo.batch_id}: ${outcome.join("; ") || "nothing to take back"}`);
  for (const { memory_id, batch_id, retired } of undo.kept) {
    console.log(
      retired
        ? `m${memory_id} is already retired`
        : `Kept m${memory_id}, because batch ${batch_id} built on it. Undo batch ${batch_id}, then batch ${undo.batch_id} once more, to take it back too.`
    );
  }
}

export function printMemoryEntry(report: MemoryReport, id: number): boolean {
  for (const project of report.projects) {
    const entry = project.entries.find((item) => item.id === id);
    if (!entry) continue;
    console.log(`m${entry.id} ${entry.status}, ${project.name}, ${entry.repo_key ?? "all repositories"}, topic ${entry.topic}`);
    console.log(entry.text);
    if (entry.detail) {
      console.log(entry.detail);
    }
    if (entry.hold) {
      console.log(`Held back: ${entry.hold}`);
    }
    if (entry.status === "active" && entry.active_since) {
      console.log(`In use since ${localTime(entry.active_since)}, ${entry.shown} runs since`);
    }
    if (entry.trap) {
      console.log(`Failure it prevents: ${entry.trap} (came back in ${entry.recurred} runs)`);
    }
    console.log("Evidence:");
    for (const item of entry.evidence) {
      console.log(`  ${localTime(item.at)}  ${item.kind === "line" ? "you" : "run"}  ${item.task_id ?? "-"}  ${item.text}`);
    }
    console.log("Changes:");
    for (const batch of project.batches.toReversed()) {
      for (const change of batch.changes.filter((item) => item.memory_id === id && !item.refused)) {
        console.log(`  batch ${batch.id}  ${localTime(batch.created_at)}  ${change.op}${change.reason ? `: ${change.reason}` : ""}`);
      }
    }
    return true;
  }
  return false;
}
