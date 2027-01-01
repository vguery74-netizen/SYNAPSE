import { useCallback, useEffect, useMemo, useState, type ReactNode } from "react";
import { ChevronDown, FileText, Plus, Undo2, X } from "lucide-react";
import { day, euros } from "./admin";
import { adminFolder, coursesAdd, coursesFix, coursesHide, coursesLogout, coursesShow, coursesSite, coursesState, hideWindow, isMac, onCourses, type CoursesData, type Fix, type Ticket } from "./backend";
import { plain } from "./config";
import { basket, change, nameOf, percent, products, shrunk, sizeText, unitOf, worth, type Buy, type Product, type Span, type Unit } from "./courses";
import { Modal } from "./Modal";

const small = "h-9 shrink-0 rounded-full bg-white/12 px-4 text-[14px] hover:bg-white/20 disabled:opacity-45";
const strong = "h-9 shrink-0 rounded-full bg-white/90 px-4 text-[14px] font-medium text-[#05070d] hover:bg-white disabled:opacity-45";
const quiet = "grid size-9 shrink-0 place-items-center rounded-full text-white/60 hover:bg-white/12 hover:text-white";
const SPANS: [Span, string][] = [[3, "3 mois"], [12, "1 an"], [0, "Tout"]];
const color = (rate: number) => (Math.abs(rate) < 0.0005 ? "rgb(255 255 255 / .6)" : rate > 0 ? "#fda4af" : "#86efac");
type Run = (name: string, work: () => Promise<unknown>) => Promise<void>;

/** Les tickets de caisse et le prix de chaque article. Tout reste sur ce Mac et dans le dossier des factures. */
export function CoursesPanel({ close, say }: { close: () => void; say: (t: string, c?: string) => void }) {
  const [data, setData] = useState<CoursesData | null>(null), [tab, setTab] = useState<"prix" | "tickets">("prix"), [busy, setBusy] = useState<string | null>(null), [error, setError] = useState<string | null>(null);
  const run: Run = async (name, work) => { setBusy(name); setError(null); try { await work(); } catch (e) { setError(String(e instanceof Error ? e.message : e)); } setBusy(null); };
  const reload = useCallback(async () => { setData(await coursesState()); }, []);
  useEffect(() => {
    void run("load", reload);
    // La fenêtre Courses U vient de ranger un ticket.
    let stop = () => {}, gone = false; void onCourses(() => void reload().catch(() => {})).then((f) => { if (gone) f(); else stop = f; });
    return () => { gone = true; stop(); };
  }, [reload]);
  const add = () => run("add", async () => {
    const r = await coursesAdd(); await reload(); const n = r.added + r.known + r.failed.length; if (!n) return;
    say(r.added ? `${r.added} ticket${r.added > 1 ? "s rangés" : " rangé"}${r.known ? `, ${r.known} déjà là` : ""}` : r.known ? "Déjà rangé" : "Aucun ticket lisible");
    if (r.failed.length) setError(`Ce ne sont pas des tickets de caisse U lisibles : ${r.failed.slice(0, 3).join(", ")}${r.failed.length > 3 ? "…" : ""}`);
  });
  const site = () => run("site", async () => { if (!isMac) { say("Aperçu : Courses U s'ouvrirait ici"); return; } await coursesSite(); });
  const none = !data?.tickets.length;
  return (
    <Modal title="Courses" close={close} size="large">
      <div className="mb-4 flex flex-wrap items-center gap-1.5">
        <div role="tablist" aria-label="Courses" className="mr-auto flex gap-1.5">{([["prix", "Prix"], ["tickets", "Tickets"]] as const).map(([id, name]) => <button key={id} role="tab" aria-selected={tab === id} onClick={() => setTab(id)} className={`h-10 rounded-full px-4 text-[15px] ${tab === id ? "bg-white/14 text-white" : "text-white/65 hover:text-white"}`}>{name}</button>)}</div>
        {data?.folder && !none && <><button className={small} disabled={!!busy} onClick={() => void add()}><Plus size={15} strokeWidth={1.8} className="-mt-0.5 mr-1 inline" aria-hidden />{busy === "add" ? "Lecture…" : "Ajouter des PDF"}</button><button className={strong} disabled={!!busy} onClick={() => void site()}>Ouvrir Courses U</button></>}
      </div>
      {(error ?? data?.notice) && <p role="alert" className="mb-3 text-[14px] text-[#fda4af]">{error ?? data?.notice}</p>}
      <div className="h-[min(540px,58vh)] overflow-y-auto pr-1">
        {!data ? <p className="text-[15px] text-white/65">{busy ? "Lecture des tickets…" : "Les tickets n'ont pas pu être lus."}</p>
          : !data.folder ? <Start text="Choisissez le dossier où vos factures sont rangées. SYNAPSE y crée un sous-dossier « Courses » pour vos tickets, sans toucher au reste."><button className={strong} disabled={!!busy} onClick={() => void run("folder", async () => { if (await adminFolder()) await reload(); })}>Choisir le dossier</button></Start>
          : none ? <Start text="Connectez-vous à Courses U et téléchargez vos tickets : chacun est rangé et lu tout seul. Vous en avez déjà sur ce Mac ? Ajoutez les PDF."><button className={strong} disabled={!!busy} onClick={() => void site()}>Ouvrir Courses U</button><button className={small} disabled={!!busy} onClick={() => void add()}>{busy === "add" ? "Lecture…" : "Ajouter des PDF"}</button></Start>
          : tab === "prix" ? <Prices data={data} run={run} reload={reload} />
          : <Tickets data={data} busy={busy} run={run} reload={reload} say={say} />}
      </div>
      <div className="mt-4 flex justify-end"><button onClick={close} className="h-11 rounded-full px-4 text-[15px] text-white/70 hover:bg-white/8">Fermer</button></div>
    </Modal>
  );
}
const Start = ({ text, children }: { text: string; children: ReactNode }) => <div className="grid h-full place-content-center justify-items-center gap-5 text-center"><p className="max-w-[46ch] text-[15px] leading-relaxed text-white/75">{text}</p><div className="flex gap-2">{children}</div></div>;

