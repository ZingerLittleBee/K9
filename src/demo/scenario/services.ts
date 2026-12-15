import { join } from "node:path";
import { ISSUE_BRIEF_PROMPT_VERSION } from "../../core/dispatcher";
import type { CICheckItem, IssueBrief, RunResult } from "../../core/types";
import type { ReviewThreadSummary } from "../../core/watch-pr";
import { type Ago, type SeedContext, hashHex, rexId, sha, stripAnsi } from "../context";
import { type ClaudeStep, claudeScreen } from "../terminal";
import { REX_K9_SESSION, repoByKey } from "../world";

type Result = RunResult & Record<string, unknown>;

const API = "sprout-api";
const WEB = "fernleaf-web";
const IOS = "sprout-ios";
const ENGINE = "claude";

interface CheckSpec {
  name: string;
  status: string;
  conclusion: string | null;
}

function md(lines: string[]): string {
  return lines.join("\n");
}

function short(value: string): string {
  return value.slice(0, 7);
}

function sessionUuid(label: string): string {
  const hex = hashHex(`agent-session:${label}`, 32);
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-8${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
}

function patchId(label: string): string {
  return hashHex(`patch-id:${label}`, 40);
}

function done(name: string): CheckSpec {
  return { name, status: "COMPLETED", conclusion: "SUCCESS" };
}

function ciChecks(repoKey: string, runId: number, specs: CheckSpec[]): string {
  const slug = repoByKey(repoKey).slug;
  const items: CICheckItem[] = specs.map((spec, index) => ({
    name: spec.name,
    status: spec.status,
    conclusion: spec.conclusion,
    url: `https://github.com/${slug}/actions/runs/${runId}/job/${runId * 3 + 41 + index * 2}`,
    workflow: "CI",
  }));
  return JSON.stringify(items);
}

function cleanSlop(ctx: SeedContext, scannedFiles: number, at: Ago): string {
  return JSON.stringify({
    baseRef: "origin/main",
    scannedFiles,
    mustKillCount: 0,
    totalFindings: 0,
    passed: true,
    findings: [],
    scannedAt: ctx.iso(at),
  });
}

function agentInstruction(ctx: SeedContext, taskId: string): string {
  const promptPath = join(ctx.runsDir, taskId, "PROMPT.md");
  const resultPath = join(ctx.runsDir, taskId, "result.json");
  return `Read ${promptPath} carefully and complete every step. Leave the Rex session as it is: do not rename it or create new sessions, because other K9 tasks share it. When finished, atomically write your structured JSON result to ${resultPath}.tmp and rename it to ${resultPath}.`;
}

function finalTail(ctx: SeedContext, taskId: string, cwd: string, steps: ClaudeStep[]): void {
  const screen = claudeScreen({ cwd, instruction: agentInstruction(ctx, taskId), steps });
  ctx.runFile(taskId, "rex-final.log", `${stripAnsi(screen).trimEnd()}\n`);
}

function numbered(lines: string[], start = 1): string {
  return lines.map((line, index) => `${String(start + index).padStart(6, " ")}\t${line}`).join("\n");
}

function rexWindow(taskId: string, runKind: string): string {
  return rexId("window", `${taskId}:${runKind}`);
}

function launchedLog(ctx: SeedContext, at: Ago, taskId: string, label: string, runKind: string): void {
  ctx.log(at, `Launched ${taskId} in Rex tab "${label}" (${rexWindow(taskId, runKind)}) using ${ENGINE}`);
}

function seedPr57(ctx: SeedContext): void {
  const id = `pr-57@${WEB}`;
  const title = "Help center: document offline sync conflict rules";
  const head = sha(`${id}:head`);
  const patch = patchId(id);
  const worktree = ctx.worktree(WEB, "pr-57");
  const label = `PR #57 @${WEB}`;
  const verifyLabel = `${label} · Verify`;
  const files = [
    "content/help/offline-sync-conflicts.mdx",
    "content/help/syncing-across-devices.mdx",
    "lib/help/navigation.ts",
    "e2e/help-center.spec.ts",
  ];
  const screenSummary =
    "[claude] Docs-focused PR from nadia-h: a new help article on offline sync conflicts, a cross-link from the sync overview and a sidebar entry, plus a Playwright check. No dependency, build or workflow changes.";

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: ENGINE,
    status: "ready_to_merge",
    fixes_applied_by_agent: [],
    checks: [
      { name: "pnpm install --frozen-lockfile", passed: true, notes: "Lockfile is up to date, 912 packages, no changes" },
      { name: "pnpm lint", passed: true, notes: "✔ No ESLint warnings or errors" },
      { name: "pnpm build", passed: true, notes: "✓ Generating static pages (149/149); /help/[slug] prerendered 42 paths" },
      {
        name: "pnpm exec playwright test e2e/help-center.spec.ts",
        passed: true,
        notes: "9 passed (16.3s) across chromium and webkit-mobile",
      },
      {
        name: "Changed behavior: pnpm start -p 3417, GET /help/offline-sync-conflicts",
        passed: true,
        notes: "200; anchors #edits-on-two-devices, #deleted-on-one-device and #photos-and-journal-notes resolve",
      },
      {
        name: "Edge case: follow the Conflicts link from /help/syncing-across-devices on an iPhone 13 viewport (webkit)",
        passed: true,
        notes: "Lands on the new article scrolled to #edits-on-two-devices, no horizontal overflow",
      },
      {
        name: "Navigation entry in lib/help/navigation.ts",
        passed: true,
        notes: "Sidebar shows 'Offline sync conflicts' under Sync & Backup, after 'Syncing across devices'",
      },
    ],
    summary:
      "Ready to merge: the new help article builds, renders with working anchors on desktop and mobile WebKit, is linked from the sync overview and the sidebar, and the added Playwright checks pass.",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved:
        "The help center never explained what happens when the same plant is edited on two devices while offline, so support kept answering sync-conflict questions by hand.",
      solution_summary:
        "Adds a help article that spells out the three conflict rules with a worked example, links it from the sync overview, and lists it in the help sidebar.",
      problem_and_impact:
        "Before: people who edited a plant on their iPhone and iPad while offline saw one change disappear and had nowhere to read why. After: the help center documents which edit wins, why a delete beats an edit, and that photos and journal notes from both devices are kept.",
      scope_summary: "One new MDX article, one cross-link, one sidebar entry and one Playwright spec; no runtime code paths change.",
      files_changed: files,
      verified_highlights: [
        "pnpm lint and pnpm build pass; the article is prerendered with the other 41 help pages",
        "All three section anchors resolve and the cross-link scrolls to the right heading on mobile WebKit",
        "The new Playwright spec passes on chromium and webkit-mobile",
      ],
      unverified_gaps: [
        "The conflict rules are taken from the PR description; the sync service is outside this project, so they were not checked against its code.",
      ],
      review_caveats: [
        "The worked example screenshots reuse the existing iPhone frame images, so they will need refreshing with the next app redesign.",
      ],
    },
    details_markdown: md([
      "## Diff",
      "- `content/help/offline-sync-conflicts.mdx` (new, 148 lines): the three conflict rules (the last edit wins per field, a delete on one device wins over edits on another, photos and journal notes from both devices are kept) and a worked example for a Fiddle Leaf Fig edited on an iPhone and an iPad while offline.",
      "- `content/help/syncing-across-devices.mdx`: new **Conflicts** section linking to the article.",
      "- `lib/help/navigation.ts`: sidebar entry under Sync & Backup.",
      "- `e2e/help-center.spec.ts`: renders the article and follows the cross-link on desktop and mobile WebKit.",
      "",
      "## Checks",
      "| Command | Result |",
      "| --- | --- |",
      "| `pnpm install --frozen-lockfile` | up to date |",
      "| `pnpm lint` | no warnings |",
      "| `pnpm build` | 149 static pages |",
      "| `pnpm exec playwright test e2e/help-center.spec.ts` | 9 passed |",
      "",
      "## Behavior",
      "Served the production build with `pnpm start -p 3417` and checked `/help/offline-sync-conflicts` directly and through the new link on `/help/syncing-across-devices` at 1280 px and on an iPhone 13 viewport. Headings, anchors, the callout component and the comparison table render correctly; dark mode keeps table borders visible.",
      "",
      "## Not verified",
      "The rules themselves describe server behavior that lives outside this repository and project.",
    ]),
    draft_github_comment: "",
  };

  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: ENGINE,
    status: "ready_to_merge",
    verifier_verdict: "PASS+NOTES",
    checks: [
      { name: "pnpm build", passed: true, notes: "✓ Compiled successfully; 149 static pages" },
      { name: "pnpm exec playwright test", passed: true, notes: "64 passed (1.2m), including the 9 new help-center cases" },
      {
        name: "Rendered /help/offline-sync-conflicts at 390 px and 1280 px",
        passed: true,
        notes: "No overflow; the comparison table scrolls horizontally inside its container on 390 px",
      },
      {
        name: "Sitemap and metadata",
        passed: true,
        notes: "next-sitemap output lists /help/offline-sync-conflicts; <title> and og:description come from the MDX front matter",
      },
    ],
    summary:
      "PASS+NOTES: the article, cross-link and sidebar entry work as claimed and the full Playwright suite passes; help search only refreshes after deploy, so the new page's search result could not be checked.",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved:
        "The help center never explained what happens when the same plant is edited on two devices while offline, so support kept answering sync-conflict questions by hand.",
      solution_summary:
        "Independently confirmed that the new article renders, is reachable from the sync overview and the sidebar, and is included in the sitemap.",
      problem_and_impact:
        "People hitting a sync conflict now have a page that explains the outcome; no application code changes, so the risk is limited to content accuracy.",
      scope_summary: "Help center content, navigation data and one Playwright spec.",
      files_changed: files,
      verified_highlights: [
        "Full Playwright suite: 64 passed",
        "Article prerendered and listed in the sitemap with correct metadata",
        "Responsive layout checked at 390 px and 1280 px",
      ],
      unverified_gaps: ["Help search results for the new page appear only after the post-deploy crawl."],
      review_caveats: ["After deploy, search the help center for 'conflict' to confirm the crawler picked the article up."],
    },
    details_markdown: md([
      "## Scope",
      "Read `git diff origin/main...HEAD` (4 files, +191/−1). Claims: a new article, a cross-link, a sidebar entry and passing e2e coverage.",
      "",
      "## Commands",
      "- `pnpm build`: compiled successfully, 149 static pages.",
      "- `pnpm exec playwright test`: 64 passed (1.2m).",
      "",
      "## Independent checks",
      "1. Opened the article at 390 px and 1280 px from `pnpm start -p 3482`; the comparison table scrolls inside its container on narrow screens.",
      "2. Followed every in-article link: 6 internal links resolve, the one external link (status page) opens in a new tab.",
      "3. `public/sitemap-0.xml` contains the new URL; front matter title and description populate `<title>` and `og:description`.",
      "",
      "## Note",
      "Help search is served by the DocSearch crawler, which runs after deploy, so this could not be checked locally.",
    ]),
    draft_github_comment: "",
  };

  ctx.task({
    id,
    repo: WEB,
    kind: "pr",
    number: 57,
    title,
    author: "nadia-h",
    status: "ready_to_merge",
    created: "1d22h41m",
    updated: "1d22h3m",
    started: "1d22h17m30s",
    finished: "1d22h3m",
    lastActivity: "1d22h3m",
    fields: {
      head_sha: head,
      engine: ENGINE,
      summary: verify.decision_card?.problem_solved,
      worktree_path: worktree,
      branch_name: "k9/pr-57",
      head_ref_name: "nadia/help-offline-sync",
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindow(id, "verify"),
      rex_session_label: label,
      fixes_json: "[]",
      progress_percent: 100,
      progress_step: "Finished (ready_to_merge)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: ciChecks(WEB, 12_854_377_190, [done("build"), done("lint"), done("e2e (playwright)")]),
      mergeable: "MERGEABLE",
      merge_state_status: "CLEAN",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: null,
      unresolved_threads_count: 0,
      review_threads_json: "[]",
      blocker_tier: "ready",
      verifier_verdict: "PASS+NOTES",
      verifier_engine: ENGINE,
      verifier_summary: verify.summary,
      verified_head_sha: head,
      verified_patch_id: patch,
      comment_slop_json: cleanSlop(ctx, 2, "1d22h18m"),
    },
  });

  const qaRun = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: ENGINE,
    created: "1d22h41m",
    started: "1d22h40m35s",
    finished: "1d22h18m",
    result: qa,
    headSha: head,
    patchId: patch,
  });
  const verifyRun = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: ENGINE,
    created: "1d22h17m58s",
    started: "1d22h17m30s",
    finished: "1d22h3m",
    request: { prior_status: "ready_to_merge", prior_summary: qa.decision_card?.problem_solved },
    result: verify,
    headSha: head,
    patchId: patch,
    verdict: "PASS+NOTES",
  });

  ctx.historyResult(id, qaRun, "default", qa);
  ctx.historyResult(id, verifyRun, "verify", verify);
  ctx.result(id, qa, "result-prior.json");
  ctx.result(id, verify);
  ctx.report(id);

  ctx.decisions(id, [
    {
      at: "1d22h41m",
      phase: "triage",
      decision: "queued",
      why: screenSummary,
      evidence: `base=main sha=${short(head)}`,
      result: "queued",
    },
    {
      at: "1d22h40m35s",
      phase: "start",
      decision: "dispatch:pr-qa.md",
      why: `Launched in Rex (${ENGINE})`,
      evidence: `run=${qaRun}:default by=system engine=${ENGINE} tab=${label} base=origin/main`,
      result: "running",
    },
    {
      at: "1d22h18m",
      phase: "complete",
      decision: "ready_to_merge",
      why: qa.summary,
      evidence: "run=default kind=pr_qa shots=0",
      result: "ready_to_merge",
    },
    {
      at: "1d22h17m59s",
      phase: "autonomy",
      decision: "auto-verify-after-qa",
      why: "Triggered independent verification after default run",
      evidence: `autonomy=babysit head=${short(head)}`,
      result: "queued",
    },
    {
      at: "1d22h17m58s",
      phase: "verify",
      decision: `queue-verifier:${ENGINE}`,
      why: `independent verification requested (author=${ENGINE})`,
      evidence: `reviewer=${ENGINE} by=autonomy`,
      result: "queued",
    },
    {
      at: "1d22h17m30s",
      phase: "start",
      decision: "dispatch:pr-verify.md",
      why: `Independent verification (${ENGINE})`,
      evidence: `run=${verifyRun}:verify by=autonomy engine=${ENGINE} tab=${verifyLabel} base=origin/main`,
      result: "running",
    },
    {
      at: "1d22h3m",
      phase: "verify",
      decision: "verifier:PASS+NOTES",
      why: verify.summary,
      evidence: `engine=${ENGINE} head=${short(head)} patchId=${patch.slice(0, 12)}`,
      result: "PASS+NOTES",
    },
  ]);

  finalTail(ctx, id, worktree, [
    { kind: "tool", name: "Bash", arg: "pnpm build", result: ["✓ Compiled successfully", "✓ Generating static pages (149/149)"] },
    { kind: "tool", name: "Bash", arg: "pnpm exec playwright test", result: ["64 passed (1.2m)"] },
    {
      kind: "tool",
      name: "Bash",
      arg: "grep -c offline-sync-conflicts public/sitemap-0.xml",
      result: ["1"],
    },
    {
      kind: "tool",
      name: "Write",
      arg: join(ctx.runsDir, id, "result.json.tmp"),
      result: ["Wrote 58 lines"],
    },
    {
      kind: "say",
      text: "PASS+NOTES. The article, cross-link and sidebar entry behave as described and the full e2e suite passes. Help search could not be checked locally because the DocSearch index rebuilds after deploy. Result written to result.json.",
    },
  ]);

  ctx.log("1d22h41m", `Screened ${id} -> proceed via ${ENGINE}`);
  ctx.log("1d22h41m", `Queued ${id} (${title})`);
  launchedLog(ctx, "1d22h40m35s", id, label, "default");
  ctx.log("1d22h18m", `Completed ${id} -> ready_to_merge`);
  ctx.log("1d22h17m59s", `Auto-triggering independent verification for ${id} after default run`);
  ctx.log("1d22h17m58s", `Queued independent verification for ${id} using ${ENGINE}`);
  launchedLog(ctx, "1d22h17m30s", id, verifyLabel, "verify");
  ctx.log("1d22h3m", `Completed ${id} -> ready_to_merge`);
}

