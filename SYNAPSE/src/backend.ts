// Le lien avec le Mac. Hors de l'app (aperçu dans un navigateur), rien n'est lancé.
import { DEFAULT_CONFIG, readConfig, type Config, type Tool } from "./config";

export const isMac = "__TAURI_INTERNALS__" in window;
const KEY = "synapse-config";
const invoke = async <T>(cmd: string, args?: Record<string, unknown>) => (await import("@tauri-apps/api/core")).invoke<T>(cmd, args);

export async function loadConfig(): Promise<{ config: Config; notice: string | null }> {
  if (isMac) {
    const r = await invoke<{ text: string | null; notice: string | null }>("load_config");
    const saved = r.text ? JSON.parse(r.text) : null, config = readConfig(saved ?? DEFAULT_CONFIG);
    if (saved?.version !== config.version) await saveConfig(config);
    return { config, notice: r.notice };
  }
  try { return { config: readConfig(JSON.parse(localStorage.getItem(KEY) ?? "null") ?? DEFAULT_CONFIG), notice: null }; }
  catch { return { config: readConfig(DEFAULT_CONFIG), notice: null }; }
}
export async function saveConfig(config: Config): Promise<void> {
  if (isMac) return invoke("save_config", { text: JSON.stringify(config, null, 2) });
  try { localStorage.setItem(KEY, JSON.stringify(config)); } catch { /* aperçu sans stockage : la session suffit */ }
}
/** On n'envoie que l'identifiant : le côté Mac relit lui-même la cible dans config.json et la contrôle. */
export async function launchTool(tool: Tool): Promise<void> { if (isMac) await invoke("launch", { id: tool.id }); }
export async function hideWindow(): Promise<void> { if (isMac) await invoke("hide_window"); }
export async function applySystem(p: Config["preferences"]): Promise<string | null> {
  return isMac ? invoke<string | null>("apply_preferences", { shortcut: p.globalShortcut, launchAtLogin: p.launchAtLogin }) : null;
}
export async function onShown(cb: () => void): Promise<void> { if (isMac) await (await import("@tauri-apps/api/event")).listen("shown", cb); }

export type TextAction = "resumer" | "reformuler" | "corriger";
interface AiLine { text?: string; done?: boolean; error?: string }
const EXAMPLES: Record<TextAction, string> = {
  resumer: "Voici à quoi ressemblera un résumé : deux ou trois phrases, avec les dates et les montants importants.",
  reformuler: "Voici à quoi ressemblera un texte reformulé : le même sens, dit plus clairement.",
  corriger: "Voici à quoi ressemblera un texte corrigé : seules les fautes changent.",
};
/** Fait travailler le modèle d'Apple. `on` reçoit le texte complet à chaque avancée. */
export async function workText(action: TextAction, text: string, on: (text: string) => void): Promise<void> {
  if (!isMac) {
    const words = EXAMPLES[action].split(" ");
    for (let i = 1; i <= words.length; i++) { await new Promise((r) => setTimeout(r, 55)); on(words.slice(0, i).join(" ")); }
    return;
  }
  const { Channel } = await import("@tauri-apps/api/core"), onLine = new Channel<AiLine>();
  await new Promise<void>((resolve, reject) => {
    onLine.onmessage = (m) => { if (m.error) reject(new Error(m.error)); else if (m.done) resolve(); else if (m.text !== undefined) on(m.text); };
    invoke("ai_run", { action, text, onLine }).catch((e) => reject(new Error(String(e))));
  });
}
export async function stopWork(): Promise<void> { if (isMac) await invoke("ai_stop"); }
export async function copyText(text: string): Promise<void> { return isMac ? invoke("copy_text", { text }) : navigator.clipboard.writeText(text); }

export interface Glance { lead: string; amount: string; isNegative: boolean; perDay?: string; next?: string; alerts: string[] }
export async function budgetGlance(): Promise<Glance> {
  return isMac ? invoke<Glance>("budget_glance") : { lead: "Il restera la veille du salaire, le 28 janv. 2027", amount: "842,50 €", isNegative: false, perDay: "26,33 € par jour pendant 32 jours", next: "Assurance fictive, 4 janv. 2027, 38,90 €", alerts: ["Enveloppe dépassée : Restaurants"] };
}

