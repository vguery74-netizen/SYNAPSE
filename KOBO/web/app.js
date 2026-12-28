/* Kobo Manager — interface (aucune dépendance, aucun appel externe : tout passe par le serveur local) */
"use strict";
const TOKEN = document.querySelector('meta[name="km-token"]').content;
const $ = (s, r = document) => r.querySelector(s);
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const store = {
  get(k, d) { try { const v = localStorage.getItem("km." + k); return v === null ? d : JSON.parse(v); } catch (e) { return d; } },
  set(k, v) { try { localStorage.setItem("km." + k, JSON.stringify(v)); } catch (e) { /* stockage indisponible */ } }
};
const fold = (s) => String(s || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
const surname = (a) => String(a || "").split("&")[0].trim().split(/\s+/).pop() || "";
const plural = (n, w) => n + " " + w + (n > 1 ? "s" : "");
const reduceMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

/* ------------------------------------------------------------------ état */
const S = {
  device: null, books: [], collections: [], byId: new Map(), online: false, unmounted: [],
  view: store.get("view", "all"), layout: store.get("layout", "shelves"), group: store.get("group", "collections"),
  sort: store.get("sort", "added"), q: "", sel: new Set(), anchor: null, visible: [],
  theme: store.get("theme", "auto"), fx: store.get("fx", true), kepub: store.get("kepub", true), hideWarn: false,
  sug: { open: store.get("sugOpen", true), basis: store.get("sugBasis", "library"), col: "", ticker: store.get("ticker", true), items: [], status: "idle", key: "", error: "" },
  caseKey: null, book: null
};

/* ------------------------------------------------------------------ API */
async function api(path, body, raw) {
  const opt = { headers: { "X-Token": TOKEN } };
  if (raw !== undefined) { opt.method = "POST"; opt.body = raw; opt.headers["Content-Type"] = "application/octet-stream"; }
  else if (body !== undefined) { opt.method = "POST"; opt.headers["Content-Type"] = "application/json"; opt.body = JSON.stringify(body); }
  const r = await fetch(path, opt);
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j.error || "Erreur " + r.status);
  return j;
}
let toastTimer;
function toast(msg, err) {
  const t = $("#toast"); t.textContent = msg; t.className = "toast show" + (err ? " err" : "");
  clearTimeout(toastTimer); toastTimer = setTimeout(() => { t.className = "toast"; }, err ? 6000 : 3400);
}
async function run(fn, okMsg) {
  try { const r = await fn(); if (okMsg) toast(okMsg); return r || true; } catch (e) { toast(e.message, true); return undefined; }
}
let dlgOpen = false;
function ask({ title, message = "", input, placeholder = "", ok = "OK", danger = false }) {
  return new Promise((resolve) => {
    dlgOpen = true;
    const v = document.createElement("div"); v.className = "veil";
    v.innerHTML = `<form class="dlg" role="dialog" aria-modal="true" aria-label="${esc(title)}"><h3>${esc(title)}</h3>${message ? `<p>${esc(message)}</p>` : ""}
      ${input !== undefined ? `<input value="${esc(input)}" placeholder="${esc(placeholder)}" maxlength="80" aria-label="${esc(title)}">` : ""}
      <div class="row"><button type="button" class="btn" data-x>Annuler</button><button type="submit" class="btn ${danger ? "danger" : "primary"}">${esc(ok)}</button></div></form>`;
    document.body.appendChild(v);
    const inp = v.querySelector("input");
    (inp || v.querySelector("[type=submit]")).focus(); if (inp) inp.select();
    const close = (val) => { dlgOpen = false; v.remove(); resolve(val); };
    v.querySelector("[data-x]").onclick = () => close(null);
    v.addEventListener("keydown", (e) => { if (e.key === "Escape") { e.stopPropagation(); close(null); } });
    v.querySelector("form").onsubmit = (e) => { e.preventDefault(); close(inp ? inp.value : true); };
  });
}

