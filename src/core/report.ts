import { existsSync, writeFileSync } from "node:fs";
import { basename, isAbsolute, join } from "node:path";
import { getRunDir } from "./prompts";
import type { RunResult, TaskRecord } from "./types";

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function badgeColor(status: string): { bg: string; fg: string } {
  switch (status) {
    case "ready_to_merge":
    case "took_over_and_fixed":
    case "reproduced":
      return { bg: "#ecfdf3", fg: "#0f7b4c" };
    case "needs_device":
    case "needs_review":
    case "needs_info":
      return { bg: "#fff8e6", fg: "#9a5b00" };
    case "close_recommended":
    case "security_blocked":
    case "failed":
      return { bg: "#fef3f2", fg: "#b42318" };
    default:
      return { bg: "#eef4ff", fg: "#0f62fe" };
  }
}

export function renderHtmlReport(task: TaskRecord, result: RunResult): string {
  const runDir = getRunDir(task.id);
  const reportPath = join(runDir, "index.html");
  const badge = badgeColor(result.status);
  const fixes = result.fixes_applied_by_agent || [];
  const checks = result.checks || [];

  const seenShots = new Set<string>();
  const screenshots: Array<{ label: string; src: string }> = [];
  const pushShot = (raw: string | undefined, label: string) => {
    if (!raw || !raw.trim()) {
      return;
    }
    const candidate = isAbsolute(raw) ? raw : join(runDir, raw);
    if (!existsSync(candidate)) {
      return;
    }
    const name = basename(candidate);
    if (seenShots.has(name)) {
      return;
    }
    seenShots.add(name);
    screenshots.push({ label, src: name });
  };
  for (const check of checks) {
    pushShot(check.screenshot, check.name);
  }
  for (const shot of result.screenshots || []) {
    pushShot(shot, basename(shot));
  }

  const validPairs: Array<{ before: string; after: string; label: string }> = [];
  const pairedNames = new Set<string>();
  for (const pair of result.screenshot_pairs || []) {
    if (!pair?.before || !pair?.after) {
      continue;
    }
    const beforePath = isAbsolute(pair.before) ? pair.before : join(runDir, pair.before);
    const afterPath = isAbsolute(pair.after) ? pair.after : join(runDir, pair.after);
    if (!existsSync(beforePath) || !existsSync(afterPath)) {
      continue;
    }
    const beforeName = basename(beforePath);
    const afterName = basename(afterPath);
    pairedNames.add(beforeName);
    pairedNames.add(afterName);
    validPairs.push({
      before: beforeName,
      after: afterName,
      label: (pair.label || "").trim() || `${beforeName} -> ${afterName}`,
    });
  }
  const unpairedScreenshots = screenshots.filter((s) => !pairedNames.has(s.src));

  const fixesHtml =
    fixes.length > 0
      ? `<section class="card">
          <h2>Agent Fixes Applied</h2>
          <ul>${fixes.map((f) => `<li>${escapeHtml(f)}</li>`).join("")}</ul>
        </section>`
      : "";

  const checksHtml =
    checks.length > 0
      ? `<section class="card">
          <h2>Verification Checks</h2>
          <table>
            <thead><tr><th>Check</th><th>Result</th><th>Notes</th></tr></thead>
            <tbody>
              ${checks
                .map(
                  (c) => `<tr>
                    <td>${escapeHtml(c.name)}</td>
                    <td><span class="pill ${c.passed ? "pass" : "fail"}">${c.passed ? "PASS" : "FAIL"}</span></td>
                    <td>${escapeHtml(c.notes || "")}</td>
                  </tr>`
                )
                .join("")}
            </tbody>
          </table>
        </section>`
      : "";

  const shotsHtml =
    result.visual_change === false
      ? `<section class="card">
          <h2>Visual Verification</h2>
          <div class="banner info">
            <strong>Non-Visual Change (Simulator Screenshots Skipped)</strong>
            <p>${escapeHtml(
              (result.visual_skip_reason || "").trim() ||
                "No observable UI change; verified via deterministic checks and runtime/log evidence."
            )}</p>
          </div>
        </section>`
      : validPairs.length > 0 || unpairedScreenshots.length > 0
        ? `<section class="card">
          <h2>Simulator Screenshots</h2>
          ${
            validPairs.length > 0
              ? `<div class="pairs">
                  ${validPairs
                    .map(
                      (p) => `<div class="pair">
                        <div class="pair-label">${escapeHtml(p.label)}</div>
                        <div class="pair-grid">
                          <figure>
                            <a href="${escapeHtml(p.before)}" target="_blank"><img src="${escapeHtml(p.before)}" alt="Before: ${escapeHtml(p.label)}" /></a>
                            <figcaption>Before · ${escapeHtml(p.before)}</figcaption>
                          </figure>
                          <figure>
                            <a href="${escapeHtml(p.after)}" target="_blank"><img src="${escapeHtml(p.after)}" alt="After: ${escapeHtml(p.label)}" /></a>
                            <figcaption>After · ${escapeHtml(p.after)}</figcaption>
                          </figure>
                        </div>
                      </div>`
                    )
                    .join("")}
                </div>`
              : ""
          }
          ${
            unpairedScreenshots.length > 0
              ? `<div class="shots">
                  ${unpairedScreenshots
                    .map(
                      (s) => `<figure>
                        <a href="${escapeHtml(s.src)}" target="_blank"><img src="${escapeHtml(s.src)}" alt="${escapeHtml(s.label)}" /></a>
                        <figcaption>${escapeHtml(s.label)}</figcaption>
                      </figure>`
                    )
                    .join("")}
                </div>`
              : ""
          }
        </section>`
        : "";

  const deviceBanner = result.needs_physical_device
    ? `<div class="banner warn">
        <strong>Physical Device Verification Recommended</strong>
        <p>This change touches hardware-only capabilities. Install from the worktree onto a connected iPhone with:</p>
        <pre>cd ${escapeHtml(task.worktree_path || ".")} &amp;&amp; make install</pre>
      </div>`
    : "";

  const detailsHtml = result.details_markdown
    ? `<section class="card">
        <h2>Detailed Notes</h2>
        <pre class="notes">${escapeHtml(result.details_markdown)}</pre>
      </section>`
    : "";

  const draftHtml = result.draft_github_comment
    ? `<section class="card">
        <h2>Draft GitHub Comment (Pending Approval)</h2>
        <pre class="notes">${escapeHtml(result.draft_github_comment)}</pre>
      </section>`
    : "";

  const html = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>K9 Report · ${escapeHtml(task.id)}</title>
  <style>
    body { margin: 0; padding: 32px 24px 64px; background: #f6f7f9; color: #161b22; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; line-height: 1.6; }
    .wrap { max-width: 980px; margin: 0 auto; display: flex; flex-direction: column; gap: 20px; }
    .card { background: #fff; border: 1px solid #e2e6ec; border-radius: 12px; padding: 24px 28px; }
    h1 { margin: 8px 0 6px; font-size: 24px; }
    h2 { margin: 0 0 12px; font-size: 17px; }
    .meta { display: flex; flex-wrap: wrap; gap: 14px; font-size: 13px; color: #4b5563; margin-top: 10px; }
    .badge { display: inline-block; padding: 4px 10px; border-radius: 999px; font-size: 12px; font-weight: 700; background: ${badge.bg}; color: ${badge.fg}; }
    table { width: 100%; border-collapse: collapse; font-size: 14px; }
    th, td { text-align: left; padding: 10px 12px; border-bottom: 1px solid #e2e6ec; }
    th { background: #f1f3f6; font-size: 12.5px; }
    .pill { display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 12px; font-weight: 700; }
    .pill.pass { background: #ecfdf3; color: #0f7b4c; }
    .pill.fail { background: #fef3f2; color: #b42318; }
    .shots { display: grid; grid-template-columns: repeat(auto-fill, minmax(220px, 1fr)); gap: 16px; }
    .pairs { display: flex; flex-direction: column; gap: 16px; margin-bottom: 16px; }
    .pair { background: #f8fafc; border: 1px solid #e2e6ec; border-radius: 10px; padding: 12px; }
    .pair-label { font-size: 13px; font-weight: 600; margin-bottom: 10px; color: #161b22; }
    .pair-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 12px; }
    figure { margin: 0; background: #f8fafc; border: 1px solid #e2e6ec; border-radius: 10px; padding: 10px; }
    figure img { width: 100%; border-radius: 6px; display: block; }
    figcaption { margin-top: 8px; font-size: 12.5px; color: #4b5563; }
    pre { background: #111827; color: #e5e7eb; padding: 14px 16px; border-radius: 8px; overflow-x: auto; font-size: 13px; }
    pre.notes { background: #f8fafc; color: #161b22; border: 1px solid #e2e6ec; white-space: pre-wrap; font-family: inherit; }
    .banner { border-radius: 10px; padding: 16px 20px; border: 1px solid #f4d58d; background: #fff8e6; color: #734400; }
    .banner.info { border-color: #c7d7fe; background: #eef4ff; color: #1d3a8a; }
    a { color: #0f62fe; text-decoration: none; }
    a:hover { text-decoration: underline; }
  </style>
</head>
<body>
  <div class="wrap">
    <header class="card">
      <span class="badge">${escapeHtml(result.status)}</span>
      <h1>${escapeHtml(task.id.toUpperCase())}: ${escapeHtml(task.title)}</h1>
      <p>${escapeHtml(result.summary)}</p>
      <div class="meta">
        <span><strong>GitHub:</strong> <a href="${escapeHtml(task.url)}" target="_blank">#${task.number}</a></span>
        <span><strong>Author:</strong> ${escapeHtml(task.author)}</span>
        <span><strong>Engine:</strong> ${escapeHtml(result.engine || task.engine || "unknown")}</span>
        ${task.simulator_udid ? `<span><strong>Simulator:</strong> <code>${escapeHtml(task.simulator_udid)}</code></span>` : ""}
        ${task.worktree_path ? `<span><strong>Worktree:</strong> <code>${escapeHtml(task.worktree_path)}</code></span>` : ""}
      </div>
    </header>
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