interface Pr129State {
  id: string;
  title: string;
  head: string;
  patch: string;
  worktree: string;
  label: string;
  files: string[];
  screenSummary: string;
  qa: Result;
  verify: Result;
  qaRun: number;
  verifyRun: number;
}

function seedPr129Review(ctx: SeedContext): Pr129State {
  const id = `pr-129@${API}`;
  const title = "Add GET /v2/plants/{id}/care-log";
  const head = sha(`${id}:head`);
  const patch = patchId(id);
  const worktree = ctx.worktree(API, "pr-129");
  const label = `PR #129 @${API}`;
  const files = [
    "internal/plants/carelog.go",
    "internal/plants/carelog_store.go",
    "internal/plants/carelog_test.go",
    "internal/plants/routes.go",
    "api/openapi.yaml",
  ];
  const screenSummary =
    "[claude] New read-only endpoint for a plant's care history with handler, store, tests and an OpenAPI entry. No migrations, dependency or CI changes; safe to run QA.";
  const problem =
    "The app had no way to load a plant's care history from the server, so the Journal only showed events logged on the current device.";

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: ENGINE,
    status: "ready_to_merge",
    fixes_applied_by_agent: [],
    checks: [
      { name: "go build ./... && go vet ./...", passed: true, notes: "Clean build, vet reported nothing" },
      { name: "golangci-lint run --timeout=5m", passed: true, notes: "0 issues." },
      { name: "go test -race -count=1 ./...", passed: true, notes: "6 packages ok; internal/plants adds 12 tests in carelog_test.go" },
      { name: "make test-integration", passed: true, notes: "ok internal/plants/integration 7.9s against postgres:16 on :55440" },
      { name: "make openapi-lint", passed: true, notes: "api/openapi.yaml valid; CareLogEntry matches the handler's JSON tags" },
      {
        name: "Changed behavior: GET /v2/plants/pl_01JDX4M7/care-log as the owner (sproutd on :18377)",
        passed: true,
        notes: "200, 42 entries newest first; watering, misting, fertilizing and repotting kinds present",
      },
      {
        name: "Access control: same request as a user from another household",
        passed: true,
        notes: "404 problem+json, identical to GET /v2/plants/{id} for that user",
      },
      {
        name: "Edge cases: unknown plant id, plant with no events",
        passed: true,
        notes: "404 for pl_unknown; [] for Bird of Paradise with an empty log",
      },
    ],
    summary:
      "Ready to merge: GET /v2/plants/{id}/care-log returns a plant's care events newest first with the same household access rule as GET /v2/plants/{id}; build, lint, unit, integration and OpenAPI checks pass.",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Adds GET /v2/plants/{id}/care-log, which returns every watering, misting, fertilizing and repotting event for the plant, newest first, to anyone in the plant's household.",
      problem_and_impact:
        "Before: the Journal could only show what this device recorded, so a plant cared for by two people looked neglected on each phone. After: clients can fetch the full shared history from the server.",
      scope_summary: "internal/plants (handler, store, route registration, tests) and the OpenAPI spec; no schema change.",
      files_changed: files,
      verified_highlights: [
        "Unit and Postgres integration tests pass with -race",
        "Owner gets 42 seeded events newest first; a user from another household gets 404",
        "OpenAPI schema matches the JSON the handler emits",
      ],
      unverified_gaps: ["Response size for multi-year logs was not measured; the largest seeded plant has 42 events."],
      review_caveats: ["The endpoint returns the whole log in one response; pagination may be wanted before clients depend on it."],
    },
    details_markdown: md([
      "## Diff review",
      "- `internal/plants/carelog.go`: `CareLogHandler.Get` resolves the plant through `Authorizer.CanRead` (same path as `GET /v2/plants/{id}`) and writes `[]CareLogEntry`.",
      "- `internal/plants/carelog_store.go`: `ListCareLog` joins `care_events` with `reminders` and orders by `occurred_at DESC, id DESC`.",
      "- `internal/plants/routes.go`: registers the route under the authenticated `/v2` group.",
      "- `api/openapi.yaml`: new path and `CareLogEntry` schema.",
      "",
      "## Checks",
      "| Command | Result |",
      "| --- | --- |",
      "| `go build ./... && go vet ./...` | clean |",
      "| `golangci-lint run --timeout=5m` | 0 issues |",
      "| `go test -race -count=1 ./...` | 6 packages ok |",
      "| `make test-integration` | ok |",
      "| `make openapi-lint` | valid |",
      "",
      "## Behavior",
      "Ran `sproutd` on :18377 against the integration database with the standard seed.",
      "- Owner of Monstera Deliciosa (`pl_01JDX4M7`): `200`, 42 entries, newest first, `reminder_id` set on entries created by reminders.",
      "- User from another household: `404` with the same problem+json body as `GET /v2/plants/{id}`.",
      "- Unknown id: `404`; Bird of Paradise with no events: `[]`.",
    ]),
    draft_github_comment: "",
  };

  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: ENGINE,
    status: "ready_to_merge",
    verifier_verdict: "PASS",
    checks: [
      { name: "go test -race -count=2 ./internal/plants/...", passed: true, notes: "ok ×2, no flakes" },
      { name: "make test-integration", passed: true, notes: "ok internal/plants/integration 8.1s" },
      {
        name: "Ordering and fields against seeded Postgres (sproutd on :18466)",
        passed: true,
        notes: "Sorted by occurred_at desc with id as tiebreak; note, photo_id and reminder_id serialized as documented",
      },
      {
        name: "Access: viewer in the same household / user in another household / no token",
        passed: true,
        notes: "200 / 404 / 401 problem+json",
      },
      { name: "OpenAPI example decoded against the CareLogEntry schema", passed: true, notes: "valid" },
    ],
    summary:
      "PASS: ordering, access rules and error responses of GET /v2/plants/{id}/care-log match the PR description; no regressions in internal/plants.",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Independently confirmed that the care log comes back newest first, is limited to the plant's household, and matches the published schema.",
      problem_and_impact: "Clients can now show the shared care history; access follows the existing plant read rule.",
      scope_summary: "Read-only endpoint in internal/plants plus OpenAPI.",
      files_changed: files,
      verified_highlights: [
        "Viewer, other-household and unauthenticated requests return 200, 404 and 401",
        "Tiebreak ordering stable for events logged in the same second",
      ],
      unverified_gaps: [],
      review_caveats: [],
    },
    details_markdown: md([
      "## Scope",
      "`git diff origin/main...HEAD`: 5 files, +318/−2. Claims: newest-first ordering, household-only access, documented schema.",
      "",
      "## Commands",
      "- `go test -race -count=2 ./internal/plants/...`: ok twice.",
      "- `make test-integration`: ok (8.1s).",
      "",
      "## Independent checks (sproutd on :18466, Postgres on :55493)",
      "1. Inserted two events for Snake Plant with the same `occurred_at`; they come back in descending id order on every request.",
      "2. Household viewer: `200`; user from another household: `404`; no token: `401`. Bodies are problem+json.",
      "3. Decoded a live response with the `CareLogEntry` schema from `api/openapi.yaml`: valid.",
      "",
      "No files were modified.",
    ]),
    draft_github_comment: "",
  };

  ctx.task({
    id,
    repo: API,
    kind: "pr",
    number: 129,
    title,
    author: "lenaf",
    status: "needs_review",
    created: "1d7h12m",
    updated: "20h44m15s",
    started: "20h57m40s",
    finished: "20h44m15s",
    lastActivity: "20h44m15s",
    fields: {
      head_sha: head,
      engine: ENGINE,
      summary: problem,
      worktree_path: worktree,
      branch_name: "k9/pr-129",
      head_ref_name: "lena/care-log-endpoint",
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindow(id, "threads"),
      rex_session_label: label,
      fixes_json: "[]",
      progress_percent: 100,
      progress_step: "Finished (needs_review)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: ciChecks(API, 12_861_904_533, [done("go test"), done("golangci-lint"), done("integration (postgres)")]),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "CHANGES_REQUESTED",
      verifier_verdict: "PASS",
      verifier_engine: ENGINE,
      verifier_summary: verify.summary,
      verified_head_sha: head,
      verified_patch_id: patch,
      comment_slop_json: cleanSlop(ctx, 4, "20h44m15s"),
      ...ctx.commentActivity("20h44m15s", [
        {
          id: "PRR_kwDOMx4Rd86Dk3Qa",
          kind: "review",
          author: "priya-n",
          at: "21h10m",
          url: `${ctx.githubUrl(API, "pull", 129)}#pullrequestreview-2473918805`,
          body: "Two blocking issues inline: the endpoint needs pagination before any client depends on it, and the store leaks a pooled connection when a row fails to scan.",
          state: "CHANGES_REQUESTED",
        },
        {
          id: "PRRC_kwDOMx4Rd86Ys7Lm",
          kind: "review_comment",
          author: "priya-n",
          at: "21h10m",
          url: `${ctx.githubUrl(API, "pull", 129)}#discussion_r1873461877`,
          body: "If `scanEntry` fails we return here without closing `rows`, so the pool connection stays checked out until the request context is cancelled. Please close rows on every path.",
          path: "internal/plants/carelog_store.go",
        },
        {
          id: "IC_kwDOMx4Rd86Ys9Qe",
          kind: "comment",
          author: "lenaf",
          at: "2h18m",
          url: `${ctx.githubUrl(API, "pull", 129)}#issuecomment-2547810932`,
          body: "Working on pagination now, with the same `cursor`/`limit` params as `GET /v2/plants`. @priya-n is a `limit` cap of 200 fine for the Journal?",
        },
        {
          id: "IC_kwDOMx4Rd86Yt2Fh",
          kind: "comment",
          author: "priya-n",
          at: "47m",
          url: `${ctx.githubUrl(API, "pull", 129)}#issuecomment-2548133407`,
          body: "200 is fine. Please also return `next_cursor: null` on the last page; the iOS Journal stops paging when it sees that.",
        },
      ]),
    },
  });

  const qaRun = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: ENGINE,
    created: "1d7h12m",
    started: "1d7h11m45s",
    finished: "1d6h44m30s",
    result: qa,
    headSha: head,
    patchId: patch,
  });
  const verifyRun = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: ENGINE,
    created: "1d6h44m28s",
    started: "1d6h44m5s",
    finished: "1d6h29m50s",
    request: { prior_status: "ready_to_merge", prior_summary: problem },
    result: verify,
    headSha: head,
    patchId: patch,
    verdict: "PASS",
  });

  return { id, title, head, patch, worktree, label, files, screenSummary, qa, verify, qaRun, verifyRun };
}

