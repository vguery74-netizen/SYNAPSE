// Le modèle de données de config.json, ses valeurs de départ et son contrôle à la lecture.
import { DEFAULT_LAYOUT, readLayout, type Slot } from "./layout";

export type LobeId = "code" | "design" | "knowledge" | "comms" | "ai";
export type ToolType = "app" | "url" | "script" | "module";
export type Mode = "hud" | "constellation";

export interface Preferences {
  defaultMode: Mode;
  globalShortcut: string;
  launchAtLogin: boolean;
  /** Ouvre Kobo Manager dès que la liseuse est branchée. */
  openKoboOnPlug: boolean;
  soundEnabled: boolean;
  /** Masquer SYNAPSE après un lancement, pour laisser la place à l'app ouverte. */
  hideAfterLaunch: boolean;
}
export interface Lobe { id: LobeId; name: string; color: string; sectorAngle: number }
export interface Tool { id: string; name: string; lobeId: LobeId; type: ToolType; target: string; icon: string }
export type WidgetId = "agenda" | "mail" | "maison" | "budget" | "bourse" | "actus" | "kobo" | "colis" | "admin";
/** Une routine met des widgets en avant, ouvre des outils, ou les deux. */
export interface Routine { id: string; name: string; icon: string; toolIds: string[]; widgets: WidgetId[] }
export interface Feed { id: string; name: string; url: string }
export interface Config { version: 7; preferences: Preferences; lobes: Lobe[]; tools: Tool[]; routines: Routine[]; widgets: WidgetId[]; layout: Slot[]; feeds: Feed[] }

/** Les widgets demandés par l'utilisateur, et l'app qu'ils ouvrent. */
export const WIDGETS: { id: WidgetId; name: string; app: string }[] = [
  { id: "agenda", name: "Agenda", app: "Calendrier" },
  { id: "mail", name: "Mail", app: "Mail" },
  { id: "colis", name: "Colis", app: "Mail" },
  { id: "admin", name: "Administratif", app: "" },
  { id: "maison", name: "Maison", app: "Maison" },
  { id: "kobo", name: "Kobo", app: "Kobo Manager" },
  { id: "budget", name: "Budget", app: "PRISM" },
  { id: "bourse", name: "Bourse", app: "PRISM Bourse" },
  { id: "actus", name: "Actualités", app: "" },
];

const t = (id: string, name: string, lobeId: LobeId, type: ToolType, target: string, icon: string): Tool =>
  ({ id, name, lobeId, type, target, icon });

export const DEFAULT_CONFIG: Config = {
  version: 7,
  preferences: { defaultMode: "hud", globalShortcut: "Alt+Space", launchAtLogin: true, openKoboOnPlug: true, soundEnabled: true, hideAfterLaunch: true },
  // Angles en degrés, depuis l'est, dans le sens des aiguilles d'une montre (y vers le bas).
  lobes: [
    { id: "code", name: "Cortex Code", color: "#38BDF8", sectorAngle: -140 },
    { id: "design", name: "Création", color: "#A855F7", sectorAngle: -40 },
    { id: "ai", name: "IA", color: "#F43F5E", sectorAngle: 4 },
    { id: "comms", name: "Comms", color: "#F59E0B", sectorAngle: 46 },
    { id: "knowledge", name: "Savoir", color: "#10B981", sectorAngle: 140 },
  ],
  // Seulement les apps de l'utilisateur. Tout le reste, c'est lui qui l'ajoute.
  tools: [
    t("budget", "Budget", "knowledge", "app", "PRISM", "wallet"),
    t("bourse", "Bourse", "knowledge", "app", "PRISM Bourse", "chart-candlestick"),
    t("kobo", "Kobo", "knowledge", "module", "kobo", "book-open"),
    t("courses", "Courses", "knowledge", "module", "courses", "shopping-basket"),
  ],
  // La seule routine validée (28 décembre 2026).
  routines: [{ id: "matin", name: "Matin", icon: "sunrise", toolIds: [], widgets: ["agenda", "mail", "budget", "actus"] }],
  widgets: WIDGETS.map((w) => w.id),
  layout: DEFAULT_LAYOUT,
  feeds: [
    { id: "une", name: "À la une", url: "https://www.francetvinfo.fr/titres.rss" },
    { id: "eco", name: "Éco et bourse", url: "https://www.latribune.fr/feed.xml" },
    { id: "tech", name: "Tech et IA", url: "https://www.numerama.com/feed/" },
  ],
};

