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
  return isMac ? invoke<string | null>("apply_preferences", { shortcut: p.globalShortcut, launchAtLogin: p.launchAtLogin, openKoboOnPlug: p.openKoboOnPlug }) : null;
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

export type AppId = "synapse" | "prism" | "bourse";
/** `build` est vide quand l'app n'est pas dans le dossier Applications. */
export interface UpdateStatus { connected: boolean; apps: { app: AppId; name: string; build: number | null; previous: boolean }[] }
export interface Release { app: AppId; build: number; date: string }
const sample = { connected: false, bourse: null as number | null, prism: 3, prepared: false }, pause = (ms: number) => new Promise((r) => setTimeout(r, ms));
export async function updateStatus(): Promise<UpdateStatus> { return isMac ? invoke("update_status") : { connected: sample.connected, apps: [{ app: "synapse", name: "SYNAPSE", build: 12, previous: false }, { app: "prism", name: "PRISM", build: sample.prism, previous: sample.prism > 3 }, { app: "bourse", name: "PRISM Bourse", build: sample.bourse, previous: false }] }; }
export async function checkUpdate(): Promise<Release[]> { if (isMac) return invoke("update_check"); await pause(600); return [...(sample.prism < 4 ? [{ app: "prism" as const, build: 4, date: "2026-12-29" }] : []), ...(sample.bourse ? [] : [{ app: "bourse" as const, build: 11, date: "2026-12-29" }]), { app: "synapse", build: 13, date: "2026-12-28" }]; }
export async function installUpdate(target: AppId): Promise<void> { if (isMac) await invoke("update_install", { target }); else { await pause(900); if (target === "prism") sample.prism = 4; if (target === "bourse") sample.bourse = 11; } }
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
export interface Contract { id: string; name: string; provider: string; kind: string; end: string; notice: number; period: number; renews: boolean; amount: number; freq: string; doneFor: string | null; regul: string | null; reguls: { date: string; amount: number }[]; docs: string[]; note: string }
export interface Duty { id: string; name: string; every: number; next: string; link: string; note: string; done: string[]; docs: string[] }
export interface Invoice { id: string; merchant: string; subject: string; date: number; amount: string | null; hasFile: boolean }
export interface AdminData { state: Access; on: boolean; folder: string | null; docs: { name: string; date: string; size: number }[]; notice: string | null; more: boolean; invoices: Invoice[]; contracts: Contract[]; duties: Duty[]; imported: boolean }
const fake = (() => {
  const at = (days: number) => new Date(Date.now() + days * 864e5).toISOString().slice(0, 10), none = { doneFor: null, reguls: [], docs: [], note: "" };
  const data: AdminData = { state: "ok", on: true, folder: "Factures (exemple)", notice: null, more: false, imported: false,
    docs: [["2026-12-02 Énergie fictive 84,00 EUR.pdf", 182e3], ["2026-11-02 Énergie fictive 84,00 EUR.pdf", 181e3], ["2026-10-14 Garage fictif.pdf", 420e3], ["2025-09-01 Télécom fictif 29,99 EUR.pdf", 96e3]].map(([name, size]) => ({ name: name as string, size: size as number, date: (name as string).slice(0, 10) })),
    invoices: [{ id: "1", merchant: "Télécom fictif", subject: "Votre facture", date: Date.now() / 1000 - 86400, amount: "29,99", hasFile: true }, { id: "2", merchant: "Énergie fictive", subject: "Votre facture est disponible", date: Date.now() / 1000 - 3 * 86400, amount: null, hasFile: false }],
    contracts: [{ id: "a", name: "Électricité", provider: "Énergie fictive", kind: "Énergie", end: at(200), notice: 0, period: 12, renews: true, amount: 84, freq: "monthly", ...none, regul: at(9), reguls: [{ date: at(-356), amount: -35.2 }] }, { id: "b", name: "Assurance habitation", provider: "Assureur fictif", kind: "Assurance", end: at(80), notice: 2, period: 12, renews: true, amount: 212, freq: "yearly", ...none, regul: null }, { id: "c", name: "Lave-linge", provider: "Magasin fictif", kind: "Garantie", end: at(400), notice: 0, period: 12, renews: false, amount: 0, freq: "", ...none, regul: null }],
    duties: [{ id: "d", name: "CESU", every: 1, next: at(6), link: "https://www.cesu.urssaf.fr", note: "", done: [], docs: [] }] };
  return data;
})();
const copy = () => structuredClone(fake);
export async function adminState(): Promise<AdminData> { return isMac ? invoke("admin_state") : copy(); }
export async function adminGlance(ask = false, open = false): Promise<AdminData> { return isMac ? invoke("admin_glance", { ask, open }) : copy(); }
export async function adminSave(contracts: Contract[], duties: Duty[], imported = false): Promise<void> { if (isMac) await invoke("admin_save", { contracts, duties, imported }); else Object.assign(fake, { contracts, duties, imported: fake.imported || imported }); }
export async function adminFolder(): Promise<boolean> { return isMac ? invoke("admin_folder") : true; }
/** Range les PDF d'un mail et rend leurs noms. */
export async function adminKeep(id: string): Promise<string[]> {
  if (isMac) return invoke("admin_keep", { id });
  const i = fake.invoices.find((x) => x.id === id)!, date = new Date(i.date * 1000).toISOString().slice(0, 10), name = `${date} ${i.merchant}${i.amount ? ` ${i.amount} EUR` : ""}.pdf`;
  fake.invoices = fake.invoices.filter((x) => x.id !== id); fake.docs = [{ name, date, size: 9e4 }, ...fake.docs]; return [name];
}
const aside: Invoice[] = [];
export async function adminIgnore(id: string, ignored: boolean): Promise<void> { if (isMac) { await invoke("admin_ignore", { id, ignored }); return; } if (ignored) { aside.push(fake.invoices.find((x) => x.id === id)!); fake.invoices = fake.invoices.filter((x) => x.id !== id); } else fake.invoices = [aside.pop()!, ...fake.invoices]; }
export async function adminAttach(): Promise<string | null> { return isMac ? invoke("admin_attach") : "Contrat (exemple).pdf"; }
export async function adminOpen(name: string): Promise<void> { if (isMac) await invoke("admin_open", { name }); }
export async function adminMail(id: string): Promise<void> { if (isMac) await invoke("admin_mail", { id }); }
export async function adminPrism(): Promise<Partial<Contract>[]> { return isMac ? invoke("admin_prism") : [{ id: "1", name: "Box internet", provider: "Télécom fictif", kind: "Téléphonie et internet", end: "2027-05-10", notice: 1, period: 12, renews: true, amount: 29.99, freq: "monthly" }]; }
/** Un ticket de caisse. Les montants sont en centimes ; `off` est une remise, négative. */
export interface Line { aisle: string; label: string; qty: number; kg: boolean; unit: number; total: number; off: number }
export interface Ticket { id: string; store: string; date: string; time: string; total: number; gap: number; file: string; hidden: boolean; edited: boolean; lines: Line[] }
export interface Fix { name: string; n: number; unit: string; aisle: string }
export interface CoursesData { folder: string | null; tickets: Ticket[]; fixes: Record<string, Fix>; notice: string | null }
const pantry: CoursesData = (() => {
  const goods: [string, string, number, number, boolean?][] = [["PATES FICTIVES 500G", "EPICERIE", 109, 0.9], ["LT UHT DEMI ECR FICTIF 1L", "LAITS ET DERIVES", 105, 0.5], ["OEUFS PLEIN AIR FICTIFS X6", "OEUFS", 189, -0.4], ["POMME FICTIVE VRAC", "FRUITS ET LEGUMES", 249, 1.6, true], ["CAFE MOULU FICTIF 250G", "EPICERIE", 399, 2.4], ["BAGUETTE FICTIVE", "BOULANGERIE", 95, 0]];
  const tickets = Array.from({ length: 9 }, (_, k): Ticket => {
    const age = 8 - k, date = new Date(Date.now() - age * 41 * 864e5).toISOString().slice(0, 10);
    const lines = [...goods.filter((_, i) => (i + k) % 3 || k === 8 || !k), [k > 5 ? "BISCUIT FICTIF 250G" : "BISCUIT FICTIF 300G", "BISCUITERIE", 215, 0.2] as [string, string, number, number]].map(([label, aisle, base, slope, kg = false], i) => { const unit = Math.round(base * (1 + (slope * k) / 100 * 1.4)), qty = kg ? 0.5 + ((k * 7) % 5) / 10 : 1 + ((k + i) % 2); return { aisle, label, qty, kg, unit, total: Math.round(unit * qty), off: k === 4 && i === 1 ? -30 : 0 }; });
    const sum = lines.reduce((a, l) => a + l.total + l.off, 0);
    return { id: String(k), store: k % 4 === 1 ? "BOURG INVENTE" : "VILLE FICTIVE", date, time: "10:5" + k, total: sum + (k === 2 ? 150 : 0), gap: k === 2 ? 150 : 0, file: "", hidden: false, edited: false, lines };
  }).reverse();
  return { folder: "Factures (exemple)", tickets, fixes: {}, notice: null };
})();
export async function coursesState(): Promise<CoursesData> { return isMac ? invoke("courses_state") : structuredClone(pantry); }
export async function coursesAdd(): Promise<{ added: number; known: number; failed: string[] }> { return isMac ? invoke("courses_add") : { added: 0, known: 1, failed: [] }; }
export async function coursesFix(label: string, fix: Fix | null): Promise<void> { if (isMac) await invoke("courses_fix", { label, fix }); else if (fix) pantry.fixes[label] = fix; }
export async function coursesEdit(id: string, lines: Line[]): Promise<void> { if (isMac) await invoke("courses_edit", { id, lines }); else { const t = pantry.tickets.find((x) => x.id === id)!; t.lines = lines; t.edited = true; t.gap = t.total - lines.reduce((a, l) => a + l.total + l.off, 0); } }
export async function coursesReread(id: string): Promise<void> { if (isMac) await invoke("courses_reread", { id }); else pantry.tickets.find((t) => t.id === id)!.edited = false; }
export async function coursesHide(id: string, hidden: boolean): Promise<void> { if (isMac) await invoke("courses_hide", { id, hidden }); else pantry.tickets.find((t) => t.id === id)!.hidden = hidden; }
export async function coursesShow(id: string): Promise<void> { if (isMac) await invoke("courses_show", { id }); }
/** Ouvre la fenêtre Courses U et efface SYNAPSE. */
export async function coursesSite(): Promise<void> { if (isMac) await invoke("courses_site"); }
export async function coursesLogout(): Promise<void> { if (isMac) await invoke("courses_logout"); }
export async function onCourses(cb: () => void): Promise<() => void> { return isMac ? (await import("@tauri-apps/api/event")).listen("courses", cb) : () => {}; }
export async function identityStatus(): Promise<{ stable: boolean; prepared: boolean }> { return isMac ? invoke("identity_status") : { stable: false, prepared: sample.prepared }; }
export async function identityCreate(): Promise<void> { if (isMac) await invoke("identity_create"); else { await pause(900); sample.prepared = true; } }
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