export type AppId = "synapse" | "prism";
/** `build` est vide quand l'app n'est pas dans le dossier Applications. */
export interface UpdateStatus { connected: boolean; apps: { app: AppId; name: string; build: number | null; previous: boolean }[] }
export interface Release { app: AppId; build: number; date: string }
const sample = { connected: false, prism: 3 }, pause = (ms: number) => new Promise((r) => setTimeout(r, ms));
export async function updateStatus(): Promise<UpdateStatus> { return isMac ? invoke("update_status") : { connected: sample.connected, apps: [{ app: "synapse", name: "SYNAPSE", build: 12, previous: false }, { app: "prism", name: "PRISM", build: sample.prism, previous: sample.prism > 3 }] }; }
export async function checkUpdate(): Promise<Release[]> { if (isMac) return invoke("update_check"); await pause(600); return [...(sample.prism < 4 ? [{ app: "prism" as const, build: 4, date: "2026-12-29" }] : []), { app: "synapse", build: 13, date: "2026-12-28" }]; }
export async function installUpdate(target: AppId): Promise<void> { if (isMac) await invoke("update_install", { target }); else { await pause(900); if (target === "prism") sample.prism = 4; } }
export async function restoreVersion(target: AppId): Promise<void> { if (isMac) await invoke("update_restore", { target }); else if (target === "prism") sample.prism = 3; }
/** Ouvre GitHub dans le navigateur. `on` reçoit le code à y coller ; se termine une fois connecté. */
export async function loginGitHub(on: (code: string) => void): Promise<void> {
  if (!isMac) { await pause(400); on("ABCD-1234"); await pause(3500); sample.connected = true; return; }
  const { Channel } = await import("@tauri-apps/api/core"), onCode = new Channel<string>();
  onCode.onmessage = on;
  await invoke("update_login", { onCode });
}
export async function stopLogin(): Promise<void> { if (isMac) await invoke("update_login_stop"); }

export interface Stocks { value: string; gain?: string; isGainDown: boolean; change?: string; isChangeDown: boolean; date?: string; isPartial: boolean; moves: { name: string; change: string; isDown: boolean }[]; source: string }
export type Access = "ok" | "ask" | "denied" | "closed" | "error";
export interface Event { title: string; start: number; end: number; allDay: boolean; tomorrow: boolean; color: string }
export interface Agenda { state: Access; events?: Event[] }
export interface Mails { state: Access; unread?: number; messages?: { from: string; subject: string; id: string }[] }
export interface Article { title: string; link: string }