function seedPr129Threads(ctx: SeedContext, state: Pr129State): void {
  const { id, title, head, patch, worktree, label, files, screenSummary, qa, verify, qaRun, verifyRun } = state;
  const pullUrl = ctx.githubUrl(API, "pull", 129);
  const threads: ReviewThreadSummary[] = [
    {
      id: "PRRT_kwDOMx4Rd85Q1a7c",
      commentId: "1873456210",
      path: "internal/plants/carelog.go",
      line: 64,
      author: "priya-n",
      isBot: false,
      isBugbot: false,
      body: "This returns the whole log in one response. A plant that has been misted daily for a couple of years is well over 700 rows, and the Journal only shows the last few weeks when it opens. Can we paginate with the same `cursor`/`limit` params as `GET /v2/plants` before any client starts depending on a bare array?",
      url: `${pullUrl}#discussion_r1873456210`,
      updatedAt: ctx.iso("21h14m"),
      isOutdated: false,
      commentsCount: 1,
      isResolved: false,
    },
    {
      id: "PRRT_kwDOMx4Rd85Q1b9e",
      commentId: "1873461877",
      path: "internal/plants/carelog_store.go",
      line: 52,
      author: "priya-n",
      isBot: false,
      isBugbot: false,
      body: "If `scanEntry` fails we return here without closing `rows`, so the pool connection stays checked out until the request context is cancelled. Please close rows on every path.",
      url: `${pullUrl}#discussion_r1873461877`,
      updatedAt: ctx.iso("21h12m"),
      isOutdated: false,
      commentsCount: 1,
      isResolved: false,
    },
  ];
  const threadsSummary = threads
    .map((thread, index) =>
      [
        `### Thread ${index + 1} (${thread.id}) [human] by @${thread.author} at \`${thread.path}:${thread.line}\``,
        `URL: ${thread.url}`,
        `Comment:\n${thread.body}`,
      ].join("\n")
    )
    .join("\n\n");

  const triage: Result = {
    task_id: id,
    kind: "pr_babysit_threads",
    engine: ENGINE,
    status: "needs_review",
    fixes_applied_by_agent: [],
    checks: [
      {
        name: "Review thread triage",
        passed: true,
        notes: "0 fixed, 1 dismissed (reply held: human reviewer), 1 needs a maintainer decision",
      },
      {
        name: "go test -run TestListCareLog -v ./internal/plants/",
        passed: true,
        notes: "TestListCareLog_ScanErrorClosesRows passes; pgxmock reports all expectations met, including rows.Close",
      },
    ],
    thread_actions: [
      { thread_id: threads[0].id, action: "ask", resolve: false },
      {
        thread_id: threads[1].id,
        action: "dismiss",
        reply: "`rows.Close()` is deferred right after the query on line 41, so the early return on a scan error still closes the rows; TestListCareLog_ScanErrorClosesRows covers that path.",
        resolve: true,
      },
    ],
    summary:
      "One thread needs your decision: paginating the care log changes the response shape the iOS Journal client decodes. The other is a false positive (rows are closed by a defer); its reply is drafted and held for you.",
    decision_card: {
      verdict: "needs_review",
      risk_level: "low",
      problem_solved:
        "The app had no way to load a plant's care history from the server, so the Journal only showed events logged on the current device.",
      solution_summary:
        "The endpoint is verified; two review threads from priya-n stay open: whether to paginate before the iOS Journal ships, and a resource-leak report that the code already handles.",
      problem_and_impact:
        "Merging as is fixes a bare-array response contract; changing it later means a versioned endpoint or a coordinated client release.",
      scope_summary: "internal/plants and api/openapi.yaml; review triage only, no new commits.",
      files_changed: files,
      verified_highlights: [
        "TestListCareLog_ScanErrorClosesRows passes: rows are closed on the scan-error path",
        "A two-year daily misting history is about 730 entries (~130 KB of JSON), so the pagination concern is real",
      ],
      unverified_gaps: [],
      review_caveats: [
        "sprout-ios: pagination would change the response from a bare array to {entries, next_cursor}; CareLogClient in draft PR #474 needs the matching change before it leaves draft.",
      ],
    },
    details_markdown: md([
      "## Thread 1 · priya-n · `internal/plants/carelog.go:64` · ask",
      "Asks to paginate with the `cursor`/`limit` parameters used by `GET /v2/plants`.",
      "",
      "- Valid concern: `ListCareLog` loads every row for the plant. Each entry serializes to about 180 bytes, so two years of daily misting (a Calathea Orbifolia, say) is roughly 730 entries and 130 KB.",
      "- Not fixed here because it changes the response contract from a bare array to `{\"entries\": [...], \"next_cursor\": \"...\"}`. The only consumer is the draft `sprout-ios` PR #474 (Care journal timeline), whose `CareLogClient` decodes `[CareLogEntry]`.",
      "- Options: (a) paginate now and update the client in #474 while it is still a draft; (b) ship the array with a hard `LIMIT 500` and add pagination later. Option (a) is cheaper while nothing depends on the endpoint.",
      "",
      "## Thread 2 · priya-n · `internal/plants/carelog_store.go:52` · dismiss (held)",
      "Reports that `rows` leaks when `scanEntry` fails.",
      "",
      "- `defer rows.Close()` sits on line 41, directly after `s.db.Query`, so the early return on line 52 still closes the rows.",
      "- `TestListCareLog_ScanErrorClosesRows` forces a scan error through pgxmock and asserts `ExpectationsWereMet`, including the close: passes.",
      "- The reply is held because the reviewer is a person; post it from K9 if you agree.",
      "",
      "## Changes needed in other repositories",
      "- `sprout-ios`: if thread 1 is answered with pagination, `CareLogClient` in draft PR #474 must decode `{entries, next_cursor}` and request further pages. This PR is safe to merge first only once the response shape is settled.",
    ]),
    draft_github_comment: "",
  };

  const threadsRun = ctx.run({
    task: id,
    kind: "threads",
    status: "done",
    requestedBy: "autonomy",
    engine: ENGINE,
    created: "20h58m",
    started: "20h57m40s",
    finished: "20h44m15s",
    request: {
      threads_summary: threadsSummary,
      guidance: "",
      prior_status: "ready_to_merge",
      prior_summary: qa.decision_card?.problem_solved,
    },
    result: triage,
    headSha: head,
    patchId: patch,
  });

  ctx.db.updateTask(id, {
    unresolved_threads_count: threads.length,
    review_threads_json: JSON.stringify(threads),
    blocker_tier: "review-threads",
  });

  ctx.historyResult(id, qaRun, "default", qa);
  ctx.historyResult(id, verifyRun, "verify", verify);
  ctx.historyResult(id, threadsRun, "threads", triage);
  ctx.result(id, verify, "result-prior.json");
  ctx.result(id, triage);
  ctx.report(id);

  ctx.decisions(id, [
    {
      at: "1d7h12m",
      phase: "triage",
      decision: "queued",
      why: screenSummary,
      evidence: `base=main sha=${short(head)}`,
      result: "queued",
    },
    {
      at: "1d7h11m45s",
      phase: "start",
      decision: "dispatch:pr-qa.md",
      why: `Launched in Rex (${ENGINE})`,
      evidence: `run=${qaRun}:default by=system engine=${ENGINE} tab=${label} base=origin/main`,
      result: "running",
    },
    {
      at: "1d6h44m30s",
      phase: "complete",
      decision: "ready_to_merge",
      why: qa.summary,
      evidence: "run=default kind=pr_qa shots=0",
      result: "ready_to_merge",
    },
    {
      at: "1d6h44m29s",
      phase: "autonomy",
      decision: "auto-verify-after-qa",
      why: "Triggered independent verification after default run",
      evidence: `autonomy=babysit head=${short(head)}`,
      result: "queued",
    },
    {
      at: "1d6h44m28s",
      phase: "verify",
      decision: `queue-verifier:${ENGINE}`,
      why: `independent verification requested (author=${ENGINE})`,
      evidence: `reviewer=${ENGINE} by=autonomy`,
      result: "queued",
    },
    {
      at: "1d6h44m5s",
      phase: "start",
      decision: "dispatch:pr-verify.md",
      why: `Independent verification (${ENGINE})`,
      evidence: `run=${verifyRun}:verify by=autonomy engine=${ENGINE} tab=${label} · Verify base=origin/main`,
      result: "running",
    },
    {
      at: "1d6h29m50s",
      phase: "verify",
      decision: "verifier:PASS",
      why: verify.summary,
      evidence: `engine=${ENGINE} head=${short(head)} patchId=${patch.slice(0, 12)}`,
      result: "PASS",
    },
    {
      at: "20h58m",
      phase: "review-triage",
      decision: "queue-triage",
      why: `Dispatching agent to triage ${threads.length} unresolved review thread(s)`,
      evidence: `engine=${ENGINE} by=autonomy`,
      result: "queued",
    },
    {
      at: "20h57m40s",
      phase: "start",
      decision: "dispatch:pr-babysit-threads.md",
      why: `Triaging review threads (${ENGINE})`,
      evidence: `run=${threadsRun}:threads by=autonomy engine=${ENGINE} tab=${label} base=origin/main`,
      result: "running",
    },
    {
      at: "20h44m15s",
      phase: "review-triage",
      decision: `threads:${threads.length}`,
      why: triage.summary,
      evidence: "autoReplied=0 held=2",
      result: "needs_review",
    },
  ]);

  finalTail(ctx, id, worktree, [
    {
      kind: "tool",
      name: "Read",
      arg: join(worktree, "internal/plants/carelog_store.go"),
      result: ["Read 88 lines"],
    },
    {
      kind: "tool",
      name: "Bash",
      arg: "go test -run TestListCareLog -v ./internal/plants/",
      result: ["--- PASS: TestListCareLog_ScanErrorClosesRows (0.00s)", "ok  github.com/fernleaf/sprout-api/internal/plants  0.412s"],
    },
    {
      kind: "tool",
      name: "Search",
      arg: `pattern: "care-log", path: "${ctx.repoPath(IOS)}"`,
      result: ["Found 0 files"],
    },
    {
      kind: "tool",
      name: "Bash",
      arg: "gh pr diff 474 --repo fernleaf/sprout-ios | grep -n 'care-log\\|CareLogEntry\\]'",
      result: [
        '212:+        let url = baseURL.appending(path: "v2/plants/\\(plantID)/care-log")',
        "219:+        return try decoder.decode([CareLogEntry].self, from: data)",
      ],
    },
    { kind: "tool", name: "Write", arg: join(ctx.runsDir, id, "result.json.tmp"), result: ["Wrote 61 lines"] },
    {
      kind: "say",
      text: "Thread 1 (pagination) needs your call because it changes the response shape the draft iOS Journal client decodes. Thread 2 is a false positive: rows are closed by the defer on line 41, and I drafted a reply. No commits made.",
    },
  ]);

  ctx.log("1d7h12m", `Screened ${id} -> proceed via ${ENGINE}`);
  ctx.log("1d7h12m", `Queued ${id} (${title})`);
  launchedLog(ctx, "1d7h11m45s", id, label, "default");
  ctx.log("1d6h44m30s", `Completed ${id} -> ready_to_merge`);
  ctx.log("1d6h44m29s", `Auto-triggering independent verification for ${id} after default run`);
  ctx.log("1d6h44m28s", `Queued independent verification for ${id} using ${ENGINE}`);
  launchedLog(ctx, "1d6h44m5s", id, `${label} · Verify`, "verify");
  ctx.log("1d6h29m50s", `Completed ${id} -> ready_to_merge`);
  ctx.log(
    "20h58m",
    `Auto-babysit ${id}: tier=review-threads (${threads.length} unresolved) -> dispatching triage (level=babysit)`
  );
  ctx.log("20h58m", `Queued review thread triage for ${id} (${threads.length} thread(s))`);
  launchedLog(ctx, "20h57m40s", id, label, "threads");
  ctx.log("20h44m15s", `Completed ${id} -> needs_review`);
}

