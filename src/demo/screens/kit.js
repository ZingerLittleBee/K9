const stroke = (d, width = 2.2) =>
  `<path d="${d}" fill="none" stroke="currentColor" stroke-width="${width}" stroke-linecap="round" stroke-linejoin="round"/>`;

const ICONS = {
  leaf: `<path d="M20.6 3.2c-9.4-.4-16 3.2-16 10.4 0 1.7.5 3.2 1.3 4.4l-2.1 2.2a1 1 0 1 0 1.4 1.4l2.1-2.1c1.2.9 2.8 1.4 4.6 1.4 7.2 0 9.4-8.3 8.7-17.7z"/>`,
  calendar: `<path fill-rule="evenodd" d="M7 3.2h10a3.6 3.6 0 0 1 3.6 3.6v11.4a3.6 3.6 0 0 1-3.6 3.6H7a3.6 3.6 0 0 1-3.6-3.6V6.8A3.6 3.6 0 0 1 7 3.2zM5.6 9.6v8.4a1.4 1.4 0 0 0 1.4 1.4h10a1.4 1.4 0 0 0 1.4-1.4V9.6z"/><rect x="7.9" y="11.4" width="2.2" height="2.2" rx=".6"/><rect x="10.9" y="11.4" width="2.2" height="2.2" rx=".6"/><rect x="13.9" y="11.4" width="2.2" height="2.2" rx=".6"/><rect x="7.9" y="14.8" width="2.2" height="2.2" rx=".6"/><rect x="10.9" y="14.8" width="2.2" height="2.2" rx=".6"/>`,
  book: `<path d="M6.6 2.4H18a1.6 1.6 0 0 1 1.6 1.6v13.1H7.3a2.3 2.3 0 0 0-2.3 2.3V4a1.6 1.6 0 0 1 1.6-1.6z"/><path d="M7.3 18.6h12.3v1.4a1.6 1.6 0 0 1-1.6 1.6H7.3a1.5 1.5 0 0 1 0-3z" opacity=".5"/>`,
  gear: `<circle cx="12" cy="12" r="8.4" fill="none" stroke="currentColor" stroke-width="3.6" stroke-dasharray="3.3 3.3"/><path fill-rule="evenodd" d="M12 4.6a7.4 7.4 0 1 1 0 14.8 7.4 7.4 0 0 1 0-14.8zm0 4.3a3.1 3.1 0 1 0 0 6.2 3.1 3.1 0 0 0 0-6.2z"/>`,
  plus: stroke("M12 4.8v14.4M4.8 12h14.4", 2.3),
  search: `<circle cx="10.5" cy="10.5" r="6.4" fill="none" stroke="currentColor" stroke-width="2.3"/>${stroke("M15.3 15.3l4.7 4.7", 2.5)}`,
  chevronLeft: stroke("M14.8 4.6 7.4 12l7.4 7.4", 2.6),
  chevronRight: stroke("M9 5.2l6.8 6.8L9 18.8", 2.6),
  ellipsis: `<circle cx="5" cy="12" r="2.1"/><circle cx="12" cy="12" r="2.1"/><circle cx="19" cy="12" r="2.1"/>`,
  share: stroke("M8.6 9.4H7.2a2 2 0 0 0-2 2v7.6a2 2 0 0 0 2 2h9.6a2 2 0 0 0 2-2v-7.6a2 2 0 0 0-2-2h-1.4M12 14.2V2.9M8.4 6.4 12 2.8l3.6 3.6", 2),
  heart: `<path d="M12 20.6s-8.4-4.9-8.4-11a4.7 4.7 0 0 1 8.4-2.9 4.7 4.7 0 0 1 8.4 2.9c0 6.1-8.4 11-8.4 11z"/>`,
  drop: `<path d="M12 2.3c-2.9 4.1-6.6 8.2-6.6 12.4a6.6 6.6 0 0 0 13.2 0c0-4.2-3.7-8.3-6.6-12.4z"/>`,
  drops: `<path d="M7 3.2c-1.4 2-3.1 3.9-3.1 6a3.1 3.1 0 0 0 6.2 0c0-2.1-1.7-4-3.1-6zM17 3.2c-1.4 2-3.1 3.9-3.1 6a3.1 3.1 0 0 0 6.2 0c0-2.1-1.7-4-3.1-6zM12 10.8c-1.4 2-3.1 3.9-3.1 6a3.1 3.1 0 0 0 6.2 0c0-2.1-1.7-4-3.1-6z"/>`,
  sun: `<circle cx="12" cy="12" r="4.6"/>${stroke("M12 1.9v2.4M12 19.7v2.4M1.9 12h2.4M19.7 12h2.4M4.9 4.9l1.7 1.7M17.4 17.4l1.7 1.7M4.9 19.1l1.7-1.7M17.4 6.6l1.7-1.7", 2)}`,
  cloudSun: `<g fill="#FFB300"><circle cx="8.6" cy="8.6" r="3.5"/><path d="M8.6 1.6v1.8M1.6 8.6h1.8M3.7 3.7l1.3 1.3M13.5 3.7l-1.3 1.3M3.7 13.5l1.3-1.3" stroke="#FFB300" stroke-width="1.8" stroke-linecap="round"/></g><path d="M9.4 21a4 4 0 0 1-.5-7.9 5.6 5.6 0 0 1 10.8-.3 4.1 4.1 0 0 1-.6 8.2z" style="stroke:var(--gap,#fff)" stroke-width="1.6"/>`,
  sunSlash: `<circle cx="12" cy="12" r="4.4"/>${stroke("M12 1.9v2.3M12 19.8v2.3M1.9 12h2.3M19.8 12h2.3M4.9 19.1l1.6-1.6M17.5 6.5l1.6-1.6M4.9 4.9l1.6 1.6M17.5 17.5l1.6 1.6", 2)}<path d="M3.6 3.6l16.8 16.8" fill="none" style="stroke:var(--gap,#fff)" stroke-width="5" stroke-linecap="round"/>${stroke("M3.6 3.6l16.8 16.8", 2.2)}`,
  bell: `<path d="M12 2.4a1.5 1.5 0 0 1 1.5 1.5v.5a6.2 6.2 0 0 1 4.7 6v4.2l1.8 2.3c.4.5 0 1.3-.6 1.3H4.6c-.6 0-1-.8-.6-1.3l1.8-2.3v-4.2a6.2 6.2 0 0 1 4.7-6v-.5A1.5 1.5 0 0 1 12 2.4zM9.4 19.5h5.2a2.6 2.6 0 0 1-5.2 0z"/>`,
  appearance: `<circle cx="12" cy="12" r="8" fill="none" stroke="currentColor" stroke-width="2.2"/><path d="M12 4a8 8 0 0 0 0 16z"/>`,
  house: `<path d="M12 2.8 2.6 10.6a.9.9 0 0 0 .6 1.6h1.6v7.6a1.5 1.5 0 0 0 1.5 1.5h3.9v-5.6h3.6v5.6h3.9a1.5 1.5 0 0 0 1.5-1.5v-7.6h1.6a.9.9 0 0 0 .6-1.6z"/>`,
  cloud: `<path d="M7.2 19.5a5 5 0 0 1-.7-9.9 6.4 6.4 0 0 1 12.1 1.3 4.3 4.3 0 0 1-.6 8.6z"/>`,
  info: `<circle cx="12" cy="6.6" r="1.7"/><path d="M9.6 10h3.8v7.4h1.6v2H9.2v-2h1.6V12H9.6z"/>`,
  widgets: `<rect x="3.4" y="3.4" width="7.6" height="7.6" rx="2.2"/><rect x="13" y="3.4" width="7.6" height="7.6" rx="2.2"/><rect x="3.4" y="13" width="7.6" height="7.6" rx="2.2"/><rect x="13" y="13" width="7.6" height="7.6" rx="2.2"/>`,
  bubble: `<path d="M5.5 3.5h13A2.5 2.5 0 0 1 21 6v9a2.5 2.5 0 0 1-2.5 2.5h-6.3L7.7 21a.6.6 0 0 1-1-.5v-3H5.5A2.5 2.5 0 0 1 3 15V6a2.5 2.5 0 0 1 2.5-2.5z"/>`,
  check: stroke("M5.4 12.6l4.3 4.3 8.9-9.8", 2.8),
  xmark: stroke("M6.4 6.4l11.2 11.2M17.6 6.4 6.4 17.6", 2.4),
  flame: `<path d="M12.6 2.2c.5 3.3-2 5.1-3.7 7.2C7.4 11.2 6 13 6 15.6a6 6 0 0 0 12 0c0-2.6-1.2-4.6-2.6-6.1-.1 1.5-.8 2.6-1.9 3.2.4-3.8-.6-7.6-.9-10.5z"/>`,
  sidebar: `<rect x="2.8" y="4.4" width="18.4" height="15.2" rx="3.6" fill="none" stroke="currentColor" stroke-width="2"/>${stroke("M9.4 4.6v14.8M5.4 8.2h1.6M5.4 11h1.6M5.4 13.8h1.6", 2)}`,
  compose: `${stroke("M19 13.6v4.6a2.4 2.4 0 0 1-2.4 2.4H6a2.4 2.4 0 0 1-2.4-2.4V7.6A2.4 2.4 0 0 1 6 5.2h4.6", 2.1)}<path d="M18.5 2.9a1.7 1.7 0 0 1 2.4 0l.2.2a1.7 1.7 0 0 1 0 2.4l-8.3 8.3-3.4.9.9-3.4z"/>`,
  clock: `<circle cx="12" cy="12" r="8.6" fill="none" stroke="currentColor" stroke-width="2.1"/>${stroke("M12 7v5.3l3.4 2", 2.1)}`,
  repeat: stroke("M4.5 11V9.6a3 3 0 0 1 3-3h11M15.6 3.6l3 3-3 3M19.5 13v1.4a3 3 0 0 1-3 3h-11M8.4 20.4l-3-3 3-3", 2.1),
  sparkles: `<path d="M10 2.8l1.8 5.4 5.4 1.8-5.4 1.8L10 17.2l-1.8-5.4L2.8 10l5.4-1.8z"/><path d="M18 13.6l.9 2.7 2.7.9-2.7.9L18 20.8l-.9-2.7-2.7-.9 2.7-.9z"/>`,
  pot: `<path d="M4.4 9.4h15.2v2.8H4.4z"/><path d="M5.8 13.4h12.4l-1.4 6.8a1.6 1.6 0 0 1-1.6 1.3H8.8a1.6 1.6 0 0 1-1.6-1.3z"/><path d="M12.2 8.8c0-3 1.5-5.3 5-6.1-.2 3.4-2.1 5.4-5 6.1zM11.6 8.8C11.4 6.4 10 4.8 7.1 4.4c.1 2.6 1.7 4.1 4.5 4.4z"/>`,
  camera: `<path fill-rule="evenodd" d="M8.6 4.4h6.8l1.5 2.2h2.4a2.5 2.5 0 0 1 2.5 2.5v8.7a2.5 2.5 0 0 1-2.5 2.5H4.7a2.5 2.5 0 0 1-2.5-2.5V9.1a2.5 2.5 0 0 1 2.5-2.5h2.4zM12 9.6a3.8 3.8 0 1 0 0 7.6 3.8 3.8 0 0 0 0-7.6z"/>`,
  photo: `<rect x="3" y="5" width="18" height="14" rx="3" fill="none" stroke="currentColor" stroke-width="2"/><path d="M4.2 18l5-5.4 3.4 3.4 2.4-2.4 4.8 4.4z"/><circle cx="15.6" cy="9.6" r="1.7"/>`,
  warning: `<path d="M10.2 3.7a2.1 2.1 0 0 1 3.6 0l8.1 14a2.1 2.1 0 0 1-1.8 3.1H3.9a2.1 2.1 0 0 1-1.8-3.1z"/><path d="M12 8.6v5" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round"/><circle cx="12" cy="16.8" r="1.25" fill="#fff"/>`,
  thermometer: `<path d="M12 2.6a2.8 2.8 0 0 1 2.8 2.8v8.3a4.6 4.6 0 1 1-5.6 0V5.4A2.8 2.8 0 0 1 12 2.6z"/>`,
};

