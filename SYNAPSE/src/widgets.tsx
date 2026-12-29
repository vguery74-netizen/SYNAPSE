import { useCallback, useEffect, useRef, useState, type ReactNode } from "react";
import { BookOpen, CalendarDays, CandlestickChart, Check, FolderClosed, House, Mail, Newspaper, Package, Wallet, X, type LucideIcon } from "lucide-react";
import { adminGlance, adminState, agendaGlance, budgetGlance, colisDone, colisForget, colisGlance, colisHasKey, colisKey, colisOpen, hideWindow, homeScenes, isMac, koboGlance, mailGlance, news, openArticle, openMail, openWidget, runScene, stockGlance, type Access, type AdminData, type Agenda, type Article, type Glance, type KoboGlance, type Mails, type Parcel, type Parcels, type Stocks } from "./backend";
import { dues } from "./admin";
import type { AdminTab } from "./AdminPanel";
import { hour } from "./brief";
import { WIDGETS, type Config, type Feed, type WidgetId } from "./config";
import { aim, arrange, DEFAULT_LAYOUT, fits, rect, STEP, stretch, type Placed, type Slot } from "./layout";
import { Modal } from "./Modal";

const ICON: Record<WidgetId, LucideIcon> = { agenda: CalendarDays, mail: Mail, colis: Package, admin: FolderClosed, maison: House, budget: Wallet, bourse: CandlestickChart, kobo: BookOpen, actus: Newspaper };
/** Âge, en secondes, au-delà duquel un widget relit sa source quand SYNAPSE s'affiche. */
const AGE: Record<WidgetId, number> = { agenda: 60, mail: 120, colis: 600, admin: 900, maison: 300, kobo: 60, budget: 30, bourse: 120, actus: 900 };

export interface Data { agenda?: Agenda; mail?: Mails; colis?: Parcels; admin?: AdminData; maison?: string[]; kobo?: KoboGlance; budget?: Glance; bourse?: Stocks; actus?: Record<string, Article[]> }
type Errors = Partial<Record<WidgetId, string>>;
type Load = (id: WidgetId, how?: { ask?: boolean; open?: boolean; force?: boolean }) => Promise<void>;
export interface Desk { data: Data; errors: Errors; busy: ReadonlySet<WidgetId>; load: Load; loadAll: (force?: boolean, open?: boolean, only?: WidgetId[]) => Promise<void>; admin: (how?: { ask?: boolean; open?: boolean; mail?: boolean }) => Promise<void> }

/** Les données des widgets : gardées en mémoire seulement, relues quand SYNAPSE s'affiche, jamais quand il est masqué. */
export function useDesk(config: Config, on: boolean): Desk {
  const [data, setData] = useState<Data>({}), [errors, setErrors] = useState<Errors>({}), [busy, setBusy] = useState<ReadonlySet<WidgetId>>(new Set());
  const at = useRef<Partial<Record<WidgetId, number>>>({}), running = useRef(new Set<WidgetId>()), feeds = useRef(config.feeds);
  feeds.current = config.feeds;
  const load = useCallback<Load>(async (id, how = {}) => {
    const fresh = Date.now() - (at.current[id] ?? 0) < AGE[id] * 1000;
    if (running.current.has(id) || (fresh && !how.force && !how.ask && !how.open)) return;
    running.current.add(id); setBusy(new Set(running.current));
    try {
      const value = id === "agenda" ? await agendaGlance(how.ask) : id === "mail" ? await mailGlance(how.ask, how.open) : id === "colis" ? await colisGlance(how.ask, how.open) : id === "admin" ? await adminGlance(how.ask, how.open) : id === "maison" ? await homeScenes() : id === "kobo" ? await koboGlance() : id === "budget" ? await budgetGlance() : id === "bourse" ? await stockGlance()
        : await (async () => {
          const got = await Promise.allSettled(feeds.current.map(async (f) => [f.id, await news(f.id)] as const));
          const ok = got.flatMap((g) => (g.status === "fulfilled" ? [g.value] : []));
          if (!ok.length) throw new Error(feeds.current.length ? "Les médias ne répondent pas. Vérifiez la connexion à Internet." : "Aucune source. Ajoutez-en une dans les réglages des widgets.");
          return Object.fromEntries(ok);
        })();
      // Une grosse boîte se lit en plusieurs fois : la suite est demandée au prochain passage.
      at.current[id] = Date.now() - ((id === "colis" || id === "admin") && (value as Parcels | AdminData).more ? AGE[id] * 1000 : 0);
      setData((d) => ({ ...d, [id]: value })); setErrors((e) => ({ ...e, [id]: undefined }));
    } catch (e) {
      // Une erreur ne se répète pas en boucle : la source est retentée au même rythme que les autres.
      at.current[id] = Date.now();
      setData((d) => ({ ...d, [id]: undefined })); setErrors((x) => ({ ...x, [id]: e instanceof Error ? e.message : String(e) }));
    }
    running.current.delete(id); setBusy(new Set(running.current));
  }, []);
  const shown = config.widgets.join();
  const loadAll = useCallback(async (force = false, open = false, only?: WidgetId[]) => {
    await Promise.all((only ?? (shown.split(",").filter(Boolean) as WidgetId[])).map((id) => load(id, { force, open: open && (id === "mail" || id === "colis" || id === "admin") })));
  }, [shown, load]);
  useEffect(() => {
    if (!on) return;
    const go = () => { if (!document.hidden) void loadAll(); };
    go();
    const t = setInterval(go, 30_000); addEventListener("focus", go); document.addEventListener("visibilitychange", go);
    return () => { clearInterval(t); removeEventListener("focus", go); document.removeEventListener("visibilitychange", go); };
  }, [on, loadAll]);
  // Une source d'actualité modifiée est relue tout de suite.
  const urls = config.feeds.map((f) => f.url).join(), known = useRef(urls);
  useEffect(() => { if (known.current !== urls) { known.current = urls; void load("actus", { force: true }); } }, [urls, load]);
  /** Relit l'administratif après un changement, sans rouvrir Mail sauf demande. L'état de Mail et ses avis sont gardés. */
  const admin = useCallback(async (how: { ask?: boolean; open?: boolean; mail?: boolean } = {}) => {
    if (how.mail) { await load("admin", { ...how, force: true }); return; }
    const value = await adminState();
    setData((d) => ({ ...d, admin: d.admin ? { ...value, state: value.on ? d.admin.state : "ask" } : value })); setErrors((e) => ({ ...e, admin: undefined }));
  }, [load]);
  return { data, errors, busy, load, loadAll, admin };
}