function seedIssue127(ctx: SeedContext): void {
  const id = `issue-127@${API}`;
  const title = "Push tokens are not removed after sign-out";
  const worktree = ctx.worktree(API, "issue-127");
  const label = `Issue #127 @${API}`;
  const issueBody = md([
    "After signing out of Sprout on my iPhone I still get \"Time to water your Golden Pothos\" notifications for the old account. It keeps happening after my partner signs in with her account on the same phone: she now gets my reminders and hers.",
    "",
    "**Steps**",
    "1. Sign in as account A, add a plant with a daily watering reminder, allow notifications.",
    "2. Settings → Account → Sign Out.",
    "3. Sign in as account B (or stay signed out).",
    "4. Wait for A's next reminder time.",
    "",
    "**Expected:** no reminders for account A on this device after signing out.",
    "**Actual:** A's reminders keep arriving.",
    "",
    "Sprout 3.8.1 (412), iOS 27.1, iPhone 15. Happens every time for me.",
  ]);
  const triageSummary =
    "[claude] Clear bug report with steps: reminder pushes for a signed-out account keep reaching the phone. Likely a server-side push token cleanup gap; reproduce against sproutd.";
  const brief: IssueBrief = {
    headline: "Signing out leaves the phone subscribed to the old account's reminders",
    request: "Stop delivering an account's reminder pushes to a device once that account signs out on it.",
    motivation:
      "Shared or handed-down phones show another person's plant names and care schedule, and the new account gets duplicate pushes.",
    key_points: [
      "Reproduces on every sign-out for the reporter (Sprout 3.8.1, iOS 27.1).",
      "Reminders continue after a second account signs in on the same phone.",
      "Expected: no pushes for the signed-out account on that device.",
    ],
    open_questions: [
      "Should sign-out also clear notifications the app already scheduled locally on the device?",
      "Do tokens orphaned by earlier sign-outs need a one-off cleanup?",
    ],
    source_hash: String(Bun.hash(`${ISSUE_BRIEF_PROMPT_VERSION}\n${title}\n${issueBody}`)),
    provider: ENGINE,
    generated_at: ctx.iso("1d2h4m"),
  };

  const repro: Result = {
    task_id: id,
    kind: "issue_repro",
    engine: ENGINE,
    status: "reproduced",
    recommendation: "accept",
    hold_reason: "",
    checks: [
      {
        name: "go test ./internal/auth/ -run TestSignOut_RemovesPushTokens -count=1",
        passed: true,
        notes: "Reproduced (run 1): expected 0 push tokens for u_01JE2A7K after sign-out, got 1",
      },
      {
        name: "make test-integration TEST=TestSignOut_RemovesPushTokens (fresh postgres:16 on :55507)",
        passed: true,
        notes: "Reproduced (run 2): same failure on a clean database",
      },
      {
        name: "sproutd on :18617 with PUSH_DRY_RUN=1: sign in A, register token, sign out, sign in B, POST /internal/reminders/tick",
        passed: true,
        notes: "Dry-run log shows \"Time to water your Golden Pothos\" for user A sent to token …c41e after sign-out",
      },
      {
        name: "Read-only check of the sprout-ios sign-out path",
        passed: true,
        notes: "SessionStore.signOut() clears the keychain session and never unregisters the push token",
      },
    ],
    summary:
      "Reproduced twice: SignOut revokes the session but leaves the device's row in push_tokens, so the reminder dispatcher keeps sending the old account's pushes to that phone. The fix belongs in sprout-api (internal/auth and internal/push).",
    decision_card: {
      verdict: "needs_review",
      risk_level: "medium",
      problem_solved:
        "After signing out, a phone keeps getting the old account's watering reminders, even after someone else signs in on it.",
      solution_summary:
        "Reproduced twice: signing out revokes the session but leaves the device's push token registered to the old account, so the reminder dispatcher keeps targeting it.",
      problem_and_impact:
        "Anyone who shares or hands down a phone sees another person's plant names and care schedule in notifications, and the new account gets duplicate pushes. Every sign-out is affected.",
      scope_summary:
        "Server side: internal/auth/signout.go (sign-out) and internal/push/registry.go (token ownership); the dispatcher query in internal/reminders/dispatch.go relies on both.",
      files_changed: [],
      verified_highlights: [
        "New test TestSignOut_RemovesPushTokens fails on two independent runs",
        "End to end: the dry-run dispatcher sends A's reminder to the device after A signed out",
      ],
      unverified_gaps: ["Real APNs delivery was not exercised; pushes were observed through the dry-run dispatcher."],
      review_caveats: [
        "Tokens already orphaned in production need a one-off cleanup (rows whose session was revoked); the fix alone only covers future sign-outs.",
        "sprout-ios: unregistering the token in SessionStore.signOut() is optional; the server fix is safe to ship on its own.",
      ],
    },
    details_markdown: md([
      "## Reproduction",
      "1. Wrote `TestSignOut_RemovesPushTokens` in `internal/auth/signout_test.go` (left uncommitted in the worktree): signs in user A, registers device `d_iphone` with an APNs token, calls `SignOut`, then counts A's rows in `push_tokens`. Run 1: `expected 0 push tokens for u_01JE2A7K after sign-out, got 1`.",
      "2. Ran the same test from a fresh database with `make test-integration TEST=TestSignOut_RemovesPushTokens`: same failure.",
      "3. End to end against `sproutd` on :18617 with `PUSH_DRY_RUN=1`: signed in as A, registered the token, created a daily watering reminder for Golden Pothos, signed out, signed in as B with the same device id, then `POST /internal/reminders/tick`. The dry-run log shows A's Golden Pothos reminder sent to the device token after sign-out, next to B's own reminders.",
      "",
      "## Root cause",
      "- `auth.Service.SignOut` (`internal/auth/signout.go:38`) revokes the refresh token and session only.",
      "- `push.Registry.DeleteForDevice` (`internal/push/registry.go:77`) exists but is only called when the app rotates its APNs token.",
      "- The reminder dispatcher selects tokens by `user_id` (`internal/reminders/dispatch.go:112`), so A's orphaned row keeps receiving pushes, and B registering the same device adds a second row instead of taking it over.",
      "",
      "## Suggested fix",
      "Delete the device's push tokens for the user inside the sign-out transaction, and make `Registry.Register` drop rows for the same APNs token owned by another user. Keep the failing test above and add a registry test for the account switch.",
      "",
      "## Other repositories",
      "`sprout-ios` `SessionStore.signOut()` never calls `DELETE /v2/push-tokens/{token}`. Not required once the server cleans up on sign-out.",
    ]),
    draft_github_comment: "",
  };

  ctx.task({
    id,
    repo: API,
    kind: "issue_bug",
    number: 127,
    title,
    author: "tkowalski",
    status: "reproduced",
    created: "1d2h6m",
    updated: "1d1h38m",
    started: "1d2h5m30s",
    finished: "1d1h38m",
    lastActivity: "1d1h38m",
    fields: {
      engine: ENGINE,
      summary: repro.decision_card?.problem_solved,
      worktree_path: worktree,
      branch_name: "k9/issue-127",
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindow(id, "default"),
      rex_session_label: label,
      progress_percent: 100,
      progress_step: "Finished (reproduced)",
      live_activity: null,
      issue_body: issueBody,
      issue_brief_json: JSON.stringify(brief),
      related_prs_json: "[]",
      comment_slop_json: cleanSlop(ctx, 0, "1d1h38m"),
    },
  });

  const reproRun = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: ENGINE,
    created: "1d2h6m",
    started: "1d2h5m30s",
    finished: "1d1h38m",
    result: repro,
    headSha: sha(`${API}:main@1d2h`),
  });

  ctx.historyResult(id, reproRun, "default", repro);
  ctx.result(id, repro);
  ctx.report(id);

  ctx.decisions(id, [
    {
      at: "1d2h6m",
      phase: "triage",
      decision: "dispatch_repro",
      why: triageSummary,
      evidence: "kind=issue_bug",
      result: "queued",
    },
    {
      at: "1d2h5m30s",
      phase: "start",
      decision: "dispatch:issue-repro.md",
      why: `Launched in Rex (${ENGINE})`,
      evidence: `run=${reproRun}:default by=system engine=${ENGINE} tab=${label} base=origin/main`,
      result: "running",
    },
    {
      at: "1d1h38m",
      phase: "complete",
      decision: "reproduced",
      why: repro.summary,
      evidence: "run=default kind=issue_repro shots=0",
      result: "reproduced",
    },
  ]);

  finalTail(ctx, id, worktree, [
    {
      kind: "tool",
      name: "Bash",
      arg: "make test-integration TEST=TestSignOut_RemovesPushTokens",
      result: [
        "--- FAIL: TestSignOut_RemovesPushTokens (0.34s)",
        "    signout_test.go:61: expected 0 push tokens for u_01JE2A7K after sign-out, got 1",
      ],
      error: true,
    },
    {
      kind: "tool",
      name: "Bash",
      arg: "grep 'push dry-run' /tmp/k9-issue127-sproutd.log | tail -2",
      result: [
        "level=INFO msg=\"push dry-run\" user=u_01JE2A7K token=…c41e title=\"Time to water your Golden Pothos\"",
        "level=INFO msg=\"push dry-run\" user=u_01JE2B3Q token=…c41e title=\"Time to mist your String of Pearls\"",
      ],
    },
    { kind: "tool", name: "Write", arg: join(ctx.runsDir, id, "result.json.tmp"), result: ["Wrote 54 lines"] },
    {
      kind: "say",
      text: "Reproduced twice. SignOut revokes the session but leaves the push token registered to the old user, and the dispatcher selects tokens by user_id. Suggested fix: delete the device's tokens in the sign-out transaction and let Register take over a token from another user.",
    },
  ]);

  ctx.log("1d2h6m", `Triaged ${id} -> bug / dispatch_repro via ${ENGINE}`);
  ctx.log("1d2h6m", `Queued ${id} (issue_bug)`);
  launchedLog(ctx, "1d2h5m30s", id, label, "default");
  ctx.log("1d1h38m", `Completed ${id} -> reproduced`);
}