const SPINNER = `<svg viewBox="0 0 24 24" fill="currentColor">${Array.from(
  { length: 8 },
  (_, i) => `<rect x="10.9" y="1" width="2.2" height="6.4" rx="1.1" transform="rotate(${i * 45} 12 12)" opacity="${(0.22 + i * 0.11).toFixed(2)}"/>`
).join("")}</svg>`;

const SIGNAL = `<svg class="sb-signal" viewBox="0 0 19 12" fill="currentColor"><rect x="0" y="7.6" width="3.3" height="4.4" rx="1"/><rect x="5.2" y="5.2" width="3.3" height="6.8" rx="1"/><rect x="10.4" y="2.6" width="3.3" height="9.4" rx="1"/><rect x="15.6" y="0" width="3.3" height="12" rx="1"/></svg>`;

const WIFI = `<svg class="sb-wifi" viewBox="-1.2 0 18.4 12.6" fill="currentColor"><path d="M8 12.2 5.1 9.3a4.1 4.1 0 0 1 5.8 0z"/><path d="M3 7.1a7 7 0 0 1 10 0" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"/><path d="M0.2 4.2a11 11 0 0 1 15.6 0" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"/></svg>`;

const BATTERY = `<svg class="sb-battery" viewBox="0 0 28 13" fill="currentColor"><rect x="0.5" y="0.5" width="24" height="12" rx="3.8" fill="none" stroke="currentColor" stroke-opacity=".38"/><rect x="2" y="2" width="21" height="9" rx="2.4"/><path d="M26 4.5v4a2.1 2.1 0 0 0 0-4z" opacity=".4"/></svg>`;

