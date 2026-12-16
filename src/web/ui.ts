import { WEB_CONSOLE_CLIENT_JS } from "./client";
import { WEB_CONSOLE_STYLES } from "./styles";

export const WEB_MANIFEST_JSON = JSON.stringify({
  name: "K9 Web Console",
  short_name: "K9",
  start_url: "/",
  display: "standalone",
  background_color: "#0b0e14",
  theme_color: "#2563eb",
});

export function renderConsoleHtml(): string {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
  <meta name="theme-color" content="#f3f5f8" media="(prefers-color-scheme: light)">
  <meta name="theme-color" content="#0b0e14" media="(prefers-color-scheme: dark)">
  <meta name="apple-mobile-web-app-capable" content="yes">
  <meta name="apple-mobile-web-app-status-bar-style" content="default">
  <link rel="manifest" href="/manifest.webmanifest">
  <title>K9 Web Console</title>
  <style>${WEB_CONSOLE_STYLES}</style>
</head>
<body>
  <div class="app-shell">
    <header class="top-header">
      <div class="brand-wrap">
        <div class="brand-mark" aria-hidden="true">K9</div>
        <div class="brand-meta">
          <div class="brand-title-row">
            <span class="brand-title">K9 Console</span>
            <span id="demo-pill" class="mode-pill" style="display:none">Demo</span>
          </div>
          <div class="conn-status">
            <span id="conn-dot" class="status-dot offline"></span>
            <span id="conn-text">Connecting...</span>
          </div>
        </div>
      </div>
      <div class="header-actions">
        <button id="theme-btn" type="button" class="icon-btn" aria-label="Switch theme">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="4"/><path d="M12 2v2"/><path d="M12 20v2"/><path d="m4.93 4.93 1.41 1.41"/><path d="m17.66 17.66 1.41 1.41"/><path d="M2 12h2"/><path d="M20 12h2"/><path d="m6.34 17.66-1.41 1.41"/><path d="m19.07 4.93-1.41 1.41"/></svg>
          <span class="theme-label header-btn-text">Auto</span>
        </button>
        <button id="pause-btn" type="button" class="icon-btn" aria-label="Pause polling">
          <svg id="pause-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="6" y="4" width="4" height="16" rx="1"/><rect x="14" y="4" width="4" height="16" rx="1"/></svg>
          <span class="pause-label header-btn-text">Pause</span>
        </button>
        <button id="sync-btn" type="button" class="icon-btn" aria-label="Sync now" title="Sync now">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 0 0-9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/><path d="M3 12a9 9 0 0 0 9 9 9.75 9.75 0 0 0 6.74-2.74L21 16"/><path d="M16 16h5v5"/></svg>
        </button>
      </div>
    </header>

    <div class="layout-body">
      <nav class="bottom-nav" aria-label="Primary navigation">
        <button type="button" class="nav-tab active" data-tab="queue" aria-current="page">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="16" rx="2"/><path d="M7 9h10"/><path d="M7 13h7"/></svg>
          <span class="nav-tab-label">Queue</span>
          <span class="nav-badge" style="display:none">0</span>
        </button>
        <button type="button" class="nav-tab" data-tab="active">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>
          <span class="nav-tab-label">In Progress</span>
          <span class="nav-badge" style="display:none">0</span>
        </button>
        <button type="button" class="nav-tab" data-tab="runtime">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="4" width="16" height="16" rx="2"/><path d="M9 9h6v6H9z"/></svg>
          <span class="nav-tab-label">Runtime</span>
          <span class="nav-badge" style="display:none">0</span>
        </button>
        <button type="button" class="nav-tab" data-tab="projects">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/></svg>
          <span class="nav-tab-label">Projects</span>
          <span class="nav-badge" style="display:none">0</span>
        </button>
      </nav>

      <main id="view-root" class="main-content" aria-live="polite"></main>
    </div>
  </div>

  <div id="sheet-backdrop" class="sheet-backdrop" role="dialog" aria-modal="true" aria-label="Task details">
    <div class="detail-sheet">
      <div class="sheet-header">
        <div class="sheet-header-left">
          <button id="sheet-close-btn" type="button" class="icon-btn" aria-label="Close task details">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M15 18l-6-6 6-6"/></svg>
          </button>
          <span id="sheet-task-id" class="sheet-id"></span>
          <span id="sheet-task-status"></span>
        </div>
        <a id="sheet-ext-link" class="icon-btn" href="#" target="_blank" rel="noopener noreferrer" aria-label="Open on GitHub" style="display:none">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><path d="M15 3h6v6"/><path d="M10 14L21 3"/></svg>
        </a>
      </div>
      <div id="sheet-body" class="sheet-body"></div>
    </div>
  </div>

  <div id="lightbox" class="lightbox" role="dialog" aria-modal="true" aria-label="Screenshot viewer">
    <div class="lightbox-bar">
      <button id="lightbox-close-btn" type="button" class="lightbox-btn">Close</button>
      <span id="lightbox-counter">1 / 1</span>
      <button id="lightbox-zoom-btn" type="button" class="lightbox-btn">1.5x</button>
    </div>
    <div class="lightbox-stage">
      <img id="lightbox-img" class="lightbox-img" src="" alt="Screenshot">
    </div>
    <div class="lightbox-footer">
      <button id="lightbox-prev-btn" type="button" class="lightbox-btn">Prev</button>
      <span id="lightbox-caption" class="lightbox-caption"></span>
      <button id="lightbox-next-btn" type="button" class="lightbox-btn">Next</button>
    </div>
  </div>

  <div id="toast-host" class="toast-host" aria-live="polite"></div>

  <script>${WEB_CONSOLE_CLIENT_JS}</script>
</body>
</html>`;
}