function pr131QaTranscript(ctx: SeedContext, id: string, worktree: string, qa: Result) {
  const transcript = ctx.claudeTranscript(sessionUuid(`${id}:default`), worktree, "5h20m37s");
  const resultPath = join(ctx.runsDir, id, "result.json");
  const iosRepo = ctx.repoPath(IOS);
  const iosClient = join(iosRepo, "SproutKit/Sources/SproutKit/Sync/ReminderSyncClient.swift");
  const sproutdEnv =
    "PORT=18431 DATABASE_URL='postgres://sprout:sprout@localhost:55432/sprout_test?sslmode=disable' PUSH_DRY_RUN=1";
  const psql = "psql 'postgres://sprout:sprout@localhost:55432/sprout_test' -tAc";
  const dupesPath = join(ctx.runsDir, id, "dupes.sql");

  transcript
    .instruction(agentInstruction(ctx, id))
    .thinking(
      "PR #131 on fernleaf/sprout-api: dedupe reminder jobs by plant and due date. Generic Go repo, so the repository's own instructions decide the commands. Plan: diff review and build safety audit first, then build/lint/unit tests, Postgres integration tests, then exercise the duplicate POST and the DST edge case against a locally started sproutd. The project has an iOS client, so I should also check the client still accepts whatever the endpoint returns now.",
      4
    )
    .tool(
      "Bash",
      { command: `k9 progress ${id} 10 "Reviewing diff"`, description: "Report progress to K9" },
      7,
      { output: `Progress updated: ${id} 10% (Reviewing diff)` }
    )
    .tool(
      "Bash",
      { command: "git diff origin/main...HEAD --stat", description: "Summarize the PR diff" },
      11,
      {
        output: md([
          " internal/reminders/handler.go                     |  14 ++-",
          " internal/reminders/schedule.go                    |  19 ++++",
          " internal/reminders/schedule_test.go               |  58 +++++++++",
          " internal/reminders/store.go                       |  41 +++++--",
          " internal/reminders/store_test.go                  |  96 ++++++++++++++",
          " migrations/0042_reminder_jobs_unique_due.down.sql |   3 +",
          " migrations/0042_reminder_jobs_unique_due.up.sql   |  18 ++++",
          " 7 files changed, 236 insertions(+), 13 deletions(-)",
        ]),
      }
    )
    .tool("Read", { file_path: join(worktree, "AGENTS.md") }, 16, {
      output: numbered([
        "# sprout-api",
        "",
        "Go 1.24 service `sproutd` (cmd/sproutd) backed by Postgres 16.",
        "",
        "## Commands",
        "- Build: `go build ./...`",
        "- Lint: `golangci-lint run --timeout=5m` (config in .golangci.yml)",
        "- Unit tests: `go test -race ./...`",
        "- Integration tests: `make test-integration` (needs Docker; starts postgres:16 from docker-compose.test.yml, honours PGPORT)",
        "- Run locally: `go run ./cmd/sproutd` with DATABASE_URL and PORT; PUSH_DRY_RUN=1 logs pushes instead of sending them",
        "",
        "## Conventions",
        "- No code comments; names carry intent.",
        "- Every schema change is a numbered up/down pair in migrations/.",
        "- Handlers return errors as problem+json through httpx.WriteProblem.",
      ]),
      after: 0.4,
    })
    .tool("Read", { file_path: join(worktree, "migrations/0042_reminder_jobs_unique_due.up.sql") }, 22, {
      output: numbered([
        "ALTER TABLE reminder_jobs ADD COLUMN due_on date;",
        "",
        "UPDATE reminder_jobs j",
        "SET due_on = (j.scheduled_at AT TIME ZONE u.time_zone)::date",
        "FROM users u",
        "WHERE u.id = j.user_id;",
        "",
        "DELETE FROM reminder_jobs a",
        "USING reminder_jobs b",
        "WHERE a.plant_id = b.plant_id",
        "  AND a.kind = b.kind",
        "  AND a.due_on = b.due_on",
        "  AND a.id > b.id;",
        "",
        "ALTER TABLE reminder_jobs ALTER COLUMN due_on SET NOT NULL;",
        "",
        "CREATE UNIQUE INDEX reminder_jobs_plant_kind_due_key",
        "  ON reminder_jobs (plant_id, kind, due_on);",
      ]),
      after: 0.3,
    })
    .tool("Read", { file_path: join(worktree, "internal/reminders/store.go"), offset: 28, limit: 34 }, 29, {
      output: numbered(
        [
          "func (s *Store) EnqueueJob(ctx context.Context, job Job) (Job, bool, error) {",
          "\tdue := dueDate(job.ScheduledAt, job.TimeZone)",
          "\trow := s.db.QueryRow(ctx, `",
          "\t\tINSERT INTO reminder_jobs (id, plant_id, user_id, kind, scheduled_at, due_on)",
          "\t\tVALUES ($1, $2, $3, $4, $5, $6)",
          "\t\tON CONFLICT (plant_id, kind, due_on) DO NOTHING",
          "\t\tRETURNING id, scheduled_at, due_on`,",
          "\t\tjob.ID, job.PlantID, job.UserID, job.Kind, job.ScheduledAt, due)",
          "\terr := row.Scan(&job.ID, &job.ScheduledAt, &job.DueOn)",
          "\tif errors.Is(err, pgx.ErrNoRows) {",
          "\t\texisting, err := s.jobFor(ctx, job.PlantID, job.Kind, due)",
          "\t\treturn existing, false, err",
          "\t}",
          "\tif err != nil {",
          "\t\treturn Job{}, false, fmt.Errorf(\"enqueue reminder job: %w\", err)",
          "\t}",
          "\treturn job, true, nil",
          "}",
          "",
          "func (s *Store) jobFor(ctx context.Context, plantID PlantID, kind Kind, due time.Time) (Job, error) {",
          "\tvar job Job",
          "\terr := s.db.QueryRow(ctx, `",
          "\t\tSELECT id, plant_id, user_id, kind, scheduled_at, due_on",
          "\t\tFROM reminder_jobs",
          "\t\tWHERE plant_id = $1 AND kind = $2 AND due_on = $3`,",
          "\t\tplantID, kind, due,",
          "\t).Scan(&job.ID, &job.PlantID, &job.UserID, &job.Kind, &job.ScheduledAt, &job.DueOn)",
          "\treturn job, err",
          "}",
        ],
        28
      ),
      after: 0.3,
    })
    .tool(
      "Grep",
      { pattern: "EnqueueJob\\(", path: worktree, output_mode: "content", "-n": true },
      36,
      {
        output: md([
          `${worktree}/internal/reminders/handler.go:47:\tjob, created, err := h.store.EnqueueJob(r.Context(), req.toJob(userID))`,
          `${worktree}/internal/reminders/planner.go:88:\t\tif _, _, err := p.store.EnqueueJob(ctx, job); err != nil {`,
          `${worktree}/internal/reminders/store.go:28:func (s *Store) EnqueueJob(ctx context.Context, job Job) (Job, bool, error) {`,
          `${worktree}/internal/reminders/store_test.go:31:\tfirst, created, err := store.EnqueueJob(ctx, job)`,
          `${worktree}/internal/reminders/store_test.go:38:\tsecond, created, err := store.EnqueueJob(ctx, job)`,
          `${worktree}/internal/reminders/store_test.go:71:\t_, created, err = store.EnqueueJob(ctx, fertilize)`,
        ]),
      }
    )
    .thinking(
      "planner.go ignores the created flag, which is what we want: the nightly planner re-enqueues the next seven days and has to be idempotent. The handler now has to distinguish created from existing. The unique key includes kind, so watering and fertilizing on the same day stay separate. The migration deletes sent duplicates too, otherwise the unique index would fail on historical rows. Next: dueDate across the DST boundary.",
      42
    )
    .tool("Read", { file_path: join(worktree, "internal/reminders/schedule.go"), offset: 12, limit: 14 }, 46, {
      output: numbered(
        [
          "func dueDate(at time.Time, tz string) time.Time {",
          "\tloc, err := time.LoadLocation(tz)",
          "\tif err != nil {",
          "\t\tloc = time.UTC",
          "\t}",
          "\tlocal := at.In(loc)",
          "\treturn time.Date(local.Year(), local.Month(), local.Day(), 0, 0, 0, 0, time.UTC)",
          "}",
        ],
        12
      ),
      after: 0.3,
    })
    .tool(
      "Grep",
      { pattern: "reminders/jobs", path: join(iosRepo, "SproutKit"), output_mode: "content", "-n": true },
      53,
      {
        output: `${iosClient}:49:        var request = URLRequest(url: baseURL.appending(path: "v2/reminders/jobs"))`,
      }
    )
    .tool("Read", { file_path: iosClient, offset: 48, limit: 11 }, 57, {
      output: numbered(
        [
          "    func enqueue(_ job: ReminderJobPayload) async throws -> ReminderJob.ID {",
          "        var request = URLRequest(url: baseURL.appending(path: \"v2/reminders/jobs\"))",
          "        request.httpMethod = \"POST\"",
          "        request.httpBody = try encoder.encode(job)",
          "        let (data, response) = try await session.data(for: request)",
          "        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {",
          "            throw SyncError.unexpectedStatus((response as? HTTPURLResponse)?.statusCode ?? -1)",
          "        }",
          "        return try decoder.decode(EnqueueResponse.self, from: data).jobID",
          "    }",
        ],
        48
      ),
      after: 0.3,
    })
    .tool(
      "TodoWrite",
      {
        todos: [
          { content: "Review diff, AGENTS.md and the iOS client contract", status: "completed", activeForm: "Reviewing diff" },
          { content: "Build, vet, lint and unit tests", status: "in_progress", activeForm: "Running build, lint and unit tests" },
          { content: "Postgres integration tests", status: "pending", activeForm: "Running Postgres integration tests" },
          {
            content: "Verify duplicate POST and DST edge case against local sproutd",
            status: "pending",
            activeForm: "Verifying dedupe against local sproutd",
          },
          { content: "Write result.json", status: "pending", activeForm: "Writing result.json" },
        ],
      },
      63,
      {
        output:
          "Todos have been modified successfully. Ensure that you continue to use the todo list to track your progress. Please proceed with the current tasks if applicable",
        after: 0.2,
      }
    )
    .tool(
      "Bash",
      { command: `k9 progress ${id} 35 "Build, lint and unit tests"`, description: "Report progress to K9" },
      66,
      { output: `Progress updated: ${id} 35% (Build, lint and unit tests)` }
    )
    .tool(
      "Bash",
      { command: "go build ./... && go vet ./...", description: "Build and vet all packages" },
      70,
      { output: "", after: 38 }
    )
    .tool(
      "Bash",
      { command: "golangci-lint run --timeout=5m", description: "Run the repository linter" },
      112,
      { output: "0 issues.", after: 51 }
    )
    .tool(
      "Bash",
      { command: "go test -race -count=1 ./...", description: "Run unit tests with the race detector" },
      168,
      {
        output: md([
          "ok  \tgithub.com/fernleaf/sprout-api/cmd/sproutd\t0.041s",
          "ok  \tgithub.com/fernleaf/sprout-api/internal/auth\t1.212s",
          "ok  \tgithub.com/fernleaf/sprout-api/internal/plants\t1.874s",
          "ok  \tgithub.com/fernleaf/sprout-api/internal/push\t0.932s",
          "ok  \tgithub.com/fernleaf/sprout-api/internal/reminders\t3.412s",
          "ok  \tgithub.com/fernleaf/sprout-api/internal/sync\t2.106s",
          "?   \tgithub.com/fernleaf/sprout-api/internal/testutil\t[no test files]",
        ]),
        after: 66,
      }
    )
    .tool(
      "Bash",
      { command: `k9 progress ${id} 65 "Integration tests and live dedupe check"`, description: "Report progress to K9" },
      240,
      { output: `Progress updated: ${id} 65% (Integration tests and live dedupe check)` }
    )
    .tool(
      "Bash",
      {
        command: "PGPORT=55432 COMPOSE_PROJECT_NAME=k9-pr131 make test-integration",
        description: "Run Postgres integration tests on a free port",
      },
      245,
      {
        output: md([
          "docker compose -f docker-compose.test.yml up -d --wait postgres",
          " ✔ Container k9-pr131-postgres-1  Healthy",
          "go run ./cmd/sproutd migrate up",
          "applied 42 migrations (latest 0042_reminder_jobs_unique_due)",
          "go test -tags integration -count=1 ./internal/...",
          "ok  \tgithub.com/fernleaf/sprout-api/internal/plants/integration\t6.204s",
          "ok  \tgithub.com/fernleaf/sprout-api/internal/reminders/integration\t12.811s",
          "ok  \tgithub.com/fernleaf/sprout-api/internal/sync/integration\t9.477s",
        ]),
        after: 182,
      }
    )
    .tool(
      "Bash",
      {
        command: `${sproutdEnv} nohup go run ./cmd/sproutd > /tmp/k9-pr131-sproutd.log 2>&1 &\nsleep 4 && curl -s localhost:18431/healthz`,
        description: "Start sproutd on a free port with dry-run push",
      },
      432,
      { output: "{\"status\":\"ok\",\"db\":\"ok\"}", after: 6 }
    )
    .tool(
      "Bash",
      {
        command: md([
          "TOKEN=$(go run ./cmd/sproutd token --user u_01JDX4K2)",
          "for i in 1 2; do",
          "  curl -s -w ' %{http_code}\\n' -H \"Authorization: Bearer $TOKEN\" \\",
          "    -d '{\"plant_id\":\"pl_01JDX4M7\",\"kind\":\"watering\",\"scheduled_at\":\"2026-12-15T08:00:00-05:00\"}' \\",
          "    localhost:18431/v2/reminders/jobs",
          "done",
        ]),
        description: "Post the same watering job twice",
      },
      446,
      {
        output: md([
          "{\"job_id\":\"rj_01JF3Q8V2MZK4T9W\",\"plant_id\":\"pl_01JDX4M7\",\"kind\":\"watering\",\"due_on\":\"2026-12-15\"} 201",
          "{\"job_id\":\"rj_01JF3Q8V2MZK4T9W\",\"plant_id\":\"pl_01JDX4M7\",\"kind\":\"watering\",\"due_on\":\"2026-12-15\"} 200",
        ]),
        after: 3,
      }
    )
    .tool(
      "Bash",
      {
        command: `${psql} "select count(*) from reminder_jobs where plant_id = 'pl_01JDX4M7' and due_on = '2026-12-15'"`,
        description: "Count jobs for the pair",
      },
      455,
      { output: "1" }
    )
    .thinking(
      "Happy path holds. Now the case behind the iOS bug: 01:30 on 2026-11-01 happens twice in America/New_York. A device that scheduled before the fall-back sends -04:00, one after sends -05:00. Both must map to due_on 2026-11-01 and produce a single push.",
      462
    )
    .tool(
      "Bash",
      {
        command: "go test ./internal/reminders/ -run 'TestDueDate_DST|TestEnqueueJob_' -v -count=1",
        description: "Run the new DST and dedupe tests verbosely",
      },
      470,
      {
        output: md([
          "=== RUN   TestDueDate_DSTFallBack",
          "--- PASS: TestDueDate_DSTFallBack (0.00s)",
          "=== RUN   TestDueDate_DSTSpringForward",
          "--- PASS: TestDueDate_DSTSpringForward (0.00s)",
          "=== RUN   TestEnqueueJob_DedupesSamePlantAndDay",
          "--- PASS: TestEnqueueJob_DedupesSamePlantAndDay (0.21s)",
          "=== RUN   TestEnqueueJob_KeepsKindsApart",
          "--- PASS: TestEnqueueJob_KeepsKindsApart (0.18s)",
          "PASS",
          "ok  \tgithub.com/fernleaf/sprout-api/internal/reminders\t0.611s",
        ]),
        after: 7,
      }
    )
    .tool(
      "Bash",
      {
        command: md([
          "TOKEN=$(go run ./cmd/sproutd token --user u_01JDX4K2)",
          "for at in 2026-11-01T01:30:00-04:00 2026-11-01T01:30:00-05:00; do",
          "  curl -s -w ' %{http_code}\\n' -H \"Authorization: Bearer $TOKEN\" \\",
          "    -d \"{\\\"plant_id\\\":\\\"pl_01JDX4N9\\\",\\\"kind\\\":\\\"watering\\\",\\\"scheduled_at\\\":\\\"$at\\\"}\" \\",
          "    localhost:18431/v2/reminders/jobs",
          "done",
          "curl -s -X POST localhost:18431/internal/reminders/tick?at=2026-11-01T06:31:00Z",
          "grep 'push dry-run' /tmp/k9-pr131-sproutd.log | grep pl_01JDX4N9",
        ]),
        description: "Post the DST fall-back hour from two devices and run a tick",
      },
      488,
      {
        output: md([
          "{\"job_id\":\"rj_01JF3QB1XH7C2N5D\",\"plant_id\":\"pl_01JDX4N9\",\"kind\":\"watering\",\"due_on\":\"2026-11-01\"} 201",
          "{\"job_id\":\"rj_01JF3QB1XH7C2N5D\",\"plant_id\":\"pl_01JDX4N9\",\"kind\":\"watering\",\"due_on\":\"2026-11-01\"} 200",
          "{\"dispatched\":1}",
          "level=INFO msg=\"push dry-run\" plant=pl_01JDX4N9 kind=watering token=…7b2e title=\"Time to water your Fiddle Leaf Fig\"",
        ]),
        after: 4,
      }
    )
    .tool(
      "Write",
      {
        file_path: dupesPath,
        content: md([
          "INSERT INTO users (id, email, time_zone)",
          "SELECT 'u_fx_' || g, 'fx' || g || '@example.test', 'America/New_York'",
          "FROM generate_series(0, 8999) AS g;",
          "",
          "INSERT INTO plants (id, user_id, name, room)",
          "SELECT 'pl_fx_' || g, 'u_fx_' || (g % 9000), 'Golden Pothos', 'Kitchen'",
          "FROM generate_series(0, 49999) AS g;",
          "",
          "INSERT INTO reminder_jobs (id, plant_id, user_id, kind, scheduled_at)",
          "SELECT 'rj_fx_' || g, 'pl_fx_' || (g % 50000), 'u_fx_' || (g % 50000 % 9000), 'watering',",
          "       timestamptz '2026-12-01 13:00+00' + (g / 50000) * interval '1 day'",
          "FROM generate_series(0, 249999) AS g;",
          "",
          "INSERT INTO reminder_jobs (id, plant_id, user_id, kind, scheduled_at)",
          "SELECT 'rj_fx_dup_' || g, 'pl_fx_' || g, 'u_fx_' || (g % 9000), 'watering',",
          "       timestamptz '2026-12-01 13:05+00'",
          "FROM generate_series(0, 36) AS g;",
        ]),
      },
      512,
      { output: `File created successfully at: ${dupesPath}`, after: 0.3 }
    )
    .tool(
      "Bash",
      {
        command: md([
          "go run ./cmd/sproutd migrate down 1",
          `psql 'postgres://sprout:sprout@localhost:55432/sprout_test' -f ${dupesPath}`,
          "go run ./cmd/sproutd migrate up",
          `${psql} "select count(*) - count(distinct (plant_id, kind, due_on)) from reminder_jobs"`,
        ]),
        description: "Apply the migration over a fixture with duplicate jobs",
      },
      530,
      {
        output: md([
          "rolled back 0042_reminder_jobs_unique_due (12ms)",
          "INSERT 0 9000",
          "INSERT 0 50000",
          "INSERT 0 250000",
          "INSERT 0 37",
          "applied 0042_reminder_jobs_unique_due (318ms)",
          "0",
        ]),
        after: 41,
      }
    )
    .tool(
      "Bash",
      {
        command: "kill $(lsof -ti :18431); COMPOSE_PROJECT_NAME=k9-pr131 docker compose -f docker-compose.test.yml down -v",
        description: "Stop sproutd and remove the test database",
      },
      580,
      {
        output: md([" ✔ Container k9-pr131-postgres-1  Removed", " ✔ Network k9-pr131_default      Removed"]),
        after: 4,
      }
    )
    .tool(
      "Bash",
      { command: `k9 progress ${id} 90 "Writing result"`, description: "Report progress to K9" },
      588,
      { output: `Progress updated: ${id} 90% (Writing result)` }
    )
    .tool("Write", { file_path: `${resultPath}.tmp`, content: JSON.stringify(qa, null, 2) }, 640, {
      output: `File created successfully at: ${resultPath}.tmp`,
      after: 0.4,
    })
    .tool(
      "Bash",
      { command: `mv ${resultPath}.tmp ${resultPath} && echo ok`, description: "Publish result.json atomically" },
      644,
      { output: "ok" }
    )
    .say(
      md([
        "Ready to merge. Summary:",
        "",
        "- Build, vet, `golangci-lint` (0 issues), `go test -race ./...` and `make test-integration` all pass.",
        "- A duplicate POST for the same plant, kind and day returns `200` with the existing job; only one row is stored.",
        "- The DST fall-back hour posted from two devices maps to `due_on = 2026-11-01` and produces one push.",
        "- Migration 0042 removed all 37 seeded duplicates and built the unique index in 318 ms on 250k rows.",
        "- The iOS `ReminderSyncClient.enqueue` accepts any 2xx, so the new `200` needs no client change.",
        "",
        `Result written to ${resultPath}.`,
      ]),
      648
    );
  return transcript;
}