const TABS = [
  ["garden", "Garden", "leaf"],
  ["today", "Today", "calendar"],
  ["journal", "Journal", "book"],
  ["settings", "Settings", "gear"],
];

const PLANTS = {
  monstera: { emoji: "🪴" },
  fig: { emoji: "🌳", pot: "white" },
  snake: { emoji: "🌵", pot: "sage" },
  pothos: { emoji: "🌿", pot: "terracotta", bush: true },
  calathea: { emoji: "🪴" },
  pearls: { emoji: "🌱", pot: "terracotta" },
  bird: { emoji: "🌴", pot: "white" },
};

const svg = (name, className = "") =>
  `<svg class="ic ${className}" viewBox="0 0 24 24" aria-hidden="true">${ICONS[name]}</svg>`;

const variant = new URLSearchParams(location.search).get("v") || document.documentElement.dataset.v;
document.querySelectorAll("[data-show]").forEach((el) => {
  if (!el.dataset.show.split(" ").includes(variant)) el.remove();
});

const ipad = document.querySelector(".device.ipad") !== null;
document.querySelectorAll(".status-bar").forEach((el) => {
  el.innerHTML = ipad
    ? `<span class="sb-time">9:41 AM<span class="sb-date">Mon Dec 14</span></span><span class="sb-icons">${WIFI}<span class="sb-percent">100%</span>${BATTERY}</span>`
    : `<span class="sb-time">9:41</span><span class="sb-island"></span><span class="sb-icons">${SIGNAL}${WIFI}${BATTERY}</span>`;
});

