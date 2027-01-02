import { useCallback, useEffect, useId, useMemo, useState, type ReactNode } from "react";
import { ChevronDown, Pencil, Plus, Undo2, X } from "lucide-react";
import { day, euros } from "./admin";
import { adminFolder, coursesAdd, coursesEdit, coursesFix, coursesHide, coursesLogout, coursesReread, coursesShow, coursesSite, coursesState, hideWindow, isMac, onCourses, type CoursesData, type Fix, type Line, type Ticket } from "./backend";
import { plain } from "./config";
import { aisleName, aislesOf, basket, byStore, change, clean, nameOf, percent, products, sameStore, shrunk, sizeText, storeName, storesOf, typed, unitOf, worth, type Buy, type Product, type Span, type Unit } from "./courses";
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

type Order = "change" | "aisle" | "store" | "name";
const ORDERS: [Order, string][] = [["change", "Évolution"], ["aisle", "Rayon"], ["store", "Magasin"], ["name", "Nom"]];
const Pick = <T extends string>({ label, value, set, options }: { label: string; value: T; set: (v: T) => void; options: [T, string][] }) => <select className="field w-auto! min-w-[150px]" aria-label={label} value={value} onChange={(e) => set(e.target.value as T)}>{options.map(([v, n]) => <option key={v} value={v}>{n}</option>)}</select>;
const storeOptions = (stores: string[]): [string, string][] => [["", "Tous les magasins"], ...stores.map((s): [string, string] => [s, storeName(s)])];