/** Outils et routines que la version 0.1 installait d'office, jamais validés : retirés une seule fois, s'ils sont restés tels quels. */
const PRESET_TOOLS: Record<string, string> = {
  vscode: "Visual Studio Code", terminal: "Terminal", github: "https://github.com", cursor: "Cursor", figma: "Figma", blender: "Blender",
  davinci: "DaVinci Resolve", photoshop: "Adobe Photoshop 2026", notion: "Notion", obsidian: "Obsidian", arc: "Arc", readwise: "https://readwise.io",
  slack: "Slack", mail: "Mail", calendar: "Calendar", discord: "Discord", claude: "https://claude.ai", gemini: "https://gemini.google.com",
  perplexity: "https://www.perplexity.ai", "local-llm": "Ollama",
};
const PRESET_ROUTINES = ["deep-work", "studio", "morning"];

const LOBES = DEFAULT_CONFIG.lobes.map((l) => l.id);
const str = (v: unknown, max = 200) => (typeof v === "string" && v.trim() ? v.trim().slice(0, max) : null);
const rec = (v: unknown) => (v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : {});

/** Raison pour laquelle une cible est refusée, ou null si elle convient. Le côté Mac refait ce contrôle. */
export function targetProblem(type: ToolType, target: string): string | null {
  const v = target.trim();
  if (!v) return "Indiquez une cible.";
  if (type === "url") {
    try {
      const u = new URL(v);
      if (u.protocol === "https:" || u.protocol === "http:") return null;
    } catch { /* adresse illisible : message ci-dessous */ }
    return "L'adresse doit commencer par https:// ou http://.";
  }
  if (type === "module") return v === "kobo" || v === "courses" ? null : "Cet outil n'existe pas dans SYNAPSE.";
  if (type === "script") {
    if (!/^(\/|~\/)/.test(v)) return "Indiquez le chemin complet du fichier, par exemple ~/Scripts/matin.sh.";
    return /\.(sh|zsh|command|scpt|applescript)$/i.test(v) ? null : "Le fichier doit être un script .sh, .zsh, .command, .scpt ou .applescript.";
  }
  return v.startsWith("-") ? "Ce nom d'app n'est pas valable." : null;
}

/** Lit un config.json, même incomplet ou abîmé : ce qui est valable est gardé, le reste prend la valeur de départ. */
export function readConfig(raw: unknown): Config {
  const base = DEFAULT_CONFIG, r = rec(raw), p = rec(r.preferences);
  const bool = (v: unknown, d: boolean) => (typeof v === "boolean" ? v : d);
  const savedLobes = Array.isArray(r.lobes) ? r.lobes.map(rec) : [];
  const lobes = base.lobes.map((l) => {
    const s = savedLobes.find((x) => x.id === l.id) ?? {};
    return {
      id: l.id, name: str(s.name, 40) ?? l.name,
      color: typeof s.color === "string" && /^#[0-9a-f]{6}$/i.test(s.color) ? s.color : l.color,
      sectorAngle: typeof s.sectorAngle === "number" && Number.isFinite(s.sectorAngle) ? s.sectorAngle : l.sectorAngle,
    };
  });
  const version = typeof r.version === "number" ? r.version : 1, old = version < 2;
  const seen = new Set<string>();
  const tools = !Array.isArray(r.tools) ? base.tools : r.tools.map(rec).flatMap((x): Tool[] => {
    const id = str(x.id, 80), name = str(x.name, 40), target = str(x.target, 1000), type = x.type as ToolType;
    if (!id || !name || !target || seen.has(id) || !LOBES.includes(x.lobeId as LobeId)) return [];
    if (!["app", "url", "script", "module"].includes(type) || targetProblem(type, target)) return [];
    if (old && PRESET_TOOLS[id] === target) return [];
    seen.add(id);
    return [{ id, name, lobeId: x.lobeId as LobeId, type, target, icon: str(x.icon, 40) ?? "circle" }];
  });
  // Kobo rejoint une seule fois une installation d'avant la version 4.
  const kobo = base.tools.find((x) => x.id === "kobo")!;
  if (Array.isArray(r.tools) && version < 4 && !seen.has("kobo")) tools.push(kobo);
  // De même pour Courses, avant la version 7.
  if (Array.isArray(r.tools) && version < 7 && !seen.has("courses")) tools.push(base.tools.find((x) => x.id === "courses")!);
  const ids = new Set(tools.map((x) => x.id));
  const widgetIds = (v: unknown): WidgetId[] => (Array.isArray(v) ? WIDGETS.map((w) => w.id).filter((w) => v.includes(w)) : []);
  const kept = (Array.isArray(r.routines) ? r.routines.map(rec) : base.routines.map(rec)).flatMap((x): Routine[] => {
    const id = str(x.id, 80), name = str(x.name, 40);
    const toolIds = Array.isArray(x.toolIds) ? x.toolIds.filter((i): i is string => ids.has(i as string)) : [];
    if (old && PRESET_ROUTINES.includes(id ?? "")) return [];
    const widgets = widgetIds(x.widgets);
    return id && name && (toolIds.length || widgets.length) ? [{ id, name, icon: str(x.icon, 40) ?? "zap", toolIds, widgets }] : [];
  });
  // Une installation d'avant les widgets reçoit la routine Matin, une seule fois.
  const routines = Array.isArray(r.routines) && version < 3 && kept.length < 4 && !kept.some((x) => x.id === "matin") ? [...base.routines, ...kept] : kept;
  const savedFeeds = Array.isArray(r.feeds) ? r.feeds.map(rec) : [];
  const feeds = base.feeds.map((f) => { const url = str(savedFeeds.find((x) => x.id === f.id)?.url, 1000); return { ...f, url: url && /^https:\/\/\S+$/.test(url) ? url : f.url }; });
  return {
    version: 7,
    preferences: {
      defaultMode: p.defaultMode === "constellation" ? "constellation" : "hud",
      globalShortcut: str(p.globalShortcut, 40) ?? base.preferences.globalShortcut,
      launchAtLogin: bool(p.launchAtLogin, true), openKoboOnPlug: bool(p.openKoboOnPlug, true), soundEnabled: bool(p.soundEnabled, true),
      hideAfterLaunch: bool(p.hideAfterLaunch, true),
    },
    lobes, tools, routines, feeds, widgets: Array.isArray(r.widgets) ? widgetIds([...r.widgets, ...(version < 4 ? ["kobo"] : []), ...(version < 5 ? ["colis"] : []), ...(version < 6 ? ["admin"] : [])]) : base.widgets, layout: readLayout(r.layout),
  };
}