document.querySelectorAll(".tab-bar").forEach((el) => {
  el.classList.add("glass");
  el.innerHTML = TABS.map(
    ([id, label, icon]) => `<div class="tab${id === el.dataset.active ? " on" : ""}">${svg(icon)}<span>${label}</span></div>`
  ).join("");
});

document.querySelectorAll("[data-plant]").forEach((el) => {
  const plant = PLANTS[el.dataset.plant];
  const emoji = el.dataset.emoji || plant.emoji;
  const pot = el.dataset.pot || plant.pot;
  const glyph =
    plant.bush && !el.dataset.emoji
      ? `<span class="ph-plant bush"><span>${emoji}</span><span>${emoji}</span></span>`
      : `<span class="ph-plant">${emoji}</span>`;
  const potted = pot && pot !== "none";
  el.classList.add("photo");
  el.insertAdjacentHTML(
    "afterbegin",
    `<span class="ph-subject${potted ? " potted" : ""}">${glyph}${potted ? `<span class="ph-pot ${pot}"></span>` : ""}</span>`
  );
});

document.querySelectorAll(".spinner").forEach((el) => {
  el.innerHTML = SPINNER;
});

document.querySelectorAll("i[data-icon]").forEach((el) => {
  el.outerHTML = svg(el.dataset.icon, el.className);
});