function Prices({ data, run, reload }: { data: CoursesData; run: Run; reload: () => Promise<void> }) {
  const [span, setSpan] = useState<Span>(12), [query, setQuery] = useState(""), [open, setOpen] = useState<string | null>(null), [order, setOrder] = useState<Order>("change"), [store, setStore] = useState("");
  const counted = useMemo(() => data.tickets.filter((t) => !t.hidden), [data]), stores = useMemo(() => storesOf(counted), [counted]), only = stores.includes(store) ? store : "";
  const all = useMemo(() => products(counted.filter((t) => !only || t.store === only), data.fixes), [counted, data, only]), aisles = useMemo(() => aislesOf(products(data.tickets, data.fixes)), [data]);
  // Un même article vendu dans deux magasins compte séparément dans chacun.
  const split = useMemo(() => stores.filter((s) => !only || s === only).map((s) => ({ store: s, list: products(counted.filter((t) => t.store === s), data.fixes) })), [stores, only, counted, data]);
  const whole = useMemo(() => basket(split.flatMap((s) => s.list), span), [split, span]);
  const groups = useMemo(() => {
    const q = plain(query.trim()), last = (p: Product) => p.buys.at(-1)!.date, name = (a: Item, b: Item) => a.p.name.localeCompare(b.p.name, "fr");
    const items = (list: Product[]): Item[] => list.filter((p) => !q || plain(`${p.name} ${p.label} ${p.aisle}`).includes(q)).map((p) => ({ p, c: change(p, span), small: shrunk(p, list) }));
    if (order === "store") return split.map((s) => ({ title: storeName(s.store), items: items(s.list).sort(name) })).filter((g) => g.items.length);
    const list = items(all);
    if (order === "name") return [{ title: "", items: list.sort(name) }];
    if (order === "aisle") return [...new Set(list.map((x) => aisleName(x.p.aisle)))].sort((a, b) => a.localeCompare(b, "fr")).map((title) => ({ title, items: list.filter((x) => aisleName(x.p.aisle) === title).sort(name) }));
    const moved = list.filter((x) => x.c).sort((a, b) => Math.abs(b.c!.rate) - Math.abs(a.c!.rate) || name(a, b)), rest = list.filter((x) => !x.c).sort((a, b) => last(b.p).localeCompare(last(a.p)) || name(a, b));
    return [{ title: "", items: moved }, { title: moved.length ? "Sans comparaison sur cette période" : "", items: rest }].filter((g) => g.items.length);
  }, [all, split, span, query, order]);
  const lacking = all.filter((p) => !unitOf(p)).length;
  return <>
    <div className="flex flex-wrap items-end justify-between gap-3">
      <div><p className="text-[14px] text-white/65">Votre panier habituel</p>
        {whole ? <p className="flex items-baseline gap-2.5"><span className="text-[32px] leading-tight font-medium tabular-nums">{percent(whole.rate)}</span><span className="text-[14px] text-white/65">sur {whole.count} article{whole.count > 1 ? "s" : ""} racheté{whole.count > 1 ? "s" : ""}</span></p>
          : <p className="mt-1 max-w-[44ch] text-[15px] text-white/85">L'évolution apparaît dès qu'un même article figure sur deux tickets du même magasin, à des dates différentes.</p>}</div>
      <div role="group" aria-label="Période" className="flex rounded-full bg-white/5 p-1">{SPANS.map(([v, n]) => <button key={v} aria-pressed={span === v} onClick={() => setSpan(v)} className={`h-8 rounded-full px-3.5 text-[13px] ${span === v ? "bg-white/14 text-white" : "text-white/65 hover:text-white"}`}>{n}</button>)}</div>
    </div>
    <div className="mt-4 flex flex-wrap gap-2"><input className="field min-w-[200px] flex-1" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Chercher un article ou un rayon" aria-label="Chercher un article" spellCheck={false} />
      {stores.length > 1 && <Pick label="Magasin" value={only} set={setStore} options={storeOptions(stores)} />}
      <Pick label="Trier par" value={order} set={setOrder} options={ORDERS.map(([v, n]) => [v, `Par ${n.toLowerCase()}`])} /></div>
    {!!lacking && !query && <p className="mt-2 text-[13px] text-white/60">{lacking} article{lacking > 1 ? "s" : ""} sans contenance lisible : indiquez-la pour obtenir le prix au kilo ou au litre.</p>}
    <div className="mt-2">{groups.map((g) => <section key={g.title} aria-label={g.title || "Articles"}>
      {g.title && <p className="mt-4 mb-1 flex justify-between text-[14px] text-white/65"><span>{g.title}</span>{order !== "change" && <span className="tabular-nums">{g.items.length}</span>}</p>}
      {g.items.slice(0, 600).map(({ p, c, small }) => { const id = `${g.title}|${p.key}`; return <div key={p.key} className="border-b border-white/8">
        <button aria-expanded={open === id} onClick={() => setOpen(open === id ? null : id)} className="flex w-full items-center gap-3 py-2 text-left">
          <span className="min-w-0 flex-1"><span className="block truncate text-[15px] text-white/90">{p.name}</span><span className="block truncate text-[13px] text-white/60">{[p.weighed ? "au poids" : p.size ? sizeText(p.size) : "contenance à préciser", `${euros(p.buys.at(-1)!.price)}${p.weighed ? " le kilo" : ""}`, day(p.buys.at(-1)!.date)].join(", ")}{small && <span className="text-[#fbbf24]">, format réduit ({sizeText(small.size!)} avant)</span>}</span></span>
          <span className="shrink-0 text-right"><span className="block text-[15px] text-white/90 tabular-nums">{per(p, p.buys.at(-1)!)}</span>{c && <span className="block text-[13px] tabular-nums" style={{ color: color(c.rate) }}>{percent(c.rate)}</span>}</span>
          <ChevronDown size={16} strokeWidth={1.7} className={`shrink-0 text-white/45 transition-transform duration-300 ${open === id ? "rotate-180" : ""}`} aria-hidden />
        </button>
        {open === id && <Detail product={p} aisles={aisles} save={(fix) => run("fix", async () => { await coursesFix(p.key, fix); await reload(); })} />}
      </div>; })}
    </section>)}</div>
    {!groups.length && <p className="mt-3 text-[14px] text-white/65">Aucun article à ce nom.</p>}
  </>;
}
interface Item { p: Product; c: ReturnType<typeof change>; small: Product | null }
const per = (p: Product, b: Buy) => { const u = unitOf(p); return u && b.per !== null ? `${euros(b.per)}/${u}` : euros(b.price); };