function seedPr131(ctx: SeedContext): void {
  const id = `pr-131@${API}`;
  const title = "Deduplicate reminder jobs by plant and due date";
  const head = sha(`${id}:head`);
  const patch = patchId(id);
  const worktree = ctx.worktree(API, "pr-131");
  const label = `PR #131 @${API}`;
  const verifyLabel = `${label} · Verify`;
  const files = [
    "migrations/0042_reminder_jobs_unique_due.up.sql",
    "migrations/0042_reminder_jobs_unique_due.down.sql",
    "internal/reminders/store.go",
    "internal/reminders/schedule.go",
    "internal/reminders/handler.go",
    "internal/reminders/store_test.go",
    "internal/reminders/schedule_test.go",
  ];
  const screenSummary =
    "[claude] Focused backend fix: unique (plant_id, kind, due_on) index with a cleanup migration and ON CONFLICT DO NOTHING in the reminder store, plus tests. No build, CI or dependency changes.";
  const problem =
    "People got two identical watering reminders for the same plant on the same day, most often after a daylight-saving change or when two devices synced the same schedule.";

  const qa: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: ENGINE,
    status: "ready_to_merge",
    fixes_applied_by_agent: [],
    checks: [
      { name: "go build ./... && go vet ./...", passed: true, notes: "Clean build, vet reported nothing" },
      { name: "golangci-lint run --timeout=5m", passed: true, notes: "0 issues." },
      { name: "go test -race -count=1 ./...", passed: true, notes: "6 packages ok; internal/reminders 3.4s" },
      {
        name: "make test-integration (postgres:16 on :55432)",
        passed: true,
        notes: "ok internal/reminders/integration 12.8s; 42 migrations applied including 0042",
      },
      {
        name: "Changed behavior: POST /v2/reminders/jobs twice for the same plant and day (sproutd on :18431)",
        passed: true,
        notes: "201 then 200 with the same job_id rj_01JF3Q8V2MZK4T9W; one row in reminder_jobs",
      },
      {
        name: "Edge case: DST fall-back, 01:30 America/New_York on 2026-11-01 posted from two devices",
        passed: true,
        notes: "Both resolved to due_on 2026-11-01; one job and one push in the dry-run dispatcher log",
      },
      {
        name: "Migration 0042 over a 250k-row fixture with 37 duplicate plant/kind/day pairs",
        passed: true,
        notes: "Duplicates removed keeping the lowest id; unique index built in 318 ms",
      },
      {
        name: "Cross-repo contract: sprout-ios ReminderSyncClient.enqueue",
        passed: true,
        notes: "Accepts any 2xx and decodes job_id, so the new 200 on duplicates needs no client change",
      },
    ],
    summary:
      "Ready to merge: reminder jobs are now unique per plant, kind and local day, a duplicate POST returns the existing job, and build, lint, unit, integration and a DST double-post all pass locally.",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Each plant now gets at most one reminder job per kind and local calendar day: a second insert returns the existing job instead of creating another, and a migration removes duplicates already queued.",
      problem_and_impact:
        "Before: a schedule re-sent after a DST change, or the same schedule synced from an iPhone and an iPad, created a second job and a second push. After: the server stores and sends one reminder per plant, kind and day whatever the clients send.",
      scope_summary:
        "Reminder job storage and due-date calculation in internal/reminders, plus migration 0042; a duplicate POST now answers 200 instead of 201.",
      files_changed: files,
      verified_highlights: [
        "Duplicate POST returns 200 with the existing job; one row stored",
        "DST fall-back hour from two devices yields one job and one push",
        "Migration removes existing duplicates and builds the unique index",
        "iOS client accepts the new 200 response unchanged",
      ],
      unverified_gaps: ["APNs delivery was exercised only through the dry-run dispatcher; no real device received a push."],
      review_caveats: [
        "The unique index is built without CONCURRENTLY: 318 ms on the 250k-row fixture, so expect a brief write lock on reminder_jobs during deploy (production holds about 1.1M rows).",
        "sprout-ios PR #486 fixes the client side of the same DST bug; this backend change is safe to merge first.",
      ],
    },
    details_markdown: md([
      "## Diff review",
      "- `migrations/0042_reminder_jobs_unique_due.up.sql` adds `reminder_jobs.due_on`, backfills it from `scheduled_at` in the user's time zone, deletes duplicate (plant_id, kind, due_on) rows keeping the lowest id, and creates `reminder_jobs_plant_kind_due_key`. The down file drops the index and the column.",
      "- `internal/reminders/store.go`: `EnqueueJob` inserts with `ON CONFLICT (plant_id, kind, due_on) DO NOTHING`; on `pgx.ErrNoRows` it loads and returns the existing job with `created=false`.",
      "- `internal/reminders/schedule.go`: `dueDate(at, tz)` truncates to the calendar day in the user's zone, so 01:30 before and after the fall-back map to the same day.",
      "- `internal/reminders/handler.go`: `POST /v2/reminders/jobs` answers `200` with the existing job when `created=false`, `201` otherwise.",
      "- Tests: `TestEnqueueJob_DedupesSamePlantAndDay`, `TestEnqueueJob_KeepsKindsApart`, `TestDueDate_DSTFallBack`, `TestDueDate_DSTSpringForward`.",
      "",
      "No build, CI or dependency files changed. `planner.go` ignores the created flag, which keeps the nightly planner idempotent.",
      "",
      "## Checks",
      "| Command | Result |",
      "| --- | --- |",
      "| `go build ./... && go vet ./...` | clean |",
      "| `golangci-lint run --timeout=5m` | 0 issues |",
      "| `go test -race -count=1 ./...` | 6 packages ok |",
      "| `make test-integration` (postgres:16 on :55432) | ok |",
      "",
      "## Behavior",
      "Started `sproutd` on :18431 against the integration database with `PUSH_DRY_RUN=1`.",
      "- Posted the same watering job for Monstera Deliciosa (`pl_01JDX4M7`) twice: `201` then `200`, same `job_id`, one row.",
      "- DST fall-back: posted 01:30 America/New_York on 2026-11-01 with `-04:00` and `-05:00` offsets (two devices either side of the clock change). Both resolved to `due_on = 2026-11-01`; the dry-run dispatcher logged a single push for the Fiddle Leaf Fig.",
      "- Migration over a 250k-row fixture with 37 duplicate pairs: all duplicates removed, lowest ids kept, index built in 318 ms.",
      "",
      "## Project context",
      "`sprout-ios` posts to this endpoint from `SproutKit/Sources/SproutKit/Sync/ReminderSyncClient.swift`. `enqueue(_:)` treats any 2xx as success and decodes `job_id`, so both sides still fit.",
    ]),
    draft_github_comment: "",
  };

  const verify: Result = {
    task_id: id,
    kind: "pr_verify",
    engine: ENGINE,
    status: "ready_to_merge",
    verifier_verdict: "PASS",
    checks: [
      {
        name: "go test -race -count=3 ./internal/reminders/...",
        passed: true,
        notes: "ok ×3; TestEnqueueJob_DedupesSamePlantAndDay and both DST tests stable",
      },
      { name: "golangci-lint run --timeout=5m", passed: true, notes: "0 issues." },
      { name: "make test-integration", passed: true, notes: "ok internal/reminders/integration 13.1s" },
      {
        name: "Concurrent enqueue: 20 parallel POSTs for one plant, kind and day (sproutd on :18502)",
        passed: true,
        notes: "1 × 201, 19 × 200, one row, no unique-violation errors in the log",
      },
      {
        name: "Over-deduplication guard: different kind same day, same plant next day",
        passed: true,
        notes: "Watering and fertilizing for Snake Plant stay two jobs; consecutive days stay two jobs",
      },
      {
        name: "Spring-forward: 02:30 on 2027-03-14 in America/New_York (a time that does not exist)",
        passed: true,
        notes: "Accepted and mapped to due_on 2027-03-14",
      },
      {
        name: "Migration down/up with seeded duplicates",
        passed: true,
        notes: "down drops the index and column; up deletes exactly 37 rows and recreates the index",
      },
    ],
    summary:
      "PASS: independently confirmed one reminder job per plant, kind and local day, including 20 concurrent posts and both DST transitions; no regressions in the reminders or push packages.",
    decision_card: {
      verdict: "merge",
      risk_level: "low",
      problem_solved: problem,
      solution_summary:
        "Verified that duplicate and concurrent enqueue requests collapse into one job and one push, without merging different reminder kinds or different days.",
      problem_and_impact:
        "Duplicate watering reminders stop at the server regardless of which client version sends the schedule.",
      scope_summary: "internal/reminders store, schedule and handler, plus migration 0042.",
      files_changed: files,
      verified_highlights: [
        "20 concurrent POSTs produce exactly one job",
        "Fall-back and spring-forward hours map to the correct local day",
        "Different kinds and different days are never merged",
        "Migration down/up is reversible and removes exactly the seeded duplicates",
      ],
      unverified_gaps: [],
      review_caveats: ["Deploy outside the morning reminder peak: the index build briefly locks writes to reminder_jobs."],
    },
    details_markdown: md([
      "## Scope",
      "`git diff origin/main...HEAD`: 7 files, +236/−13. Claims checked: one job per plant, kind and local day; duplicate POST returns the existing job; DST-safe due dates; migration removes existing duplicates.",
      "",
      "## Commands",
      "- `go test -race -count=3 ./internal/reminders/...`: ok three times.",
      "- `golangci-lint run --timeout=5m`: 0 issues.",
      "- `make test-integration`: ok (13.1s).",
      "",
      "## Independent behavior checks (sproutd on :18502, Postgres on :55491)",
      "1. 20 parallel POSTs for the same plant, kind and day: one `201`, nineteen `200`, one row, no `23505` errors logged.",
      "2. Watering and fertilizing for Snake Plant on the same day stay two jobs; the same plant on consecutive days stays two jobs.",
      "3. 02:30 on 2027-03-14 (skipped by the spring-forward change) is accepted and lands on `due_on = 2027-03-14`.",
      "4. `migrate down 1` drops the index and column; `migrate up` with 37 seeded duplicates deletes exactly 37 rows.",
      "",
      "No source files were modified during verification.",
    ]),
    draft_github_comment: "",
  };

  ctx.task({
    id,
    repo: API,
    kind: "pr",
    number: 131,
    title,
    author: "priya-n",
    status: "ready_to_merge",
    created: "5h21m",
    updated: "4h54m40s",
    started: "5h9m30s",
    finished: "4h54m40s",
    lastActivity: "4h54m40s",
    fields: {
      head_sha: head,
      engine: ENGINE,
      summary: problem,
      worktree_path: worktree,
      branch_name: "k9/pr-131",
      head_ref_name: "priya/dedupe-reminder-jobs",
      rex_session_id: REX_K9_SESSION,
      rex_window_id: rexWindow(id, "verify"),
      rex_session_label: label,
      fixes_json: "[]",
      progress_percent: 100,
      progress_step: "Finished (ready_to_merge)",
      live_activity: null,
      ci_status: "passing",
      ci_checks_json: ciChecks(API, 12_877_160_248, [done("go test"), done("golangci-lint"), done("integration (postgres)")]),
      mergeable: "MERGEABLE",
      merge_state_status: "CLEAN",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: "APPROVED",
      unresolved_threads_count: 0,
      review_threads_json: "[]",
      blocker_tier: "ready",
      verifier_verdict: "PASS",
      verifier_engine: ENGINE,
      verifier_summary: verify.summary,
      verified_head_sha: head,
      verified_patch_id: patch,
      comment_slop_json: cleanSlop(ctx, 5, "4h54m40s"),
    },
  });

  const qaRun = ctx.run({
    task: id,
    kind: "default",
    status: "done",
    requestedBy: "system",
    engine: ENGINE,
    created: "5h21m",
    started: "5h20m40s",
    finished: "5h9m47s",
    result: qa,
    headSha: head,
    patchId: patch,
    transcript: pr131QaTranscript(ctx, id, worktree, qa),
  });
  const verifyRun = ctx.run({
    task: id,
    kind: "verify",
    status: "done",
    requestedBy: "autonomy",
    engine: ENGINE,
    created: "5h9m45s",
    started: "5h9m30s",
    finished: "4h54m40s",
    request: { prior_status: "ready_to_merge", prior_summary: problem },
    result: verify,
    headSha: head,
    patchId: patch,
    verdict: "PASS",
  });

  ctx.historyResult(id, qaRun, "default", qa);
  ctx.historyResult(id, verifyRun, "verify", verify);
  ctx.result(id, qa, "result-prior.json");
  ctx.result(id, verify);
  ctx.report(id);

  ctx.decisions(id, [
    {
      at: "5h21m",
      phase: "triage",
      decision: "queued",
      why: screenSummary,
      evidence: `base=main sha=${short(head)}`,
      result: "queued",
    },
    {
      at: "5h20m40s",
      phase: "start",
      decision: "dispatch:pr-qa.md",
      why: `Launched in Rex (${ENGINE})`,
      evidence: `run=${qaRun}:default by=system engine=${ENGINE} tab=${label} base=origin/main`,
      result: "running",
    },
    {
      at: "5h9m47s",
      phase: "complete",
      decision: "ready_to_merge",
      why: qa.summary,
      evidence: "run=default kind=pr_qa shots=0",
      result: "ready_to_merge",
    },
    {
      at: "5h9m46s",
      phase: "autonomy",
      decision: "auto-verify-after-qa",
      why: "Triggered independent verification after default run",
      evidence: `autonomy=babysit head=${short(head)}`,
      result: "queued",
    },
    {
      at: "5h9m45s",
      phase: "verify",
      decision: `queue-verifier:${ENGINE}`,
      why: `independent verification requested (author=${ENGINE})`,
      evidence: `reviewer=${ENGINE} by=autonomy`,
      result: "queued",
    },
    {
      at: "5h9m30s",
      phase: "start",
      decision: "dispatch:pr-verify.md",
      why: `Independent verification (${ENGINE})`,
      evidence: `run=${verifyRun}:verify by=autonomy engine=${ENGINE} tab=${verifyLabel} base=origin/main`,
      result: "running",
    },
    {
      at: "4h54m40s",
      phase: "verify",
      decision: "verifier:PASS",
      why: verify.summary,
      evidence: `engine=${ENGINE} head=${short(head)} patchId=${patch.slice(0, 12)}`,
      result: "PASS",
    },
  ]);

  finalTail(ctx, id, worktree, [
    {
      kind: "tool",
      name: "Bash",
      arg: "go test -race -count=3 ./internal/reminders/...",
      result: [
        "ok  github.com/fernleaf/sprout-api/internal/reminders  3.388s",
        "ok  github.com/fernleaf/sprout-api/internal/reminders/integration  (cached)",
      ],
    },
    {
      kind: "tool",
      name: "Bash",
      arg: "seq 20 | xargs -P 20 -I{} curl -s -o /dev/null -w '%{http_code}\\n' … | sort | uniq -c",
      result: ["   1 201", "  19 200"],
    },
    {
      kind: "tool",
      name: "Bash",
      arg: "go run ./cmd/sproutd migrate down 1 && go run ./cmd/sproutd migrate up",
      result: ["rolled back 0042_reminder_jobs_unique_due (11ms)", "applied 0042_reminder_jobs_unique_due (296ms)"],
    },
    { kind: "tool", name: "Write", arg: join(ctx.runsDir, id, "result.json.tmp"), result: ["Wrote 66 lines"] },
    {
      kind: "say",
      text: "PASS. One job per plant, kind and local day holds under 20 concurrent posts and across both DST transitions; different kinds and days are never merged; migration 0042 is reversible. Result written to result.json.",
    },
  ]);

  ctx.log("5h21m", `Screened ${id} -> proceed via ${ENGINE}`);
  ctx.log("5h21m", `Queued ${id} (${title})`);
  launchedLog(ctx, "5h20m40s", id, label, "default");
  ctx.log("5h9m47s", `Completed ${id} -> ready_to_merge`);
  ctx.log("5h9m46s", `Auto-triggering independent verification for ${id} after default run`);
  ctx.log("5h9m45s", `Queued independent verification for ${id} using ${ENGINE}`);
  launchedLog(ctx, "5h9m30s", id, verifyLabel, "verify");
  ctx.log("4h54m40s", `Completed ${id} -> ready_to_merge`);
}