const sender = (from: string) => from.replace(/\s*<[^>]*>\s*$/, "").replace(/^"|"$/g, "") || from;

const ASK = { agenda: "Vos rendez-vous d'aujourd'hui et de demain.", mail: "Vos mails non lus : expéditeur et objet.", colis: "Vos commandes en attente, d'après vos mails de commande et de livraison des 30 derniers jours, lus sur ce Mac." };
const STEPS: Record<Parcel["step"], string> = { ordered: "Commandé", prepared: "En préparation", shipped: "En chemin", out: "En livraison", pickup: "À retirer", problem: "Incident de livraison", returned: "Retourné à l'expéditeur", cancelled: "Annulé", delivered: "Livré" };
const TINT: Partial<Record<Parcel["step"], string>> = { out: "#86efac", pickup: "#fbbf24", problem: "#fda4af", returned: "#fda4af", delivered: "#86efac" };
/** L'heure pour aujourd'hui, sinon « hier » ou la date. */
const when = (at: number) => {
  const d = new Date(at * 1000), days = Math.round((new Date().setHours(0, 0, 0, 0) - new Date(d).setHours(0, 0, 0, 0)) / 864e5);
  return days <= 0 ? d.toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit" }) : days === 1 ? "hier" : d.toLocaleDateString("fr-FR", { day: "numeric", month: "short" });
};

const small = "h-9 rounded-full bg-white/12 px-4 text-[14px] hover:bg-white/20 disabled:opacity-45";
const line = "flex w-full items-baseline gap-2.5 rounded-lg py-1 text-left text-[14px] leading-snug text-white/85 hover:text-white";