function Detail({ product: p, aisles, save }: { product: Product; aisles: string[]; save: (fix: Fix | null) => void }) {
  const [edit, setEdit] = useState(false), here = sameStore(p), days = new Set(here.map((b) => b.date)).size, stores = byStore(p);
  return <div className="mb-3 rounded-[18px] border border-white/10 bg-white/4 px-4 py-3">
    {days > 1 ? <Curve product={{ ...p, buys: here }} /> : <p className="text-[14px] text-white/70">Un seul relevé pour l'instant{stores.length > 1 && ` à ${storeName(here[0].store)}`}, le {day(here[0].date)}.</p>}
    {stores.length > 1 && <p className="mt-2 text-[14px] text-white/80">{days > 1 && `Courbe de ${storeName(here[0].store)}. `}Dernier prix connu : {stores.map((b) => `${storeName(b.store)} ${per(p, b)} (${day(b.date)})`).join(", ")}.</p>}
    <div className="mt-2 flex items-center justify-between gap-3"><p className="min-w-0 truncate text-[13px] text-white/55">{p.label}, rayon {aisleName(p.aisle).toLowerCase()}. {p.buys.length} achat{p.buys.length > 1 ? "s" : ""}, {euros(p.buys.reduce((a, b) => a + b.paid, 0))} en tout</p>{!edit && <button className={small} onClick={() => setEdit(true)}>Corriger</button>}</div>
    {edit && <Correct product={p} aisles={aisles} cancel={() => setEdit(false)} save={(f) => { setEdit(false); save(f); }} />}
  </div>;
}

function Correct({ product: p, aisles, cancel, save }: { product: Product; aisles: string[]; cancel: () => void; save: (fix: Fix | null) => void }) {
  const little = !!p.size && p.size.unit !== "pièce" && p.size.n < 1, units: [string, number, Unit][] = [["g", 0.001, "kg"], ["kg", 1, "kg"], ["cL", 0.01, "L"], ["L", 1, "L"], ["pièces", 1, "pièce"]];
  const start = p.size ? units.findIndex(([, f, u]) => u === p.size!.unit && (u === "pièce" || (f < 1) === little)) : 0;
  const [name, setName] = useState(p.name), [pick, setPick] = useState(start), [n, setN] = useState(p.size ? String(Math.round((p.size.n / units[start][1]) * 1000) / 1000).replace(".", ",") : ""), [bad, setBad] = useState(false), first = p.aisle ? aisleName(p.aisle) : "", [aisle, setAisle] = useState(first), list = useId();
  return <form className="mt-3 flex flex-wrap items-end gap-2" onSubmit={(e) => { e.preventDefault(); const v = n.trim() ? Number(n.replace(/\s/g, "").replace(",", ".")) : 0, size = v * units[pick][1]; if (!Number.isFinite(v) || v < 0 || size > 1000) { setBad(true); return; } save({ name: name.trim() === nameOf(p.label) ? "" : name.trim(), n: size, unit: v ? units[pick][2] : "", aisle: aisle.trim() === first ? p.aisle : aisle.trim() }); }}>
    <label className="grid min-w-[180px] flex-1 gap-1 text-[13px] text-white/70">Nom<input className="field" value={name} maxLength={80} onChange={(e) => setName(e.target.value)} /></label>
    <label className="grid min-w-[150px] flex-1 gap-1 text-[13px] text-white/70">Rayon<input className="field" value={aisle} maxLength={60} list={list} onChange={(e) => setAisle(e.target.value)} /></label><Aisles id={list} list={aisles} />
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
  const [open, setOpen] = useState<string | null>(null), [order, setOrder] = useState<"date" | "store">("date"), [store, setStore] = useState("");
  const stores = storesOf(data.tickets), only = stores.includes(store) ? store : "", mine = data.tickets.filter((t) => !only || t.store === only), shown = mine.filter((t) => !t.hidden), away = mine.filter((t) => t.hidden);
  const aisles = useMemo(() => aislesOf(products(data.tickets, data.fixes)), [data]);
  const hide = (t: Ticket, hidden: boolean) => run("hide", async () => { await coursesHide(t.id, hidden); await reload(); });
  const month = (m: string) => { const s = new Date(`${m}-15T12:00:00`).toLocaleDateString("fr-FR", { month: "long", year: "numeric" }); return s.charAt(0).toUpperCase() + s.slice(1); };
  const groups = order === "store" ? storesOf(shown).map((s) => ({ title: storeName(s), list: shown.filter((t) => t.store === s) })) : [...new Set(shown.map((t) => t.date.slice(0, 7)))].map((m) => ({ title: month(m), list: shown.filter((t) => t.date.startsWith(m)) }));
  const row = (t: Ticket, button: ReactNode) => <div key={t.id} className="border-b border-white/8"><div className="flex items-center gap-2 py-1.5">
    <button className="flex min-w-0 flex-1 items-center gap-3 text-left" aria-expanded={open === t.id} onClick={() => setOpen(open === t.id ? null : t.id)}>
      <ChevronDown size={16} strokeWidth={1.7} className={`shrink-0 text-white/45 transition-transform duration-300 ${open === t.id ? "rotate-180" : ""}`} aria-hidden /><span className="min-w-0 flex-1"><span className="block truncate text-[15px] text-white/90">{day(t.date)}, {t.time}</span><span className="block truncate text-[13px] text-white/60">{storeName(t.store)}, {t.lines.length} ligne{t.lines.length > 1 ? "s" : ""}{t.edited && ", corrigé"}{t.gap !== 0 && <span className="text-[#fbbf24]">, {euros(Math.abs(t.gap) / 100)} d'écart avec le total : à vérifier</span>}</span></span><span className="text-[15px] text-white/90 tabular-nums">{euros(t.total / 100)}</span></button>{button}</div>
    {open === t.id && <Lines ticket={t} data={data} aisles={aisles} busy={busy} run={run} reload={reload} say={say} />}</div>;
  return <>
    <div className="mb-3 flex flex-wrap justify-end gap-2">{stores.length > 1 && <Pick label="Magasin" value={only} set={setStore} options={storeOptions(stores)} />}<Pick label="Trier par" value={order} set={setOrder} options={[["date", "Par mois"], ["store", "Par magasin"]]} /></div>
    {groups.map((g) => <section key={g.title} aria-label={g.title}><p className="mt-4 mb-0.5 flex justify-between text-[14px] text-white/65 first:mt-0"><span>{g.title}</span><span className="pr-11 tabular-nums">{euros(g.list.reduce((a, t) => a + t.total, 0) / 100)}</span></p>{g.list.map((t) => row(t, <button className={quiet} disabled={!!busy} aria-label={`Ne pas compter le ticket du ${day(t.date)}`} title="Ne pas compter ce ticket" onClick={() => void hide(t, true)}><X size={16} strokeWidth={1.7} aria-hidden /></button>))}</section>)}
    {!!away.length && <section className="opacity-70" aria-label="Non comptés"><p className="mt-5 mb-0.5 text-[14px] text-white/65">Non comptés</p>{away.map((t) => row(t, <button className={quiet} disabled={!!busy} aria-label={`Compter de nouveau le ticket du ${day(t.date)}`} title="Compter de nouveau" onClick={() => void hide(t, false)}><Undo2 size={16} strokeWidth={1.7} aria-hidden /></button>))}</section>}
    <div className="mt-5 flex flex-wrap items-center justify-between gap-3"><p className="text-[13px] text-white/55">PDF rangés dans « {data.folder} », sous-dossier Courses.</p><button className={small} disabled={!!busy} title="Efface la connexion à Courses U gardée sur ce Mac" onClick={() => void run("logout", async () => { await coursesLogout(); say("Session Courses U effacée"); })}>Me déconnecter du site</button></div>
  </>;
}

/** Les lignes d'un ticket, toutes modifiables. Le PDF n'est jamais changé : on peut revenir à sa lecture. */
function Lines({ ticket: t, data, aisles, busy, run, reload, say }: { ticket: Ticket; data: CoursesData; aisles: string[]; busy: string | null; run: Run; reload: () => Promise<void>; say: (t: string) => void }) {
  const [edit, setEdit] = useState<number | null>(null), sum = t.lines.reduce((a, l) => a + l.total + l.off, 0);
  const aisle = (l: Line) => data.fixes[clean(l.label)]?.aisle || l.aisle;
  const keep = (lines: Line[]) => run("edit", async () => { await coursesEdit(t.id, lines); await reload(); setEdit(null); });
  const save = (i: number, l: Line, moved: boolean) => run("edit", async () => {
    await coursesEdit(t.id, i < t.lines.length ? t.lines.map((x, k) => (k === i ? l : x)) : [...t.lines, l]);
    if (moved) { const key = clean(l.label), old = data.fixes[key]; await coursesFix(key, { name: old?.name ?? "", n: old?.n ?? 0, unit: old?.unit ?? "", aisle: l.aisle }); }
    await reload(); setEdit(null);
  });
  const form = (i: number, l: Line) => <LineForm key={i} line={{ ...l, aisle: aisle(l) }} fresh={i === t.lines.length} aisles={aisles} busy={!!busy} cancel={() => setEdit(null)} save={(x, moved) => void save(i, x, moved)} remove={i < t.lines.length && t.lines.length > 1 ? () => void keep(t.lines.filter((_, k) => k !== i)) : undefined} />;
  return <div className="mb-3 rounded-[18px] border border-white/10 bg-white/4 px-4 py-2">
    {t.lines.map((l, i) => edit === i ? form(i, l) : <button key={i} disabled={!!busy} title="Modifier cette ligne" onClick={() => setEdit(i)} className="group flex w-full items-center gap-3 border-b border-white/8 py-1.5 text-left">
      <span className="min-w-0 flex-1"><span className="block truncate text-[14px] text-white/90">{l.label}</span><span className="block truncate text-[13px] text-white/60">{aisleName(aisle(l))}, {l.qty.toLocaleString("fr-FR", { maximumFractionDigits: 3 })}{l.kg ? " kg" : ""} × {euros(l.unit / 100)}{l.off < 0 && `, remise ${euros(-l.off / 100)}`}</span></span>
      <span className="text-[14px] text-white/90 tabular-nums">{euros((l.total + l.off) / 100)}</span><Pencil size={14} strokeWidth={1.7} className="shrink-0 text-white/40 group-hover:text-white" aria-hidden /></button>)}
    {edit === t.lines.length && form(edit, { label: "", aisle: "", qty: 1, kg: false, unit: 0, total: 0, off: 0 })}
    <p className={`mt-2 text-[13px] ${t.gap ? "text-[#fbbf24]" : "text-white/60"}`}>{t.gap ? `Les lignes font ${euros(sum / 100)}, le ticket ${euros(t.total / 100)}.` : `Les lignes correspondent au total du ticket, ${euros(t.total / 100)}.`}</p>
    <div className="mt-2 mb-1 flex flex-wrap gap-2"><button className={small} disabled={!!busy} onClick={() => setEdit(t.lines.length)}>Ajouter une ligne</button>
      <button className={small} disabled={!!busy} onClick={() => void run("show", async () => { if (!isMac) { say("Aperçu : le ticket s'ouvrirait ici"); return; } await coursesShow(t.id); await hideWindow(); })}>Ouvrir le PDF</button>
      {t.edited && <button className={small} disabled={!!busy} title="Efface vos corrections sur les lignes de ce ticket" onClick={() => void run("edit", async () => { await coursesReread(t.id); setEdit(null); await reload(); say("Lecture d'origine rétablie"); })}>Revenir à la lecture d'origine</button>}</div>
  </div>;
}

const shownNumber = (n: number, digits = 3) => n.toLocaleString("fr-FR", { maximumFractionDigits: digits, useGrouping: false });
const Aisles = ({ id, list }: { id: string; list: string[] }) => <datalist id={id}>{list.map((a) => <option key={a} value={a} />)}</datalist>;

function LineForm({ line: l, fresh, aisles, busy, cancel, save, remove }: { line: Line; fresh: boolean; aisles: string[]; busy: boolean; cancel: () => void; save: (l: Line, moved: boolean) => void; remove?: () => void }) {
  const first = l.aisle ? aisleName(l.aisle) : "", euro = (c: number) => (fresh && !c ? "" : shownNumber(c / 100, 2));
  const [f, setF] = useState({ label: l.label, aisle: first, qty: shownNumber(l.qty), unit: euro(l.unit), off: l.off ? shownNumber(-l.off / 100, 2) : "", total: euro(l.total) }), [kg, setKg] = useState(l.kg), [bad, setBad] = useState<string | null>(null), list = useId();
  // Le total suit la quantité et le prix ; il reste modifiable.
  const put = (k: keyof typeof f, v: string) => { setBad(null); const next = { ...f, [k]: v }; if (k === "qty" || k === "unit") { const q = typed(next.qty), u = typed(next.unit); if (q !== null && u !== null) next.total = shownNumber(Math.round(q * u * 100) / 100, 2); } setF(next); };
  const send = () => {
    const qty = typed(f.qty), unit = typed(f.unit), total = typed(f.total), off = f.off.trim() ? typed(f.off) : 0;
    if (!f.label.trim()) { setBad("Indiquez le nom de l'article."); return; }
    if (qty === null || qty <= 0 || unit === null || total === null || off === null) { setBad("Vérifiez la quantité et les montants."); return; }
    save({ label: f.label.trim(), aisle: f.aisle.trim(), qty, kg, unit: Math.round(unit * 100), total: Math.round(total * 100), off: -Math.abs(Math.round(off * 100)) || 0 }, f.aisle.trim() !== first);
  };
  const field = (k: keyof typeof f, name: string, size: string, more: object = {}) => <label className={`grid gap-1 text-[13px] text-white/70 ${size}`}>{name}<input className="field" value={f[k]} onChange={(e) => put(k, e.target.value)} spellCheck={false} {...more} /></label>, money = { inputMode: "decimal", placeholder: "0,00" };
  return <form className="my-2 flex flex-wrap items-end gap-2 border-b border-white/8 pb-3" onSubmit={(e) => { e.preventDefault(); send(); }}>
    {field("label", "Article", "min-w-[220px] flex-[2]", { maxLength: 120, autoFocus: true })}{field("aisle", "Rayon, sur tous les tickets", "min-w-[170px] flex-1", { maxLength: 60, list })}<Aisles id={list} list={aisles} />
    <div className="flex w-full flex-wrap items-end gap-2">{field("qty", kg ? "Poids (kg)" : "Quantité", "w-[96px]", { inputMode: "decimal" })}<label className="grid w-[112px] gap-1 text-[13px] text-white/70">Vendu<select className="field" value={kg ? "kg" : "x"} onChange={(e) => setKg(e.target.value === "kg")}><option value="x">à l'unité</option><option value="kg">au poids</option></select></label>{field("unit", kg ? "Prix au kilo" : "Prix unitaire", "w-[104px]", money)}{field("off", "Remise", "w-[92px]", money)}{field("total", "Total avant remise", "w-[128px]", money)}</div>
    {bad && <p role="alert" className="w-full text-[13px] text-[#fda4af]">{bad}</p>}
    <div className="flex w-full items-center gap-2">{remove && <button type="button" className="mr-auto h-9 rounded-full px-3 text-[14px] text-[#fda4af] hover:bg-white/8" disabled={busy} onClick={remove}>Supprimer la ligne</button>}<span className="ml-auto flex gap-2"><button type="button" className={small} onClick={cancel}>Annuler</button><button className={strong} disabled={busy}>Enregistrer</button></span></div>
  </form>;
}
