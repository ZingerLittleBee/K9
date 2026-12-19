import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { hasGitHubItem } from "./projects";
import { getRunDir } from "./prompts";
import {
  resolveDisplayScreenshots,
  type DisplayScreenshotPhase,
  type ResolveDisplayScreenshotsOptions,
} from "./screenshots";
import type { RunResult, TaskRecord } from "./types";

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function imageHref(path: string): string {
  return escapeHtml(path.split("/").map(encodeURIComponent).join("/"));
}

type BadgeTone = "success" | "warn" | "danger" | "info";

function badgeTone(status: string): BadgeTone {
  switch (status) {
    case "ready_to_merge":
    case "took_over_and_fixed":
    case "reproduced":
      return "success";
    case "needs_device":
    case "needs_review":
    case "needs_info":
      return "warn";
    case "close_recommended":
    case "security_blocked":
    case "failed":
      return "danger";
    default:
      return "info";
  }
}

export interface RenderReportOptions extends ResolveDisplayScreenshotsOptions {
  deviceInstallCommand?: string | null;
  decisionAfterRun?: string | null;
}

export function renderHtmlReport(
  task: TaskRecord,
  result: RunResult,
  options: RenderReportOptions = {}
): string {
  const { deviceInstallCommand, decisionAfterRun, ...screenshotOptions } = options;
  const runDir = getRunDir(task.id);
  const reportPath = join(runDir, "index.html");
  const tone = badgeTone(result.status);
  const fixes = result.fixes_applied_by_agent || [];
  const checks = result.checks || [];

  const resolved = resolveDisplayScreenshots(runDir, {
    ...screenshotOptions,
    currentResult: result,
  });
  const validPairs = resolved.pairs;
  const pairedPaths = new Set<string>();
  for (const pair of validPairs) {
    pairedPaths.add(pair.before);
    pairedPaths.add(pair.after);
  }
  const shotByPath = new Map(resolved.screenshots.map((shot) => [shot.path, shot]));
  const unpaired = (phase: DisplayScreenshotPhase) =>
    resolved.screenshots.filter((shot) => shot.phase === phase && !pairedPaths.has(shot.path));
  const shotGroups = [
    { title: "Before", shots: unpaired("before") },
    { title: "After", shots: unpaired("after") },
    { title: "Other", shots: unpaired("other") },
  ].filter((group) => group.shots.length > 0);
  const pairFigure = (side: "Before" | "After", path: string, pairLabel: string) => {
    const caption = shotByPath.get(path)?.caption;
    const phaseClass = side === "Before" ? "before" : "after";
    return `<figure class="pair-figure">
                            <div class="figure-head"><span class="phase-tag ${phaseClass}">${side}</span></div>
                            <a class="shot-link" href="${imageHref(path)}" target="_blank" rel="noopener noreferrer"><img src="${imageHref(path)}" alt="${side}: ${escapeHtml(pairLabel)}" loading="lazy" /></a>
                            <figcaption>${escapeHtml(caption || path)}</figcaption>
                          </figure>`;
  };
  const baselineHtml = resolved.baselineSkipReason
    ? `<div class="banner info">
            <strong>No Before Screenshot</strong>
            <p>${escapeHtml(resolved.baselineSkipReason)}</p>
          </div>`
    : resolved.missingBaseline
      ? `<div class="banner warn">
            <strong>No Before Screenshot Was Captured</strong>
            <p>These screenshots show only the state after the change, so there is no before/after comparison.</p>
          </div>`
      : "";

  const fixesHtml =
    fixes.length > 0
      ? `<section class="card">
          <h2>Agent Fixes Applied</h2>
          <ul class="fixes-list">${fixes.map((f) => `<li>${escapeHtml(f)}</li>`).join("")}</ul>
        </section>`
      : "";

  const checksHtml =
    checks.length > 0
      ? `<section class="card">
          <h2>Verification Checks</h2>
          <table class="checks-table">
            <thead><tr><th>Check</th><th>Result</th><th>Notes</th></tr></thead>
            <tbody>
              ${checks
                .map((c) => {
                  const notes = (c.notes || "").trim();
                  return `<tr>
                    <td data-label="Check">${escapeHtml(c.name)}</td>
                    <td data-label="Result"><span class="pill ${c.passed ? "pass" : "fail"}">${c.passed ? "PASS" : "FAIL"}</span></td>
                    <td data-label="Notes"${notes ? "" : ' data-empty="true"'}>${escapeHtml(notes)}</td>
                  </tr>`;
                })
                .join("")}
            </tbody>
          </table>
        </section>`
      : "";

  const shotsHtml =
    resolved.visualChangeFalse
      ? `<section class="card">
          <h2>Visual Verification</h2>
          <div class="banner info">
            <strong>Non-Visual Change (Simulator Screenshots Skipped)</strong>
            <p>${escapeHtml(
              resolved.visualSkipReason ||
                (result.visual_skip_reason || "").trim() ||
                "No observable UI change; verified via deterministic checks and runtime/log evidence."
            )}</p>
          </div>
        </section>`
      : validPairs.length > 0 || shotGroups.length > 0 || baselineHtml
        ? `<section class="card">
          <h2>Simulator Screenshots</h2>
          ${baselineHtml}
          ${
            validPairs.length > 0
              ? `<div class="pairs">
                  ${validPairs
                    .map(
                      (p) => `<div class="pair">
                        <div class="pair-label">${escapeHtml(p.label)}</div>
                        <div class="pair-grid">
                          ${pairFigure("Before", p.before, p.label)}
                          ${pairFigure("After", p.after, p.label)}
                        </div>
                      </div>`
                    )
                    .join("")}
                </div>`
              : ""
          }
          ${shotGroups
            .map(
              (group) => `<div class="shot-group">
                  <h3>${validPairs.length > 0 ? `Unpaired ${group.title.toLowerCase()}` : group.title}</h3>
                  <div class="shots">
                    ${group.shots
                      .map(
                        (s) => `<figure>
                          <a class="shot-link" href="${imageHref(s.path)}" target="_blank" rel="noopener noreferrer"><img src="${imageHref(s.path)}" alt="${escapeHtml(s.caption || s.filename)}" loading="lazy" /></a>
                          <figcaption>${escapeHtml(s.caption || s.filename)}</figcaption>
                        </figure>`
                      )
                      .join("")}
                  </div>
                </div>`
            )
            .join("")}
        </section>`
        : "";

  const deviceBanner = result.needs_physical_device
    ? `<div class="banner warn">
        <strong>Physical Device Verification Recommended</strong>
        ${
          deviceInstallCommand
            ? `<p>This change touches hardware-only capabilities. Install from the worktree onto a connected iPhone with:</p>
        <pre>cd ${escapeHtml(task.worktree_path || ".")} &amp;&amp; ${escapeHtml(deviceInstallCommand)}</pre>`
            : `<p>This change touches hardware-only capabilities. Verify it on a connected iPhone before merging.</p>`
        }
      </div>`
    : "";

  const decisionBanner =
    decisionAfterRun?.trim() &&
    result.status !== "failed" &&
    result.status !== "close_recommended" &&
    result.status !== "security_blocked"
      ? `<div class="banner warn">
        <strong>Waits for Your Decision</strong>
        <p>K9 ran this PR so you can judge it from this report${resolved.all.length > 0 ? " and its screenshots" : ""}. It continues (verification, pushing its fixes) only after you approve the PR.</p>
        <p>${escapeHtml(decisionAfterRun.trim())}</p>
      </div>`
      : "";

  const detailsHtml = result.details_markdown
    ? `<section class="card">
        <h2>Detailed Notes</h2>
        <pre class="notes">${escapeHtml(result.details_markdown)}</pre>
      </section>`
    : "";

  const githubItem = hasGitHubItem(task);

  const draftHtml = githubItem && result.draft_github_comment
    ? `<section class="card">
        <h2>Draft GitHub Comment (Pending Approval)</h2>
        <pre class="notes">${escapeHtml(result.draft_github_comment)}</pre>
      </section>`
    : "";

  const html = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover" />
  <meta name="color-scheme" content="light dark" />
  <title>K9 Report · ${escapeHtml(task.id)}</title>
  <style>
    :root {
      --bg: #f6f7f9;
      --card-bg: #ffffff;
      --surface-subtle: #f8fafc;
      --table-head-bg: #f1f3f6;
      --border: #e2e6ec;
      --border-subtle: #edf0f4;
      --text: #161b22;
      --text-muted: #4b5563;
      --link: #0f62fe;
      --code-inline-bg: #eef1f5;
      --code-inline-fg: #1f2937;
      --pre-bg: #111827;
      --pre-fg: #e5e7eb;
      --pre-border: #1f2937;
      --pass-bg: #ecfdf3;
      --pass-fg: #0f7b4c;
      --fail-bg: #fef3f2;
      --fail-fg: #b42318;
      --warn-bg: #fff8e6;
      --warn-fg: #734400;
      --warn-border: #f4d58d;
      --warn-badge-fg: #9a5b00;
      --info-bg: #eef4ff;
      --info-fg: #1d3a8a;
      --info-border: #c7d7fe;
      --info-badge-fg: #0f62fe;
      --phase-before-bg: #eef1f5;
      --phase-before-fg: #374151;
      --phase-after-bg: #ecfdf3;
      --phase-after-fg: #0f7b4c;
      --shadow: 0 1px 2px rgba(16, 24, 40, 0.04);
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #111214;
        --card-bg: #1b1c1f;
        --surface-subtle: #222428;
        --table-head-bg: #26282e;
        --border: #2e3138;
        --border-subtle: #272a30;
        --text: #f0f2f5;
        --text-muted: #9ca3af;
        --link: #6ea8fe;
        --code-inline-bg: #2a2d34;
        --code-inline-fg: #e5e7eb;
        --pre-bg: #0d0e11;
        --pre-fg: #e5e7eb;
        --pre-border: #2e3138;
        --pass-bg: rgba(16, 185, 129, 0.16);
        --pass-fg: #6ee7b7;
        --fail-bg: rgba(239, 68, 68, 0.18);
        --fail-fg: #fca5a5;
        --warn-bg: rgba(245, 158, 11, 0.14);
        --warn-fg: #fcd34d;
        --warn-border: rgba(245, 158, 11, 0.34);
        --warn-badge-fg: #fcd34d;
        --info-bg: rgba(59, 130, 246, 0.15);
        --info-fg: #93c5fd;
        --info-border: rgba(59, 130, 246, 0.34);
        --info-badge-fg: #93c5fd;
        --phase-before-bg: rgba(156, 163, 175, 0.16);
        --phase-before-fg: #d1d5db;
        --phase-after-bg: rgba(16, 185, 129, 0.16);
        --phase-after-fg: #6ee7b7;
        --shadow: 0 1px 3px rgba(0, 0, 0, 0.28);
      }
    }
    *, *::before, *::after { box-sizing: border-box; }
    html { -webkit-text-size-adjust: 100%; }
    body {
      margin: 0;
      padding: max(32px, calc(16px + env(safe-area-inset-top))) max(24px, calc(16px + env(safe-area-inset-right))) max(64px, calc(32px + env(safe-area-inset-bottom))) max(24px, calc(16px + env(safe-area-inset-left)));
      background: var(--bg);
      color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, sans-serif;
      font-size: clamp(14.5px, 0.25vw + 13.8px, 15.5px);
      line-height: 1.6;
      overflow-wrap: break-word;
    }
    .wrap {
      width: 100%;
      max-width: 980px;
      margin: 0 auto;
      display: flex;
      flex-direction: column;
      gap: 20px;
      min-width: 0;
    }
    .card {
      background: var(--card-bg);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 24px 28px;
      box-shadow: var(--shadow);
      min-width: 0;
      max-width: 100%;
    }
    h1 {
      margin: 10px 0 8px;
      font-size: clamp(19px, 2.2vw + 11px, 24px);
      line-height: 1.3;
      letter-spacing: -0.015em;
      overflow-wrap: anywhere;
    }
    h2 {
      margin: 0 0 14px;
      font-size: clamp(15.5px, 0.9vw + 12.5px, 17px);
      line-height: 1.35;
      letter-spacing: -0.01em;
    }
    h3 {
      margin: 0 0 10px;
      font-size: 13.5px;
      font-weight: 600;
      color: var(--text-muted);
    }
    .summary {
      margin: 0 0 12px;
      color: var(--text);
      overflow-wrap: anywhere;
    }
    .meta {
      display: flex;
      flex-wrap: wrap;
      gap: 8px 16px;
      font-size: 13px;
      color: var(--text-muted);
      margin-top: 10px;
      min-width: 0;
    }
    .meta-item {
      display: inline-flex;
      flex-wrap: wrap;
      align-items: baseline;
      gap: 4px;
      min-width: 0;
      max-width: 100%;
      overflow-wrap: anywhere;
    }
    .meta-item strong {
      color: var(--text);
      font-weight: 600;
    }
    code {
      font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
      font-size: 0.9em;
      background: var(--code-inline-bg);
      color: var(--code-inline-fg);
      padding: 1px 6px;
      border-radius: 5px;
      overflow-wrap: anywhere;
      word-break: break-word;
    }
    .badge {
      display: inline-block;
      padding: 4px 10px;
      border-radius: 999px;
      font-size: 12px;
      font-weight: 700;
      letter-spacing: 0.01em;
    }
    .badge.success { background: var(--pass-bg); color: var(--pass-fg); }
    .badge.warn { background: var(--warn-bg); color: var(--warn-badge-fg); }
    .badge.danger { background: var(--fail-bg); color: var(--fail-fg); }
    .badge.info { background: var(--info-bg); color: var(--info-badge-fg); }
    .fixes-list {
      margin: 0;
      padding-left: 20px;
    }
    .fixes-list li {
      overflow-wrap: anywhere;
    }
    .fixes-list li + li {
      margin-top: 6px;
    }
    .checks-table {
      width: 100%;
      border-collapse: collapse;
      font-size: 14px;
    }
    .checks-table th,
    .checks-table td {
      text-align: left;
      padding: 10px 12px;
      border-bottom: 1px solid var(--border);
      vertical-align: top;
      overflow-wrap: anywhere;
    }
    .checks-table th {
      background: var(--table-head-bg);
      color: var(--text-muted);
      font-size: 12px;
      font-weight: 600;
      text-transform: uppercase;
      letter-spacing: 0.03em;
    }
    .checks-table td:nth-child(2),
    .checks-table th:nth-child(2) {
      white-space: nowrap;
      width: 1%;
    }
    .checks-table tbody tr:last-child td {
      border-bottom: 0;
    }
    .pill {
      display: inline-block;
      padding: 2px 8px;
      border-radius: 999px;
      font-size: 11.5px;
      font-weight: 700;
      letter-spacing: 0.02em;
    }
    .pill.pass { background: var(--pass-bg); color: var(--pass-fg); }
    .pill.fail { background: var(--fail-bg); color: var(--fail-fg); }
    .shots {
      display: grid;
      grid-template-columns: repeat(auto-fill, minmax(min(220px, 100%), 1fr));
      gap: 16px;
    }
    .pairs {
      display: flex;
      flex-direction: column;
      gap: 16px;
      margin-bottom: 16px;
    }
    .pairs:last-child {
      margin-bottom: 0;
    }
    .shot-group {
      margin-bottom: 16px;
    }
    .shot-group:last-child {
      margin-bottom: 0;
    }
    .card > .banner {
      margin-bottom: 16px;
    }
    .card > .banner:last-child {
      margin-bottom: 0;
    }
    .pair {
      background: var(--surface-subtle);
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 12px;
      min-width: 0;
    }
    .pair-label {
      font-size: 13.5px;
      font-weight: 600;
      margin-bottom: 10px;
      color: var(--text);
      overflow-wrap: anywhere;
    }
    .pair-grid {
      display: grid;
      grid-template-columns: repeat(2, minmax(0, 1fr));
      gap: 12px;
    }
    figure {
      margin: 0;
      background: var(--surface-subtle);
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 10px;
      min-width: 0;
    }
    .pair-figure {
      background: var(--card-bg);
    }
    .figure-head {
      display: flex;
      align-items: center;
      margin-bottom: 8px;
    }
    .phase-tag {
      display: inline-block;
      padding: 2px 8px;
      border-radius: 999px;
      font-size: 11.5px;
      font-weight: 700;
      letter-spacing: 0.02em;
    }
    .phase-tag.before {
      background: var(--phase-before-bg);
      color: var(--phase-before-fg);
    }
    .phase-tag.after {
      background: var(--phase-after-bg);
      color: var(--phase-after-fg);
    }
    .shot-link {
      display: block;
      border-radius: 6px;
      overflow: hidden;
      -webkit-tap-highlight-color: transparent;
    }
    figure img {
      width: 100%;
      max-width: 100%;
      height: auto;
      border-radius: 6px;
      border: 1px solid var(--border-subtle);
      display: block;
    }
    figcaption {
      margin-top: 8px;
      font-size: 12.5px;
      color: var(--text-muted);
      overflow-wrap: anywhere;
    }
    pre {
      margin: 10px 0 0;
      max-width: 100%;
      background: var(--pre-bg);
      color: var(--pre-fg);
      border: 1px solid var(--pre-border);
      padding: 12px 14px;
      border-radius: 8px;
      overflow-x: auto;
      -webkit-overflow-scrolling: touch;
      font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
      font-size: 13px;
      line-height: 1.5;
    }
    pre.notes {
      margin: 0;
      background: var(--surface-subtle);
      color: var(--text);
      border: 1px solid var(--border);
      white-space: pre-wrap;
      overflow-wrap: anywhere;
      word-break: break-word;
      font-family: inherit;
      font-size: 14px;
      line-height: 1.6;
    }
    .banner {
      border-radius: 10px;
      padding: 16px 20px;
      border: 1px solid var(--warn-border);
      background: var(--warn-bg);
      color: var(--warn-fg);
      min-width: 0;
      max-width: 100%;
      overflow-wrap: anywhere;
    }
    .banner strong {
      display: block;
      font-size: 14.5px;
    }
    .banner p {
      margin: 6px 0 0;
    }
    .banner.info {
      border-color: var(--info-border);
      background: var(--info-bg);
      color: var(--info-fg);
    }
    a {
      color: var(--link);
      text-decoration: none;
      overflow-wrap: anywhere;
    }
    a:hover {
      text-decoration: underline;
    }
    a:focus-visible {
      outline: 2px solid var(--link);
      outline-offset: 2px;
      border-radius: 4px;
    }
    @media (max-width: 768px) {
      body {
        padding: max(20px, calc(12px + env(safe-area-inset-top))) max(16px, calc(12px + env(safe-area-inset-right))) max(48px, calc(24px + env(safe-area-inset-bottom))) max(16px, calc(12px + env(safe-area-inset-left)));
      }
      .wrap {
        gap: 16px;
      }
      .card {
        padding: 20px;
      }
    }
    @media (max-width: 640px) {
      body {
        padding: max(14px, env(safe-area-inset-top)) max(12px, env(safe-area-inset-right)) max(40px, env(safe-area-inset-bottom)) max(12px, env(safe-area-inset-left));
      }
      .wrap {
        gap: 14px;
      }
      .card {
        padding: 16px;
        border-radius: 10px;
      }
      .meta {
        gap: 8px 12px;
      }
      .banner {
        padding: 14px;
      }
      pre {
        padding: 12px;
        font-size: 12.5px;
      }
      pre.notes {
        padding: 12px 14px;
        font-size: 13.5px;
      }
      .checks-table,
      .checks-table tbody {
        display: block;
        width: 100%;
      }
      .checks-table thead {
        display: none;
      }
      .checks-table tbody {
        display: flex;
        flex-direction: column;
        gap: 10px;
      }
      .checks-table tr {
        display: grid;
        grid-template-columns: minmax(0, 1fr) auto;
        gap: 8px 10px;
        align-items: start;
        padding: 12px 14px;
        border: 1px solid var(--border);
        border-radius: 10px;
        background: var(--surface-subtle);
      }
      .checks-table td {
        display: block;
        padding: 0;
        border: 0;
        min-width: 0;
      }
      .checks-table td:nth-child(1) {
        grid-column: 1;
        font-weight: 600;
        color: var(--text);
      }
      .checks-table td:nth-child(2) {
        grid-column: 2;
        justify-self: end;
        width: auto;
      }
      .checks-table td:nth-child(3) {
        grid-column: 1 / -1;
        padding-top: 8px;
        border-top: 1px solid var(--border-subtle);
        color: var(--text-muted);
        font-size: 13.5px;
      }
      .checks-table td:nth-child(3)::before {
        content: attr(data-label);
        display: block;
        font-size: 11px;
        font-weight: 600;
        text-transform: uppercase;
        letter-spacing: 0.04em;
        color: var(--text-muted);
        margin-bottom: 2px;
      }
      .checks-table td[data-empty="true"] {
        display: none;
      }
      .pair {
        padding: 10px;
      }
      .pair-grid {
        grid-template-columns: minmax(0, 1fr);
        gap: 10px;
      }
      .shots {
        grid-template-columns: minmax(0, 1fr);
        gap: 12px;
      }
    }
  </style>