/* ------------------------------------------------------------------ thèmes */
const ICON = {
  book: "M4 5.5A2.5 2.5 0 0 1 6.5 3H20v15H6.5A2.5 2.5 0 0 0 4 20.5zM4 20.5A2.5 2.5 0 0 0 6.5 23H20v-5",
  open: "M2 5h6a4 4 0 0 1 4 4v11a3 3 0 0 0-3-3H2zM22 5h-6a4 4 0 0 0-4 4v11a3 3 0 0 1 3-3h7z",
  tree: "M12 2l3 5h-2l3 5h-2l3 5H7l3-5H8l3-5H9zM12 17v4",
  leaf: "M12 2c5 3.5 8 7.6 8 11.5a8 8 0 0 1-16 0C4 9.6 7 5.5 12 2zM12 6v16",
  flake: "M12 2v20M3.3 7l17.4 10M3.3 17l17.4-10",
  auto: "M12 3a9 9 0 1 0 9 9M12 7v5l3 2M21 3v5h-5",
  all: "M4 4h4v16H4zM10 4h4v16h-4zM16.5 4.5l3.8 1-3.9 15-3.8-1z",
  unread: "M12 4a8 8 0 1 0 0 16 8 8 0 0 0 0-16z",
  done: "M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18zM8 12.5l2.7 2.7L16 9.5",
  nocol: "M20.6 13.4l-7.2 7.2a2 2 0 0 1-2.8 0L3 13V3h10l7.6 7.6a2 2 0 0 1 0 2.8zM4 20L20 4",
  pending: "M21 12a9 9 0 1 1-2.6-6.4M21 4v5h-5",
  shelves: "M3 4v16M21 4v16M3 12h18M3 20h18M6 12V6M9 12V7M12 12V5M15 20v-6M18 20v-5",
  covers: "M4 4h7v9H4zM13 4h7v9h-7zM4 15h7v5H4zM13 15h7v5h-7z",
  list: "M4 6h16M4 12h16M4 18h16",
  globe: "M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18z",
  star: "M12 3l2.4 5.6L20 9.3l-4.3 3.9 1.2 5.8L12 16.1 7.1 19l1.2-5.8L4 9.3l5.6-.7z",
  plus: "M12 5v14M5 12h14", x: "M6 6l12 12M18 6L6 18", pencil: "M4 20h4L19 9l-4-4L4 16zM13.5 6.5l4 4",
  ext: "M15 3h6v6M21 3l-8 8M19 14v5a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2h5", check: "M5 12.5l4.5 4.5L19 7.5"
};
const svg = (d, size = 15, sw = 2) => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${sw}" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${d}"></path></svg>`;
const THEMES = {
  auto: { label: "Auto", icon: ICON.auto, hint: "Le thème suit la saison." },
  classique: { label: "Classique", icon: ICON.book, hero: ICON.open, greeting: "Votre bibliothèque", hint: "Sobre et lisible, toute l’année." },
  noel: { label: "Noël", icon: ICON.tree, hero: ICON.tree, greeting: "Joyeuses fêtes de lecture", hint: "Guirlande lumineuse, flocons et étoiles dorées." },
  automne: { label: "Automne", icon: ICON.leaf, hero: ICON.leaf, greeting: "Une saison pour lire", hint: "Feuilles qui tombent, tons cuivre et brique." },
  hiver: { label: "Hiver", icon: ICON.flake, hero: ICON.flake, greeting: "Bien au chaud avec un livre", hint: "Nuit d’hiver et neige qui tombe." }
};
function seasonTheme(d = new Date()) {
  const m = d.getMonth() + 1, day = d.getDate();
  if (m === 12 || (m === 1 && day <= 6)) return "noel";
  if (m <= 2 || (m === 3 && day < 20)) return "hiver";
  if ((m === 9 && day >= 22) || m === 10 || m === 11) return "automne";
  return "classique";
}
const effTheme = () => (S.theme === "auto" ? seasonTheme() : S.theme);

function applyTheme() {
  const t = effTheme();
  document.body.className = "t-" + t;
  $("#themes").innerHTML = Object.keys(THEMES).map((k) => `<button type="button" data-act="theme" data-k="${k}" aria-pressed="${S.theme === k}">${svg(THEMES[k].icon)}${esc(THEMES[k].label)}</button>`).join("");
  $("#themeHint").textContent = S.theme === "auto" ? "Automatique : " + THEMES[t].label.toLowerCase() + "." : THEMES[t].hint;
  $("#greet").textContent = THEMES[t].greeting;
  $("#fxToggle").setAttribute("aria-pressed", S.fx);
  $("#kepubToggle").setAttribute("aria-pressed", S.kepub);
  drawGarland(t === "noel");
  drawParticles(t);
}
function drawGarland(on) {
  const g = $("#garland"); g.hidden = !on; if (!on) { g.innerHTML = ""; return; }
  let wire = "M0 2"; for (let i = 0; i < 20; i++) wire += ` Q${i * 50 + 25} 22 ${i * 50 + 50} 2`;
  const cols = ["#e03b3b", "#f0c02f", "#3aa364", "#4a82e0"];
  let h = `<svg width="100%" height="26" viewBox="0 0 1000 26" preserveAspectRatio="none"><path d="${wire}" fill="none" stroke="#2c5a3f" stroke-width="2"></path></svg>`;
  for (let i = 0; i < 40; i++) {
    const pos = (i + 0.5) / 40, local = (pos * 20) % 1, top = 2 + 38 * local * (1 - local), c = cols[i % 4];
    h += `<span class="bulb" style="left:calc(${(pos * 100).toFixed(2)}% - 4px);top:${top.toFixed(1)}px;background:${c};box-shadow:0 0 8px ${c};animation-delay:${((i * 7) % 10) * 0.18}s"></span>`;
  }
  g.innerHTML = h;
}
function drawParticles(t) {
  const fx = $("#fx");
  const n = !S.fx ? 0 : t === "automne" ? 22 : t === "hiver" ? 70 : t === "noel" ? 38 : 0;
  let h = "";
  for (let i = 0; i < n; i++) {
    const r = (k) => { const x = Math.sin((i + 1) * 12.9898 + k * 78.233) * 43758.5453; return x - Math.floor(x); };
    let size, dur, inner;
    if (t === "automne") {
      size = Math.round(16 + r(1) * 18); dur = 10 + r(2) * 9;
      const c = ["#c2551a", "#d98a1f", "#9e3b16", "#b8862b", "#8c4a1f", "#cf6f2a"][i % 6];
      inner = `<svg width="${size}" height="${size}" viewBox="0 0 24 24"><path d="M12 2c5 3.5 8 7.6 8 11.5a8 8 0 0 1-16 0C4 9.6 7 5.5 12 2z" fill="${c}"/><path d="M12 5v16M12 11l-3.5-2.5M12 14l3.8-2.6M12 17l-3-2" stroke="rgba(60,25,5,.45)" fill="none"/></svg>`;
    } else if (t === "hiver") {
      size = Math.round(3 + r(1) * 6); dur = 8 + r(2) * 10;
      inner = `<div style="width:${size}px;height:${size}px;border-radius:50%;background:#fff;box-shadow:0 0 ${size}px rgba(255,255,255,.6)"></div>`;
    } else {
      const star = i % 6 === 0; size = Math.round(star ? 10 + r(1) * 6 : 10 + r(1) * 10); dur = 12 + r(2) * 10;
      inner = star ? `<svg width="${size}" height="${size}" viewBox="0 0 24 24"><path d="M12 2l2.6 6.9 7.4.3-5.8 4.6 2 7.2L12 16.8 5.8 21l2-7.2L2 9.2l7.4-.3z" fill="#c9a227"/></svg>`
        : `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="#9db2c6" stroke-width="1.8" stroke-linecap="round"><path d="${ICON.flake}M12 2l-2 2.5M12 2l2 2.5M12 22l-2-2.5M12 22l2-2.5"/></svg>`;
    }
    const op = t === "hiver" ? (0.45 + r(5) * 0.5).toFixed(2) : 0.9;
    h += `<div class="fall" style="left:${(r(4) * 100).toFixed(2)}%;animation-duration:${dur.toFixed(1)}s;animation-delay:${(-r(3) * dur).toFixed(1)}s;opacity:${op}"><div class="sway" style="animation-duration:${(3 + r(6) * 4).toFixed(1)}s;animation-delay:${(-r(7) * 4).toFixed(1)}s">${inner}</div></div>`;
  }
  fx.innerHTML = h;
}

/* ------------------------------------------------------------------ apparence des livres */
const PALETTE = [["#163c6b", "#dfe8f4"], ["#0f4a4a", "#d4ece9"], ["#5b3a29", "#efdfc8"], ["#24508f", "#f5ebbf"], ["#7d5f10", "#f6eed6"], ["#a35d17", "#f8e6c6"],
  ["#4a6536", "#f1e9cd"], ["#7a1f1f", "#efd3ad"], ["#2f2f2f", "#ecdcb9"], ["#1f5a7a", "#dbedf5"], ["#3d3550", "#e9e2f2"], ["#7a2f5a", "#f7dfea"]];
function hash(s) { let h = 7; for (const ch of String(s)) h = (h * 31 + ch.charCodeAt(0)) % 99991; return h; }
const COVER_COLORS = store.get("coverColors", {});
const colorKey = (b) => b.id + "|" + (b.size || 0);
const colorsOf = (b) => COVER_COLORS[colorKey(b)] || PALETTE[hash(b.title + "|" + b.author) % PALETTE.length];
/* Couleur dominante de la vraie couverture (calculée une fois, gardée en mémoire du navigateur) */
const colorQueue = []; let colorBusy = 0;
function wantCoverColor(b) {
  if (!hasFileCover(b) || COVER_COLORS[colorKey(b)] || colorQueue.some((x) => x.id === b.id)) return;
  colorQueue.push(b); pumpColors();
}
function pumpColors() {
  while (colorBusy < 3 && colorQueue.length) {
    const b = colorQueue.shift(); colorBusy++;
    const img = new Image();
    img.onload = () => {
      try {
        const c = document.createElement("canvas"); c.width = 12; c.height = 18;
        const x = c.getContext("2d"); x.drawImage(img, 0, 0, 12, 18);
        const d = x.getImageData(0, 0, 12, 18).data; let r = 0, g = 0, bl = 0, n = 0;
        for (let i = 0; i < d.length; i += 4) { r += d[i]; g += d[i + 1]; bl += d[i + 2]; n++; }
        r /= n; g /= n; bl /= n;
        const k = Math.max(r, g, bl) > 200 ? 0.62 : 0.85;  // assombrit un peu les couvertures très claires
        const base = `rgb(${Math.round(r * k)},${Math.round(g * k)},${Math.round(bl * k)})`;
        const lum = (0.299 * r + 0.587 * g + 0.114 * bl) * k;
        COVER_COLORS[colorKey(b)] = [base, lum > 150 ? "#1d1a16" : "#f7efe0"];
        const keys = Object.keys(COVER_COLORS); if (keys.length > 3000) delete COVER_COLORS[keys[0]];
        store.set("coverColors", COVER_COLORS);
        document.querySelectorAll(`.spinebtn[data-id="${CSS.escape(b.id)}"]`).forEach((el) => { el.outerHTML = spine(b, el.dataset.act === "openbook"); });
      } catch (e) { /* image illisible : on garde la couleur générée */ }
      colorBusy--; pumpColors();
    };
    img.onerror = () => { colorBusy--; pumpColors(); };
    img.src = coverURL(b);
  }
}
const hasFileCover = (b) => b.sideloaded && !b.missing && /epub/.test(b.format);
const coverURL = (b) => `/api/cover?t=${encodeURIComponent(TOKEN)}&id=${encodeURIComponent(b.id)}&v=${encodeURIComponent(b.size || 0)}`;
function genCover(b, cls = "") {
  const [c0, c1] = colorsOf(b);
  return `<span class="gen ${cls}" style="background:${c0};color:${c1}"><b>${esc(b.title)}</b><span>${esc(b.author)}</span></span>`;
}
function coverHTML(b) {
  return hasFileCover(b) ? `<img loading="lazy" alt="" src="${coverURL(b)}" data-fallback="${esc(b.id)}">` : genCover(b);
}
document.addEventListener("error", (e) => {
  const img = e.target;
  if (img.tagName !== "IMG") return;
  if (img.dataset.fallback !== undefined) { const b = S.byId.get(img.dataset.fallback); if (b) img.outerHTML = genCover(b); }
  else if (img.dataset.hideOnError !== undefined) img.remove();
}, true);
function spine(b, big) {
  wantCoverColor(b);
  const h = hash(b.id), k = big ? 1.22 : 1, [c0, c1] = colorsOf(b);
  const w = Math.round((34 + (h % 4) * 5 + (b.title.length > 22 ? 6 : 0)) * k), ht = Math.round((182 + (h % 5) * 11) * k);
  const fs = ((b.title.length > 20 ? 11.5 : w > 42 ? 14 : 12.5) * (big ? 1.15 : 1)).toFixed(1);
  const label = b.title + " — " + b.author + (b.pending ? " (à importer)" : "") + (b.status === 1 ? " — " + b.percent + " %" : "") + (big ? "" : " · clic : ouvrir · ⌘-clic : sélectionner");
  const cls = ["spine", S.sel.has(b.id) && !big ? "sel" : "", b.pending && !S.sel.has(b.id) ? "pending" : ""].join(" ");
  return `<button type="button" class="spinebtn" data-act="${big ? "openbook" : "pick"}" data-id="${esc(b.id)}" draggable="true" aria-label="${esc(label)}" title="${esc(label)}">
    <span class="${cls}" style="width:${w}px;height:${ht}px;color:${c1};background:linear-gradient(90deg,rgba(0,0,0,.25),rgba(255,255,255,.16) 16%,rgba(255,255,255,0) 42%,rgba(0,0,0,.1) 82%,rgba(0,0,0,.3)),${c0}">
      ${b.status === 1 ? '<span class="ribbon"></span>' : ""}
      <span class="band" style="top:12px;height:5px;border-top:1.5px solid ${c1};border-bottom:1.5px solid ${c1}"></span>
      <span class="st" style="font-size:${fs}px"><span>${esc(b.title)}</span></span>
      <span class="band" style="bottom:38px;height:0;border-top:1.5px solid ${c1}"></span>
      <span class="cote">${esc(fold(surname(b.author)).slice(0, 3).toUpperCase() || "—")}</span>
    </span></button>`;
}
const byShelf = (x, y) => fold(surname(x.author)).localeCompare(fold(surname(y.author)), "fr") ||
  (x.series || "").localeCompare(y.series || "", "fr") || (parseFloat(x.series_index) || 0) - (parseFloat(y.series_index) || 0) || x.title.localeCompare(y.title, "fr");

/* ------------------------------------------------------------------ données */
let loading = false;
async function refresh() {
  if (loading) return; loading = true;
  try {
    const st = await api("/api/state");
    S.device = st.device; S.unmounted = st.unmounted || []; S.online = !!st.online;
    S.books = st.books || []; S.collections = st.collections || [];
    S.byId = new Map(S.books.map((b) => [b.id, b]));
    for (const id of [...S.sel]) if (!S.byId.has(id)) S.sel.delete(id);
    if (S.view.startsWith("col:") && !S.collections.some((c) => "col:" + c.name === S.view)) S.view = "all";
    if (st.notice) toast(st.notice);
    render();
    const sugSig = (S.device ? 1 : 0) + "|" + S.online + "|" + S.collections.map((c) => c.name).join(",");
    if (S.device && S.online && S.sug.open && S.sug.status === "idle") loadSug();
    else if (sugSig !== S.sugSig) renderSug();
    S.sugSig = sugSig;
  } catch (e) { toast(e.message, true); } finally { loading = false; }
}
setInterval(() => { if (!document.hidden && !dlgOpen && !uploading && !S.book && !S.caseKey && !dragIds) refresh(); }, 10000);
window.addEventListener("focus", () => { if (!S.book && !dlgOpen) refresh(); });

const NAV = [
  { k: "all", label: "Tous les livres", icon: ICON.all, f: () => true },
  { k: "reading", label: "En cours", icon: ICON.open, f: (b) => b.status === 1 },
  { k: "unread", label: "Non lus", icon: ICON.unread, f: (b) => b.status === 0 },
  { k: "finished", label: "Terminés", icon: ICON.done, f: (b) => b.status === 2 },
  { k: "nocol", label: "Sans collection", icon: ICON.nocol, f: (b) => b.collections.length === 0 },
  { k: "pending", label: "À importer", icon: ICON.pending, f: (b) => b.pending }
];
const COLCOLORS = ["#b4471f", "#2f63c9", "#2e8b57", "#7b5bb5", "#c08a1e", "#0f7d8a", "#b0306a", "#6b7a2a"];
const colColor = (name) => { const i = S.collections.findIndex((c) => c.name === name); return COLCOLORS[(i < 0 ? hash(name) : i) % COLCOLORS.length]; };
const inView = (b, v) => { const n = NAV.find((x) => x.k === v); return n ? n.f(b) : b.collections.includes(v.slice(4)); };
const viewName = (v) => { const n = NAV.find((x) => x.k === v); return n ? n.label : v.slice(4); };
function matches(b, q) {
  if (!q) return true;
  const hay = fold([b.title, b.author, b.series, b.publisher, b.collections.join(" ")].join(" "));
  return q.split(/\s+/).every((w) => hay.includes(w));
}
function currentList() {
  const q = fold(S.q).trim();
  return S.books.filter((b) => inView(b, S.view) && matches(b, q));
}
const writable = () => !!(S.device && S.device.compat && S.device.compat.writable);

/* ------------------------------------------------------------------ rendu */
function render() {
  renderSide(); renderTop(); renderContent(); renderInspector(); renderSelbar();
}
function renderSide() {
  const d = S.device;
  ["#btnAdd", "#btnEject", "#btnBackups"].forEach((s) => { $(s).disabled = !d; });
  $("#onlineToggle").setAttribute("aria-pressed", S.online);
  $("#onlineHint").textContent = S.online ? "BnF et Open Library" : "Désactivées";
  if (!d) {
    $("#devcard").innerHTML = `<div><div class="d-name">Aucune Kobo</div><small>Branchez-la et touchez « Connecter ».</small></div>`;
    $("#nav").innerHTML = ""; $("#cols").innerHTML = ""; return;
  }
  const used = d.total ? Math.round((d.total - d.free) / d.total * 100) : 0;
  const c = d.compat || {}, lvl = { ok: "compatible", attention: "compatible, à surveiller", lecture: c.writable ? "écriture forcée" : "lecture seule" }[c.level] || "";
  $("#devcard").innerHTML = `<svg width="38" height="52" viewBox="0 0 40 54" aria-hidden="true"><rect x="1.5" y="1.5" width="37" height="51" rx="6" fill="none" stroke="currentColor" stroke-width="2.4" opacity=".9"/><rect x="7" y="7" width="26" height="36" rx="1.5" fill="currentColor" opacity=".16"/><path d="M11 14h18M11 19h18M11 24h13" stroke="currentColor" stroke-width="2" stroke-linecap="round" opacity=".55"/></svg>
    <div style="min-width:0;flex:1"><div class="d-name">${esc(d.model && d.model !== "Kobo" ? d.model : d.name)}</div>
    <small>${d.firmware ? "Logiciel " + esc(d.firmware) : ""}</small><span class="pill ${esc(c.level)}">${esc(lvl)}</span>
    <div class="meter" title="${used} % utilisé"><i style="width:${used}%"></i></div><small>${fmtSize(d.free)} libres sur ${fmtSize(d.total)}</small></div>`;
  $("#nav").innerHTML = NAV.filter((n) => n.k !== "pending" || S.books.some((b) => b.pending)).map((n) =>
    `<li><button type="button" data-act="view" data-v="${n.k}" aria-pressed="${S.view === n.k}"><span class="ico">${svg(n.icon, 16)}</span><span class="lbl">${esc(n.label)}</span><span class="n">${S.books.filter(n.f).length}</span></button></li>`).join("");
  $("#cols").innerHTML = S.collections.length ? S.collections.map((c) =>
    `<li data-col="${esc(c.name)}"><button type="button" data-act="view" data-v="col:${esc(c.name)}" aria-pressed="${S.view === "col:" + c.name}"><span class="dot" style="background:${colColor(c.name)}"></span><span class="lbl">${esc(c.name)}</span><span class="n c">${c.count}</span></button>
      ${writable() ? `<span class="acts"><button type="button" data-act="renameCol" data-col="${esc(c.name)}" aria-label="Renommer ${esc(c.name)}">${svg(ICON.pencil, 13)}</button><button type="button" data-act="deleteCol" data-col="${esc(c.name)}" aria-label="Supprimer la collection ${esc(c.name)}">${svg(ICON.x, 13)}</button></span>` : ""}</li>`).join("")
    : `<li class="hint">Aucune collection. Créez-en une avec +.</li>`;
  $("#newCol").hidden = !writable();
}
function renderTop() { $("#title").textContent = S.device ? viewName(S.view) === "Tous les livres" ? "Bibliothèque" : viewName(S.view) : "Kobo Manager"; }
function fmtSize(n) { if (!n) return "0 o"; const u = ["o", "Ko", "Mo", "Go", "To"]; let i = 0; while (n >= 1024 && i < 4) { n /= 1024; i++; } return n.toFixed(i > 1 ? 1 : 0).replace(".", ",") + " " + u[i]; }

function renderContent() {
  const c = $("#content");
  if (!S.device) {
    const um = S.unmounted && S.unmounted[0];
    c.innerHTML = `<div class="empty">${svg(ICON.book, 54, 1.3)}${um
      ? `<h2>Kobo branchée mais pas ouverte par macOS</h2><p>Le Mac voit la liseuse mais ne l’a pas montée. Cliquez pour l’ouvrir.</p><button type="button" class="btn primary" data-act="mount" data-id="${esc(um.id)}">Ouvrir la Kobo</button>`
      : `<h2>Branchez votre Kobo</h2><p>Reliez-la au Mac avec le câble USB, puis touchez <b>Connecter</b> sur la liseuse. Elle apparaîtra ici automatiquement.</p>
         <p class="muted">Rien ne se passe ? Sur un Mac récent, acceptez « Autoriser l’accessoire à se connecter ». Essayez aussi un autre câble : certains ne servent qu’à la charge.</p>`}</div>`;
    S.visible = []; return;
  }
  let h = banners();
  const list = currentList();
  const reading = S.books.filter((b) => b.status === 1);
  if (S.view === "all" && !S.q && reading.length) {
    const t = THEMES[effTheme()];
    h += `<div class="panel"><span class="deco">${svg(t.hero, 150, 1.1)}</span><h2>Continuer la lecture</h2><div class="reading">` +
      reading.map((b) => `<button type="button" class="rcard" data-act="pick" data-id="${esc(b.id)}"><span class="mini" style="position:relative">${coverHTML(b)}</span>
        <span style="flex:1;min-width:0;display:flex;flex-direction:column;gap:3px"><span class="t">${esc(b.title)}</span><span class="muted">${esc(b.author)}</span>
        <span style="display:flex;align-items:center;gap:8px;margin-top:4px"><span class="bar"><i style="width:${b.percent}%"></i></span><span class="muted">${b.percent} %</span></span></span></button>`).join("") + `</div></div>`;
  }
  const grpBtn = (k, l) => `<button type="button" data-act="group" data-k="${k}" aria-pressed="${S.group === k}">${l}</button>`;
  const layBtn = (k, l, i) => `<button type="button" data-act="layout" data-k="${k}" aria-pressed="${S.layout === k}">${svg(i)}${l}</button>`;
  h += `<section class="sect"><div class="head"><h2>${esc(S.view === "all" ? "Tous les livres" : viewName(S.view))}</h2><span class="muted grow">${plural(list.length, "livre")} · clic : ouvrir un livre · ⌘-clic : en sélectionner plusieurs</span>
    ${S.layout === "shelves" ? `<span class="muted">Ranger par</span><div class="seg" role="group" aria-label="Ranger par">${grpBtn("collections", "Collections")}${grpBtn("authors", "Auteurs A–Z")}</div>` :
      `<label class="muted">Trier <select id="sort">${[["added", "Ajout récent"], ["title", "Titre"], ["author", "Auteur"], ["series", "Série"], ["read", "Lecture récente"], ["progress", "Progression"]].map(([v, l]) => `<option value="${v}" ${S.sort === v ? "selected" : ""}>${l}</option>`).join("")}</select></label>`}
    <div class="seg" role="group" aria-label="Affichage">${layBtn("shelves", "Étagères", ICON.shelves)}${layBtn("covers", "Couvertures", ICON.covers)}${layBtn("list", "Liste", ICON.list)}</div></div>`;
  if (!list.length) {
    h += `<div class="empty" style="padding:50px 20px"><p>${S.q ? "Aucun livre ne correspond à la recherche." : S.view.startsWith("col:") ? "Collection vide. Glissez des livres sur son nom, ou déposez ici des fichiers pour les envoyer directement dans cette collection." : "Aucun livre ici. Déposez des fichiers EPUB ou PDF dans la fenêtre pour les envoyer sur la Kobo."}</p></div>`;
    S.visible = [];
  } else if (S.layout === "shelves") h += shelvesHTML(list);
  else if (S.layout === "covers") h += coversHTML(list);
  else h += listHTML(list);
  c.innerHTML = h + "</section>";
  const so = $("#sort"); if (so) so.onchange = (e) => { S.sort = e.target.value; store.set("sort", S.sort); renderContent(); };
}
function banners() {
  const c = S.device.compat || {}; let h = "";
  if (c.level === "lecture" && !c.writable) {
    h += `<div class="banner ro"><b>Lecture seule : collections, métadonnées et suppressions sont bloquées pour l’instant</b><ul>${(c.messages || []).map((m) => `<li>${esc(m)}</li>`).join("")}</ul>${c.can_override ? `<button type="button" class="btn small" data-act="override">Autoriser les modifications quand même…</button>` : ""}</div>`;
  } else if (c.level === "lecture") {
    h += `<div class="banner ro"><b>Modifications autorisées malgré une version inconnue.</b> Une sauvegarde complète a été faite. En cas de souci, restaurez-la depuis « Sauvegardes ».</div>`;
  } else if (c.level === "attention" && !S.hideWarn) {
    h += `<div class="banner warn"><b>À savoir pour cette Kobo</b><ul>${(c.messages || []).map((m) => `<li>${esc(m)}</li>`).join("")}</ul><button type="button" class="btn small" data-act="hideWarn">J’ai compris</button></div>`;
  }
  const n = S.books.filter((b) => b.pending).length;
  if (n) h += `<div class="banner">${plural(n, "livre")} copié${n > 1 ? "s" : ""} sur la Kobo, pas encore importé${n > 1 ? "s" : ""} : ${n > 1 ? "ils apparaîtront" : "il apparaîtra"} sur la liseuse après l’éjection. Vous pouvez déjà ${n > 1 ? "les" : "le"} ranger et modifier ${n > 1 ? "leurs" : "ses"} informations.</div>`;
  return h;
}
function shelvesHTML(list) {
  let shelves = [];
  if (S.group === "authors") {
    const sorted = list.slice().sort(byShelf);
    shelves = [{ key: "list", name: S.view === "all" ? "De A à Z, par auteur" : viewName(S.view), color: "var(--accent)", books: sorted, dividers: true, full: true }];
  } else if (S.view === "all") {
    shelves = S.collections.map((c) => ({ key: "col:" + c.name, name: c.name, color: colColor(c.name), books: list.filter((b) => b.collections.includes(c.name)).sort(byShelf), slot: writable(), col: c.name }))
      .filter((x) => x.books.length || !S.q);
    const loose = list.filter((b) => !b.collections.length).sort(byShelf);
    if (loose.length) shelves.push({ key: "loose", name: "Non classés", color: "var(--ink3)", books: loose });
  } else {
    const isCol = S.view.startsWith("col:");
    shelves = [{ key: isCol ? S.view : "list", name: viewName(S.view), color: isCol ? colColor(S.view.slice(4)) : "var(--accent)", books: list.slice().sort(byShelf), full: true, slot: isCol && writable(), col: isCol ? S.view.slice(4) : null }];
  }
  const seen = new Set(); S.visible = [];
  shelves.forEach((sh) => sh.books.forEach((b) => { if (!seen.has(b.id)) { seen.add(b.id); S.visible.push(b.id); } }));
  return `<div class="case">` + shelves.map((sh) => {
    let items = "", last = "";
    sh.books.forEach((b) => {
      if (sh.dividers) { const L = fold(surname(b.author)).charAt(0).toUpperCase() || "#"; if (L !== last) { items += `<div class="slot" aria-hidden="true"><span class="divider">${esc(L)}</span></div>`; last = L; } }
      items += spine(b, false);
    });
    if (sh.slot) items += `<div class="slot" title="Glissez un livre ici pour l’ajouter à « ${esc(sh.name)} »" aria-hidden="true"><span class="addslot">${svg(ICON.plus, 16)}</span></div>`;
    return `<div class="${sh.full ? "full" : ""}"><div class="rail"><button type="button" class="plaque" data-act="openCase" data-key="${esc(sh.key)}" data-name="${esc(sh.name)}" ${sh.col ? `data-col="${esc(sh.col)}"` : ""} title="Ouvrir la bibliothèque « ${esc(sh.name)} »">
      <span class="dot" style="background:${sh.color}"></span>${esc(sh.name)}<small>${plural(sh.books.length, "livre")}</small>${svg(ICON.ext, 13, 2.2)}</button></div>
      <div class="shelf" ${sh.col ? `data-col="${esc(sh.col)}"` : ""}>${items}</div></div>`;
  }).join("") + `</div>`;
}
const SORTS = {
  title: (a, b) => a.title.localeCompare(b.title, "fr"), author: byShelf, series: (a, b) => (!a.series - !b.series) || byShelf(a, b),
  read: (a, b) => (b.last_read || "").localeCompare(a.last_read || ""), progress: (a, b) => b.percent - a.percent, added: (a, b) => (b.added || "").localeCompare(a.added || "")
};
function coversHTML(list) {
  const sorted = list.slice().sort(SORTS[S.sort] || SORTS.added); S.visible = sorted.map((b) => b.id);
  return `<div class="grid">` + sorted.map((b) => `<button type="button" class="card ${S.sel.has(b.id) ? "sel" : ""}" data-act="pick" data-id="${esc(b.id)}" draggable="true" aria-pressed="${S.sel.has(b.id)}">
      <span class="cov">${coverHTML(b)}${b.pending ? '<span class="badge">À importer</span>' : b.format === "Kobo" ? '<span class="badge">Kobo</span>' : b.status === 2 ? '<span class="badge">Lu</span>' : ""}</span>
      <span class="t">${esc(b.title)}</span><span class="a">${esc(b.author)}${b.series ? " · " + esc(b.series) + (b.series_index ? " " + esc(String(b.series_index).replace(/\.0+$/, "")) : "") : ""}</span>
      ${b.status === 1 ? `<span class="bar" style="height:4px;flex:none"><i style="width:${b.percent}%"></i></span>` : ""}
      ${b.collections.length && !S.view.startsWith("col:") ? `<span class="chips">${b.collections.map((n) => `<span class="chip">${esc(n)}</span>`).join("")}</span>` : ""}</button>`).join("") +
    `<div class="drop-tile">${svg("M12 15V3M7 8l5-5 5 5M4 15v4a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-4", 26, 1.8)}Déposez vos EPUB ou PDF ici</div></div>`;
}
function listHTML(list) {
  const sorted = list.slice().sort(SORTS[S.sort] || SORTS.added); S.visible = sorted.map((b) => b.id);
  return `<table class="list"><thead><tr><th></th><th>Titre</th><th>Auteur</th><th>Série</th><th>Collections</th><th class="num">Progression</th><th class="num">Taille</th><th>Format</th></tr></thead><tbody>` +
    sorted.map((b) => `<tr class="${S.sel.has(b.id) ? "sel" : ""}" data-act="pick" data-id="${esc(b.id)}" draggable="true"><td><div class="minicov">${coverHTML(b)}</div></td>
      <td><b style="font-weight:600">${esc(b.title)}</b>${b.pending ? ' <span class="chip">à importer</span>' : ""}</td><td>${esc(b.author)}</td>
      <td>${esc(b.series)}${b.series && b.series_index ? " " + esc(String(b.series_index).replace(/\.0+$/, "")) : ""}</td><td>${esc(b.collections.join(", "))}</td>
      <td class="num">${b.status === 2 ? "Lu" : b.percent ? b.percent + " %" : ""}</td><td class="num">${fmtSize(b.size)}</td><td>${esc(b.format)}</td></tr>`).join("") + `</tbody></table>`;
}
function renderInspector() {
  const el = $("#insp");
  const b = S.sel.size === 1 ? S.byId.get([...S.sel][0]) : null;
  if (!b || !S.device) { el.hidden = true; el.innerHTML = ""; return; }
  el.hidden = false;
  const lang = { fr: "Français", en: "Anglais", es: "Espagnol", de: "Allemand", it: "Italien" }[b.lang] || b.lang;
  const row = (l, v, none) => `<dt>${l}</dt><dd class="${v ? "" : "none"}">${esc(v || none)}</dd>`;
  el.innerHTML = `<button type="button" class="btn small close" data-act="clearSel" aria-label="Fermer">${svg(ICON.x, 14, 2.4)}</button>
    <span class="bigcov">${coverHTML(b)}</span>
    <div><h2>${esc(b.title)}</h2><div style="color:var(--ink2);margin-top:4px">${esc(b.author)}</div>
      <div class="muted" style="margin-top:6px">${esc([b.format === "Kobo" ? "Acheté sur la boutique Kobo" : b.format, b.pending ? "pas encore importé" : null, b.size ? fmtSize(b.size) : null].filter(Boolean).join(" · "))}</div></div>
    <dl>${row("Série", b.series ? b.series + (b.series_index ? ", tome " + String(b.series_index).replace(/\.0+$/, "") : "") : "", "Aucune")}${row("Éditeur", b.publisher, "Non renseigné")}${row("Publication", b.year, "Non renseignée")}${row("Langue", lang, "Non renseignée")}${row("ISBN", b.isbn, "Non renseigné")}</dl>
    <div><div class="lbl-up">Résumé</div><p class="desc" style="${b.desc ? "" : "color:var(--ink3);font-style:italic"}">${esc(b.desc || "Aucun résumé. Ouvrez le livre pour en ajouter un, ou complétez-le depuis Internet.")}</p></div>
    <div><div style="display:flex;justify-content:space-between;font-size:12.5px;color:var(--ink2)"><span>Progression</span><span>${b.status === 2 ? "Terminé" : b.percent + " %"}</span></div><span class="bar" style="height:6px;display:block;margin-top:6px"><i style="width:${b.status === 2 ? 100 : b.percent}%"></i></span></div>
    <fieldset><legend>Collections</legend>${S.collections.map((c) => `<label class="ck"><input type="checkbox" data-act="toggleCol" data-col="${esc(c.name)}" data-id="${esc(b.id)}" ${b.collections.includes(c.name) ? "checked" : ""} ${writable() ? "" : "disabled"}><span class="dot" style="background:${colColor(c.name)}"></span>${esc(c.name)}</label>`).join("") || '<span class="muted">Aucune collection.</span>'}</fieldset>
    <button type="button" class="btn primary" data-act="openbook" data-id="${esc(b.id)}">${svg(ICON.open)}Ouvrir le livre et modifier</button>
    ${b.sideloaded && writable() ? `<button type="button" class="btn danger" data-act="delete">Supprimer de la Kobo</button>` : ""}`;
}
function renderSelbar() {
  const n = S.sel.size, bar = $("#selbar");
  bar.hidden = n < 2;
  $("#selCount").textContent = plural(n, "livre") + " sélectionné" + (n > 1 ? "s" : "");
  $("#btnCols").hidden = !writable(); $("#btnDelete").hidden = !writable();
  const rf = $("#btnRemoveFrom");
  rf.hidden = !(S.view.startsWith("col:") && writable());
  if (!rf.hidden) rf.textContent = "Retirer de « " + S.view.slice(4) + " »";
}

/* ------------------------------------------------------------------ sélection et actions */
function pick(id, e) {
  // Clic simple : ouvre le livre. ⌘-clic / ⇧-clic : sélection (rangement ou suppression en lot).
  if (!e.metaKey && !e.ctrlKey && !e.shiftKey) return openBook(id);
  const toggle = e.metaKey || e.ctrlKey;
  if (e.shiftKey && S.anchor && S.visible.includes(S.anchor) && S.visible.includes(id)) {
    const a = S.visible.indexOf(S.anchor), b = S.visible.indexOf(id);
    if (!toggle) S.sel.clear();
    S.visible.slice(Math.min(a, b), Math.max(a, b) + 1).forEach((i) => S.sel.add(i));
  } else if (toggle) { S.sel.has(id) ? S.sel.delete(id) : S.sel.add(id); S.anchor = id; }
  else { const only = S.sel.size === 1 && S.sel.has(id); S.sel.clear(); if (!only) S.sel.add(id); S.anchor = id; }
  renderContent(); renderInspector(); renderSelbar();
  if (S.sug.basis === "book") loadSug();
}
document.addEventListener("click", async (e) => {
  const el = e.target.closest("[data-act]");
  if (!el || el.tagName === "INPUT") return;
  const a = el.dataset.act;
  if (a === "pick") return pick(el.dataset.id, e);
  if (a === "openbook") return openBook(el.dataset.id);
  if (a === "view") { S.view = el.dataset.v; store.set("view", S.view); S.sel.clear(); render(); return; }
  if (a === "theme") { S.theme = el.dataset.k; store.set("theme", S.theme); applyTheme(); renderContent(); return; }
  if (a === "layout") { S.layout = el.dataset.k; store.set("layout", S.layout); renderContent(); return; }
  if (a === "group") { S.group = el.dataset.k; store.set("group", S.group); renderContent(); return; }
  if (a === "clearSel") { S.sel.clear(); render(); return; }
  if (a === "openCase") return openCase(el.dataset.key, el.dataset.name);
  if (a === "closeCase") return closeCase();
  if (a === "renameCol") return renameCol(el.dataset.col);
  if (a === "deleteCol") return deleteCol(el.dataset.col);
  if (a === "delete") return deleteSelected();
  if (a === "override") return override();
  if (a === "hideWarn") { S.hideWarn = true; renderContent(); return; }
  if (a === "mount") { el.disabled = true; el.textContent = "Ouverture…"; await run(() => api("/api/mount", { id: el.dataset.id })); refresh(); return; }
});
document.addEventListener("change", async (e) => {
  const el = e.target;
  if (el.dataset.act === "toggleCol") {
    await run(() => api("/api/collections", { action: el.checked ? "add" : "remove", name: el.dataset.col, ids: [el.dataset.id] }));
    refresh();
  }
});
$("#q").addEventListener("input", (e) => { S.q = e.target.value; renderContent(); });
$("#fxToggle").onclick = () => { S.fx = !S.fx; store.set("fx", S.fx); applyTheme(); };
$("#kepubToggle").onclick = () => { S.kepub = !S.kepub; store.set("kepub", S.kepub); applyTheme(); };
$("#btnClearSel").onclick = () => { S.sel.clear(); render(); };
$("#btnDelete").onclick = () => deleteSelected();
$("#btnCols").onclick = (e) => { if (pop) closePop(); else openColsPopover(e.currentTarget); };
$("#btnRemoveFrom").onclick = async () => {
  const name = S.view.slice(4), ids = [...S.sel];
  await run(() => api("/api/collections", { action: "remove", name, ids }), plural(ids.length, "livre") + " retiré(s) de « " + name + " »");
  S.sel.clear(); refresh();
};
$("#newCol").onclick = async () => {
  const name = await ask({ title: "Nouvelle collection", input: "", placeholder: "Nom de la collection", ok: "Créer" });
  if (name && name.trim() && await run(() => api("/api/collections", { action: "create", name: name.trim() }), "Collection « " + name.trim() + " » créée")) refresh();
};
async function renameCol(name) {
  const nn = await ask({ title: "Renommer la collection", input: name, ok: "Renommer" });
  if (nn && nn.trim() && nn.trim() !== name && await run(() => api("/api/collections", { action: "rename", name, new_name: nn.trim() }), "Collection renommée")) {
    if (S.view === "col:" + name) { S.view = "col:" + nn.trim(); store.set("view", S.view); }
    refresh();
  }
}
async function deleteCol(name) {
  if (await ask({ title: "Supprimer « " + name + " » ?", message: "Seule la collection est supprimée. Les livres restent sur la Kobo.", ok: "Supprimer", danger: true })
    && await run(() => api("/api/collections", { action: "delete", name }), "Collection supprimée")) refresh();
}
async function deleteSelected() {
  if (!writable()) return toast("Kobo en lecture seule : suppression impossible.", true);
  const ids = [...S.sel].filter((id) => S.byId.get(id) && S.byId.get(id).sideloaded);
  const skipped = S.sel.size - ids.length;
  if (!ids.length) return toast("Les livres achetés sur la boutique Kobo se suppriment depuis la liseuse.", true);
  const titles = ids.slice(0, 4).map((id) => "• " + S.byId.get(id).title).join("\n") + (ids.length > 4 ? `\n… et ${ids.length - 4} autre(s)` : "");
  const ok = await ask({ title: `Supprimer ${plural(ids.length, "livre")} de la Kobo ?`, ok: "Supprimer", danger: true,
    message: titles + "\n\nLes fichiers et la progression de lecture seront effacés de la liseuse. C’est définitif : la base de la Kobo est sauvegardée automatiquement, mais pas les fichiers." + (skipped ? `\n\n${skipped} achat(s) Kobo ignoré(s).` : "") });
  if (!ok) return;
  const r = await run(() => api("/api/books/delete", { ids }));
  if (r) toast(plural(r.deleted, "livre") + " supprimé" + (r.deleted > 1 ? "s" : ""));
  S.sel.clear(); refresh();
}
async function override() {
  const ok = await ask({ title: "Autoriser les modifications ?", ok: "Autoriser", danger: true,
    message: "Votre Kobo utilise un format plus récent que ceux connus. Les modifications peuvent fonctionner, ou abîmer la base de la liseuse (vous perdriez alors progression, annotations et collections, jusqu’à restauration).\n\nUne sauvegarde complète sera faite d’abord. Ce choix ne vaut que jusqu’au débranchement." });
  if (ok && await run(() => api("/api/override", {}), "Modifications autorisées. Sauvegarde complète faite.")) refresh();
}

/* popover des collections (sélection multiple) */
let pop = null;
function closePop() { if (pop) { pop.remove(); pop = null; } }
function openColsPopover(anchor) {
  closePop();
  const ids = [...S.sel]; if (!ids.length) return;
  pop = document.createElement("div"); pop.className = "pop"; pop.setAttribute("role", "dialog"); pop.setAttribute("aria-label", "Collections");
  pop.innerHTML = `<h3>Collections de ${plural(ids.length, "livre")}</h3><div class="pl">${S.collections.map((c) => {
    const n = ids.filter((id) => (S.byId.get(id) || { collections: [] }).collections.includes(c.name)).length;
    return `<label><input type="checkbox" data-n="${esc(c.name)}" ${n === ids.length ? "checked" : ""} data-ind="${n > 0 && n < ids.length ? 1 : 0}"> ${esc(c.name)}</label>`;
  }).join("") || '<div class="muted" style="padding:6px 8px">Aucune collection.</div>'}</div><form><input placeholder="Nouvelle collection…" maxlength="80" aria-label="Nouvelle collection"><button class="btn small" type="submit">Créer</button></form>`;
  document.body.appendChild(pop);
  pop.querySelectorAll("input[data-ind='1']").forEach((i) => { i.indeterminate = true; });
  const r = anchor.getBoundingClientRect();
  pop.style.left = Math.max(8, Math.min(window.innerWidth - 290, r.left)) + "px";
  pop.style.bottom = (window.innerHeight - r.top + 8) + "px";
  pop.addEventListener("change", async (e) => {
    const cb = e.target; if (!cb.dataset.n) return; cb.indeterminate = false;
    await run(() => api("/api/collections", { action: cb.checked ? "add" : "remove", name: cb.dataset.n, ids })); refresh();
  });
  pop.querySelector("form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const name = pop.querySelector("form input").value.trim(); if (!name) return;
    if (!S.collections.some((c) => c.name === name) && await run(() => api("/api/collections", { action: "create", name })) === undefined) return;
    await run(() => api("/api/collections", { action: "add", name, ids }), "Ajouté à « " + name + " »"); await refresh(); openColsPopover(anchor);
  });
  setTimeout(() => document.addEventListener("mousedown", outside), 0);
  function outside(ev) { if (pop && !pop.contains(ev.target) && ev.target !== anchor) { closePop(); document.removeEventListener("mousedown", outside); } }
}

/* glisser des livres vers une collection (barre latérale ou plaque) */
let dragIds = null;
document.addEventListener("dragstart", (e) => {
  const el = e.target.closest && e.target.closest("[data-id][draggable]"); if (!el || !writable()) return;
  if (!S.sel.has(el.dataset.id)) { S.sel = new Set([el.dataset.id]); renderInspector(); renderSelbar(); }
  dragIds = [...S.sel];
  e.dataTransfer.setData("application/x-kobo-ids", JSON.stringify(dragIds)); e.dataTransfer.effectAllowed = "copy";
});
document.addEventListener("dragend", () => { dragIds = null; document.querySelectorAll(".drop").forEach((x) => x.classList.remove("drop")); });
function colTarget(e) { return e.target.closest && (e.target.closest("#cols li[data-col]") || e.target.closest(".plaque[data-col]") || e.target.closest(".shelf[data-col]")); }
document.addEventListener("dragover", (e) => {
  if (dragIds) {
    const t = colTarget(e);
    document.querySelectorAll(".drop").forEach((x) => { if (x !== t) x.classList.remove("drop"); });
    if (t) { e.preventDefault(); e.dataTransfer.dropEffect = "copy"; t.classList.add("drop"); }
  } else if (isFileDrag(e)) e.preventDefault();
});
document.addEventListener("drop", async (e) => {
  if (dragIds) {
    const t = colTarget(e); if (!t) return;
    e.preventDefault(); t.classList.remove("drop");
    const ids = dragIds, name = t.dataset.col; dragIds = null;
    await run(() => api("/api/collections", { action: "add", name, ids }), plural(ids.length, "livre") + " ajouté" + (ids.length > 1 ? "s" : "") + " à « " + name + " »");
    refresh(); return;
  }
  if (!isFileDrag(e)) return;
  e.preventDefault(); dragDepth = 0; $("#dropzone").hidden = true;
  if (S.device) enqueue([...e.dataTransfer.files]);
});

/* ------------------------------------------------------------------ grande bibliothèque */
function caseBooks(key) {
  if (key === "loose") return S.books.filter((b) => !b.collections.length).sort(byShelf);
  if (key.startsWith("col:")) return S.books.filter((b) => b.collections.includes(key.slice(4))).sort(byShelf);
  return currentList().sort(byShelf);
}
function openCase(key, name) {
  S.caseKey = key; S.caseName = name;
  const books = caseBooks(key), ov = $("#caseOv");
  ov.innerHTML = `<div class="bigcase" role="dialog" aria-modal="true" aria-label="${esc(name)}">
    <div class="crown"><div class="bigplaque"><b>${esc(name)}</b><small>${plural(books.length, "livre")} · rangés par auteur · cliquez sur un livre pour l’ouvrir</small></div>
      <button type="button" class="roundx" data-act="closeCase" aria-label="Fermer la bibliothèque">${svg(ICON.x, 16, 2.4)}</button></div>
    <div class="bigshelf">${books.map((b) => spine(b, true)).join("")}<div class="slot" aria-hidden="true"><span class="bookend"></span></div></div><div class="plinth" aria-hidden="true"></div></div>`;
  ov.hidden = false; ov.querySelector(".roundx").focus();
}
function closeCase() { S.caseKey = null; $("#caseOv").hidden = true; $("#caseOv").innerHTML = ""; refresh(); }

/* ------------------------------------------------------------------ livre ouvert */
function draftOf(b) {
  return { title: b.title, authors: b.author, series: b.series || "", series_index: String(b.series_index || "").replace(/\.0+$/, ""), description: b.desc || "", publisher: b.publisher || "", year: b.year || "", language: b.lang || "", isbn: b.isbn || "" };
}
function openBook(id) {
  const b = S.byId.get(id); if (!b) return;
  const d = draftOf(b);
  S.book = { id, orig: d, draft: { ...d }, hl: {}, net: { open: false, loading: false, cands: [], error: "" }, coverFile: null, coverOnline: null, coverPreview: "", saved: false, saving: false };
  const ro = !b.pending && !writable();
  const [c0, c1] = colorsOf(b);
  const ov = $("#bookOv");
  const caseName = S.caseKey ? S.caseName : (b.collections[0] || "Bibliothèque");
  const field = (k, label, cls = "", extra = "") => `<label>${label}<input class="${cls}" data-f="${k}" value="${esc(d[k])}" ${ro ? "disabled" : ""} ${extra}></label>`;
  ov.innerHTML = `<form class="book" id="bookForm" role="dialog" aria-modal="true" aria-label="${esc(b.title)}">
    <div class="board l" style="background:${c0}"><div class="page">
      <span class="cap">${esc(S.caseKey ? "Collection · " + caseName : caseName)}</span>
      ${field("title", "Titre", "ttl")}${field("authors", "Auteur(s)", "aut", 'placeholder="Prénom Nom & Prénom Nom"')}
      <div style="display:flex;gap:16px">${field("series", "Série", "ser", 'placeholder="Aucune"')}<label style="width:76px">Tome<input class="ser" data-f="series_index" value="${esc(d.series_index)}" inputmode="decimal" placeholder="—" ${ro ? "disabled" : ""}></label></div>
      <label style="flex:1">Résumé<textarea data-f="description" placeholder="Écrivez ici la quatrième de couverture…" ${ro ? "disabled" : ""}>${esc(d.description)}</textarea></label>
      <span class="folio" aria-hidden="true">— 1 —</span></div></div>
    <div class="board r" style="background:${c0}"><div class="page" id="bkRight"></div></div>
    <div class="flipcover" aria-hidden="true"><span class="face front">${hasFileCover(b) ? `<img alt="" src="${coverURL(b)}" data-fallback="${esc(b.id)}">` : genCover(b)}</span>
      <span class="face back" style="background:radial-gradient(circle at 30% 30%,rgba(255,255,255,.18) 0 18%,transparent 19%) 0 0/46px 46px,${c0};box-shadow:inset 0 0 0 12px ${c0};filter:saturate(.6) brightness(1.25)"></span></div>
  </form>`;
  ov.hidden = false;
  renderBookRight();
  const form = $("#bookForm");
  form.addEventListener("input", (e) => { const k = e.target.dataset.f; if (k) { S.book.draft[k] = e.target.value; S.book.saved = false; e.target.classList.remove("hl"); updateSavedLine(); } });
  form.addEventListener("submit", (e) => { e.preventDefault(); saveBook(); });
  setTimeout(() => { const f = form.querySelector("input:not([disabled])"); if (f) f.focus({ preventScroll: true }); }, reduceMotion() ? 0 : 1100);
}
function renderBookRight() {
  const B = S.book, b = S.byId.get(B.id); if (!b) return;
  const ro = !b.pending && !writable();
  const [c0] = colorsOf(b);
  const r = $("#bkRight");
  let h = `<div style="display:flex;align-items:center;justify-content:space-between;gap:10px"><span class="cap">${B.net.open ? "Trouvé en ligne" : "Fiche du livre"}</span>
    ${ro ? "" : `<button type="button" class="netbtn" id="bkNet">${svg(ICON.globe, 14)}${B.net.open ? "Retour à la fiche" : "Compléter depuis Internet"}</button>`}</div>`;
  if (B.net.open) {
    if (B.net.loading) h += `<div role="status" style="display:flex;align-items:center;gap:10px;padding:18px 4px;font-size:13px;color:#5e5040"><span class="spinner" aria-hidden="true"></span>Recherche dans la BnF et Open Library…</div>`;
    else if (B.net.error) h += `<p class="note" role="alert">${esc(B.net.error)}</p>`;
    else if (!B.net.cands.length) h += `<p class="note">Aucune édition trouvée. Vérifiez le titre et l’auteur, ou ajoutez l’ISBN puis réessayez.</p>`;
    h += B.net.cands.map((c, i) => `<div class="cand"><span class="th">${c.cover ? `<img alt="" src="/api/online/cover?i=${c.cover}&s=S&t=${encodeURIComponent(TOKEN)}" data-hide-on-error>` : ""}</span>
      <div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:2px"><span class="src">${esc(c.source)}</span><b>${esc(c.title)}</b>
      <span>${esc([c.authors.join(", "), c.publisher, c.year].filter(Boolean).join(" · "))}</span>${c.isbn ? `<span>ISBN ${esc(c.isbn)}</span>` : ""}
      <span style="color:#5e5040">${esc([c.description ? "Résumé disponible" : "Pas de résumé", c.cover ? "couverture disponible" : null].filter(Boolean).join(" · "))}</span>
      ${c.link ? `<a href="${esc(c.link)}" target="_blank" rel="noopener" style="color:#7a4a1a;font-size:12px">Voir la notice</a>` : ""}</div>
      <button type="button" class="use" data-cand="${i}">Utiliser</button></div>`).join("");
    h += `<p class="note">Seuls le titre, l’auteur et l’ISBN sont envoyés. Les champs remplis apparaissent surlignés : vérifiez-les avant d’enregistrer.</p>`;
  } else {
    const f = (k, l, ph) => `<label>${l}<input data-f="${k}" class="${B.hl[k] ? "hl" : ""}" value="${esc(B.draft[k])}" placeholder="${esc(ph)}" ${ro ? "disabled" : ""}></label>`;
    const cov = B.coverPreview ? `<img alt="" src="${B.coverPreview}">` : coverHTML(b);
    h += `<div class="row2">${f("publisher", "Éditeur", "Non renseigné")}${f("year", "Publication", "Année")}${f("language", "Langue", "fr")}${f("isbn", "ISBN", "978…")}</div>
      <div class="coverrow"><span class="th">${cov}</span><div style="display:flex;flex-direction:column;gap:6px;align-items:flex-start">
        <span class="cap" style="letter-spacing:.08em">Couverture</span>
        ${b.format === "Kobo" || !/epub/.test(b.format) ? `<span class="note">${b.format === "Kobo" ? "Couverture d’un achat Kobo : non modifiable." : "Couverture modifiable seulement pour les EPUB."}</span>`
          : `<button type="button" class="netbtn" id="bkCoverBtn" ${ro ? "disabled" : ""}>Changer l’image…</button>${B.coverFile || B.coverOnline ? '<span class="note">Nouvelle couverture : elle sera enregistrée avec la fiche.</span>' : ""}`}
        <input type="file" id="bkCoverFile" accept="image/jpeg,image/png,image/gif" hidden></div></div>
      <div><div style="display:flex;justify-content:space-between" class="cap"><span style="letter-spacing:.08em">Progression</span><span style="letter-spacing:0;text-transform:none;font-size:13px;color:#2a2218">${b.status === 2 ? "Terminé" : b.status === 1 ? b.percent + " %" : "Pas commencé"}</span></div>
        <div style="height:6px;border-radius:3px;background:#e6dcc6;overflow:hidden;margin-top:6px"><div style="height:100%;width:${b.status === 2 ? 100 : b.percent}%;background:${c0}"></div></div></div>
      <div role="group" aria-label="Collections" style="display:flex;flex-direction:column;gap:8px"><span class="cap" style="letter-spacing:.08em">Collections</span>
        <div style="display:flex;flex-wrap:wrap;gap:8px">${S.collections.map((c) => `<button type="button" class="chipbtn" data-bkcol="${esc(c.name)}" aria-pressed="${b.collections.includes(c.name)}" ${writable() ? "" : "disabled"}><span class="dot" style="background:${colColor(c.name)}"></span>${esc(c.name)}</button>`).join("") || '<span class="note">Aucune collection.</span>'}</div></div>
      <span class="note">${esc(b.format === "Kobo" ? "Achat Kobo : seules les informations affichées par la liseuse changent, le fichier protégé reste intact." : ro ? "Kobo en lecture seule : consultation uniquement." : b.pending ? "Livre pas encore importé : les changements vont dans le fichier." : "Les changements vont dans le fichier du livre et dans la base de la Kobo (sauvegarde faite avant).")}</span>`;
  }
  h += `<div style="margin-top:auto;display:flex;flex-direction:column;gap:10px"><span id="bkSaved" role="status" style="display:flex;align-items:center;gap:8px;font-size:13px;color:#2e6b45;font-weight:600"></span>
    <div style="display:flex;gap:10px"><button type="button" class="pbtn" id="bkClose">Refermer le livre</button>
    ${ro ? "" : `<button type="submit" class="pbtn" style="border:0;background:${c0};color:#fff;font-weight:600" ${B.saving ? "disabled" : ""}>${B.saving ? "Enregistrement…" : "Enregistrer"}</button>`}</div></div>
    <span class="folio" aria-hidden="true">— 2 —</span>`;
  r.innerHTML = h;
  updateSavedLine();
  const net = $("#bkNet"); if (net) net.onclick = toggleNet;
  $("#bkClose").onclick = closeBook;
  r.querySelectorAll("[data-cand]").forEach((btn) => { btn.onclick = () => useCandidate(B.net.cands[+btn.dataset.cand]); });
  r.querySelectorAll("[data-bkcol]").forEach((btn) => {
    btn.onclick = async () => {
      const on = btn.getAttribute("aria-pressed") === "true";
      if (await run(() => api("/api/collections", { action: on ? "remove" : "add", name: btn.dataset.bkcol, ids: [B.id] }))) { await refresh(); if (S.book) renderBookRight(); }
    };
  });
  const cb = $("#bkCoverBtn"), cf = $("#bkCoverFile");
  if (cb) cb.onclick = () => cf.click();
  if (cf) cf.onchange = () => {
    const file = cf.files[0]; if (!file) return;
    if (file.size > 15 * 1024 * 1024) return toast("Image trop lourde (15 Mo au plus).", true);
    B.coverFile = file; B.coverOnline = null; B.coverPreview = URL.createObjectURL(file); B.saved = false; renderBookRight();
  };
}
function updateSavedLine() { const el = $("#bkSaved"); if (el && S.book) el.innerHTML = S.book.saved ? svg(ICON.check, 16, 2.4) + esc(S.book.savedMsg || "Enregistré.") : ""; }
async function toggleNet() {
  const B = S.book;
  if (B.net.open) { B.net.open = false; renderBookRight(); return; }
  if (!S.online && !(await enableOnline())) return;
  B.net = { open: true, loading: true, cands: [], error: "" }; renderBookRight();
  try {
    const r = await api("/api/online/meta?id=" + encodeURIComponent(B.id));
    if (S.book !== B) return;
    B.net.cands = r.candidates || []; if (!B.net.cands.length && (r.errors || []).length) B.net.error = r.errors[0];
  } catch (e) { B.net.error = e.message; }
  B.net.loading = false; if (S.book === B) renderBookRight();
}
function useCandidate(c) {
  const B = S.book, d = B.draft, changed = {};
  const set = (k, v) => { if (v && String(v).trim() && String(v).trim() !== String(d[k] || "").trim()) { d[k] = String(v).trim(); changed[k] = true; } };
  set("publisher", c.publisher); set("year", c.year); set("language", c.language); set("isbn", c.isbn);
  if (!d.description && c.description) set("description", c.description);
  if (c.cover && /epub/.test((S.byId.get(B.id) || {}).format || "")) { B.coverOnline = c.cover; B.coverFile = null; B.coverPreview = `/api/online/cover?i=${c.cover}&s=M&t=${encodeURIComponent(TOKEN)}`; }
  B.hl = changed; B.net.open = false; B.saved = false;
  const ta = $('#bookForm textarea[data-f="description"]'); if (ta && changed.description) { ta.value = d.description; ta.classList.add("hl"); }
  renderBookRight();
  toast(Object.keys(changed).length || B.coverOnline ? "Informations ajoutées : vérifiez-les puis enregistrez." : "Rien de nouveau dans cette édition.");
}
async function saveBook() {
  const B = S.book; if (!B || B.saving) return;
  const fields = {};
  for (const k of Object.keys(B.draft)) if (String(B.draft[k]).trim() !== String(B.orig[k]).trim()) fields[k] = B.draft[k];
  if (fields.title !== undefined && !fields.title.trim()) return toast("Le titre ne peut pas être vide.", true);
  if (!Object.keys(fields).length && !B.coverFile && !B.coverOnline) { B.saved = true; B.savedMsg = "Rien à enregistrer."; updateSavedLine(); return; }
  B.saving = true; renderBookRight();
  try {
    let res = null;
    if (Object.keys(fields).length || B.coverOnline) res = await api("/api/books/meta", { id: B.id, fields, cover_online: B.coverOnline || undefined });
    if (B.coverFile) res = await api("/api/books/cover?id=" + encodeURIComponent(B.id), undefined, B.coverFile);
    B.orig = { ...B.draft }; B.hl = {}; B.coverFile = null; B.coverOnline = null; B.saved = true;
    B.savedMsg = res && res.database && res.file ? "Enregistré dans le fichier et sur la Kobo." : res && res.database ? "Mis à jour sur la Kobo." : "Enregistré dans le fichier du livre.";
    document.querySelectorAll("#bookForm .hl").forEach((x) => x.classList.remove("hl"));
    await refresh(); if (S.caseKey) openCaseRefresh();
  } catch (e) { toast(e.message, true); }
  B.saving = false; if (S.book === B) renderBookRight();
}
function openCaseRefresh() { if (S.caseKey && !$("#caseOv").hidden) { const key = S.caseKey, name = S.caseName; const book = S.book; openCase(key, name); S.book = book; } }
function closeBook() { S.book = null; $("#bookOv").hidden = true; $("#bookOv").innerHTML = ""; if (!S.caseKey) refresh(); }

/* ------------------------------------------------------------------ fonctions en ligne et suggestions */
async function enableOnline() {
  const ok = await ask({ title: "Activer les fonctions en ligne ?", ok: "Activer",
    message: "Kobo Manager pourra interroger la BnF et Open Library pour compléter les fiches et proposer des suggestions.\n\nCe qui est envoyé : des titres, des noms d’auteurs et de séries, des genres et des ISBN. Jamais votre liste complète ni votre progression de lecture.\n\nVous pouvez désactiver à tout moment en bas de la barre latérale." });
  if (!ok) return false;
  const r = await run(() => api("/api/settings", { online: true }), "Fonctions en ligne activées");
  if (r) { S.online = true; renderSide(); S.sug.status = "idle"; loadSug(); return true; }
  return false;
}
$("#onlineToggle").onclick = async () => {
  if (S.online) { if (await run(() => api("/api/settings", { online: false }), "Fonctions en ligne désactivées")) { S.online = false; S.sug.items = []; S.sug.status = "idle"; renderSide(); renderSug(); } }
  else enableOnline();
};
function sugQuery() {
  const B = S.sug;
  if (B.basis === "collection") { const col = B.col || (S.collections[0] && S.collections[0].name) || ""; return { basis: "collection", value: col }; }
  if (B.basis === "book") { const id = (S.book && S.book.id) || (S.sel.size === 1 ? [...S.sel][0] : ""); return { basis: "book", value: id }; }
  return { basis: "library", value: "" };
}
let sugTimer = null;
async function loadSug() {
  if (!S.device || !S.online || !S.sug.open) { renderSug(); return; }
  const q = sugQuery(), key = q.basis + "|" + q.value;
  if (q.basis !== "library" && !q.value) { S.sug.items = []; S.sug.status = "ready"; S.sug.key = key; renderSug(); return; }
  if (S.sug.key !== key) { S.sug.items = []; S.sug.status = "pending"; S.sug.key = key; renderSug(); }
  clearTimeout(sugTimer);
  try {
    const r = await api(`/api/suggestions?basis=${q.basis}&value=${encodeURIComponent(q.value)}`);
    if (S.sug.key !== key) return;
    S.sug.status = r.status; S.sug.items = r.items || []; S.sug.error = r.error || "";
    if (r.status === "pending") sugTimer = setTimeout(loadSug, 2000);
  } catch (e) { S.sug.status = "error"; S.sug.error = e.message; }
  renderSug();
}
function renderSug() {
  const bar = $("#sugbar");
  if (!S.device) { bar.hidden = true; return; }
  bar.hidden = false;
  const B = S.sug, q = sugQuery();
  const basisBtn = (k, l) => `<button type="button" data-sb="${k}" aria-pressed="${B.basis === k}">${l}</button>`;
  const focus = q.basis === "book" && q.value ? S.byId.get(q.value) : null;
  let h = `<div class="bar-head"><h2>${svg(ICON.star, 16)}Suggestions de lecture</h2>`;
  if (B.open && S.online) {
    h += `<span class="muted">D’après</span><div class="seg" role="group" aria-label="Base des suggestions">${basisBtn("library", "Toute la bibliothèque")}${basisBtn("collection", "Une collection")}${basisBtn("book", "Un livre")}</div>`;
    if (B.basis === "collection") h += `<label><span class="sr">Collection</span><select id="sugCol" class="btn small">${S.collections.map((c) => `<option ${c.name === q.value ? "selected" : ""}>${esc(c.name)}</option>`).join("")}</select></label>`;
    if (B.basis === "book") h += `<span class="muted" style="font-style:italic">${focus ? "« " + esc(focus.title) + " »" : "aucun livre sélectionné"}</span>`;
  }
  h += `<span style="flex:1"></span>`;
  if (B.open && S.online) h += `<button type="button" class="switch" id="tickToggle" aria-pressed="${B.ticker}" style="color:var(--ink2);font-size:12.5px"><span class="track" aria-hidden="true"></span>Défilement</button>`;
  h += `<button type="button" class="btn small" id="sugToggle" aria-expanded="${B.open}">${B.open ? "Réduire" : "Afficher"}</button></div>`;
  if (B.open) {
    const auto = B.ticker && B.items.length > 3 && !reduceMotion();
    h += `<div class="sugscroll ${auto ? "auto" : ""}">`;
    if (!S.online) h += `<p class="muted" style="margin:4px 0 8px">Activez les fonctions en ligne pour recevoir des suggestions (suites de séries, mêmes auteurs, genres de vos collections). <button type="button" class="btn small" id="sugEnable">Activer…</button></p>`;
    else if (B.status === "pending") h += `<div class="sugtrack" aria-label="Recherche en cours"><span class="skeleton"></span><span class="skeleton"></span><span class="skeleton"></span></div><p class="sugnote">Recherche des suggestions… (les requêtes sont espacées pour respecter Open Library)</p>`;
    else if (B.status === "error") h += `<p class="muted" style="margin:4px 0 8px">Suggestions indisponibles : ${esc(B.error)}</p>`;
    else if (!B.items.length) h += `<p class="muted" style="margin:4px 0 8px">${q.basis === "book" && !q.value ? "Sélectionnez un livre pour voir des suggestions à partir de lui." : "Rien à suggérer ici pour l’instant."}</p>`;
    else {
      h += `<div class="sugtrack ${auto ? "ticker" : ""}">` + B.items.map((s, i) => {
        const pseudo = { id: s.key, title: s.title, author: s.author };
        return `<article class="sug"><span class="sc">${genCover(pseudo, "tiny")}${s.cover ? `<img alt="" loading="lazy" src="/api/online/cover?i=${s.cover}&s=S&t=${encodeURIComponent(TOKEN)}" data-hide-on-error>` : ""}</span>
          <div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:3px"><span class="t">${esc(s.title)}</span><span class="muted">${esc([s.author, s.year].filter(Boolean).join(" · "))}</span>
          <span class="why">${esc(s.reason)}</span><div class="acts"><a href="${esc(s.url)}" target="_blank" rel="noopener">Voir la fiche</a>
          <button type="button" class="btn small" data-dismiss="${i}" aria-label="Ne plus suggérer ${esc(s.title)}">Pas pour moi</button></div></div></article>`;
      }).join("") + `</div>`;
    }
    if (S.online) h += `<p class="sugnote">Suggestions par règles simples (séries, auteurs, genres), sans IA, à partir d’Open Library. Seuls des titres, auteurs et genres sont envoyés.</p>`;
    h += `</div>`;
  }
  bar.innerHTML = h;
  bar.querySelectorAll("[data-sb]").forEach((btn) => { btn.onclick = () => { B.basis = btn.dataset.sb; store.set("sugBasis", B.basis); loadSug(); renderSug(); }; });
  const sc = $("#sugCol"); if (sc) sc.onchange = () => { B.col = sc.value; loadSug(); };
  const tt = $("#tickToggle"); if (tt) tt.onclick = () => { B.ticker = !B.ticker; store.set("ticker", B.ticker); renderSug(); };
  $("#sugToggle").onclick = () => { B.open = !B.open; store.set("sugOpen", B.open); if (B.open) loadSug(); renderSug(); };
  const se = $("#sugEnable"); if (se) se.onclick = enableOnline;
  bar.querySelectorAll("[data-dismiss]").forEach((btn) => {
    btn.onclick = async () => {
      const s = B.items[+btn.dataset.dismiss]; if (!s) return;
      B.items = B.items.filter((x) => x !== s); renderSug();
      run(() => api("/api/suggestions/dismiss", { key: s.key }));
    };
  });
}

/* ------------------------------------------------------------------ transferts */
let uploading = false, dragDepth = 0;
const queue = [];
const isFileDrag = (e) => e.dataTransfer && [...e.dataTransfer.types].includes("Files");
$("#btnAdd").onclick = () => $("#fileInput").click();
$("#fileInput").onchange = (e) => { enqueue([...e.target.files]); e.target.value = ""; };
$("#qClose").onclick = () => { if (!uploading) { $("#queue").hidden = true; $("#qList").innerHTML = ""; } };
window.addEventListener("dragenter", (e) => { if (isFileDrag(e) && !dragIds && S.device) { dragDepth++; $("#dropzone").hidden = false; } });
window.addEventListener("dragleave", (e) => { if (isFileDrag(e) && --dragDepth <= 0) { dragDepth = 0; $("#dropzone").hidden = true; } });
function enqueue(files) {
  const ok = /\.(epub|pdf|mobi|cbz|cbr|txt|html|rtf)$/i;
  const target = S.view.startsWith("col:") && writable() ? S.view.slice(4) : null;
  for (const f of files) {
    const li = document.createElement("li");
    if (!ok.test(f.name)) { li.innerHTML = `<span class="s">⚠︎</span><div>${esc(f.name)}<div class="m">Format non lu par la Kobo</div></div>`; $("#qList").appendChild(li); continue; }
    li.innerHTML = `<span class="s">·</span><div>${esc(f.name)}<div class="m">En attente${target ? " · ira dans « " + esc(target) + " »" : ""}</div></div>`;
    $("#qList").appendChild(li); queue.push({ file: f, li, target });
  }
  $("#queue").hidden = false;
  if (!uploading) pump();
}
async function pump() {
  uploading = true; let done = 0;
  while (queue.length) {
    const { file, li, target, force } = queue.shift();
    const s = li.querySelector(".s"), m = li.querySelector(".m");
    s.innerHTML = `<span class="spinner" style="width:12px;height:12px"></span>`;
    m.textContent = S.kepub && /\.epub$/i.test(file.name) && !/\.kepub\.epub$/i.test(file.name) ? "Conversion kepub et copie…" : "Copie…";
    $("#qTitle").textContent = `Transferts (${queue.length} restant${queue.length > 1 ? "s" : ""})`;
    try {
      const qs = new URLSearchParams({ name: file.name, convert: S.kepub ? "1" : "0", collections: target || "", force: force ? "1" : "0" });
      const j = await api("/api/upload?" + qs, undefined, file);
      if (j.status === "ok") { s.textContent = "✓"; s.style.color = "var(--ok)"; m.textContent = (j.converted ? "Converti en kepub · " : "") + j.title + (j.note ? " · " + j.note : ""); done++; }
      else if (j.status === "doublon") {
        s.textContent = "="; m.innerHTML = esc(j.message) + ` · <button type="button" class="btn small" style="min-height:24px">Envoyer quand même</button>`;
        m.querySelector("button").onclick = () => { queue.push({ file, li, target, force: true }); m.textContent = "En attente"; if (!uploading) pump(); };
      } else { s.textContent = "⚠︎"; m.textContent = j.message || j.status; }
    } catch (err) { s.textContent = "⚠︎"; s.style.color = "var(--danger)"; m.textContent = err.message; }
  }
  uploading = false; $("#qTitle").textContent = "Transferts terminés";
  await refresh();
  if (done) toast(`${plural(done, "livre")} copié${done > 1 ? "s" : ""}. Éjectez la Kobo pour qu’elle ${done > 1 ? "les" : "l’"} importe.`);
}

/* ------------------------------------------------------------------ sauvegardes, éjection */
function fmtWhen(s) { const d = new Date(s); return isNaN(d) ? s : d.toLocaleString("fr-FR", { dateStyle: "medium", timeStyle: "short" }); }
async function openBackups() {
  const r = await run(() => api("/api/backups")); if (!r) return;
  dlgOpen = true;
  const v = document.createElement("div"); v.className = "veil";
  v.innerHTML = `<div class="dlg wide" role="dialog" aria-modal="true" aria-label="Sauvegardes"><h3>Sauvegardes de la Kobo</h3>
    <p>Une sauvegarde automatique est faite avant chaque série de modifications. La sauvegarde complète ajoute les réglages de la liseuse et la liste de vos livres (fichier CSV).</p>
    <div class="bklist">${(r.backups || []).map((b) => `<div class="bk"><div class="w">${fmtWhen(b.when)}<small>Sauvegarde ${esc(b.kind)} · ${fmtSize(b.size)}</small></div><button type="button" class="btn small" data-restore="${esc(b.name)}">Restaurer</button></div>`).join("") || '<div class="muted" style="padding:8px">Aucune sauvegarde pour l’instant.</div>'}</div>
    <div class="row"><button type="button" class="btn" data-x>Fermer</button><button type="button" class="btn" data-open>Ouvrir le dossier</button><button type="button" class="btn primary" data-full>Sauvegarder maintenant</button></div></div>`;
  document.body.appendChild(v);
  const close = () => { dlgOpen = false; v.remove(); };
  v.addEventListener("keydown", (e) => { if (e.key === "Escape") { e.stopPropagation(); close(); } });
  v.querySelector("[data-x]").onclick = close; v.querySelector("[data-x]").focus();
  v.querySelector("[data-open]").onclick = () => run(() => api("/api/reveal", {}));
  v.querySelector("[data-full]").onclick = async (e) => {
    e.target.disabled = true; e.target.textContent = "Sauvegarde…";
    if (await run(() => api("/api/backup", {}), "Sauvegarde complète faite")) { close(); openBackups(); } else { e.target.disabled = false; e.target.textContent = "Sauvegarder maintenant"; }
  };
  v.querySelectorAll("[data-restore]").forEach((btn) => {
    btn.onclick = async () => {
      close();
      const ok = await ask({ title: "Restaurer cette sauvegarde ?", ok: "Restaurer", danger: true,
        message: "La bibliothèque de la Kobo (collections, progression, annotations) reviendra à l’état de cette sauvegarde. L’état actuel est sauvegardé juste avant.\n\nÉjectez ensuite la Kobo pour qu’elle prenne en compte la restauration." });
      if (ok && await run(() => api("/api/restore", { name: btn.dataset.restore }), "Sauvegarde restaurée. Éjectez la Kobo.")) refresh();
    };
  });
}
$("#btnBackups").onclick = openBackups;
$("#btnEject").onclick = async () => {
  const pending = S.books.filter((b) => b.pending).length;
  const r = await run(() => api("/api/eject", {})); if (!r) return;
  toast((r.cleaned ? r.cleaned + " fichier(s) parasite(s) macOS supprimé(s). " : "") + r.message + (r.ok && pending ? ` ${plural(pending, "livre")} à importer.` : ""), !r.ok);
  refresh();
};

/* ------------------------------------------------------------------ clavier */
document.addEventListener("keydown", (e) => {
  if (dlgOpen) return;
  const typing = e.target.matches("input, textarea, select");
  if (e.key === "Escape") {
    if (pop) return closePop();
    if (S.book) return closeBook();
    if (S.caseKey) return closeCase();
    if (typing && e.target.id === "q") { e.target.value = ""; S.q = ""; renderContent(); return; }
    if (S.sel.size) { S.sel.clear(); render(); }
    return;
  }
  if (typing || S.book || S.caseKey) return;
  if ((e.metaKey || e.ctrlKey) && e.key === "a") { e.preventDefault(); S.visible.forEach((i) => S.sel.add(i)); render(); }
  if ((e.metaKey || e.ctrlKey) && e.key === "f") { e.preventDefault(); $("#q").focus(); }
  if ((e.key === "Backspace" || e.key === "Delete") && S.sel.size) { e.preventDefault(); deleteSelected(); }
});
window.matchMedia("(prefers-reduced-motion: reduce)").addEventListener("change", () => { applyTheme(); renderSug(); });

applyTheme();
refresh();