function Prices({ data, run, reload }: { data: CoursesData; run: Run; reload: () => Promise<void> }) {
  const [span, setSpan] = useState<Span>(12), [query, setQuery] = useState(""), [open, setOpen] = useState<string | null>(null);
  const all = useMemo(() => products(data.tickets, data.fixes), [data]), whole = useMemo(() => basket(all, span), [all, span]);
  const list = useMemo(() => {
    const q = plain(query.trim()), last = (p: Product) => p.buys.at(-1)!.date;
    return all.filter((p) => !q || plain(`${p.name} ${p.label} ${p.aisle}`).includes(q)).map((p) => ({ p, c: change(p, span), small: shrunk(p, all) }))
      .sort((a, b) => (a.c && b.c ? Math.abs(b.c.rate) - Math.abs(a.c.rate) : +!!b.c - +!!a.c) || last(b.p).localeCompare(last(a.p)) || a.p.name.localeCompare(b.p.name));
  }, [all, span, query]);
  const lacking = all.filter((p) => !unitOf(p)).length, first = list.findIndex((x) => !x.c);
  return <>
    <div className="flex flex-wrap items-end justify-between gap-3">
      <div><p className="text-[14px] text-white/65">Votre panier habituel</p>
        {whole ? <p className="flex items-baseline gap-2.5"><span className="text-[32px] leading-tight font-medium tabular-nums">{percent(whole.rate)}</span><span className="text-[14px] text-white/65">sur {whole.count} article{whole.count > 1 ? "s" : ""} racheté{whole.count > 1 ? "s" : ""}</span></p>
          : <p className="mt-1 max-w-[44ch] text-[15px] text-white/85">L'évolution apparaît dès qu'un même article figure sur deux tickets de dates différentes.</p>}</div>
      <div role="group" aria-label="Période" className="flex rounded-full bg-white/5 p-1">{SPANS.map(([v, n]) => <button key={v} aria-pressed={span === v} onClick={() => setSpan(v)} className={`h-8 rounded-full px-3.5 text-[13px] ${span === v ? "bg-white/14 text-white" : "text-white/65 hover:text-white"}`}>{n}</button>)}</div>
    </div>
    <input className="field mt-4" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Chercher un article ou un rayon" aria-label="Chercher un article" spellCheck={false} />
    {!!lacking && !query && <p className="mt-2 text-[13px] text-white/60">{lacking} article{lacking > 1 ? "s" : ""} sans contenance lisible : indiquez-la pour obtenir le prix au kilo ou au litre.</p>}
    <div className="mt-2">{list.slice(0, 400).map(({ p, c, small }, i) => <div key={p.key}>
      {i === first && i > 0 && <p className="mt-4 mb-1 text-[13px] text-white/55">Sans comparaison sur cette période</p>}
      <div className="border-b border-white/8">
        <button aria-expanded={open === p.key} onClick={() => setOpen(open === p.key ? null : p.key)} className="flex w-full items-center gap-3 py-2 text-left">
          <span className="min-w-0 flex-1"><span className="block truncate text-[15px] text-white/90">{p.name}</span><span className="block truncate text-[13px] text-white/60">{[p.weighed ? "au poids" : p.size ? sizeText(p.size) : "contenance à préciser", `${euros(p.buys.at(-1)!.price)}${p.weighed ? " le kilo" : ""}`, day(p.buys.at(-1)!.date)].join(", ")}{small && <span className="text-[#fbbf24]">, format réduit ({sizeText(small.size!)} avant)</span>}</span></span>
          <span className="shrink-0 text-right"><span className="block text-[15px] text-white/90 tabular-nums">{per(p, p.buys.at(-1)!)}</span>{c && <span className="block text-[13px] tabular-nums" style={{ color: color(c.rate) }}>{percent(c.rate)}</span>}</span>
          <ChevronDown size={16} strokeWidth={1.7} className={`shrink-0 text-white/45 transition-transform duration-300 ${open === p.key ? "rotate-180" : ""}`} aria-hidden />
        </button>
        {open === p.key && <Detail product={p} save={(fix) => run("fix", async () => { await coursesFix(p.key, fix); await reload(); })} />}
      </div>
    </div>)}</div>
    {!list.length && <p className="mt-3 text-[14px] text-white/65">Aucun article à ce nom.</p>}
  </>;
}
const per = (p: Product, b: Buy) => { const u = unitOf(p); return u && b.per !== null ? `${euros(b.per)}/${u}` : euros(b.price); };