function seedPr56(ctx: SeedContext): void {
  const id = `pr-56@${WEB}`;
  const title = "Fix hero image layout shift on mobile Safari";
  const head = sha(`${id}:head`);
  const files = [
    "app/(marketing)/page.tsx",
    "components/hero.tsx",
    "components/analytics.tsx",
    "next.config.ts",
    "public/images/hero-monstera.avif",
  ];
  const reason =
    "The layout-shift fix itself is small, but this first-time contributor also switches components/analytics.tsx to Plausible's outbound-link script and adds a next.config.ts rewrite that proxies /stats/* to plausible.io. That changes what the site tracks and runs at build time, so confirm it is wanted before K9 runs the PR.";
  const summary = `Needs decision: ${reason}`;
  const screen: Result = {
    task_id: id,
    kind: "pr_qa",
    engine: ENGINE,
    status: "needs_review",
    summary,
    details_markdown: md([
      "Decision: needs_decision",
      "",
      "## Why Maintainer Decision Is Needed",
      reason,
      "",
      `## Changed Files (${files.length})`,
      ...files.map((file) => `- ${file}`),
    ]),
    draft_github_comment: "",
  };

  ctx.task({
    id,
    repo: WEB,
    kind: "pr",
    number: 56,
    title,
    author: "kai-dev",
    status: "needs_decision",
    created: "2h41m",
    updated: "2h41m",
    finished: "2h41m",
    fields: {
      head_sha: head,
      summary,
      head_ref_name: "fix-hero-cls",
      ci_status: "action_required",
      ci_checks_json: JSON.stringify([
        {
          name: "CI",
          status: "COMPLETED",
          conclusion: "ACTION_REQUIRED",
          url: `https://github.com/${repoByKey(WEB).slug}/actions/runs/12880533417`,
          workflow: "CI",
        },
      ] satisfies CICheckItem[]),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      conflict_files_json: "[]",
      review_decision: null,
      unresolved_threads_count: 0,
      review_threads_json: "[]",
      blocker_tier: "merge-gate",
    },
  });

  ctx.result(id, screen);
  ctx.report(id);
  ctx.log("2h41m", `Screened ${id} -> needs_decision via ${ENGINE}`);
}

