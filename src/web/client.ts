export const WEB_CONSOLE_CLIENT_JS = `
(function () {
  var ACTIVE_STATUSES = { running: true, awaiting_input: true, triaging: true };
  var ATTENTION_STATUSES = {
    awaiting_input: true,
    needs_decision: true,
    needs_device: true,
    needs_info: true,
    needs_review: true,
    close_recommended: true,
    security_blocked: true,
    stalled: true,
    failed: true
  };
  var READY_STATUSES = {
    ready_to_merge: true,
    took_over_and_fixed: true,
    fix_ready_for_pr: true,
    reproduced: true
  };

  var state = {
    snapshot: null,
    settingsSummary: null,
    demoMode: false,
    connected: false,
    tab: "queue",
    filter: "all",
    search: "",
    selectedTaskId: null,
    taskDetail: null,
    detailLoading: false,
    detailError: null,
    busyAction: null,
    confirmKey: null,
    confirmTimer: null,
    draftEdits: {},
    followupEdits: {},
    lightbox: {
      open: false,
      items: [],
      index: 0,
      zoom: 1
    },
    theme: localStorage.getItem("k9-web-theme") || "auto",
    logs: []
  };

  var sse = null;
  var reconnectTimer = null;
  var pollTimer = null;
  var lastTaskDetailUpdatedAt = null;

  function el(id) {
    return document.getElementById(id);
  }

  function escapeHtml(value) {
    return String(value == null ? "" : value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function safeExternalUrl(raw) {
    if (typeof raw !== "string") return null;
    var trimmed = raw.trim();
    if (/^https?:\\/\\//i.test(trimmed)) return trimmed;
    return null;
  }

  function formatRelativeTime(iso) {
    if (!iso) return "never";
    var ts = Date.parse(iso);
    if (!Number.isFinite(ts)) return iso;
    var diffSec = Math.max(0, Math.floor((Date.now() - ts) / 1000));
    if (diffSec < 15) return "just now";
    if (diffSec < 60) return diffSec + "s ago";
    var diffMin = Math.floor(diffSec / 60);
    if (diffMin < 60) return diffMin + "m ago";
    var diffHr = Math.floor(diffMin / 60);
    if (diffHr < 24) return diffHr + "h ago";
    var diffDay = Math.floor(diffHr / 24);
    return diffDay + "d ago";
  }

  function statusMeta(status) {
    switch (status) {
      case "running":
        return { label: "Running", tone: "running", pulse: true };
      case "triaging":
        return { label: "Triaging", tone: "running", pulse: true };
      case "awaiting_input":
        return { label: "Awaiting Input", tone: "warn", pulse: true };
      case "needs_decision":
        return { label: "Needs Decision", tone: "warn", pulse: false };
      case "needs_review":
        return { label: "Needs Review", tone: "warn", pulse: false };
      case "needs_device":
        return { label: "Needs Device", tone: "warn", pulse: false };
      case "needs_info":
        return { label: "Needs Info", tone: "muted", pulse: false };
      case "ready_to_merge":
        return { label: "Ready to Merge", tone: "ok", pulse: false };
      case "took_over_and_fixed":
        return { label: "Fixed", tone: "ok", pulse: false };
      case "fix_ready_for_pr":
        return { label: "Fix Ready", tone: "ok", pulse: false };
      case "reproduced":
        return { label: "Reproduced", tone: "ok", pulse: false };
      case "close_recommended":
        return { label: "Close Recommended", tone: "danger", pulse: false };
      case "security_blocked":
        return { label: "Security Blocked", tone: "danger", pulse: false };
      case "stalled":
        return { label: "Stalled", tone: "danger", pulse: false };
      case "failed":
        return { label: "Failed", tone: "danger", pulse: false };
      case "on_hold":
        return { label: "On Hold", tone: "muted", pulse: false };
      case "server_up":
        return { label: "Running", tone: "ok", pulse: false };
      case "paused":
        return { label: "Paused", tone: "muted", pulse: false };
      case "queued":
        return { label: "Queued", tone: "muted", pulse: false };
      case "tracking":
        return { label: "Tracking", tone: "muted", pulse: false };
      case "archived":
        return { label: "Archived", tone: "muted", pulse: false };
      default:
        return { label: status || "Unknown", tone: "muted", pulse: false };
    }
  }

  function taskBadgeLabel(task) {
    if (task.kind === "pr") return "PR #" + task.number;
    if (task.kind === "issue_bug" || task.kind === "issue_feature" || task.kind === "issue_question") {
      return "Issue #" + task.number;
    }
    if (task.kind === "feature_eval") return "Eval";
    if (task.kind === "local") return "Local";
    return task.id;
  }

  function renderStatusPill(status) {
    var meta = statusMeta(status);
    return (
      '<span class="status-pill ' +
      meta.tone +
      '">' +
      (meta.pulse ? '<span class="pulse-dot"></span>' : "") +
      escapeHtml(meta.label) +
      "</span>"
    );
  }

  function safeJsonParse(raw) {
    if (!raw || typeof raw !== "string") return null;
    try {
      return JSON.parse(raw);
    } catch (_e) {
      return null;
    }
  }

  function showToast(message, tone) {
    var host = el("toast-host");
    if (!host) return;
    var node = document.createElement("div");
    node.className = "toast" + (tone ? " " + tone : "");
    node.textContent = message;
    host.appendChild(node);
    setTimeout(function () {
      if (node.parentNode === host) {
        host.removeChild(node);
      }
    }, 3600);
  }

  function applyTheme() {
    var root = document.documentElement;
    if (state.theme === "light" || state.theme === "dark") {
      root.setAttribute("data-theme", state.theme);
    } else {
      root.removeAttribute("data-theme");
    }
    var btn = el("theme-btn");
    if (btn) {
      var label = state.theme === "dark" ? "Dark" : state.theme === "light" ? "Light" : "Auto";
      btn.setAttribute("title", "Theme: " + label);
      btn.setAttribute("aria-label", "Theme: " + label);
      btn.querySelector(".theme-label").textContent = label;
    }
  }

  function cycleTheme() {
    var order = ["auto", "light", "dark"];
    var idx = order.indexOf(state.theme);
    state.theme = order[(idx + 1) % order.length];
    localStorage.setItem("k9-web-theme", state.theme);
    applyTheme();
  }

  async function apiJson(url, options) {
    var res = await fetch(url, options || {});
    var data = null;
    try {
      data = await res.json();
    } catch (_e) {
      data = { ok: false, error: "Unexpected response (" + res.status + ")" };
    }
    return { status: res.status, data: data };
  }

  async function fetchSnapshot() {
    try {
      var result = await apiJson("/api/snapshot");
      if (result.data && result.data.ok && result.data.snapshot) {
        applySnapshotPayload(result.data);
      }
    } catch (_e) {
      state.connected = false;
      renderHeader();
    }
  }

  function applySnapshotPayload(payload) {
    state.snapshot = payload.snapshot;
    if (payload.settings_summary) {
      state.settingsSummary = payload.settings_summary;
    }
    if (typeof payload.demo_mode === "boolean") {
      state.demoMode = payload.demo_mode;
    }
    if (Array.isArray(payload.snapshot.recent_logs)) {
      state.logs = payload.snapshot.recent_logs.slice(-60);
    }
    renderHeader();
    renderNavBadges();
    renderMain();
    if (state.selectedTaskId) {
      var updated = findTask(state.selectedTaskId);
      if (updated && updated.updated_at !== lastTaskDetailUpdatedAt && !state.detailLoading) {
        loadTaskDetail(state.selectedTaskId, true);
      }
    }
  }

  function connectEvents() {
    if (sse) {
      try {
        sse.close();
      } catch (_e) {}
      sse = null;
    }
    if (typeof EventSource === "undefined") {
      startFallbackPolling();
      return;
    }
    sse = new EventSource("/api/events");
    sse.addEventListener("open", function () {
      state.connected = true;
      stopFallbackPolling();
      renderHeader();
    });
    sse.addEventListener("snapshot", function (ev) {
      state.connected = true;
      try {
        var payload = JSON.parse(ev.data);
        if (payload && payload.snapshot) {
          applySnapshotPayload(payload);
        }
      } catch (_e) {}
    });
    sse.addEventListener("log", function (ev) {
      try {
        var payload = JSON.parse(ev.data);
        if (payload && payload.message) {
          state.logs.push(payload.message);
          if (state.logs.length > 80) {
            state.logs.splice(0, state.logs.length - 80);
          }
          if (state.tab === "runtime") {
            renderRuntimeLogsOnly();
          }
        }
      } catch (_e) {}
    });
    sse.addEventListener("status", function (ev) {
      try {
        var payload = JSON.parse(ev.data);
        if (payload && typeof payload.connected === "boolean") {
          state.connected = payload.connected;
          renderHeader();
        }
      } catch (_e) {}
    });
    sse.addEventListener("error", function () {
      state.connected = false;
      renderHeader();
      startFallbackPolling();
      if (sse) {
        try {
          sse.close();
        } catch (_e) {}
        sse = null;
      }
      if (!reconnectTimer) {
        reconnectTimer = setTimeout(function () {
          reconnectTimer = null;
          connectEvents();
        }, 4000);
      }
    });
  }

  function startFallbackPolling() {
    if (pollTimer) return;
    pollTimer = setInterval(function () {
      if (!document.hidden) {
        fetchSnapshot();
      }
    }, 8000);
  }

  function stopFallbackPolling() {
    if (pollTimer) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
  }

  function findTask(taskId) {
    if (!state.snapshot || !Array.isArray(state.snapshot.tasks)) return null;
    for (var i = 0; i < state.snapshot.tasks.length; i++) {
      if (state.snapshot.tasks[i].id === taskId) {
        return state.snapshot.tasks[i];
      }
    }
    return null;
  }

  function draftsForTask(taskId) {
    if (!state.snapshot || !Array.isArray(state.snapshot.drafts)) return [];
    return state.snapshot.drafts.filter(function (d) {
      return d.task_id === taskId;
    });
  }

  function previewForTask(taskId) {
    if (!state.snapshot || !Array.isArray(state.snapshot.previews)) return null;
    for (var i = 0; i < state.snapshot.previews.length; i++) {
      if (state.snapshot.previews[i].task_id === taskId) {
        return state.snapshot.previews[i];
      }
    }
    return null;
  }

  function decisionAfterRunReason(task) {
    return task.kind === "pr" && typeof task.decision_after_run === "string" ? task.decision_after_run.trim() : "";
  }

  function isParkedForDecision(task) {
    return (
      task.status === "needs_decision" &&
      Boolean(task.decision_after_run_status) &&
      (task.kind !== "pr" || (Boolean(task.accepted_head_sha) && task.accepted_head_sha === task.head_sha))
    );
  }

  function requirementsNotDone(task) {
    if (!isParkedForDecision(task) || !task.requirements_json) return [];
    if (task.verifier_verdict !== "PASS" && task.verifier_verdict !== "PASS+NOTES") return [];
    try {
      return JSON.parse(task.requirements_json).filter(function (r) {
        return r.core && r.status !== "done" && !r.accepted;
      });
    } catch (e) {
      return [];
    }
  }

  var DECISION_BEFORE_RUN_STATUSES = ["queued", "triaging", "running", "awaiting_input", "needs_decision", "failed", "stalled"];

  function showsDecisionAfterRun(task) {
    return (
      isParkedForDecision(task) ||
      (Boolean(decisionAfterRunReason(task)) && DECISION_BEFORE_RUN_STATUSES.indexOf(task.status) !== -1)
    );
  }

  function renderHeader() {
    var modePill = el("demo-pill");
    if (modePill) {
      modePill.style.display = state.demoMode ? "inline-flex" : "none";
    }
    var dot = el("conn-dot");
    var text = el("conn-text");
    if (dot && text) {
      if (!state.snapshot) {
        dot.className = "status-dot offline";
        text.textContent = "Connecting…";
      } else if (!state.connected) {
        dot.className = "status-dot offline";
        text.textContent = "Reconnecting…";
      } else if (state.snapshot.paused) {
        dot.className = "status-dot paused";
        text.textContent = "Paused · synced " + formatRelativeTime(state.snapshot.last_tick_at);
      } else {
        dot.className = "status-dot";
        text.textContent = "Live · synced " + formatRelativeTime(state.snapshot.last_tick_at);
      }
    }
    var pauseBtn = el("pause-btn");
    if (pauseBtn && state.snapshot) {
      var paused = Boolean(state.snapshot.paused);
      pauseBtn.setAttribute("aria-label", paused ? "Resume polling" : "Pause polling");
      pauseBtn.setAttribute("title", paused ? "Resume polling" : "Pause polling");
      pauseBtn.querySelector(".pause-label").textContent = paused ? "Resume" : "Pause";
      var pauseIcon = el("pause-icon");
      if (pauseIcon) {
        pauseIcon.innerHTML = paused
          ? '<polygon points="6 4 20 12 6 20 6 4"/>'
          : '<rect x="6" y="4" width="4" height="16" rx="1"/><rect x="14" y="4" width="4" height="16" rx="1"/>';
      }
    }
  }

  function computeCounts() {
    var tasks = state.snapshot && Array.isArray(state.snapshot.tasks) ? state.snapshot.tasks : [];
    var drafts = state.snapshot && Array.isArray(state.snapshot.drafts) ? state.snapshot.drafts : [];
    var draftTaskIds = {};
    for (var d = 0; d < drafts.length; d++) {
      draftTaskIds[drafts[d].task_id] = true;
    }
    var nonArchived = 0;
    var active = 0;
    var attention = 0;
    var ready = 0;
    var prs = 0;
    var issues = 0;
    var withDrafts = 0;
    var archived = 0;
    for (var i = 0; i < tasks.length; i++) {
      var t = tasks[i];
      if (t.status === "archived") {
        archived += 1;
        continue;
      }
      nonArchived += 1;
      if (ACTIVE_STATUSES[t.status]) active += 1;
      if (ATTENTION_STATUSES[t.status]) attention += 1;
      if (READY_STATUSES[t.status]) ready += 1;
      if (t.kind === "pr") prs += 1;
      if (t.kind === "issue_bug" || t.kind === "issue_feature" || t.kind === "issue_question") issues += 1;
      if (draftTaskIds[t.id]) withDrafts += 1;
    }
    return {
      all: nonArchived,
      active: active,
      attention: attention,
      ready: ready,
      prs: prs,
      issues: issues,
      drafts: withDrafts,
      draftTotal: drafts.length,
      archived: archived,
      projects: state.snapshot && Array.isArray(state.snapshot.projects) ? state.snapshot.projects.length : 0
    };
  }

  function renderNavBadges() {
    var counts = computeCounts();
    var navButtons = document.querySelectorAll(".nav-tab");
    navButtons.forEach(function (btn) {
      var tab = btn.getAttribute("data-tab");
      btn.classList.toggle("active", tab === state.tab);
      btn.setAttribute("aria-current", tab === state.tab ? "page" : "false");
      var badge = btn.querySelector(".nav-badge");
      if (!badge) return;
      var value = 0;
      if (tab === "queue") value = counts.attention + counts.draftTotal;
      if (tab === "active") value = counts.active;
      if (tab === "projects") value = counts.projects;
      if (value > 0) {
        badge.textContent = value > 99 ? "99+" : String(value);
        badge.style.display = "inline-flex";
      } else {
        badge.style.display = "none";
      }
    });
  }

  function matchesSearch(task, query) {
    if (!query) return true;
    var haystack = [
      task.id,
      task.title,
      task.repo_key || "",
      task.author || "",
      task.branch_name || "",
      task.status || "",
      task.summary || "",
      task.progress_step || ""
    ]
      .join(" ")
      .toLowerCase();
    return haystack.indexOf(query) >= 0;
  }

  function filteredQueueTasks() {
    var tasks = state.snapshot && Array.isArray(state.snapshot.tasks) ? state.snapshot.tasks : [];
    var drafts = state.snapshot && Array.isArray(state.snapshot.drafts) ? state.snapshot.drafts : [];
    var draftTaskIds = {};
    for (var d = 0; d < drafts.length; d++) {
      draftTaskIds[drafts[d].task_id] = true;
    }
    var q = state.search.trim().toLowerCase();
    return tasks.filter(function (t) {
      if (state.filter === "archived") {
        if (t.status !== "archived") return false;
      } else {
        if (t.status === "archived") return false;
      }
      if (state.filter === "attention" && !ATTENTION_STATUSES[t.status]) return false;
      if (state.filter === "ready" && !READY_STATUSES[t.status]) return false;
      if (state.filter === "prs" && t.kind !== "pr") return false;
      if (
        state.filter === "issues" &&
        t.kind !== "issue_bug" &&
        t.kind !== "issue_feature" &&
        t.kind !== "issue_question"
      ) {
        return false;
      }
      if (state.filter === "drafts" && !draftTaskIds[t.id]) return false;
      return matchesSearch(t, q);
    });
  }

  function renderTaskCard(task) {
    var drafts = draftsForTask(task.id);
    var isActive = Boolean(ACTIVE_STATUSES[task.status]);
    var ciTag = "";
    if (task.ci_status && task.ci_status !== "none") {
      var ciTone =
        task.ci_status === "passing"
          ? "ok"
          : task.ci_status === "failing"
            ? "danger"
            : task.ci_status === "action_required"
              ? "warn"
              : "accent";
      ciTag = '<span class="meta-tag ' + ciTone + '">CI: ' + escapeHtml(task.ci_status.replace(/_/g, " ")) + "</span>";
    }
    var shotTag =
      task.screenshot_count > 0
        ? '<span class="meta-tag">' + escapeHtml(task.screenshot_count) + (task.screenshot_count === 1 ? " shot" : " shots") + "</span>"
        : "";
    var draftTag =
      drafts.length > 0
        ? '<span class="meta-tag warn">' + escapeHtml(drafts.length) + " draft" + (drafts.length === 1 ? "" : "s") + "</span>"
        : "";
    var unreadTag =
      task.unread_comment_count > 0
        ? '<span class="meta-tag accent">' + escapeHtml(task.unread_comment_count) + " unread</span>"
        : "";
    var progressHtml = "";
    if (isActive) {
      var pct = Math.max(0, Math.min(100, Number(task.progress_percent || 0)));
      progressHtml =
        '<div class="progress-block">' +
        '<div class="progress-track"><div class="progress-fill" style="width:' +
        pct +
        '%"></div></div>' +
        '<div class="progress-meta"><span class="progress-step">' +
        escapeHtml(task.progress_step || task.live_activity || "Working…") +
        "</span><span>" +
        pct +
        "%</span></div>" +
        "</div>";
    }
    var summaryText = task.summary || task.hold_reason || task.last_error || "";
    var summaryHtml =
      !isActive && summaryText ? '<div class="task-summary">' + escapeHtml(summaryText) + "</div>" : "";

    return (
      '<button type="button" class="task-card" data-open-task="' +
      escapeHtml(task.id) +
      '">' +
      '<div class="task-card-top">' +
      '<div class="task-id-group">' +
      '<span class="kind-pill">' +
      escapeHtml(taskBadgeLabel(task)) +
      "</span>" +
      (task.repo_key ? '<span class="repo-pill">' + escapeHtml(task.repo_key) + "</span>" : "") +
      "</div>" +
      renderStatusPill(task.status) +
      "</div>" +
      '<div class="task-title">' +
      escapeHtml(task.title || task.id) +
      "</div>" +
      progressHtml +
      summaryHtml +
      '<div class="task-meta-row">' +
      ciTag +
      draftTag +
      unreadTag +
      shotTag +
      (task.engine ? '<span class="meta-tag mono">' + escapeHtml(task.engine) + "</span>" : "") +
      "<span>" +
      escapeHtml(formatRelativeTime(task.updated_at)) +
      "</span>" +
      "</div>" +
      "</button>"
    );
  }

  function renderQueueContents() {
    var counts = computeCounts();
    var statsHost = el("queue-stats");
    if (statsHost) {
      statsHost.innerHTML =
        '<button type="button" class="stat-card' +
        (state.filter === "attention" ? " selected" : "") +
        '" data-filter="attention"><span class="stat-label">Needs Attention</span><span class="stat-value warn">' +
        counts.attention +
        "</span></button>" +
        '<button type="button" class="stat-card' +
        (state.filter === "ready" ? " selected" : "") +
        '" data-filter="ready"><span class="stat-label">Ready</span><span class="stat-value">' +
        counts.ready +
        "</span></button>" +
        '<button type="button" class="stat-card' +
        (state.filter === "drafts" ? " selected" : "") +
        '" data-filter="drafts"><span class="stat-label">Pending Drafts</span><span class="stat-value">' +
        counts.draftTotal +
        "</span></button>" +
        '<button type="button" class="stat-card" data-jump-tab="active"><span class="stat-label">In Progress</span><span class="stat-value">' +
        counts.active +
        "</span></button>";
    }

    var filters = [
      { id: "all", label: "All", count: counts.all },
      { id: "attention", label: "Attention", count: counts.attention },
      { id: "ready", label: "Ready", count: counts.ready },
      { id: "prs", label: "PRs", count: counts.prs },
      { id: "issues", label: "Issues", count: counts.issues },
      { id: "drafts", label: "Drafts", count: counts.drafts },
      { id: "archived", label: "Archived", count: counts.archived }
    ];
    var filterHost = el("queue-filters");
    if (filterHost) {
      filterHost.innerHTML = filters
        .map(function (f) {
          return (
            '<button type="button" class="filter-chip' +
            (state.filter === f.id ? " active" : "") +
            '" data-filter="' +
            f.id +
            '">' +
            escapeHtml(f.label) +
            '<span class="chip-count">' +
            f.count +
            "</span></button>"
          );
        })
        .join("");
    }

    var listHost = el("queue-list");
    if (listHost) {
      var list = filteredQueueTasks();
      if (list.length === 0) {
        listHost.innerHTML =
          '<div class="empty-state"><div class="empty-state-title">No matching tasks</div><div>' +
          (state.search ? "Try clearing your search or switching filters." : "Tasks in this filter will appear here automatically.") +
          "</div></div>";
      } else {
        listHost.innerHTML = list.map(renderTaskCard).join("");
      }
    }

    var clearBtn = el("task-search-clear");
    if (clearBtn) {
      clearBtn.style.display = state.search ? "inline-flex" : "none";
    }
  }

  function renderQueueView(root) {
    if (!el("queue-shell")) {
      root.innerHTML =
        '<div id="queue-shell">' +
        '<div id="queue-stats" class="stats-grid"></div>' +
        '<div class="search-row">' +
        '<svg class="search-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="11" cy="11" r="7"/><path d="M21 21l-4.35-4.35"/></svg>' +
        '<input id="task-search-input" class="search-input" type="search" placeholder="Search tasks, repositories, branches" autocomplete="off" value="' +
        escapeHtml(state.search) +
        '">' +
        '<button id="task-search-clear" type="button" class="search-clear" aria-label="Clear search">&times;</button>' +
        "</div>" +
        '<div id="queue-filters" class="filter-rail"></div>' +
        '<div id="queue-list" class="task-list"></div>' +
        "</div>";
      var input = el("task-search-input");
      if (input) {
        input.addEventListener("input", function () {
          state.search = input.value;
          renderQueueContents();
        });
      }
      var clearBtn = el("task-search-clear");
      if (clearBtn) {
        clearBtn.addEventListener("click", function () {
          state.search = "";
          if (input) {
            input.value = "";
            input.focus();
          }
          renderQueueContents();
        });
      }
    }
    renderQueueContents();
  }

  function renderActiveView(root) {
    var tasks = state.snapshot && Array.isArray(state.snapshot.tasks) ? state.snapshot.tasks : [];
    var activeTasks = tasks.filter(function (t) {
      return Boolean(ACTIVE_STATUSES[t.status]);
    });
    var queuedTasks = tasks.filter(function (t) {
      return t.status === "queued" || t.status === "tracking";
    });
    var openRuns = state.snapshot && Array.isArray(state.snapshot.open_runs) ? state.snapshot.open_runs : [];
    var concurrency = state.snapshot ? state.snapshot.max_concurrency : 0;

    var html =
      '<div class="section-card">' +
      '<div class="section-header"><h2 class="section-title">Active Workers</h2><span class="section-subtitle">' +
      activeTasks.length +
      " / " +
      concurrency +
      " slots</span></div>" +
      (openRuns.length > 0
        ? '<div class="task-meta-row">' +
          openRuns
            .map(function (r) {
              return (
                '<span class="meta-tag accent mono">' +
                escapeHtml(r.task_id) +
                " · " +
                escapeHtml(r.kind) +
                " (" +
                escapeHtml(r.status) +
                ")</span>"
              );
            })
            .join("") +
          "</div>"
        : '<div class="section-subtitle">No background runs in progress right now.</div>') +
      "</div>";

    if (activeTasks.length > 0) {
      html += '<div class="task-list" style="margin-bottom:16px">' + activeTasks.map(renderTaskCard).join("") + "</div>";
    } else {
      html +=
        '<div class="empty-state" style="margin-bottom:16px"><div class="empty-state-title">All quiet</div><div>No tasks are currently running or awaiting input.</div></div>';
    }

    if (queuedTasks.length > 0) {
      html +=
        '<div class="section-header" style="margin-top:8px"><h2 class="section-title">Up Next</h2><span class="section-subtitle">' +
        queuedTasks.length +
        " queued</span></div>" +
        '<div class="task-list">' +
        queuedTasks.map(renderTaskCard).join("") +
        "</div>";
    }
    root.innerHTML = html;
  }

  function renderRuntimeLogsOnly() {
    var box = el("runtime-log-box");
    if (!box) return;
    if (state.logs.length === 0) {
      box.innerHTML = '<div class="log-line">No recent server logs yet.</div>';
      return;
    }
    box.innerHTML = state.logs
      .slice(-40)
      .reverse()
      .map(function (line) {
        return '<div class="log-line">' + escapeHtml(line) + "</div>";
      })
      .join("");
  }

  function renderRuntimeView(root) {
    var snap = state.snapshot;
    if (!snap) {
      root.innerHTML = '<div class="empty-state">Loading runtime status…</div>';
      return;
    }
    var providers = Array.isArray(snap.available_providers) ? snap.available_providers : [];
    var engines = Array.isArray(snap.available_engines) ? snap.available_engines : [];
    var sims = Array.isArray(snap.simulators) ? snap.simulators : [];
    var previews = Array.isArray(snap.previews) ? snap.previews : [];
    var rex = Array.isArray(snap.rex_sessions) ? snap.rex_sessions : [];

    var html = "";
    if (snap.last_error) {
      html += '<div class="banner-warn">Last server error: ' + escapeHtml(snap.last_error) + "</div>";
    }

    html +=
      '<div class="section-card">' +
      '<div class="section-header"><h2 class="section-title">K9 Server</h2>' +
      renderStatusPill(snap.paused ? "paused" : "server_up") +
      "</div>" +
      '<div class="kv-grid" style="margin-bottom:12px">' +
      '<div class="kv-item"><span class="kv-label">PID</span><span class="kv-val mono">' +
      escapeHtml(snap.pid) +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Concurrency</span><span class="kv-val">' +
      escapeHtml(snap.max_concurrency) +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Last Sync</span><span class="kv-val">' +
      escapeHtml(formatRelativeTime(snap.last_tick_at)) +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Poll Interval</span><span class="kv-val">' +
      escapeHtml(snap.poll_interval_effective_seconds) +
      "s</span></div>" +
      "</div>" +
      '<div class="action-bar" style="margin-bottom:0">' +
      '<button type="button" class="btn' +
      (snap.paused ? " btn-primary" : "") +
      '" data-server-action="' +
      (snap.paused ? "resume" : "pause") +
      '">' +
      (snap.paused ? "Resume Polling" : "Pause Polling") +
      "</button>" +
      '<button type="button" class="btn" data-server-action="tick">Sync Now</button>' +
      "</div>" +
      "</div>";

    html +=
      '<div class="section-card">' +
      '<div class="section-header"><h2 class="section-title">API Provider</h2><span class="section-subtitle">' +
      (snap.api_channel_ready ? "Ready" : "Not configured") +
      "</span></div>" +
      '<div class="pill-selector">' +
      providers
        .map(function (name) {
          return (
            '<button type="button" class="pill-option' +
            (snap.active_provider === name ? " active" : "") +
            '" data-set-provider="' +
            escapeHtml(name) +
            '">' +
            escapeHtml(name) +
            "</button>"
          );
        })
        .join("") +
      "</div>" +
      "</div>";

    html +=
      '<div class="section-card">' +
      '<div class="section-header"><h2 class="section-title">Engine</h2><span class="section-subtitle">Effort: ' +
      escapeHtml(snap.engine_effort || "default") +
      "</span></div>" +
      '<div class="pill-selector">' +
      engines
        .map(function (name) {
          return (
            '<button type="button" class="pill-option' +
            (snap.active_engine === name ? " active" : "") +
            '" data-set-engine="' +
            escapeHtml(name) +
            '">' +
            escapeHtml(name) +
            "</button>"
          );
        })
        .join("") +
      "</div>" +
      "</div>";

    html +=
      '<div class="section-card">' +
      '<div class="section-header"><h2 class="section-title">Web Previews</h2><span class="section-subtitle">' +
      previews.length +
      "</span></div>" +
      (previews.length === 0
        ? '<div class="section-subtitle">No active web previews.</div>'
        : '<div class="row-list">' +
          previews
            .map(function (p) {
              var safeUrl = safeExternalUrl(p.url);
              return (
                '<div class="row-item"><div class="row-item-head"><button type="button" class="btn btn-subtle mono" style="min-height:36px;padding:0 10px" data-open-task="' +
                escapeHtml(p.task_id) +
                '">' +
                escapeHtml(p.task_id) +
                "</button>" +
                renderStatusPill(p.status === "running" ? "running" : p.status === "failed" ? "failed" : "queued") +
                "</div>" +
                (safeUrl
                  ? '<a href="' + escapeHtml(safeUrl) + '" target="_blank" rel="noopener noreferrer" class="mono" style="font-size:12px">' + escapeHtml(safeUrl) + "</a>"
                  : "") +
                (p.error ? '<div style="font-size:12px;color:var(--danger)">' + escapeHtml(p.error) + "</div>" : "") +
                "</div>"
              );
            })
            .join("") +
          "</div>") +
      "</div>";

    html +=
      '<div class="section-card">' +
      '<div class="section-header"><h2 class="section-title">Simulators</h2><span class="section-subtitle">' +
      sims.length +
      "</span></div>" +
      (sims.length === 0
        ? '<div class="section-subtitle">No simulators in pool.</div>'
        : '<div class="row-list">' +
          sims
            .map(function (s) {
              return (
                '<div class="row-item"><div class="row-item-head"><strong>' +
                escapeHtml(s.name) +
                '</strong><span class="meta-tag ' +
                (s.task_id ? "accent" : "") +
                '">' +
                escapeHtml(s.task_id || "Idle") +
                "</span></div>" +
                '<div class="section-subtitle mono">' +
                escapeHtml(s.udid) +
                "</div></div>"
              );
            })
            .join("") +
          "</div>") +
      "</div>";

    html +=
      '<div class="section-card">' +
      '<div class="section-header"><h2 class="section-title">Rex Sessions</h2><span class="section-subtitle">' +
      rex.length +
      "</span></div>" +
      (rex.length === 0
        ? '<div class="section-subtitle">No live Rex sessions detected.</div>'
        : '<div class="row-list">' +
          rex
            .map(function (s) {
              var wins = Array.isArray(s.windows) ? s.windows : [];
              return (
                '<div class="row-item"><div class="row-item-head"><strong>' +
                escapeHtml(s.label || s.session_id) +
                '</strong><span class="meta-tag">' +
                wins.length +
                " tab" +
                (wins.length === 1 ? "" : "s") +
                "</span></div>" +
                (wins.length > 0
                  ? '<div class="task-meta-row">' +
                    wins
                      .map(function (w) {
                        return '<span class="meta-tag mono">' + escapeHtml(w.label) + "</span>";
                      })
                      .join("") +
                    "</div>"
                  : "") +
                "</div>"
              );
            })
            .join("") +
          "</div>") +
      "</div>";

    html +=
      '<div class="section-card">' +
      '<div class="section-header"><h2 class="section-title">Recent Server Logs</h2><span class="section-subtitle">Live</span></div>' +
      '<div id="runtime-log-box" class="log-box"></div>' +
      "</div>";

    root.innerHTML = html;
    renderRuntimeLogsOnly();
  }

  function renderProjectsView(root) {
    var snap = state.snapshot;
    if (!snap) {
      root.innerHTML = '<div class="empty-state">Loading projects…</div>';
      return;
    }
    var projects = Array.isArray(snap.projects) ? snap.projects : [];
    var problems = Array.isArray(snap.config_problems) ? snap.config_problems : [];
    var autonomy = snap.autonomy || {};

    var html = "";
    if (problems.length > 0) {
      html +=
        '<div class="banner-warn"><strong>Config Warnings</strong><ul class="bullet-list" style="color:inherit">' +
        problems
          .map(function (p) {
            return "<li>" + escapeHtml(p) + "</li>";
          })
          .join("") +
        "</ul></div>";
    }

    if (projects.length === 0) {
      html +=
        '<div class="empty-state" style="margin-bottom:12px"><div class="empty-state-title">No projects configured</div><div>Add a repository in K9 config.toml or K9.app Settings.</div></div>';
    } else {
      for (var i = 0; i < projects.length; i++) {
        var proj = projects[i];
        var repos = Array.isArray(proj.repos) ? proj.repos : [];
        html +=
          '<div class="section-card">' +
          '<div class="section-header"><h2 class="section-title">' +
          escapeHtml(proj.name || proj.id) +
          '</h2><span class="meta-tag mono">' +
          escapeHtml(proj.id) +
          "</span></div>" +
          (proj.description ? '<div class="prose" style="margin-bottom:10px">' + escapeHtml(proj.description) + "</div>" : "") +
          '<div class="row-list">' +
          repos
            .map(function (r) {
              return (
                '<div class="row-item"><div class="row-item-head"><strong class="mono">' +
                escapeHtml(r.key) +
                '</strong><div class="task-meta-row">' +
                '<span class="meta-tag">' +
                escapeHtml(r.platform) +
                "</span>" +
                '<span class="meta-tag mono">' +
                escapeHtml(r.base_branch) +
                "</span>" +
                (!r.github_sync ? '<span class="meta-tag">local</span>' : "") +
                "</div></div>" +
                '<div class="section-subtitle mono">' +
                escapeHtml(r.repo) +
                "</div>" +
                (r.description ? '<div style="font-size:13px;color:var(--ink-secondary)">' + escapeHtml(r.description) + "</div>" : "") +
                "</div>"
              );
            })
            .join("") +
          "</div></div>";
      }
    }

    html +=
      '<div class="section-card">' +
      '<div class="section-header"><h2 class="section-title">Autonomy & Settings Summary</h2></div>' +
      '<div class="kv-grid">' +
      '<div class="kv-item"><span class="kv-label">Default Autonomy</span><span class="kv-val">' +
      escapeHtml(autonomy.default_level || "babysit") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Auto-Fix CI</span><span class="kv-val">' +
      (autonomy.auto_fix_ci_and_conflicts ? "Enabled" : "Off") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Auto-Triage Threads</span><span class="kv-val">' +
      (autonomy.auto_triage_review_threads ? "Enabled" : "Off") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Auto-Verify QA</span><span class="kv-val">' +
      (autonomy.auto_verify_after_qa ? "Enabled" : "Off") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Auto-Ship</span><span class="kv-val">' +
      (autonomy.auto_ship_after_gates ? "Enabled" : "Off") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Comment Gate</span><span class="kv-val">' +
      (autonomy.comment_gate ? "Enabled" : "Off") +
      "</span></div>" +
      "</div>" +
      "</div>";

    root.innerHTML = html;
  }

  function renderMain() {
    var root = el("view-root");
    if (!root) return;
    if (!state.snapshot) {
      root.innerHTML = '<div class="empty-state"><div class="empty-state-title">Connecting to K9…</div><div>Tasks appear here once the K9 server answers.</div></div>';
      return;
    }
    if (state.tab === "queue") {
      renderQueueView(root);
    } else if (state.tab === "active") {
      renderActiveView(root);
    } else if (state.tab === "runtime") {
      renderRuntimeView(root);
    } else {
      renderProjectsView(root);
    }
  }

  function setTab(nextTab) {
    if (state.tab === nextTab) return;
    state.tab = nextTab;
    renderNavBadges();
    renderMain();
    window.scrollTo({ top: 0, behavior: "instant" });
  }

  async function openTaskDetail(taskId, skipHash) {
    state.selectedTaskId = taskId;
    state.detailError = null;
    if (!skipHash) {
      var targetHash = "#task/" + encodeURIComponent(taskId);
      if (window.location.hash !== targetHash) {
        history.pushState(null, "", targetHash);
      }
    }
    var backdrop = el("sheet-backdrop");
    if (backdrop) {
      backdrop.classList.add("open");
    }
    document.body.style.overflow = "hidden";
    renderTaskDetailSheet();
    await loadTaskDetail(taskId, false);
  }

  function closeTaskDetail(skipHash) {
    state.selectedTaskId = null;
    state.taskDetail = null;
    state.detailError = null;
    lastTaskDetailUpdatedAt = null;
    clearConfirm();
    var backdrop = el("sheet-backdrop");
    if (backdrop) {
      backdrop.classList.remove("open");
    }
    document.body.style.overflow = "";
    if (!skipHash && window.location.hash.indexOf("#task/") === 0) {
      history.replaceState(null, "", window.location.pathname + window.location.search);
    }
  }

  async function loadTaskDetail(taskId, silent) {
    if (!silent) {
      state.detailLoading = true;
      renderTaskDetailSheet();
    }
    try {
      var res = await apiJson("/api/tasks/" + encodeURIComponent(taskId));
      if (state.selectedTaskId !== taskId) return;
      if (res.data && res.data.ok) {
        state.taskDetail = res.data;
        state.detailError = null;
        lastTaskDetailUpdatedAt = res.data.task ? res.data.task.updated_at : null;
      } else {
        state.detailError = (res.data && res.data.error) || "Failed to load task details";
      }
    } catch (_e) {
      if (state.selectedTaskId === taskId) {
        state.detailError = "Network error while loading task details";
      }
    } finally {
      if (state.selectedTaskId === taskId) {
        state.detailLoading = false;
        renderTaskDetailSheet();
      }
    }
  }

  function clearConfirm() {
    state.confirmKey = null;
    if (state.confirmTimer) {
      clearTimeout(state.confirmTimer);
      state.confirmTimer = null;
    }
  }

  function armOrConfirm(key) {
    if (state.confirmKey === key) {
      clearConfirm();
      return true;
    }
    clearConfirm();
    state.confirmKey = key;
    state.confirmTimer = setTimeout(function () {
      state.confirmKey = null;
      renderTaskDetailSheet();
    }, 4500);
    renderTaskDetailSheet();
    return false;
  }

  function buildTaskActionButtons(task, detail) {
    var buttons = [];
    var isActive = Boolean(ACTIVE_STATUSES[task.status]);
    var isArchived = task.status === "archived";
    var isOnHold = task.status === "on_hold";
    var isPR = task.kind === "pr";
    var preview = previewForTask(task.id);

    if (isArchived) {
      buttons.push({ action: "unarchive", label: "Restore", cls: "btn-primary" });
    } else if (isActive) {
      buttons.push({ action: "cancel", label: "Stop Run", cls: "btn-danger", confirm: true });
      buttons.push({ action: "hold", label: "Put On Hold", cls: "" });
    } else if (isOnHold) {
      buttons.push({ action: "unhold", label: "Resume", cls: "btn-primary" });
      buttons.push({ action: "dispatch", label: "Run Now", cls: "" });
      buttons.push({ action: "archive", label: "Archive", cls: "", confirm: true });
    } else {
      if (task.status === "needs_decision" || task.status === "queued" || task.status === "tracking") {
        buttons.push({
          action: "dispatch",
          label: isParkedForDecision(task) ? "Approve" : "Approve & Run",
          cls: "btn-primary"
        });
      }
      if (task.status === "failed" || task.status === "stalled") {
        buttons.push({ action: "rerun", label: "Retry Task", cls: "btn-primary" });
      }
      if (isPR) {
        buttons.push({ action: "babysit", label: "Babysit PR", cls: buttons.length === 0 ? "btn-primary" : "" });
        if (task.ci_status === "failing") {
          buttons.push({ action: "fix_ci", label: "Fix CI", cls: "" });
        }
        buttons.push({ action: "verify", label: "Verify", cls: "" });
      }
      if (task.status !== "failed" && task.status !== "stalled" && task.status !== "needs_decision") {
        buttons.push({ action: "rerun", label: "Rerun", cls: "" });
      }
      if (task.kind === "issue_bug" && task.status === "reproduced") {
        buttons.push({ action: "implement", label: "Implement Fix", cls: "btn-primary" });
      }
      if (task.kind === "feature_eval" && task.eval_stage === "reviewed") {
        buttons.push({ action: "approve_eval", label: "Approve Feature", cls: "btn-primary" });
        buttons.push({ action: "reject_eval", label: "Reject", cls: "btn-danger", confirm: true });
      }
      buttons.push({ action: "hold", label: "Hold", cls: "" });
      buttons.push({ action: "archive", label: "Archive", cls: "", confirm: true });
    }

    if (preview && preview.status === "running") {
      buttons.push({ action: "preview_stop", label: "Stop Preview", cls: "" });
    }

    var html = buttons
      .map(function (b) {
        var key = "task:" + task.id + ":" + b.action;
        var waitingConfirm = b.confirm && state.confirmKey === key;
        var busy = state.busyAction === key;
        var text = busy ? "Working…" : waitingConfirm ? "Tap to confirm" : b.label;
        return (
          '<button type="button" class="btn ' +
          (waitingConfirm && !b.cls ? "btn-primary" : b.cls) +
          '" data-task-action="' +
          b.action +
          '" data-confirm="' +
          (b.confirm ? "1" : "0") +
          '"' +
          (state.busyAction ? " disabled" : "") +
          ">" +
          escapeHtml(text) +
          "</button>"
        );
      })
      .join("");

    if (detail && detail.has_report && detail.report_url) {
      html +=
        '<a class="btn btn-subtle" href="' +
        escapeHtml(detail.report_url) +
        '" target="_blank" rel="noopener noreferrer">Open HTML Report</a>';
    }
    if (preview && preview.status === "running" && safeExternalUrl(preview.url)) {
      html +=
        '<a class="btn btn-subtle" href="' +
        escapeHtml(preview.url) +
        '" target="_blank" rel="noopener noreferrer">Open Preview</a>';
    }
    return html;
  }

  function collectLightboxItems(detail) {
    var list = [];
    var seen = {};
    var add = function (url, caption, phase) {
      if (!url || seen[url]) return;
      seen[url] = true;
      list.push({ url: url, caption: caption || "", phase: phase || "" });
    };
    if (detail && detail.screenshots) {
      var pairs = detail.screenshots.pairs || [];
      for (var i = 0; i < pairs.length; i++) {
        add(pairs[i].before_url, (pairs[i].label || "Comparison") + " (Before)", "before");
        add(pairs[i].after_url, (pairs[i].label || "Comparison") + " (After)", "after");
      }
      var items = detail.screenshots.items || [];
      for (var j = 0; j < items.length; j++) {
        add(items[j].url, items[j].caption || items[j].filename, items[j].phase);
      }
      var checks = detail.screenshots.checks || [];
      for (var k = 0; k < checks.length; k++) {
        if (checks[k].screenshot_url) {
          add(checks[k].screenshot_url, checks[k].name, checks[k].phase || "");
        }
      }
    }
    return list;
  }

  function renderTaskDetailSheet() {
    var idEl = el("sheet-task-id");
    var statusEl = el("sheet-task-status");
    var linkEl = el("sheet-ext-link");
    var bodyEl = el("sheet-body");
    if (!bodyEl || !state.selectedTaskId) return;

    var detail = state.taskDetail;
    var task = (detail && detail.task) || findTask(state.selectedTaskId);
    if (!task) {
      if (idEl) idEl.textContent = state.selectedTaskId;
      if (statusEl) statusEl.innerHTML = "";
      if (linkEl) linkEl.style.display = "none";
      bodyEl.innerHTML = state.detailError
        ? '<div class="banner-warn">' + escapeHtml(state.detailError) + "</div>"
        : '<div class="empty-state">Loading task…</div>';
      return;
    }

    if (idEl) idEl.textContent = taskBadgeLabel(task);
    if (statusEl) statusEl.innerHTML = renderStatusPill(task.status);
    var extUrl = safeExternalUrl(task.url);
    if (linkEl) {
      if (extUrl) {
        linkEl.href = extUrl;
        linkEl.style.display = "inline-flex";
      } else {
        linkEl.style.display = "none";
      }
    }

    var runResult = detail ? detail.run_result : null;
    var shots = detail ? detail.screenshots : null;
    var drafts = (detail && detail.drafts) || draftsForTask(task.id);
    var comments = detail ? detail.comments : null;
    var conversation = (detail && detail.conversation) || [];
    var decisionLog = (detail && detail.decision_log) || [];
    var decisionCard = (runResult && runResult.decision_card) || safeJsonParse(task.decision_brief_json);
    var issueBrief = safeJsonParse(task.issue_brief_json);
    var ciChecks = safeJsonParse(task.ci_checks_json) || [];
    var fixes = (runResult && runResult.fixes_applied_by_agent) || safeJsonParse(task.fixes_json) || [];

    var html = "";
    if (state.detailError) {
      html += '<div class="banner-warn">' + escapeHtml(state.detailError) + "</div>";
    }

    html += '<h1 class="detail-title">' + escapeHtml(task.title || task.id) + "</h1>";
    html += '<div class="action-bar">' + buildTaskActionButtons(task, detail) + "</div>";

    if (ACTIVE_STATUSES[task.status]) {
      var pct = Math.max(0, Math.min(100, Number(task.progress_percent || 0)));
      html +=
        '<div class="section-card">' +
        '<div class="section-header"><h2 class="section-title">Live Progress</h2><span class="section-subtitle">' +
        pct +
        "%</span></div>" +
        '<div class="progress-block">' +
        '<div class="progress-track"><div class="progress-fill" style="width:' +
        pct +
        '%"></div></div>' +
        '<div class="prose">' +
        escapeHtml(task.progress_step || task.live_activity || "Running…") +
        "</div></div></div>";
    }

    html +=
      '<div class="section-card">' +
      '<div class="kv-grid">' +
      '<div class="kv-item"><span class="kv-label">Repository</span><span class="kv-val mono">' +
      escapeHtml(task.repo_key || "—") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Author</span><span class="kv-val">' +
      escapeHtml(task.author || "—") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Branch</span><span class="kv-val mono">' +
      escapeHtml(task.head_ref_name || task.branch_name || "—") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Engine</span><span class="kv-val mono">' +
      escapeHtml(task.engine || "—") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">CI Status</span><span class="kv-val">' +
      escapeHtml(task.ci_status || "none") +
      "</span></div>" +
      '<div class="kv-item"><span class="kv-label">Updated</span><span class="kv-val">' +
      escapeHtml(formatRelativeTime(task.updated_at)) +
      "</span></div>" +
      "</div>" +
      '<div style="margin-top:12px">' +
      '<div class="kv-label" style="margin-bottom:6px">Task Autonomy</div>' +
      '<div class="pill-selector">' +
      ["default", "manual", "babysit", "autopilot"]
        .map(function (lvl) {
          var current = task.autonomy_level || "default";
          return (
            '<button type="button" class="pill-option' +
            (current === lvl ? " active" : "") +
            '" data-set-autonomy="' +
            lvl +
            '">' +
            escapeHtml(lvl) +
            "</button>"
          );
        })
        .join("") +
      "</div></div></div>";

    var summaryBody = (runResult && runResult.summary) || task.summary || "";
    var decisionReason = showsDecisionAfterRun(task) ? decisionAfterRunReason(task) : "";
    var notDone = requirementsNotDone(task);
    if (summaryBody || decisionReason || notDone.length > 0 || decisionCard || fixes.length > 0 || issueBrief) {
      html += '<div class="section-card"><div class="section-header"><h2 class="section-title">Summary</h2>';
      if (decisionCard && decisionCard.risk_level) {
        var rTone = decisionCard.risk_level === "high" ? "danger" : decisionCard.risk_level === "medium" ? "warn" : "ok";
        html += '<span class="meta-tag ' + rTone + '">Risk: ' + escapeHtml(decisionCard.risk_level) + "</span>";
      }
      html += "</div>";
      notDone.forEach(function (gap) {
        html +=
          '<div class="banner-warn"><strong>Not done yet:</strong> ' +
          escapeHtml(gap.text) +
          (gap.evidence ? " (" + escapeHtml(gap.evidence) + ")" : "") +
          "</div>";
      });
      if (decisionReason) {
        html +=
          '<div class="banner-warn"><strong>' +
          (isParkedForDecision(task)
            ? task.screenshot_count > 0
              ? "K9 ran this PR; decide after reviewing its report and screenshots:"
              : "K9 ran this PR; decide after reviewing its report:"
            : "Waits for your decision after the run:") +
          "</strong> " +
          escapeHtml(decisionReason) +
          "</div>";
      }
      if (summaryBody) {
        html += '<div class="prose" style="margin-bottom:10px">' + escapeHtml(summaryBody) + "</div>";
      }
      if (decisionCard) {
        if (decisionCard.problem_solved) {
          html += '<div class="kv-label">Problem</div><div class="prose" style="margin-bottom:8px">' + escapeHtml(decisionCard.problem_solved) + "</div>";
        }
        if (decisionCard.solution_summary) {
          html += '<div class="kv-label">Solution</div><div class="prose" style="margin-bottom:8px">' + escapeHtml(decisionCard.solution_summary) + "</div>";
        }
        if (decisionCard.risk_reason) {
          html += '<div class="kv-label">Risk</div><div class="prose" style="margin-bottom:8px">' + escapeHtml(decisionCard.risk_reason) + "</div>";
        }
        if (Array.isArray(decisionCard.verified_highlights) && decisionCard.verified_highlights.length > 0) {
          html +=
            '<div class="kv-label">Verified Highlights</div><ul class="bullet-list" style="margin-bottom:8px">' +
            decisionCard.verified_highlights
              .map(function (h) {
                return "<li>" + escapeHtml(h) + "</li>";
              })
              .join("") +
            "</ul>";
        }
        if (Array.isArray(decisionCard.unverified_gaps) && decisionCard.unverified_gaps.length > 0) {
          html +=
            '<div class="kv-label">Unverified Gaps</div><ul class="bullet-list" style="margin-bottom:8px">' +
            decisionCard.unverified_gaps
              .map(function (g) {
                return "<li>" + escapeHtml(g) + "</li>";
              })
              .join("") +
            "</ul>";
        }
      }
      if (issueBrief && issueBrief.headline) {
        html +=
          '<div class="kv-label">Issue Brief</div><div class="prose" style="margin-bottom:6px"><strong>' +
          escapeHtml(issueBrief.headline) +
          "</strong></div>" +
          (issueBrief.request
            ? '<div class="prose" style="margin-bottom:8px">' + escapeHtml(issueBrief.request) + "</div>"
            : "");
      }
      if (Array.isArray(fixes) && fixes.length > 0) {
        html +=
          '<div class="kv-label">Fixes Applied</div><ul class="bullet-list">' +
          fixes
            .map(function (f) {
              return "<li>" + escapeHtml(f) + "</li>";
            })
            .join("") +
          "</ul>";
      }
      html += "</div>";
    }

    var checks = (shots && shots.checks) || (runResult && runResult.checks) || [];
    if (checks.length > 0 || (Array.isArray(ciChecks) && ciChecks.length > 0)) {
      html +=
        '<div class="section-card"><div class="section-header"><h2 class="section-title">Verification Checks</h2><span class="section-subtitle">' +
        checks.length +
        " QA · " +
        ciChecks.length +
        " CI</span></div>";
      if (checks.length > 0) {
        html +=
          '<div class="row-list" style="margin-bottom:10px">' +
          checks
            .map(function (c) {
              return (
                '<div class="check-row"><div class="check-main">' +
                '<span class="check-icon ' +
                (c.passed ? "pass" : "fail") +
                '">' +
                (c.passed ? "&#10003;" : "&#10005;") +
                "</span>" +
                '<div style="min-width:0"><div style="font-weight:650;font-size:14px;overflow-wrap:anywhere">' +
                escapeHtml(c.name) +
                "</div>" +
                (c.notes ? '<div class="section-subtitle" style="margin-top:2px;overflow-wrap:anywhere">' + escapeHtml(c.notes) + "</div>" : "") +
                "</div></div>" +
                (c.screenshot_url
                  ? '<img class="check-thumb" src="' +
                    escapeHtml(c.screenshot_url) +
                    '" alt="' +
                    escapeHtml(c.name) +
                    '" data-open-lightbox="' +
                    escapeHtml(c.screenshot_url) +
                    '">'
                  : "") +
                "</div>"
              );
            })
            .join("") +
          "</div>";
      }
      if (Array.isArray(ciChecks) && ciChecks.length > 0) {
        html +=
          '<div class="task-meta-row">' +
          ciChecks
            .map(function (c) {
              var passed = c.conclusion === "SUCCESS";
              var failed = c.conclusion === "FAILURE" || c.conclusion === "CANCELLED" || c.conclusion === "TIMED_OUT";
              var cls = passed ? "ok" : failed ? "danger" : "accent";
              return '<span class="meta-tag ' + cls + '">' + escapeHtml(c.name) + "</span>";
            })
            .join("") +
          "</div>";
      }
      html += "</div>";
    }

    if (shots && (shots.pairs.length > 0 || shots.items.length > 0 || shots.visual_change_false)) {
      html +=
        '<div class="section-card"><div class="section-header"><h2 class="section-title">Screenshots</h2><span class="section-subtitle">' +
        shots.items.length +
        " image" +
        (shots.items.length === 1 ? "" : "s") +
        "</span></div>";
      if (shots.visual_change_false) {
        html +=
          '<div class="prose">No visual change' +
          (shots.visual_skip_reason ? ": " + escapeHtml(shots.visual_skip_reason) : ".") +
          "</div>";
      }
      if (shots.pairs.length > 0) {
        html += shots.pairs
          .map(function (pair) {
            return (
              '<div class="pair-card"><div class="pair-label">' +
              escapeHtml(pair.label) +
              '</div><div class="pair-grid">' +
              '<button type="button" class="shot-tile" data-open-lightbox="' +
              escapeHtml(pair.before_url) +
              '"><div class="shot-img-wrap"><img loading="lazy" src="' +
              escapeHtml(pair.before_url) +
              '" alt="Before"></div><div class="shot-cap"><span class="shot-phase before">Before</span><span class="shot-name">' +
              escapeHtml(pair.before) +
              "</span></div></button>" +
              '<button type="button" class="shot-tile" data-open-lightbox="' +
              escapeHtml(pair.after_url) +
              '"><div class="shot-img-wrap"><img loading="lazy" src="' +
              escapeHtml(pair.after_url) +
              '" alt="After"></div><div class="shot-cap"><span class="shot-phase after">After</span><span class="shot-name">' +
              escapeHtml(pair.after) +
              "</span></div></button>" +
              "</div></div>"
            );
          })
          .join("");
      }
      if (shots.items.length > 0) {
        html +=
          '<div class="shot-gallery">' +
          shots.items
            .map(function (shot) {
              return (
                '<button type="button" class="shot-tile" data-open-lightbox="' +
                escapeHtml(shot.url) +
                '"><div class="shot-img-wrap"><img loading="lazy" src="' +
                escapeHtml(shot.url) +
                '" alt="' +
                escapeHtml(shot.caption || shot.filename) +
                '"></div><div class="shot-cap"><span class="shot-phase ' +
                escapeHtml(shot.phase) +
                '">' +
                escapeHtml(shot.phase) +
                '</span><span class="shot-name">' +
                escapeHtml(shot.caption || shot.filename) +
                "</span></div></button>"
              );
            })
            .join("") +
          "</div>";
      }
      html += "</div>";
    }

    if (drafts.length > 0 || (runResult && runResult.draft_github_comment)) {
      html +=
        '<div class="section-card"><div class="section-header"><h2 class="section-title">Draft GitHub Comments</h2><span class="section-subtitle">' +
        drafts.length +
        " pending</span></div>";
      if (drafts.length > 0) {
        html +=
          '<div class="row-list">' +
          drafts
            .map(function (draft) {
              var value = state.draftEdits[draft.id] !== undefined ? state.draftEdits[draft.id] : draft.body;
              var approveKey = "draft:" + draft.id + ":approve";
              var waitingConfirm = state.confirmKey === approveKey;
              return (
                '<div class="draft-card">' +
                '<div class="row-item-head"><span class="meta-tag warn">Draft #' +
                escapeHtml(draft.id) +
                " · " +
                escapeHtml(draft.kind) +
                '</span><span class="section-subtitle">' +
                escapeHtml(formatRelativeTime(draft.created_at)) +
                "</span></div>" +
                '<textarea class="draft-textarea" data-draft-input="' +
                escapeHtml(draft.id) +
                '">' +
                escapeHtml(value) +
                "</textarea>" +
                '<div class="action-bar" style="margin-bottom:0">' +
                '<button type="button" class="btn btn-primary" data-draft-action="approve" data-draft-id="' +
                escapeHtml(draft.id) +
                '"' +
                (state.busyAction ? " disabled" : "") +
                ">" +
                (waitingConfirm ? "Tap to Publish" : "Approve & Publish") +
                "</button>" +
                '<button type="button" class="btn btn-danger" data-draft-action="dismiss" data-draft-id="' +
                escapeHtml(draft.id) +
                '"' +
                (state.busyAction ? " disabled" : "") +
                ">Dismiss</button>" +
                '<button type="button" class="btn" data-draft-action="regenerate" data-draft-id="' +
                escapeHtml(draft.id) +
                '"' +
                (state.busyAction ? " disabled" : "") +
                ">Regenerate</button>" +
                "</div></div>"
              );
            })
            .join("") +
          "</div>";
      } else if (runResult && runResult.draft_github_comment) {
        html += '<div class="prose">' + escapeHtml(runResult.draft_github_comment) + "</div>";
      }
      html += "</div>";
    }

    if (comments && Array.isArray(comments.comments) && comments.comments.length > 0) {
      html +=
        '<div class="section-card"><div class="section-header"><h2 class="section-title">GitHub Comments</h2>' +
        (comments.unread_count > 0
          ? '<button type="button" class="btn btn-subtle" style="min-height:36px;padding:0 10px" data-task-action="mark_comments_read" data-confirm="0">Mark Read (' +
            comments.unread_count +
            ")</button>"
          : '<span class="section-subtitle">' + comments.comments.length + "</span>") +
        "</div>" +
        '<div class="row-list">' +
        comments.comments
          .slice(-8)
          .reverse()
          .map(function (c) {
            return (
              '<div class="comment-item' +
              (c.unread ? " unread" : "") +
              '"><div class="row-item-head"><strong>' +
              escapeHtml(c.author) +
              '</strong><span class="section-subtitle">' +
              escapeHtml(formatRelativeTime(c.created_at)) +
              "</span></div>" +
              '<div class="prose">' +
              escapeHtml(c.body) +
              "</div></div>"
            );
          })
          .join("") +
        "</div></div>";
    }

    html +=
      '<div class="section-card"><div class="section-header"><h2 class="section-title">Follow-up</h2><span class="section-subtitle">' +
      conversation.length +
      " message" +
      (conversation.length === 1 ? "" : "s") +
      "</span></div>";
    if (conversation.length > 0) {
      html +=
        '<div class="row-list" style="margin-bottom:10px">' +
        conversation
          .slice(-6)
          .map(function (m) {
            return (
              '<div class="comment-item"><div class="row-item-head"><strong>' +
              escapeHtml(m.role === "user" ? "Operator" : "K9 Agent") +
              '</strong><span class="section-subtitle">' +
              escapeHtml(formatRelativeTime(m.createdAt)) +
              "</span></div>" +
              '<div class="prose">' +
              escapeHtml(m.content) +
              "</div></div>"
            );
          })
          .join("") +
        "</div>";
    }
    var followupVal = state.followupEdits[task.id] || "";
    html +=
      '<textarea id="followup-input" class="followup-input" placeholder="Send a follow-up to the agent">' +
      escapeHtml(followupVal) +
      "</textarea>" +
      '<div class="action-bar" style="margin-top:8px;margin-bottom:0">' +
      '<button type="button" class="btn btn-primary" data-send-followup="' +
      escapeHtml(task.id) +
      '"' +
      (state.busyAction ? " disabled" : "") +
      ">Send Follow-up</button>" +
      "</div></div>";

    if (decisionLog.length > 0) {
      html +=
        '<div class="section-card"><details class="details-collapse"><summary><span>Decision Log</span><span class="section-subtitle">' +
        decisionLog.length +
        " entries</span></summary>" +
        '<div class="row-list" style="margin-top:8px">' +
        decisionLog
          .slice(-10)
          .reverse()
          .map(function (entry) {
            return (
              '<div class="row-item"><div class="row-item-head"><strong>' +
              escapeHtml(entry.decision || entry.phase || "Decision") +
              '</strong><span class="section-subtitle">' +
              escapeHtml(formatRelativeTime(entry.ts)) +
              "</span></div>" +
              (entry.why ? '<div class="prose">' + escapeHtml(entry.why) + "</div>" : "") +
              "</div>"
            );
          })
          .join("") +
        "</div></details></div>";
    }

    bodyEl.innerHTML = html;

    var followupInput = el("followup-input");
    if (followupInput) {
      followupInput.addEventListener("input", function () {
        state.followupEdits[task.id] = followupInput.value;
      });
    }
    bodyEl.querySelectorAll("[data-draft-input]").forEach(function (ta) {
      ta.addEventListener("input", function () {
        var draftId = ta.getAttribute("data-draft-input");
        state.draftEdits[draftId] = ta.value;
      });
    });
  }

  function openLightbox(url) {
    var items = collectLightboxItems(state.taskDetail);
    var idx = 0;
    for (var i = 0; i < items.length; i++) {
      if (items[i].url === url) {
        idx = i;
        break;
      }
    }
    if (items.length === 0) {
      items = [{ url: url, caption: "", phase: "" }];
    }
    state.lightbox = { open: true, items: items, index: idx, zoom: 1 };
    renderLightbox();
  }

  function closeLightbox() {
    state.lightbox.open = false;
    renderLightbox();
  }

  function stepLightbox(delta) {
    var len = state.lightbox.items.length;
    if (len <= 1) return;
    state.lightbox.index = (state.lightbox.index + delta + len) % len;
    state.lightbox.zoom = 1;
    renderLightbox();
  }

  function setLightboxZoom(level) {
    state.lightbox.zoom = level;
    renderLightbox();
  }

  function renderLightbox() {
    var box = el("lightbox");
    if (!box) return;
    if (!state.lightbox.open) {
      box.classList.remove("open");
      return;
    }
    box.classList.add("open");
    var item = state.lightbox.items[state.lightbox.index] || { url: "", caption: "" };
    var img = el("lightbox-img");
    if (img) {
      img.src = item.url;
      img.alt = item.caption || "Screenshot";
      if (state.lightbox.zoom > 1) {
        img.classList.add("zoomed");
        img.style.width = Math.round(state.lightbox.zoom * 100) + "%";
      } else {
        img.classList.remove("zoomed");
        img.style.width = "";
      }
    }
    var cap = el("lightbox-caption");
    if (cap) cap.textContent = item.caption || "Screenshot";
    var counter = el("lightbox-counter");
    if (counter) counter.textContent = state.lightbox.index + 1 + " / " + state.lightbox.items.length;
    var zoomBtn = el("lightbox-zoom-btn");
    if (zoomBtn) {
      zoomBtn.textContent = state.lightbox.zoom === 1 ? "1.5x" : state.lightbox.zoom === 1.5 ? "2.5x" : "Fit";
    }
  }

  async function runServerAction(action, extra) {
    var payload = Object.assign({ action: action }, extra || {});
    var res = await apiJson("/api/server/action", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload)
    });
    if (res.data && res.data.ok) {
      if (res.data.snapshot) {
        applySnapshotPayload({ snapshot: res.data.snapshot });
      }
      showToast("Updated: " + action.replace(/_/g, " "), "ok");
    } else {
      showToast((res.data && res.data.error) || "Action failed", res.data && res.data.demo_blocked ? "warn" : "danger");
    }
  }

  async function runTaskAction(taskId, action, extra) {
    var key = "task:" + taskId + ":" + action;
    state.busyAction = key;
    renderTaskDetailSheet();
    try {
      var res = await apiJson("/api/tasks/" + encodeURIComponent(taskId) + "/action", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(Object.assign({ action: action }, extra || {}))
      });
      if (res.data && res.data.ok) {
        if (res.data.snapshot) {
          applySnapshotPayload({ snapshot: res.data.snapshot });
        }
        showToast("Done: " + action.replace(/_/g, " "), "ok");
        await loadTaskDetail(taskId, true);
      } else {
        showToast((res.data && res.data.error) || "Action failed", res.data && res.data.demo_blocked ? "warn" : "danger");
      }
    } catch (_e) {
      showToast("Network error running action", "danger");
    } finally {
      state.busyAction = null;
      renderTaskDetailSheet();
    }
  }

  async function runDraftAction(draftId, action) {
    var key = "draft:" + draftId + ":" + action;
    state.busyAction = key;
    renderTaskDetailSheet();
    try {
      var body = {};
      if (action === "approve" && state.draftEdits[draftId] !== undefined) {
        body.body = state.draftEdits[draftId];
      }
      var res = await apiJson("/api/drafts/" + encodeURIComponent(draftId) + "/" + action, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body)
      });
      if (res.data && res.data.ok) {
        delete state.draftEdits[draftId];
        if (res.data.snapshot) {
          applySnapshotPayload({ snapshot: res.data.snapshot });
        }
        showToast("Draft " + action + "d", "ok");
        if (state.selectedTaskId) {
          await loadTaskDetail(state.selectedTaskId, true);
        }
      } else {
        showToast((res.data && res.data.error) || "Draft action failed", res.data && res.data.demo_blocked ? "warn" : "danger");
      }
    } catch (_e) {
      showToast("Network error updating draft", "danger");
    } finally {
      state.busyAction = null;
      renderTaskDetailSheet();
    }
  }

  function bindGlobalEvents() {
    el("theme-btn").addEventListener("click", cycleTheme);
    el("pause-btn").addEventListener("click", function () {
      if (!state.snapshot) return;
      runServerAction(state.snapshot.paused ? "resume" : "pause");
    });
    el("sync-btn").addEventListener("click", function () {
      runServerAction("tick");
    });
    el("sheet-close-btn").addEventListener("click", function () {
      closeTaskDetail(false);
    });
    el("sheet-backdrop").addEventListener("click", function (ev) {
      if (ev.target === el("sheet-backdrop")) {
        closeTaskDetail(false);
      }
    });
    el("lightbox-close-btn").addEventListener("click", closeLightbox);
    el("lightbox-prev-btn").addEventListener("click", function () {
      stepLightbox(-1);
    });
    el("lightbox-next-btn").addEventListener("click", function () {
      stepLightbox(1);
    });
    el("lightbox-zoom-btn").addEventListener("click", function () {
      var next = state.lightbox.zoom === 1 ? 1.5 : state.lightbox.zoom === 1.5 ? 2.5 : 1;
      setLightboxZoom(next);
    });
    el("lightbox-img").addEventListener("click", function () {
      setLightboxZoom(state.lightbox.zoom === 1 ? 2 : 1);
    });

    document.querySelectorAll(".nav-tab").forEach(function (btn) {
      btn.addEventListener("click", function () {
        setTab(btn.getAttribute("data-tab"));
      });
    });

    document.addEventListener("click", function (ev) {
      var target = ev.target;
      if (!(target instanceof Element)) return;

      var openTaskBtn = target.closest("[data-open-task]");
      if (openTaskBtn) {
        openTaskDetail(openTaskBtn.getAttribute("data-open-task"), false);
        return;
      }

      var filterBtn = target.closest("[data-filter]");
      if (filterBtn) {
        state.filter = filterBtn.getAttribute("data-filter");
        renderQueueContents();
        return;
      }

      var jumpTabBtn = target.closest("[data-jump-tab]");
      if (jumpTabBtn) {
        setTab(jumpTabBtn.getAttribute("data-jump-tab"));
        return;
      }

      var serverBtn = target.closest("[data-server-action]");
      if (serverBtn) {
        runServerAction(serverBtn.getAttribute("data-server-action"));
        return;
      }

      var providerBtn = target.closest("[data-set-provider]");
      if (providerBtn) {
        runServerAction("set_provider", { provider: providerBtn.getAttribute("data-set-provider") });
        return;
      }

      var engineBtn = target.closest("[data-set-engine]");
      if (engineBtn) {
        runServerAction("set_engine", { engine: engineBtn.getAttribute("data-set-engine") });
        return;
      }

      var autonomyBtn = target.closest("[data-set-autonomy]");
      if (autonomyBtn && state.selectedTaskId) {
        var lvl = autonomyBtn.getAttribute("data-set-autonomy");
        runTaskAction(state.selectedTaskId, "set_autonomy", { level: lvl === "default" ? null : lvl });
        return;
      }

      var taskActionBtn = target.closest("[data-task-action]");
      if (taskActionBtn && state.selectedTaskId) {
        var action = taskActionBtn.getAttribute("data-task-action");
        var needsConfirm = taskActionBtn.getAttribute("data-confirm") === "1";
        if (needsConfirm && !armOrConfirm("task:" + state.selectedTaskId + ":" + action)) {
          return;
        }
        runTaskAction(state.selectedTaskId, action);
        return;
      }

      var draftBtn = target.closest("[data-draft-action]");
      if (draftBtn) {
        var draftId = draftBtn.getAttribute("data-draft-id");
        var dAction = draftBtn.getAttribute("data-draft-action");
        if (dAction === "approve" && !armOrConfirm("draft:" + draftId + ":approve")) {
          return;
        }
        runDraftAction(draftId, dAction);
        return;
      }

      var followupBtn = target.closest("[data-send-followup]");
      if (followupBtn) {
        var tId = followupBtn.getAttribute("data-send-followup");
        var text = (state.followupEdits[tId] || "").trim();
        if (!text) {
          showToast("Enter a follow-up message first", "warn");
          return;
        }
        state.followupEdits[tId] = "";
        runTaskAction(tId, "followup", { message: text });
        return;
      }

      var lightboxBtn = target.closest("[data-open-lightbox]");
      if (lightboxBtn) {
        openLightbox(lightboxBtn.getAttribute("data-open-lightbox"));
      }
    });

    document.addEventListener("keydown", function (ev) {
      if (ev.key === "Escape") {
        if (state.lightbox.open) {
          closeLightbox();
        } else if (state.selectedTaskId) {
          closeTaskDetail(false);
        }
      } else if (state.lightbox.open && ev.key === "ArrowLeft") {
        stepLightbox(-1);
      } else if (state.lightbox.open && ev.key === "ArrowRight") {
        stepLightbox(1);
      }
    });

    window.addEventListener("popstate", function () {
      syncFromHash();
    });

    document.addEventListener("visibilitychange", function () {
      if (!document.hidden) {
        fetchSnapshot();
        if (!sse || sse.readyState === 2) {
          connectEvents();
        }
      }
    });
  }

  function syncFromHash() {
    var hash = window.location.hash || "";
    if (hash.indexOf("#task/") === 0) {
      var taskId = decodeURIComponent(hash.slice(6));
      if (taskId && taskId !== state.selectedTaskId) {
        openTaskDetail(taskId, true);
      }
    } else if (state.selectedTaskId) {
      closeTaskDetail(true);
    }
  }

  applyTheme();
  bindGlobalEvents();
  fetchSnapshot().then(function () {
    syncFromHash();
  });
  connectEvents();
})();
`;