export function Desktop({ config, desk, on, focus, say, leave, settings, admin, editing, edit, change }: { config: Config; desk: Desk; on: boolean; focus: WidgetId[] | null; say: (t: string, c?: string) => void; leave: () => Promise<void>; settings: () => void; admin: (tab: AdminTab) => void; editing: boolean; edit: (on: boolean) => void; change: (p: Partial<Pick<Config, "widgets" | "layout">>) => void }) {
  const { data, errors, busy, load } = desk, [topic, setTopic] = useState(config.feeds[0]?.id ?? ""), [scene, setScene] = useState<string | null>(null);
  // SYNAPSE couvre tout l'écran : il s'efface pour laisser voir ce qui vient de s'ouvrir.
  const attempt = (p: Promise<void>) => p.then(leave).catch((e) => say(String(e instanceof Error ? e.message : e), "#F43F5E"));
  const feed = config.feeds.find((f) => f.id === topic) ?? config.feeds[0];
  // La disposition d'avant, pour « Annuler ».
  const before = useRef<Pick<Config, "widgets" | "layout"> | null>(null);
  if (editing) before.current ??= { widgets: config.widgets, layout: config.layout }; else before.current = null;

  // L'accès à Calendrier ou à Mail se demande par un bouton : macOS ne pose aucune question à l'improviste.
  const gate = (id: "agenda" | "mail" | "colis", state: Access): ReactNode => ({
    ask: <><p className="text-[14px] text-white/70">{ASK[id]}</p><button className={`${small} mt-2`} disabled={busy.has(id)} onClick={() => void load(id, { ask: true })}>{id === "colis" && busy.has(id) ? "Lecture de Mail…" : "Activer"}</button></>,
    denied: <p className="text-[14px] text-white/70">Accès refusé. Autorisez SYNAPSE dans Réglages Système, Confidentialité et sécurité, {id === "agenda" ? "Calendriers" : "Automatisation"}.</p>,
    closed: <><p className="text-[14px] text-white/70">Mail est fermée.</p><button className={`${small} mt-2`} disabled={busy.has(id)} onClick={() => void load(id, { open: true })}>{busy.has(id) ? "Ouverture…" : "Ouvrir en arrière-plan"}</button></>,
    error: <p className="text-[14px] text-white/70">{id === "agenda" ? "Calendrier" : "Mail"} ne répond pas. Nouvel essai dans un instant.</p>,
    ok: null,
  })[state];

  // Un colis classé à la main reste annulable jusqu'à la prochaine lecture.
  const [gone, setGone] = useState<ReadonlySet<string>>(new Set());
  useEffect(() => setGone(new Set()), [data.colis]);
  const sort = (p: Parcel, done: boolean) => void colisDone(p.id, done).then(() => setGone((g) => { const next = new Set(g); if (done) next.add(p.id); else next.delete(p.id); return next; })).catch((e) => say(String(e), "#F43F5E"));

  // `z` est la place du contenu, en points. Chaque widget montre ce qui tient, du plus utile au moins utile ; le reste défile.
  const body: Record<WidgetId, (z: Room) => ReactNode> = {
    agenda: (z) => data.agenda && (data.agenda.state !== "ok" ? gate("agenda", data.agenda.state) : !data.agenda.events?.length ? <p className="text-[14px] text-white/70">Rien de prévu d'ici demain soir.</p>
      : data.agenda.events.slice(0, many(z.h, 27)).map((e, i) => <p key={i} className="flex items-baseline gap-2.5 py-1 text-[14px] leading-snug"><i className="size-2 shrink-0 self-center rounded-full" style={{ background: e.color }} aria-hidden /><span className="w-[52px] shrink-0 text-white/65 tabular-nums">{hour(e)}</span><span className="min-w-0 truncate text-white/90">{e.title}</span>{e.tomorrow && <span className="ml-auto shrink-0 text-[13px] text-white/55">demain</span>}</p>)),
    mail: (z) => data.mail && (data.mail.state !== "ok" ? gate("mail", data.mail.state) : !data.mail.unread ? <p className="text-[14px] text-white/70">Aucun mail non lu.</p>
      : data.mail.messages?.length ? data.mail.messages.slice(0, many(z.h, z.h < 96 ? 28 : 48)).map((m) => <button key={m.id} onClick={() => void attempt(openMail(m.id))} className="block w-full py-1 text-left hover:text-white"><span className="block truncate text-[14px] text-white/90">{m.subject}</span>{z.h >= 96 && <span className="block truncate text-[13px] text-white/60">{sender(m.from)}</span>}</button>) : <p className="text-[14px] text-white/70">Les mails non lus sont plus anciens.</p>),
    colis: (z) => {
      const c = data.colis; if (!c) return null;
      if (!c.parcels.length && c.state !== "ok") return gate("colis", c.state);
      const doubt = c.doubtful ? `${c.doubtful} mail${c.doubtful > 1 ? "s suspects écartés" : " suspect écarté"}` : null;
      const note = c.notice ?? (c.state === "closed" ? "Mail est fermée : la liste n'est pas à jour." : c.state !== "ok" ? "Mail n'est pas lisible : la liste n'est pas à jour." : c.more ? "Lecture des mails en cours…" : doubt);
      if (!c.parcels.length) return <><p className="text-[14px] text-white/70">{c.more ? "Lecture des mails en cours…" : "Aucun colis attendu."}</p>{doubt && <p className="mt-1 text-[13px] text-[#fbbf24]">{doubt}</p>}</>;
      return <>
        {note && z.h >= 70 && <p className="mb-0.5 truncate text-[13px] text-[#fbbf24]" title={note === doubt ? "Il se présente comme un transporteur, mais son adresse n'est pas la sienne." : note}>{note}</p>}
        {c.parcels.map((p) => gone.has(p.id) ? <p key={p.id} className="flex h-12 items-center justify-between text-[14px] text-white/60"><span className="truncate">{p.merchant} : classé</span><button className="shrink-0 px-2 text-[13px] text-white/85 hover:text-white" onClick={() => sort(p, false)}>Annuler</button></p>
          : <div key={p.id} className="flex h-12 items-center gap-1.5">
            <button className="min-w-0 flex-1 text-left hover:text-white" title={[p.label ?? STEPS[p.step], p.carrier, p.number].filter(Boolean).join(", ")} onClick={() => { if (!isMac) { say("Aperçu : le suivi officiel s'ouvrirait ici"); return; } void colisOpen(p.id).then(async (copied) => { if (copied) { say("Numéro copié : collez-le sur la page du transporteur"); await new Promise((r) => setTimeout(r, 900)); } await leave(); }).catch((e) => say(String(e), "#F43F5E")); }}>
              <span className="flex items-baseline gap-2"><span className="min-w-0 flex-1 truncate text-[14px] text-white/90">{p.merchant}</span><span className="shrink-0 text-[13px] text-white/55">{when(p.date)}</span></span>
              <span className="block truncate text-[13px]" style={{ color: TINT[p.step] ?? "rgb(255 255 255 / .65)" }}>{p.label || [STEPS[p.step], p.carrier].filter(Boolean).join(", ")}</span>
            </button>
            {p.step !== "delivered" && <button aria-label={`${p.merchant} : reçu`} title="Reçu, ou à ne plus suivre" onClick={() => sort(p, true)} className="grid size-8 shrink-0 place-items-center rounded-full text-white/50 hover:bg-white/12 hover:text-white"><Check size={16} strokeWidth={1.8} aria-hidden /></button>}
          </div>)}
      </>;
    },
    admin: () => {
      const a = data.admin; if (!a) return null;
      const list = dues(a), n = a.invoices.length, row = (key: string, tab: AdminTab, title: string, detail: string, tint?: string) => <button key={key} onClick={() => admin(tab)} className="block h-12 w-full text-left hover:text-white"><span className="block truncate text-[14px] text-white/90">{title}</span><span className="block truncate text-[13px]" style={{ color: tint ?? "rgb(255 255 255 / .65)" }}>{detail}</span></button>;
      if (!list.length && !n && !a.contracts.length && !a.duties.length && !a.folder) return <><p className="text-[14px] text-white/70">Factures, contrats et déclarations, au même endroit.</p><button className={`${small} mt-2`} onClick={() => admin("factures")}>Commencer</button></>;
      return <>
        {list.filter((d) => d.urgent).map((d) => row(d.key, d.tab, d.title, d.detail, "#fda4af"))}
        {!!n && row("factures", "factures", `${n} facture${n > 1 ? "s" : ""} à ranger`, [...new Set(a.invoices.map((i) => i.merchant))].join(", "))}
        {list.filter((d) => !d.urgent).map((d) => row(d.key, d.tab, d.title, d.detail, "#fbbf24"))}
        {!list.length && !n && <p className="text-[14px] text-white/70">Rien d'urgent.</p>}
        {a.state === "closed" && !n && <p className="text-[13px] text-white/55">Mail est fermée : factures non vérifiées.</p>}
      </>;
    },
    maison: () => data.maison && (data.maison.length ? <div className="flex flex-wrap gap-2">{data.maison.map((s) => <button key={s} className={small} disabled={!!scene} onClick={() => { setScene(s); void runScene(s).then(() => say(isMac ? `${s} : c'est fait` : `Aperçu : ${s} se lancerait ici`)).catch((e) => say(String(e), "#F43F5E")).finally(() => setScene(null)); }}>{scene === s ? "En cours…" : s}</button>)}</div>
      : <><p className="text-[14px] text-white/70">Rangez vos scènes dans un dossier « Maison » de Raccourcis.</p><button className={`${small} mt-2`} onClick={() => void attempt(openWidget("raccourcis"))}>Ouvrir Raccourcis</button></>),
    kobo: (z) => data.kobo && (data.kobo.state === "denied" ? <p className="text-[14px] text-white/70">Accès refusé. Autorisez SYNAPSE dans Réglages Système, Confidentialité et sécurité, Fichiers et dossiers.</p>
      : data.kobo.state === "closed" ? <p className="text-[14px] text-white/70">Aucune liseuse branchée.</p>
      : data.kobo.state !== "ok" ? <p className="text-[14px] text-white/70">La Kobo est occupée. Nouvel essai dans un instant.</p> : <>
        {data.kobo.reading && <><p className="truncate text-[14px] text-white/90">{data.kobo.reading.title}</p>{z.h >= 96 && <p className="truncate text-[13px] text-white/60">{data.kobo.reading.author}</p>}
          <div className="my-0.5 flex items-center gap-2.5"><div className="h-1.5 flex-1 overflow-hidden rounded-full bg-white/14"><div className="h-full rounded-full bg-[#10B981]" style={{ width: `${data.kobo.reading.percent}%` }} /></div><span className="text-[13px] text-white/75 tabular-nums">{data.kobo.reading.percent} %</span></div></>}
        {(z.h >= 70 || !data.kobo.reading) && <p className="text-[13px] text-white/60">{data.kobo.books} livre{data.kobo.books! > 1 ? "s" : ""}, {data.kobo.finished} terminé{data.kobo.finished! > 1 ? "s" : ""}{data.kobo.free ? `, ${(data.kobo.free / 1e9).toLocaleString("fr-FR", { maximumFractionDigits: 1 })} Go libres` : ""}</p>}
      </>),
    budget: (z) => {
      const b = data.budget; if (!b) return null;
      // La hauteur de chaque ligne, dans l'ordre d'importance.
      const next = b.next && `Prochaine charge : ${b.next}`, rows = [33, rowsOf(b.lead, z.w) * 18, b.perDay ? 21 : 0, next ? rowsOf(next, z.w) * 18 + 6 : 0], ok = rows.map((_, i) => rows.slice(0, i + 1).reduce((a, x) => a + x, 0) <= z.h);
      const left = z.h - rows.reduce((a, x) => a + x, 0), alerts = left >= 26 ? b.alerts.slice(0, many(left, 26)) : [], more = b.alerts.length - alerts.length;
      return <>
        {ok[1] && <p className="text-[13px] leading-[18px] text-white/65">{b.lead}</p>}
        <p className={`text-[26px] leading-[33px] font-medium tabular-nums ${b.isNegative ? "text-[#fda4af]" : ""}`}>{b.amount}</p>
        {ok[2] && b.perDay && <p className="text-[14px] text-white/80 tabular-nums">{b.perDay}</p>}
        {ok[3] && b.next && <p className="mt-1.5 text-[13px] leading-[18px] text-white/65">Prochaine charge : <span className="text-white/85">{b.next}</span></p>}
        {alerts.map((a, i) => <p key={a} className="mt-1.5 truncate text-[13px] text-[#fbbf24]">{a}{i === alerts.length - 1 && more > 0 && ` et ${more} autre${more > 1 ? "s" : ""}`}</p>)}
      </>;
    },
    bourse: (z) => {
      const b = data.bourse; if (!b) return null;
      const gain = b.gain && `${b.gain} depuis l'ouverture`, top = 33 + (gain ? rowsOf(gain, z.w, 7.4) * 21 : 0) + (b.isPartial ? 20 : 0), dated = !!b.date && z.h >= top + 24, left = z.h - top - (dated ? 24 : 0) - 4;
      return <>
        <p className="text-[26px] leading-[33px] font-medium tabular-nums">{b.value}</p>
        {b.gain && <p className="text-[14px] text-white/80 tabular-nums">{b.gain} <span className="text-white/60">depuis l'ouverture</span></p>}
        {b.isPartial && <p className="text-[13px] text-[#fbbf24]">Valeur incomplète : il manque des cours.</p>}
        {left >= 25 && <div className="mt-1">{b.moves.slice(0, many(left, 25)).map((m) => <p key={m.name} className="flex justify-between gap-3 py-0.5 text-[14px]"><span className="min-w-0 truncate text-white/80">{m.name}</span><span className={`shrink-0 tabular-nums ${m.isDown ? "text-[#fda4af]" : "text-[#86efac]"}`}>{m.change}</span></p>)}</div>}
        {dated && <p className="mt-1 truncate text-[13px] text-white/55">Cours du {b.date}, relevés par {b.source}</p>}
      </>;
    },
    actus: (z) => data.actus && feed && <>
      <div role="group" aria-label="Sujet" className="mb-1.5 flex gap-1 overflow-x-auto [scrollbar-width:none]">{config.feeds.map((f) => <button key={f.id} aria-pressed={f.id === feed.id} onClick={() => setTopic(f.id)} className={`h-8 shrink-0 rounded-full px-2.5 text-[13px] whitespace-nowrap ${f.id === feed.id ? "bg-white/14 text-white" : "text-white/65 hover:text-white"}`}>{f.name}</button>)}</div>
      {data.actus[feed.id]?.slice(0, many(z.h - 38, 48)).map((a, i) => <button key={i} className={line} onClick={() => (a.link ? void attempt(openArticle(a.link)) : say("Aperçu : l'article s'ouvrirait ici"))}><span className="line-clamp-2">{a.title}</span></button>) ?? <p className="text-[14px] text-white/70">Ce média ne répond pas.</p>}
      {(z.h - 38) % 48 >= 24 && <p className="mt-1 truncate text-[13px] text-white/55">{source(feed)}</p>}
    </>,
  };

  // --- La disposition : la grille de layout.ts, et le mode « personnaliser » ---
  const [view, setView] = useState([innerWidth, innerHeight]), [w, h] = view, free = w >= 1024;
  useEffect(() => { const f = () => setView([innerWidth, innerHeight]); addEventListener("resize", f); return () => removeEventListener("resize", f); }, []);
  const [held, setHeld] = useState<{ dx: number; dy: number; slot: Slot } | null>(null), from = useRef<{ x: number; y: number; at: Placed; edges: string } | null>(null);
  const tools = config.tools.length, first = (slot: Slot) => [slot, ...config.layout.filter((s) => s.id !== slot.id)];
  const shown = (s: Slot) => config.widgets.includes(s.id) || !!focus?.includes(s.id);
  const layout = (held ? first(held.slot) : config.layout).filter(shown).sort((a, b) => +config.widgets.includes(b.id) - +config.widgets.includes(a.id));
  const { placed, missing } = arrange(layout, w, h, tools);

  /** Garde une disposition, sauf si un widget n'y a plus de place. */
  const keep = (slots: Slot[], widgets = config.widgets) => {
    const next = arrange(slots.filter((s) => widgets.includes(s.id)), w, h, tools);
    const lost = next.missing.filter((id) => !missing.includes(id));
    if (lost.length) { say(`Pas assez de place : ${WIDGETS.filter((x) => lost.includes(x.id)).map((x) => x.name).join(", ")}. Réduisez ou masquez un widget.`, "#F59E0B"); return; }
    const at = new Map(next.placed.map((p) => [p.id, p.slot]));
    change({ widgets, layout: slots.map((s) => at.get(s.id) ?? s) });
  };
  /** Un widget s'agrandit tant qu'il ne sort pas de l'écran et que les autres trouvent une place. */
  const roomy = (slot: Slot) => fits(first(slot).filter(shown), w, h, tools, missing.length);
  const step = (p: Placed, key: string, size: boolean) => {
    const d = ({ ArrowUp: [0, -STEP], ArrowDown: [0, STEP], ArrowLeft: [-STEP, 0], ArrowRight: [STEP, 0] } as Record<string, number[]>)[key];
    if (d && size) { const slot = stretch(p.slot, p.slot.side === "left" ? "se" : "sw", p.slot.side === "left" ? d[0] : -d[0], d[1]); if (roomy(slot)) keep(first(slot)); }
    else if (d) keep(first(aim(p.slot, p.x + d[0], p.y + d[1], w)));
    return !!d;
  };

  const card = (p: Placed) => {
    const id = p.id, Icon = ICON[id], dim = focus && !focus.includes(id), info = WIDGETS.find((x) => x.id === id)!, mine = held?.slot.id === id, moving = mine && !from.current?.edges;
    const count = id === "mail" && data.mail?.state === "ok" ? data.mail.unread : id === "colis" ? data.colis?.parcels.filter((p) => !gone.has(p.id) && !["delivered", "returned", "cancelled"].includes(p.step)).length : id === "admin" && data.admin ? dues(data.admin).length + data.admin.invoices.length : 0;
    const x = moving ? from.current!.at.x + held!.dx : p.x, y = moving ? from.current!.at.y + held!.dy : p.y;
    const drop = () => { if (held) keep(first(held.slot)); from.current = null; setHeld(null); };
    return (
      <section key={id} aria-label={editing ? `${info.name}. Flèches pour déplacer, Majuscule et flèches pour changer la taille.` : info.name} aria-busy={busy.has(id)} tabIndex={editing ? 0 : undefined}
        onContextMenu={(e) => { e.preventDefault(); if (free) edit(true); else settings(); }}
        onKeyDown={(e) => { if (editing && e.target === e.currentTarget && step(p, e.key, e.shiftKey)) e.preventDefault(); }}
        onPointerDown={(e) => { if (!editing || !free || e.button !== 0 || (e.target as HTMLElement).closest("[data-tool]")) return; e.currentTarget.setPointerCapture(e.pointerId); from.current = { x: e.clientX, y: e.clientY, at: p, edges: (e.target as HTMLElement).dataset.edge ?? "" }; setHeld({ dx: 0, dy: 0, slot: p.slot }); }}
        onPointerMove={(e) => { const f = from.current; if (!mine || !f) return; const dx = e.clientX - f.x, dy = e.clientY - f.y; if (!f.edges) { setHeld({ dx, dy, slot: aim(f.at.slot, f.at.x + dx, f.at.y + dy, w) }); return; } const slot = stretch(f.at.slot, f.edges, dx, dy); if (roomy(slot)) setHeld({ dx, dy, slot }); }}
        onPointerUp={() => mine && drop()} onPointerCancel={() => { from.current = null; setHeld(null); }}
        style={{ width: p.w, height: p.h, ...(free ? { transform: `translate3d(${x}px,${y}px,0) scale(${moving ? 1.03 : 1})` } : {}), touchAction: editing && free ? "none" : undefined }}
        className={`glass pointer-events-auto flex shrink-0 flex-col rounded-[24px] px-4.5 py-3 lg:absolute lg:top-0 lg:left-0 max-lg:relative max-lg:max-w-[86vw] max-lg:snap-center ${mine ? `z-20 !border-white/50 ${moving ? "cursor-grabbing" : ""} transition-none` : "transition-[transform,opacity,border-color,width,height] duration-500 ease-syn"} ${editing && !mine ? "cursor-grab !border-white/28" : ""} ${dim ? "opacity-25" : ""} ${focus && !dim ? "!border-white/30" : ""}`}>
        <button onClick={() => (id === "admin" ? admin("factures") : void attempt(openWidget(id)))} disabled={id === "actus" || editing} tabIndex={editing ? -1 : undefined} title={id === "actus" || editing ? undefined : `Ouvrir ${info.app}`} className={`mb-1 flex h-6 w-full shrink-0 items-center gap-2 text-[14px] text-white/75 enabled:hover:text-white ${editing ? "pointer-events-none" : ""}`}>
          <Icon size={16} strokeWidth={1.6} aria-hidden />{info.name}{!!count && !editing && <span className="ml-auto rounded-full bg-white/14 px-2 text-[13px] text-white tabular-nums">{count}</span>}
        </button>
        <div inert={editing} className={`min-h-0 flex-1 overflow-y-auto [scrollbar-width:none] ${editing ? "opacity-45" : ""}`}>{errors[id] ? <p className="text-[14px] text-white/70">{errors[id]}</p> : body[id]({ w: p.w - 38, h: p.h - 54 }) ?? <p className="text-[14px] text-white/55">Lecture…</p>}</div>
        {editing && <>
          <button data-tool aria-label={`Masquer ${info.name}`} title="Masquer" onClick={() => change({ widgets: config.widgets.filter((x) => x !== id) })} className="absolute top-2 right-2.5 z-10 grid size-8 place-items-center rounded-full bg-white/12 text-white/85 hover:bg-white/25"><X size={15} strokeWidth={1.8} aria-hidden /></button>
          {free && EDGES.map(([edge, place, grip]) => <i key={edge} data-edge={edge} aria-hidden className={`absolute grid place-items-center ${place}`}>{grip && <i className={`pointer-events-none rounded-full bg-white/60 ${grip}`} />}</i>)}
        </>}
      </section>
    );
  };
  const ghost = held && !from.current?.edges && placed.find((p) => p.id === held.slot.id), hidden = WIDGETS.filter((x) => !config.widgets.includes(x.id));
  return (
    <div className={`fade pointer-events-none absolute inset-0 ${editing ? "z-[22]" : "z-[5]"} max-lg:pointer-events-auto max-lg:top-auto max-lg:bottom-[150px] max-lg:flex max-lg:snap-x max-lg:items-end max-lg:gap-3 max-lg:overflow-x-auto max-lg:px-6 ${on ? "" : "gone"}`}>
      {ghost && <div aria-hidden className="absolute top-0 left-0 rounded-[24px] border border-dashed border-white/45 bg-white/5" style={{ width: ghost.w, height: ghost.h, transform: `translate3d(${ghost.x}px,${ghost.y}px,0)` }} />}
      {/* L'ordre des éléments ne change jamais : un widget pris en main garde son élément, donc son pointeur. */}
      {(free ? [...placed] : layout.map((s) => ({ id: s.id, slot: s, ...rect(s, w), x: 0, y: 0 }))).sort((a, b) => ORDER.indexOf(a.id) - ORDER.indexOf(b.id)).map(card)}
      {editing && free && (
        <div className="pointer-events-none absolute inset-x-0 top-[76px] flex justify-center">
          <section aria-label="Personnaliser les widgets" className="glass rise pointer-events-auto w-[326px] rounded-[26px] !bg-[#111726] px-3 py-3.5 text-center">
            <p className="text-[16px]">Glissez pour déplacer</p><p className="text-[13px] text-white/65">Tirez un bord ou un coin pour agrandir</p>
            {!!hidden.length && <div className="mt-3 flex flex-wrap justify-center gap-2">{hidden.map((x) => <button key={x.id} onClick={() => keep(config.layout, [...config.widgets, x.id])} className={small}>+ {x.name}</button>)}</div>}
            {!!missing.length && <p className="mt-3 text-[13px] text-[#fbbf24]">Sans place sur cet écran : {WIDGETS.filter((x) => missing.includes(x.id)).map((x) => x.name).join(", ")}</p>}
            <div className="mt-3 flex justify-center gap-2">
              <button onClick={() => change({ layout: DEFAULT_LAYOUT, widgets: WIDGETS.map((x) => x.id) })} className={small}>Réinitialiser</button>
              <button onClick={() => { if (before.current) change(before.current); edit(false); }} className={small}>Annuler</button>
              <button onClick={() => edit(false)} className="h-9 rounded-full bg-white/90 px-4 text-[14px] font-medium text-[#05070d] hover:bg-white">Terminé</button>
            </div>
          </section>
        </div>
      )}
    </div>
  );
}

/** Les prises pour changer la taille : quatre bords et quatre coins. */
const EDGES: [string, string, string?][] = [
  ["n", "inset-x-5 -top-1.5 h-3.5 cursor-ns-resize", "h-1 w-9"], ["s", "inset-x-5 -bottom-1.5 h-3.5 cursor-ns-resize", "h-1 w-9"],
  ["w", "inset-y-5 -left-1.5 w-3.5 cursor-ew-resize", "h-9 w-1"], ["e", "inset-y-5 -right-1.5 w-3.5 cursor-ew-resize", "h-9 w-1"],
  ["nw", "-top-1.5 -left-1.5 size-6 cursor-nwse-resize"], ["ne", "-top-1.5 -right-1.5 size-4 cursor-nesw-resize"], ["sw", "-bottom-1.5 -left-1.5 size-6 cursor-nesw-resize"], ["se", "-right-1.5 -bottom-1.5 size-6 cursor-nwse-resize"],
];
interface Room { w: number; h: number }
/** Combien de lignes d'une hauteur donnée tiennent, une au moins. */
const many = (height: number, one: number) => Math.max(1, Math.floor(height / one));
/** Combien de lignes prendra un texte, d'après sa longueur. */
const rowsOf = (text: string, width: number, letter = 6.6) => Math.ceil((text.length * letter) / Math.max(1, width));
const ORDER = WIDGETS.map((x) => x.id);

const source = (f: Feed) => { try { return new URL(f.url).hostname.replace(/^www\./, ""); } catch { return ""; } };

/** Choisir les widgets affichés et les sources d'actualité. */
export function WidgetsPanel({ config, close, place, change, reload }: { reload: (id: WidgetId) => void; config: Config; close: () => void; place: () => void; change: (p: Partial<Pick<Config, "widgets" | "feeds">>) => void }) {
  const [urls, setUrls] = useState(() => Object.fromEntries(config.feeds.map((f) => [f.id, f.url]))), [error, setError] = useState<string | null>(null);
  const submit = () => {
    const bad = config.feeds.find((f) => { try { return new URL(urls[f.id].trim()).protocol !== "https:"; } catch { return true; } });
    if (bad) { setError(`${bad.name} : l'adresse du flux doit commencer par https://.`); return; }
    if (config.feeds.some((f) => f.url !== urls[f.id].trim())) change({ feeds: config.feeds.map((f) => ({ ...f, url: urls[f.id].trim() })) });
    close();
  };
  return (
    <Modal title="Widgets" close={close}>
      <form onSubmit={(e) => { e.preventDefault(); submit(); }}>
        <div className="mb-5 grid grid-cols-2 gap-2">{WIDGETS.map((w) => { const on = config.widgets.includes(w.id), Icon = ICON[w.id]; return <button type="button" key={w.id} role="switch" aria-checked={on} onClick={() => change({ widgets: on ? config.widgets.filter((x) => x !== w.id) : [...config.widgets, w.id] })} className={`flex h-11 items-center gap-2.5 rounded-full border px-4 text-[15px] ${on ? "border-white/40 bg-white/12 text-white" : "border-white/12 text-white/65 hover:text-white"}`}><Icon size={17} strokeWidth={1.6} aria-hidden />{w.name}</button>; })}</div>
        {innerWidth >= 1024 && <button type="button" onClick={place} className="mb-5 h-11 w-full rounded-full bg-white/12 text-[15px] hover:bg-white/20">Déplacer et redimensionner</button>}
        {config.feeds.map((f) => <label key={f.id} className="mb-3 grid gap-1.5 text-[13px] text-white/70">{f.name}, adresse du flux RSS<input className="field" type="text" inputMode="url" spellCheck={false} value={urls[f.id]} onChange={(e) => { setUrls({ ...urls, [f.id]: e.target.value }); setError(null); }} /></label>)}
        {config.widgets.includes("colis") && <ParcelSettings changed={() => reload("colis")} />}
        {error && <p role="alert" className="mb-3 text-[14px] text-[#fda4af]">{error}</p>}
        <p className="mb-4 text-[13px] text-white/65">Seules les actualités passent par Internet, et les numéros de colis si vous ajoutez une clé La Poste. Agenda, mails et montants restent sur ce Mac.</p>
        <div className="flex justify-end"><button className="h-11 rounded-full bg-white/90 px-5 text-[15px] font-medium text-[#05070d] hover:bg-white">Terminé</button></div>
      </form>
    </Modal>
  );
}

/** La clé La Poste et l'effacement du suivi. La clé va droit dans le trousseau : elle n'est jamais relue ici. */
function ParcelSettings({ changed }: { changed: () => void }) {
  const [has, setHas] = useState<boolean | null>(null), [key, setKey] = useState(""), [note, setNote] = useState<string | null>(null), [sure, setSure] = useState(false);
  useEffect(() => { void colisHasKey().then(setHas).catch(() => setHas(false)); }, []);
  const keep = (value: string) => void colisKey(value).then(() => { setKey(""); setHas(!!value); setNote(value ? "Clé rangée dans le trousseau." : "Clé retirée."); changed(); }).catch((e) => setNote(String(e)));
  return (
    <fieldset className="mb-4 rounded-[20px] border border-white/12 p-4">
      <legend className="px-1.5 text-[14px]">Colis</legend>
      {has ? <p className="flex items-center justify-between gap-3 text-[14px] text-white/80">Suivi direct La Poste actif<button type="button" className={small} onClick={() => keep("")}>Retirer la clé</button></p> : <>
        <label className="grid gap-1.5 text-[13px] text-white/70">Clé La Poste, facultative : statut direct des Colissimo et Chronopost<input className="field" type="password" autoComplete="off" spellCheck={false} value={key} onChange={(e) => { setKey(e.target.value); setNote(null); }} onKeyDown={(e) => { if (e.key === "Enter") { e.preventDefault(); if (key.trim()) keep(key.trim()); } }} /></label>
        <div className="mt-2.5 flex flex-wrap gap-2"><button type="button" className={small} disabled={!key.trim()} onClick={() => keep(key.trim())}>Enregistrer la clé</button><button type="button" className={small} onClick={() => void openArticle("https://developer.laposte.fr").then(hideWindow).catch((e) => setNote(String(e)))}>Obtenir une clé</button></div></>}
      <button type="button" className="mt-3 text-[13px] text-white/65 underline decoration-white/30 underline-offset-4 hover:text-white" onClick={() => { if (!sure) { setSure(true); return; } void colisForget().then(() => { setSure(false); setHas(false); setNote("Suivi effacé. Vos mails n'ont pas été touchés."); changed(); }).catch((e) => setNote(String(e))); }}>{sure ? "Confirmer : effacer le suivi et la clé" : "Effacer le suivi des colis"}</button>
      {note && <p role="status" className="mt-2 text-[13px] text-white/80">{note}</p>}
    </fieldset>
  );
}