function seedPr128(ctx: SeedContext): void {
  const id = `pr-128@${API}`;
  const title = "Update Go toolchain to 1.25.5";
  const head = sha(`${id}:head`);
  const summary =
    "[claude] Renovate toolchain bump: the go.mod toolchain directive and the Dockerfile builder image move from Go 1.24.11 to 1.25.5. No source, workflow or module requirement changes; safe to run QA.";

  ctx.task({
    id,
    repo: API,
    kind: "pr",
    number: 128,
    title,
    author: "renovate[bot]",
    status: "queued",
    created: "7m",
    updated: "7m",
    fields: {
      head_sha: head,
      summary,
      head_ref_name: "renovate/go-1.x",
      ci_status: "pending",
      ci_checks_json: ciChecks(API, 12_883_902_771, [
        done("golangci-lint"),
        { name: "go test", status: "IN_PROGRESS", conclusion: null },
        { name: "integration (postgres)", status: "QUEUED", conclusion: null },
      ]),
      mergeable: "MERGEABLE",
      merge_state_status: "BLOCKED",
      local_merge_clean: 1,
      conflict_files_json: "[]",
      review_decision: null,
      unresolved_threads_count: 0,
      review_threads_json: "[]",
      blocker_tier: "merge-gate",
    },
  });

  ctx.run({
    task: id,
    kind: "default",
    status: "pending",
    requestedBy: "system",
    engine: ENGINE,
    created: "7m",
  });

  ctx.decisions(id, [
    {
      at: "7m",
      phase: "triage",
      decision: "queued",
      why: summary,
      evidence: `base=main sha=${short(head)}`,
      result: "queued",
    },
  ]);

  ctx.log("7m", `Screened ${id} -> proceed via ${ENGINE}`);
  ctx.log("7m", `Queued ${id} (${title})`);
}

export function seedServices(ctx: SeedContext): void {
  seedPr57(ctx);
  const pr129 = seedPr129Review(ctx);
  seedIssue127(ctx);
  seedPr129Threads(ctx, pr129);
  seedPr56(ctx);
  seedPr131(ctx);
  seedPr128(ctx);
}