function Detail({ product: p, save }: { product: Product; save: (fix: Fix | null) => void }) {
  const [edit, setEdit] = useState(false), days = new Set(p.buys.map((b) => b.date)).size;
  return <div className="mb-3 rounded-[18px] border border-white/10 bg-white/4 px-4 py-3">
    {days > 1 ? <Curve product={p} /> : <p className="text-[14px] text-white/70">Un seul relevé pour l'instant, le {day(p.buys[0].date)}.</p>}
    <div className="mt-2 flex items-center justify-between gap-3"><p className="min-w-0 truncate text-[13px] text-white/55">{p.label}, {p.aisle.toLowerCase()}. {p.buys.length} achat{p.buys.length > 1 ? "s" : ""}, {euros(p.buys.reduce((a, b) => a + b.paid, 0))} en tout</p>{!edit && <button className={small} onClick={() => setEdit(true)}>Corriger</button>}</div>
    {edit && <Correct product={p} cancel={() => setEdit(false)} save={(f) => { setEdit(false); save(f); }} />}
  </div>;
}

function Correct({ product: p, cancel, save }: { product: Product; cancel: () => void; save: (fix: Fix | null) => void }) {
  const little = !!p.size && p.size.unit !== "pièce" && p.size.n < 1, units: [string, number, Unit][] = [["g", 0.001, "kg"], ["kg", 1, "kg"], ["cL", 0.01, "L"], ["L", 1, "L"], ["pièces", 1, "pièce"]];
  const start = p.size ? units.findIndex(([, f, u]) => u === p.size!.unit && (u === "pièce" || (f < 1) === little)) : 0;
  const [name, setName] = useState(p.name), [pick, setPick] = useState(start), [n, setN] = useState(p.size ? String(Math.round((p.size.n / units[start][1]) * 1000) / 1000).replace(".", ",") : ""), [bad, setBad] = useState(false);
  return <form className="mt-3 flex flex-wrap items-end gap-2" onSubmit={(e) => { e.preventDefault(); const v = n.trim() ? Number(n.replace(/\s/g, "").replace(",", ".")) : 0, size = v * units[pick][1]; if (!Number.isFinite(v) || v < 0 || size > 1000) { setBad(true); return; } save({ name: name.trim() === nameOf(p.label) ? "" : name.trim(), n: size, unit: v ? units[pick][2] : "" }); }}>
    <label className="grid min-w-[180px] flex-1 gap-1 text-[13px] text-white/70">Nom<input className="field" value={name} maxLength={80} onChange={(e) => setName(e.target.value)} /></label>
    {!p.weighed && <><label className="grid w-[110px] gap-1 text-[13px] text-white/70">Contenance<input className="field" inputMode="decimal" aria-invalid={bad} value={n} onChange={(e) => { setN(e.target.value); setBad(false); }} placeholder="500" /></label>
      <label className="grid w-[104px] gap-1 text-[13px] text-white/70">Unité<select className="field" value={pick} onChange={(e) => setPick(Number(e.target.value))}>{units.map(([t], i) => <option key={t} value={i}>{t}</option>)}</select></label></>}
    <span className="flex h-[42px] items-center gap-2"><button type="button" className={small} onClick={cancel}>Annuler</button><button className={strong}>Enregistrer</button></span>
    {bad && <p role="alert" className="w-full text-[13px] text-[#fda4af]">Cette contenance n'est pas lisible.</p>}
  </form>;
}

/** Le prix en escalier : il vaut jusqu'au relevé suivant. Un point creux signale une remise ce jour-là. */
function Curve({ product: p }: { product: Product }) {
  const [at, setAt] = useState<number | null>(null), W = 640, H = 132, left = 8, right = 92, top = 22, bottom = 24;
  const buys = p.buys.filter((b, i) => i === p.buys.length - 1 || b.date !== p.buys[i + 1].date), t = (b: Buy) => Date.parse(`${b.date}T12:00:00Z`), values = buys.map(worth);
  const min = Math.min(...values), max = Math.max(...values), pad = (max - min || max * 0.1) * 0.15, t0 = t(buys[0]), t1 = t(buys.at(-1)!);
  const x = (b: Buy) => left + ((t(b) - t0) / (t1 - t0)) * (W - left - right), y = (b: Buy) => top + (1 - (worth(b) - min + pad) / (max - min + 2 * pad)) * (H - top - bottom);
  const path = buys.map((b, i) => (i ? `H${x(b).toFixed(1)}V${y(b).toFixed(1)}` : `M${x(b).toFixed(1)} ${y(b).toFixed(1)}`)).join(""), last = buys.at(-1)!, shown = at === null ? null : buys[at];
  const near = (e: React.PointerEvent<SVGSVGElement>) => { const r = e.currentTarget.getBoundingClientRect(), px = ((e.clientX - r.left) / r.width) * W; setAt(buys.reduce((best, b, i) => (Math.abs(x(b) - px) < Math.abs(x(buys[best]) - px) ? i : best), 0)); };
  return <div>
    <p className="h-5 text-[13px] text-white/75 tabular-nums" aria-live="polite">{shown ? `${day(shown.date)} : ${per(p, shown)}${unitOf(p) && !p.weighed ? `, ${euros(shown.price)} l'article` : ""}${shown.promo ? ", avec une remise en caisse" : ""}` : `Du ${day(buys[0].date)} au ${day(last.date)}`}</p>
    <svg viewBox={`0 0 ${W} ${H}`} className="block w-full touch-none" role="img" aria-label={`Prix de ${p.name} : ${buys.map((b) => `${day(b.date)}, ${per(p, b)}`).join(" ; ")}`} onPointerMove={near} onPointerLeave={() => setAt(null)}>
      <line x1={left} x2={W - right} y1={H - bottom + 4} y2={H - bottom + 4} stroke="rgb(255 255 255 / .12)" />
      {shown && <line x1={x(shown)} x2={x(shown)} y1={top - 6} y2={H - bottom + 4} stroke="rgb(255 255 255 / .3)" />}
      <path d={path} fill="none" stroke="#10B981" strokeWidth="2" strokeLinejoin="round" />
      {buys.map((b, i) => <circle key={b.ticket} cx={x(b)} cy={y(b)} r={i === at ? 5.5 : 4} fill={b.promo ? "#111624" : "#10B981"} stroke={b.promo ? "#10B981" : "#111624"} strokeWidth="2" />)}
      <text x={x(buys[0])} y={y(buys[0]) - 10} fontSize="13" fill="rgb(255 255 255 / .7)">{per(p, buys[0])}</text>
      <text x={x(last) + 11} y={y(last) + 4.5} fontSize="13" fill="#e8edf6">{per(p, last)}</text>
      <text x={left} y={H - 5} fontSize="12" fill="rgb(255 255 255 / .55)">{day(buys[0].date)}</text><text x={W - right} y={H - 5} fontSize="12" textAnchor="end" fill="rgb(255 255 255 / .55)">{day(last.date)}</text>
    </svg>
  </div>;
}

function Tickets({ data, busy, run, reload, say }: { data: CoursesData; busy: string | null; run: Run; reload: () => Promise<void>; say: (t: string) => void }) {
  const shown = data.tickets.filter((t) => !t.hidden), away = data.tickets.filter((t) => t.hidden), months = [...new Set(shown.map((t) => t.date.slice(0, 7)))];
  const hide = (t: Ticket, hidden: boolean) => run("hide", async () => { await coursesHide(t.id, hidden); await reload(); });
  const title = (m: string) => { const s = new Date(`${m}-15T12:00:00`).toLocaleDateString("fr-FR", { month: "long", year: "numeric" }); return s.charAt(0).toUpperCase() + s.slice(1); };
  const row = (t: Ticket, button: ReactNode) => <div key={t.id} className="flex items-center gap-2 border-b border-white/8 py-1.5">
    <button className="flex min-w-0 flex-1 items-center gap-3 text-left" title="Ouvrir le ticket" onClick={() => void run("show", async () => { if (!isMac) { say("Aperçu : le ticket s'ouvrirait ici"); return; } await coursesShow(t.id); await hideWindow(); })}>
      <FileText size={17} strokeWidth={1.6} className="shrink-0 text-white/50" aria-hidden /><span className="min-w-0 flex-1"><span className="block truncate text-[15px] text-white/90">{day(t.date)}, {t.time}</span><span className="block truncate text-[13px] text-white/60">{t.lines.length} article{t.lines.length > 1 ? "s" : ""}{t.gap !== 0 && <span className="text-[#fbbf24]">, {euros(Math.abs(t.gap) / 100)} d'écart avec le total : à vérifier</span>}</span></span><span className="text-[15px] text-white/90 tabular-nums">{euros(t.total / 100)}</span></button>{button}</div>;
  return <>
    {months.map((m) => { const list = shown.filter((t) => t.date.startsWith(m)); return <section key={m} aria-label={title(m)}><p className="mt-4 mb-0.5 flex justify-between text-[14px] text-white/65 first:mt-0"><span>{title(m)}</span><span className="pr-11 tabular-nums">{euros(list.reduce((a, t) => a + t.total, 0) / 100)}</span></p>{list.map((t) => row(t, <button className={quiet} disabled={!!busy} aria-label={`Ne pas compter le ticket du ${day(t.date)}`} title="Ne pas compter ce ticket" onClick={() => void hide(t, true)}><X size={16} strokeWidth={1.7} aria-hidden /></button>))}</section>; })}
    {!!away.length && <section className="opacity-70" aria-label="Non comptés"><p className="mt-5 mb-0.5 text-[14px] text-white/65">Non comptés</p>{away.map((t) => row(t, <button className={quiet} disabled={!!busy} aria-label={`Compter de nouveau le ticket du ${day(t.date)}`} title="Compter de nouveau" onClick={() => void hide(t, false)}><Undo2 size={16} strokeWidth={1.7} aria-hidden /></button>))}</section>}
    <div className="mt-5 flex flex-wrap items-center justify-between gap-3"><p className="text-[13px] text-white/55">PDF rangés dans « {data.folder} », sous-dossier Courses.</p><button className={small} disabled={!!busy} title="Efface la connexion à Courses U gardée sur ce Mac" onClick={() => void run("logout", async () => { await coursesLogout(); say("Session Courses U effacée"); })}>Me déconnecter du site</button></div>
  </>;
}