export async function stockGlance(): Promise<Stocks> {
  return isMac ? invoke("stock_glance") : { value: "12 480,20 €", gain: "+1 480,20 € (+13,5 %)", isGainDown: false, change: "−64,10 €", isChangeDown: true, date: "24 déc. 2026", isPartial: false, source: "PRISM", moves: [{ name: "Titre fictif A", change: "−2,1 %", isDown: true }, { name: "Titre fictif B", change: "+1,4 %", isDown: false }, { name: "Titre fictif C", change: "+0,3 %", isDown: false }] };
}
const allowed = { agenda: false, mail: false, colis: false };
export async function agendaGlance(ask = false): Promise<Agenda> {
  if (isMac) return invoke("agenda_glance", { ask });
  allowed.agenda ||= ask;
  if (!allowed.agenda) return { state: "ask" };
  const day = new Date().setHours(0, 0, 0, 0) / 1000, at = (h: number, title: string, color: string, tomorrow = false): Event => ({ title, start: day + h * 3600, end: day + (h + 1) * 3600, allDay: false, tomorrow, color });
  return { state: "ok", events: [at(14, "Point projet (exemple)", "#38bdf8"), at(18.5, "Dentiste (exemple)", "#f59e0b"), at(33.5, "Réunion (exemple)", "#38bdf8", true)] };
}
export async function mailGlance(ask = false, open = false): Promise<Mails> {
  if (isMac) return invoke("mail_glance", { ask, open });
  allowed.mail ||= ask || open;
  return allowed.mail ? { state: "ok", unread: 3, messages: [{ from: "Expéditeur fictif <a@exemple.invalid>", subject: "Compte rendu de la réunion", id: "1" }, { from: "Boutique fictive <b@exemple.invalid>", subject: "Votre commande est en route", id: "2" }, { from: "Association fictive <c@exemple.invalid>", subject: "Invitation de janvier", id: "3" }] } : { state: "ask" };
}
export type ParcelStep = "ordered" | "prepared" | "shipped" | "out" | "pickup" | "problem" | "returned" | "cancelled" | "delivered";
export interface Parcel { id: string; merchant: string; carrier?: string | null; number?: string | null; step: ParcelStep; date: number; label?: string | null; isLive: boolean; isTracked: boolean }
export interface Parcels { state: Access; parcels: Parcel[]; doubtful?: number; hasKey?: boolean; notice?: string | null; more?: boolean }
const sampleKey = { has: false };
export async function colisGlance(ask = false, open = false): Promise<Parcels> {
  if (isMac) return invoke("colis_glance", { ask, open });
  allowed.colis ||= ask || open;
  if (!allowed.colis) return { state: "ask", parcels: [] };
  const at = (days: number) => Date.now() / 1000 - days * 86400;
  return { state: "ok", doubtful: 1, hasKey: sampleKey.has, parcels: [
    { id: "1", merchant: "Librairie fictive", carrier: "Mondial Relay", number: "12345678", step: "pickup", date: at(0.1), isLive: false, isTracked: true },
    { id: "2", merchant: "Boutique fictive", carrier: "Colissimo", number: "6M17554710224", step: "out", date: at(0.05), label: "Votre colis est en cours de livraison", isLive: true, isTracked: true },
    { id: "3", merchant: "Magasin fictif", carrier: "DPD", number: "01234567890123", step: "shipped", date: at(1.2), isLive: false, isTracked: true },
    { id: "4", merchant: "Atelier fictif", step: "ordered", date: at(4), isLive: false, isTracked: false }] };
}
export async function colisDone(id: string, done: boolean): Promise<void> { if (isMac) await invoke("colis_done", { id, done }); }
/** Ouvre la page officielle du transporteur, sinon le mail. Rend vrai si le numéro vient d'être copié. */
export async function colisOpen(id: string): Promise<boolean> { return isMac ? invoke("colis_open", { id }) : false; }
export async function colisHasKey(): Promise<boolean> { return isMac ? invoke("colis_has_key") : sampleKey.has; }
export async function colisKey(key: string): Promise<void> { if (isMac) await invoke("colis_key", { key }); else sampleKey.has = !!key; }
export async function colisForget(): Promise<void> { if (isMac) await invoke("colis_forget"); else { allowed.colis = false; sampleKey.has = false; } }
export async function homeScenes(): Promise<string[]> { return isMac ? invoke("home_scenes") : ["Je pars", "Soirée", "Tout éteindre"]; }
export async function runScene(name: string): Promise<void> { if (isMac) await invoke("home_run", { name }); }
export async function news(id: string): Promise<Article[]> { return isMac ? invoke("news", { id }) : [1, 2, 3].map((n) => ({ title: `Exemple de titre d'actualité numéro ${n}, sur une ou deux lignes`, link: "" })); }
export async function openArticle(link: string): Promise<void> { if (isMac) await invoke("open_article", { link }); }
export async function openMail(id: string): Promise<void> { if (isMac) await invoke("open_mail", { id }); }
export async function openWidget(widget: string): Promise<void> { if (isMac) await invoke("open_widget", { widget }); }

export interface KoboGlance { state: Access; books?: number; finished?: number; free?: number; reading?: { title: string; author: string; percent: number } }
export async function koboGlance(): Promise<KoboGlance> { return isMac ? invoke("kobo_glance") : { state: "ok", books: 214, finished: 36, free: 21_400_000_000, reading: { title: "Livre fictif en cours", author: "Autrice fictive", percent: 42 } }; }

/** Le nom de l'essai automatique en cours, vide en temps normal. */
async function trial(): Promise<string> { return isMac ? invoke<string>("trial").catch(() => "") : ""; }
/** Pendant un essai automatique seulement : écrit l'état du rendu dans le journal. */
export async function trace(state: () => object): Promise<void> {
  if (!isMac || !(await trial())) return;
  let text; try { text = JSON.stringify(state()); } catch (e) { text = String(e); }
  await invoke("trace", { text });
}