export function newId(name: string, tools: { id: string }[]): string {
  const slug = plain(name).replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "outil";
  let id = slug, n = 2;
  while (tools.some((x) => x.id === id)) id = `${slug}-${n++}`;
  return id;
}

export const plain = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();

export interface Hit { kind: "tool" | "routine"; id: string; name: string; icon: string; lobeId: LobeId | null }

/** Recherche sans accents : début du nom, puis début d'un mot, puis lettres dans l'ordre, puis nom du lobe. */
export function search(config: Config, query: string): Hit[] {
  const q = plain(query.trim());
  if (!q) return [];
  const score = (name: string, extra: string) => {
    const n = plain(name);
    if (n.startsWith(q)) return 0;
    if (n.split(/[\s-]+/).some((w) => w.startsWith(q))) return 1;
    if (n.includes(q)) return 2;
    if (plain(extra).split(/\s+/).some((w) => w.startsWith(q))) return 3;
    let i = 0;
    for (const c of n) if (c === q[i]) i++;
    return q.length > 1 && i === q.length ? 4 : -1;
  };
  const hits = [
    ...config.tools.map((x) => ({ s: score(x.name, `${config.lobes.find((l) => l.id === x.lobeId)?.name} ${x.type === "app" ? x.target : ""}`), h: { kind: "tool", id: x.id, name: x.name, icon: x.icon, lobeId: x.lobeId } as Hit })),
    ...config.routines.map((x) => ({ s: score(x.name, "routine"), h: { kind: "routine", id: x.id, name: x.name, icon: x.icon, lobeId: null } as Hit })),
  ].filter((x) => x.s >= 0);
  return hits.sort((a, b) => a.s - b.s).map((x) => x.h);
}

/** Grossissement du dock : 1 au loin, `max` sous le curseur, en cloche. */
export const magnify = (distance: number, radius = 150, max = 1.75) =>
  distance >= radius ? 1 : 1 + (max - 1) * (1 - (distance / radius) ** 2) ** 2;

export interface Spot { x: number; y: number; side: -1 | 1 }

/** Place les capsules d'un secteur : un arc stable autour du cerveau, dans l'ordre des outils. */
export function sectorSpots(angle: number, count: number, w: number, h: number): Spot[] {
  const a = (angle * Math.PI) / 180, side = Math.cos(a) < 0 ? -1 : 1;
  // Six capsules par colonne à gauche (deux secteurs), quatre à droite (trois secteurs) ; au-delà, une colonne s'ouvre vers l'intérieur.
  const per = side < 0 ? 6 : 4, rows = Math.max(1, Math.min(count, per)), cols = Math.ceil(count / per);
  const gap = Math.max(43, Math.min(54, (h * 0.33) / Math.max(1, rows - 1)));
  const cy = h * 0.53 + Math.sin(a) * h * 0.41;
  return Array.from({ length: count }, (_, i) => {
    const col = Math.floor(i / rows), row = i % rows;
    const top = Math.max(96, Math.min(h - 44 - (rows - 1) * gap, cy - ((rows - 1) / 2) * gap)), y = top + row * gap;
    const v = Math.max(-1, Math.min(1, (y - h * 0.53) / (h * 0.62)));
    const x = w / 2 + side * (Math.sqrt(1 - v * v) * w * 0.35 + (col - cols + 1) * 172 + ((row % 2) * 0.022) * w);
    return { x: Math.max(92, Math.min(w - 92, x)), y, side };
  });
}