</head>
<body>
  <div class="wrap">
    <header class="card">
      <span class="badge ${tone}">${escapeHtml(result.status)}</span>
      <h1>${escapeHtml(task.id.toUpperCase())}: ${escapeHtml(task.title)}</h1>
      ${result.summary ? `<p class="summary">${escapeHtml(result.summary)}</p>` : ""}
      <div class="meta">
        ${githubItem ? `<span class="meta-item"><strong>GitHub:</strong> <a href="${escapeHtml(task.url)}" target="_blank" rel="noopener noreferrer">#${task.number}</a></span>` : ""}
        ${!githubItem && task.branch_name ? `<span class="meta-item"><strong>Branch:</strong> <code>${escapeHtml(task.branch_name)}</code></span>` : ""}
        <span class="meta-item"><strong>Author:</strong> ${escapeHtml(task.author)}</span>
        <span class="meta-item"><strong>Engine:</strong> ${escapeHtml(result.engine || task.engine || "unknown")}</span>
        ${task.simulator_udid ? `<span class="meta-item"><strong>Simulator:</strong> <code>${escapeHtml(task.simulator_udid)}</code></span>` : ""}
        ${task.worktree_path ? `<span class="meta-item"><strong>Worktree:</strong> <code>${escapeHtml(task.worktree_path)}</code></span>` : ""}
      </div>
    </header>
    ${decisionBanner}
    ${deviceBanner}
    ${fixesHtml}
    ${checksHtml}
    ${shotsHtml}
    ${detailsHtml}
    ${draftHtml}
  </div>
</body>
</html>`;

  writeFileSync(reportPath, html, "utf8");
  return reportPath;
}
