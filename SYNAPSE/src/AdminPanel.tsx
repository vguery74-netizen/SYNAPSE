import { useEffect, useMemo, useState, type ReactNode } from "react";
import { Check, ExternalLink, FileText, FolderOpen, Paperclip, Pencil, Plus } from "lucide-react";
import { addMonths, BLANK, contractState, day, daysTo, documents, DUTIES, dutyDone, euros, merge, nextDay, regulDone, size, today, yearly, type Status } from "./admin";
import { adminAttach, adminFolder, adminIgnore, adminKeep, adminMail, adminOpen, adminPrism, adminSave, hideWindow, isMac, openArticle, type AdminData, type Contract, type Duty, type Invoice } from "./backend";
import { Modal } from "./Modal";

export type AdminTab = "factures" | "contrats" | "declarations";
const small = "h-9 shrink-0 rounded-full bg-white/12 px-4 text-[14px] hover:bg-white/20 disabled:opacity-45";
const strong = "h-9 shrink-0 rounded-full bg-white/90 px-4 text-[14px] font-medium text-[#05070d] hover:bg-white disabled:opacity-45";
const quiet = "grid size-9 shrink-0 place-items-center rounded-full text-white/60 hover:bg-white/12 hover:text-white";
const label = "grid gap-1.5 text-[13px] text-white/70";
const KINDS = ["Assurance", "Abonnement", "Téléphonie et internet", "Énergie", "Garantie", "Autre"];
const FREQ: [string, string][] = [["monthly", "par mois"], ["quarterly", "par trimestre"], ["yearly", "par an"], ["", "sans précision"]];
const EVERY: [number, string][] = [[1, "Chaque mois"], [2, "Tous les deux mois"], [3, "Chaque trimestre"], [6, "Chaque semestre"], [12, "Chaque année"]];
const newId = () => `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;

/** Factures, contrats et déclarations. Chaque changement est enregistré tout de suite. */
export function AdminPanel({ data, tab: first, close, reload, say }: { data: AdminData | undefined; tab: AdminTab; close: () => void; reload: (how?: { ask?: boolean; open?: boolean; mail?: boolean }) => Promise<void>; say: (t: string, c?: string) => void }) {
  const [tab, setTab] = useState(first), [busy, setBusy] = useState<string | null>(null), [error, setError] = useState<string | null>(null);
  const run = async (name: string, work: () => Promise<unknown>) => { setBusy(name); setError(null); try { await work(); } catch (e) { setError(String(e instanceof Error ? e.message : e)); } setBusy(null); };
  const save = (p: Partial<Pick<AdminData, "contracts" | "duties">>, imported = false) => run("save", async () => { if (!data) return; await adminSave(p.contracts ?? data.contracts, p.duties ?? data.duties, imported); await reload(); });
  const show = (name: string) => run("open", async () => { if (!isMac) { say("Aperçu : le document s'ouvrirait ici"); return; } await adminOpen(name); await hideWindow(); });
  // Sans données (Mail en panne, par exemple), l'écran relit au moins ce que SYNAPSE garde.
  useEffect(() => { if (!data) void run("load", () => reload()); }, []);
  const tabs: [AdminTab, string][] = [["factures", "Factures"], ["contrats", "Contrats"], ["declarations", "Déclarations"]];
  return (
    <Modal title="Administratif" close={close} size="large">
      <div role="tablist" aria-label="Administratif" className="mb-4 flex gap-1.5">{tabs.map(([id, name]) => <button key={id} role="tab" aria-selected={tab === id} onClick={() => { setTab(id); setError(null); }} className={`h-10 rounded-full px-4 text-[15px] ${tab === id ? "bg-white/14 text-white" : "text-white/65 hover:text-white"}`}>{name}</button>)}</div>
      {error && <p role="alert" className="mb-3 text-[14px] text-[#fda4af]">{error}</p>}
      <div className="h-[min(520px,56vh)] overflow-y-auto pr-1">
        {!data ? <p className="text-[15px] text-white/65">Lecture…</p>
          : tab === "factures" ? <Invoices data={data} busy={busy} run={run} reload={reload} show={show} say={say} />
          : tab === "contrats" ? <Contracts data={data} busy={busy} run={run} save={save} show={show} />
          : <Duties data={data} save={save} run={run} />}
      </div>
      <div className="mt-4 flex justify-end"><button onClick={close} className="h-11 rounded-full px-4 text-[15px] text-white/70 hover:bg-white/8">Fermer</button></div>
    </Modal>
  );
}
type Run = (name: string, work: () => Promise<unknown>) => Promise<void>;
const Head = ({ children, right }: { children: ReactNode; right?: ReactNode }) => <div className="mt-5 mb-1.5 flex min-h-9 items-center justify-between gap-3 first:mt-0"><h3 className="text-[15px] text-white/90">{children}</h3>{right}</div>;
const Row = ({ title, detail, tint, children }: { title: ReactNode; detail?: ReactNode; tint?: string; children?: ReactNode }) => (
  <div className="flex items-center gap-2 border-b border-white/8 py-2 last:border-0"><div className="min-w-0 flex-1"><p className="truncate text-[15px] text-white/90">{title}</p>{detail && <p className="truncate text-[13px]" style={{ color: tint ?? "rgb(255 255 255 / .62)" }}>{detail}</p>}</div>{children}</div>
);

function Invoices({ data, busy, run, reload, show, say }: { data: AdminData; busy: string | null; run: Run; reload: (how?: { ask?: boolean; open?: boolean; mail?: boolean }) => Promise<void>; show: (name: string) => Promise<void>; say: (t: string, c?: string) => void }) {
  const [query, setQuery] = useState(""), [undo, setUndo] = useState<Invoice | null>(null);
  const plain = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
  const found = useMemo(() => data.docs.filter((d) => plain(d.name).includes(plain(query.trim()))), [data.docs, query]);
  const ready = data.invoices.filter((i) => i.hasFile), years = [...new Set(found.map((d) => d.date.slice(0, 4)))];
  const keep = async (list: Invoice[]) => { let n = 0; try { for (const i of list) n += (await adminKeep(i.id)).length; } finally { await reload(); } say(`${n} document${n > 1 ? "s" : ""} rangé${n > 1 ? "s" : ""}`); };
  const ignore = (i: Invoice, off: boolean) => run("ignore", async () => { await adminIgnore(i.id, off); setUndo(off ? i : null); await reload(); });
  return <>
    <Head right={<button className={small} disabled={!!busy} onClick={() => void run("folder", async () => { if (await adminFolder()) await reload(); })}>{data.folder ? "Changer" : "Choisir le dossier"}</button>}>{data.folder ? `Dossier « ${data.folder} »` : "Où sont vos factures ?"}</Head>
    {!data.folder && <p className="text-[14px] text-white/65">Choisissez votre dossier iCloud. SYNAPSE y ajoute les nouvelles factures, sans déplacer, renommer ni supprimer ce qui s'y trouve.</p>}
    {data.notice && <p className="mt-1 text-[14px] text-[#fbbf24]">{data.notice}</p>}

    <Head right={data.state === "ok" && ready.length > 1 && data.folder ? <button className={small} disabled={!!busy} onClick={() => void run("all", () => keep(ready))}>{busy === "all" ? "Rangement…" : "Tout ranger"}</button> : undefined}>Trouvées dans vos mails</Head>
    {data.state !== "ok" && <div className="mb-2 flex flex-wrap items-center justify-between gap-3"><p className="text-[14px] text-white/65">{data.state === "ask" ? "SYNAPSE peut repérer les factures reçues depuis 90 jours. Tout reste sur ce Mac." : data.state === "closed" ? "Mail est fermée." : data.state === "denied" ? "Accès à Mail refusé. Autorisez SYNAPSE dans Réglages Système, Automatisation." : "Mail ne répond pas. Réessayez dans un instant."}</p>
      {data.state !== "denied" && <button className={small} disabled={!!busy} onClick={() => void run("mail", () => reload({ ask: data.state === "ask", open: data.state !== "ask", mail: true }))}>{busy === "mail" ? "Lecture de Mail…" : data.state === "ask" ? "Activer" : "Ouvrir et chercher"}</button>}</div>}
    {undo && <Row title={`${undo.merchant} : écartée`}><button className={small} onClick={() => void ignore(undo, false)}>Annuler</button></Row>}
    {data.invoices.map((i) => <Row key={i.id} title={i.merchant} detail={[i.amount && `${i.amount} €`, day(new Date(i.date * 1000).toISOString().slice(0, 10)), i.hasFile ? null : "à récupérer sur le site"].filter(Boolean).join(", ")}>
      {i.hasFile ? <button className={strong} disabled={!!busy || !data.folder} title={data.folder ? undefined : "Choisissez d'abord le dossier"} onClick={() => void run(i.id, () => keep([i]))}>{busy === i.id ? "Rangement…" : "Ranger"}</button> : <button className={small} onClick={() => void run("mail", async () => { if (!isMac) { say("Aperçu : le mail s'ouvrirait ici"); return; } await adminMail(i.id); await hideWindow(); })}>Voir le mail</button>}
      <button className={quiet} aria-label={`${i.merchant} : ${i.hasFile ? "ne pas ranger" : "c'est fait"}`} title={i.hasFile ? "Ne pas ranger" : "C'est fait"} onClick={() => void ignore(i, true)}><Check size={16} strokeWidth={1.8} aria-hidden /></button>
    </Row>)}
    {data.state === "ok" && !data.invoices.length && <p className="text-[14px] text-white/65">{data.more ? "Lecture des mails en cours…" : "Rien à ranger."}</p>}

    {data.folder && <>
      <Head right={<button className={quiet} aria-label="Ouvrir le dossier" title="Ouvrir le dossier" onClick={() => void show("")}><FolderOpen size={17} strokeWidth={1.6} aria-hidden /></button>}>{data.docs.length} document{data.docs.length > 1 ? "s" : ""}, {size(data.docs.reduce((a, d) => a + d.size, 0))}</Head>
      <input className="field" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Chercher un fournisseur, une date…" aria-label="Chercher un document" spellCheck={false} />
      {years.map((y) => <section key={y} aria-label={y}><p className="mt-3 text-[13px] text-white/55">{y}</p>{found.filter((d) => d.date.startsWith(y)).slice(0, 200).map((d) => <button key={d.name} onClick={() => void show(d.name)} className="flex w-full items-center gap-2.5 rounded-lg py-1.5 text-left text-[14px] text-white/85 hover:text-white"><FileText size={15} strokeWidth={1.6} className="shrink-0 text-white/50" aria-hidden /><span className="min-w-0 flex-1 truncate">{d.name}</span><span className="shrink-0 text-[13px] text-white/50">{size(d.size)}</span></button>)}</section>)}
      {!found.length && <p className="mt-3 text-[14px] text-white/65">{query ? "Aucun document à ce nom." : "Ce dossier ne contient aucun document."}</p>}
    </>}
  </>;
}

const TINT: Partial<Record<Status, string>> = { urgent: "#fda4af", soon: "#fbbf24", ending: "#fbbf24" };
function describe(c: Contract, now: string): { text: string; tint?: string; actionable: boolean } {
  const s = contractState(c, now), tint = TINT[s.status];
  const text = s.status === "ended" ? `Terminé le ${day(s.end)}` : !s.deadline ? `Garantie jusqu'au ${day(s.end)}` : s.status === "missed" ? `Reconduit, prochaine échéance le ${day(s.end)}` : s.status === "ending" ? `Prend fin le ${day(s.end)}` : s.status === "done" ? `Traité, échéance le ${day(s.end)}` : `Résiliable jusqu'au ${day(s.deadline)}, échéance le ${day(s.end)}`;
  return { text, tint, actionable: s.status === "soon" || s.status === "urgent" };
}

function Contracts({ data, busy, run, save, show }: { data: AdminData; busy: string | null; run: Run; save: (p: Partial<Pick<AdminData, "contracts" | "duties">>, imported?: boolean) => Promise<void>; show: (name: string) => Promise<void> }) {
  const [edit, setEdit] = useState<Contract | null>(null), [open, setOpen] = useState<string | null>(null), [note, setNote] = useState<string | null>(null), [amount, setAmount] = useState("");
  const now = today(), put = (c: Contract) => save({ contracts: data.contracts.some((x) => x.id === c.id) ? data.contracts.map((x) => (x.id === c.id ? c : x)) : [...data.contracts, c] });
  const list = [...data.contracts].sort((a, b) => { const x = contractState(a, now), y = contractState(b, now); return +(x.status === "ended") - +(y.status === "ended") || x.days - y.days; });
  const total = data.contracts.filter((c) => contractState(c, now).status !== "ended").reduce((a, c) => a + (yearly(c) ?? 0), 0);
  const bring = () => run("prism", async () => { const got = await adminPrism(), next = merge(data.contracts, got), n = next.length - data.contracts.length; await save({ contracts: next }, true); setNote(n ? `${n} contrat${n > 1 ? "s" : ""} repris sur ${got.length}. Vérifiez-les ici avant de les retirer de PRISM.` : got.length ? "Tous les contrats de PRISM sont déjà ici." : "PRISM n'a aucun contrat."); });
  if (edit) return <ContractForm contract={edit} cancel={() => setEdit(null)} submit={(c) => { setEdit(null); void put(c); }} remove={data.contracts.some((c) => c.id === edit.id) ? () => { setEdit(null); void save({ contracts: data.contracts.filter((c) => c.id !== edit.id) }); } : undefined} />;
  return <>
    <Head right={<span className="flex gap-2">{!data.imported && <button className={small} disabled={!!busy} onClick={() => void bring()}>{busy === "prism" ? "Reprise…" : "Reprendre de PRISM"}</button>}<button className={small} onClick={() => setEdit({ ...BLANK, id: newId(), end: addMonths(now, 12) })}><Plus size={15} strokeWidth={1.8} className="-mt-0.5 mr-1 inline" aria-hidden />Ajouter</button></span>}>{data.contracts.length} contrat{data.contracts.length > 1 ? "s" : ""}{total > 0 ? `, ${euros(total)} par an` : ""}</Head>
    {note && <p role="status" className="mb-2 text-[14px] text-white/80">{note}{data.imported && <button className="ml-2 underline decoration-white/40 underline-offset-4" onClick={() => void bring()}>Relire PRISM</button>}</p>}
    {!data.contracts.length && <p className="text-[14px] text-white/65">Assurance, énergie, box, abonnement, garantie : SYNAPSE calcule le dernier jour pour résilier et vous rappelle les régularisations.</p>}
    {list.map((c) => { const s = describe(c, now), here = open === c.id, files = here ? documents(c, data.docs.map((d) => d.name)) : []; return <div key={c.id} className="border-b border-white/8 last:border-0">
      <div className="flex items-center gap-2 py-2"><button aria-expanded={here} onClick={() => { setOpen(here ? null : c.id); setAmount(""); }} className="min-w-0 flex-1 text-left"><span className="flex items-baseline gap-3"><span className="min-w-0 flex-1 truncate text-[15px] text-white/90">{c.name}</span>{c.amount > 0 && <span className="shrink-0 text-[14px] text-white/75 tabular-nums">{euros(c.amount)} <span className="text-[13px] text-white/55">{FREQ.find((f) => f[0] === c.freq && f[0])?.[1]}</span></span>}</span><span className="block truncate text-[13px]" style={{ color: s.tint ?? "rgb(255 255 255 / .62)" }}>{s.text}{c.regul ? `. Régularisation le ${day(c.regul)}` : ""}</span></button>
        {s.actionable && <button className={quiet} aria-label={`${c.name} : traité`} title="Traité pour cette échéance" onClick={() => void put({ ...c, doneFor: contractState(c, now).end })}><Check size={16} strokeWidth={1.8} aria-hidden /></button>}
        <button className={quiet} aria-label={`Modifier ${c.name}`} title="Modifier" onClick={() => setEdit(c)}><Pencil size={15} strokeWidth={1.7} aria-hidden /></button></div>
      {here && <div className="mb-3 rounded-[18px] border border-white/10 bg-white/4 px-4 py-3 text-[14px] text-white/80">
        <p>{[c.provider, c.kind, c.kind === "Garantie" ? null : c.renews ? `reconduit tous les ${c.period} mois` : "sans reconduction", c.notice && c.kind !== "Garantie" ? `préavis de ${c.notice} mois` : null].filter(Boolean).join(", ")}</p>
        {c.note && <p className="mt-1 whitespace-pre-wrap text-white/70 select-text">{c.note}</p>}
        {c.regul && <form className="mt-3 flex flex-wrap items-center gap-2" onSubmit={(e) => { e.preventDefault(); const n = Number(amount.replace(/\s/g, "").replace(",", ".").replace("−", "-")); if (amount.trim() && Number.isFinite(n)) { setAmount(""); void put(regulDone(c, n)); } }}><input className="field !h-9 !w-44" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} placeholder="Montant, ex. −35,20" aria-label={`Montant de la régularisation de ${c.name}`} /><button className={small} disabled={!amount.trim()}>Régularisation reçue</button><span className="text-[13px] text-white/55">Négatif si l'on vous rembourse</span></form>}
        {!!c.reguls.length && <p className="mt-2 text-[13px] text-white/65">Régularisations : {c.reguls.slice(0, 4).map((r) => `${r.amount > 0 ? "+" : ""}${euros(r.amount)} (${day(r.date)})`).join(", ")}</p>}
        <div className="mt-3 flex items-center justify-between gap-3"><p className="text-white/70">{files.length ? "Documents" : "Aucun document"}</p><button className={small} disabled={!!busy || !data.folder} title={data.folder ? undefined : "Choisissez d'abord le dossier dans Factures"} onClick={() => void run("attach", async () => { const name = await adminAttach(); if (name) await put({ ...c, docs: [...new Set([name, ...c.docs])] }); })}><Paperclip size={14} strokeWidth={1.7} className="-mt-0.5 mr-1.5 inline" aria-hidden />Joindre</button></div>
        {files.slice(0, 12).map((f) => <button key={f} onClick={() => void show(f)} className="block w-full truncate py-1 text-left text-[14px] text-white/85 hover:text-white">{f}</button>)}
      </div>}
    </div>; })}
  </>;
}

function ContractForm({ contract, cancel, submit, remove }: { contract: Contract; cancel: () => void; submit: (c: Contract) => void; remove?: () => void }) {
  const [c, setC] = useState(contract), [amount, setAmount] = useState(contract.amount ? String(contract.amount).replace(".", ",") : ""), [sure, setSure] = useState(false), [error, setError] = useState<string | null>(null);
  const set = (p: Partial<Contract>) => setC({ ...c, ...p }), warranty = c.kind === "Garantie";
  const number = (v: string, max: number) => Math.max(0, Math.min(max, Math.round(Number(v) || 0)));
  return <form onSubmit={(e) => { e.preventDefault(); const n = amount.trim() ? Number(amount.replace(/\s/g, "").replace(",", ".")) : 0; if (!c.name.trim() || !c.end) { setError("Il faut un nom et une date d'échéance."); return; } if (!Number.isFinite(n) || n < 0) { setError("Le montant n'est pas lisible."); return; } submit({ ...c, name: c.name.trim(), provider: c.provider.trim(), amount: n, period: Math.max(1, c.period), doneFor: c.end === contract.end ? c.doneFor : null }); }}>
    <div className="grid gap-3 sm:grid-cols-2">
      <label className={label}>Nom<input className="field" value={c.name} maxLength={80} onChange={(e) => set({ name: e.target.value })} placeholder="Assurance habitation" /></label>
      <label className={label}>Fournisseur<input className="field" value={c.provider} maxLength={80} onChange={(e) => set({ provider: e.target.value })} placeholder="Sert à retrouver ses factures" /></label>
      <label className={label}>Type<select className="field" value={c.kind} onChange={(e) => set({ kind: e.target.value })}>{[...new Set([...KINDS, c.kind])].map((k) => <option key={k}>{k}</option>)}</select></label>
      <label className={label}>{warranty ? "Fin de la garantie" : "Prochaine échéance"}<input className="field" type="date" value={c.end} onChange={(e) => set({ end: e.target.value })} /></label>
      <label className={label}>Montant (€)<input className="field" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} placeholder="Facultatif" /></label>
      <label className={label}>Fréquence du montant<select className="field" value={c.freq} onChange={(e) => set({ freq: e.target.value })}>{FREQ.map(([v, n]) => <option key={v} value={v}>{n}</option>)}</select></label>
      {!warranty && <><label className={label}>Préavis, en mois<input className="field" type="number" min={0} max={24} value={c.notice} onChange={(e) => set({ notice: number(e.target.value, 24) })} /></label>
        <label className={label}>Durée d'une période, en mois<input className="field" type="number" min={1} max={120} value={c.period} onChange={(e) => set({ period: number(e.target.value, 120) })} /></label>
        <label className="flex items-center gap-2.5 text-[14px] text-white/85"><input type="checkbox" checked={c.renews} onChange={(e) => set({ renews: e.target.checked })} className="size-4" />Reconduction tacite</label></>}
      <label className={label}>Prochaine régularisation<input className="field" type="date" value={c.regul ?? ""} onChange={(e) => set({ regul: e.target.value || null })} /></label>
    </div>
    <label className={`${label} mt-3`}>Note<textarea className="field resize-none !h-auto !py-2.5" rows={2} maxLength={1000} value={c.note} onChange={(e) => set({ note: e.target.value })} placeholder="Numéro de contrat, contact…" /></label>
    {error && <p role="alert" className="mt-3 text-[14px] text-[#fda4af]">{error}</p>}
    <Actions cancel={cancel} remove={remove} sure={sure} setSure={setSure} name="ce contrat" />
  </form>;
}
const Actions = ({ cancel, remove, sure, setSure, name }: { cancel: () => void; remove?: () => void; sure: boolean; setSure: (s: boolean) => void; name: string }) => <div className="mt-4 flex flex-wrap items-center justify-end gap-2">{remove && <button type="button" className="mr-auto h-9 rounded-full px-3 text-[14px] text-[#fda4af] hover:bg-white/8" onClick={() => (sure ? remove() : setSure(true))}>{sure ? `Confirmer : supprimer ${name}` : "Supprimer"}</button>}<button type="button" className={small} onClick={cancel}>Annuler</button><button className={strong}>Enregistrer</button></div>;

function Duties({ data, save, run }: { data: AdminData; save: (p: Partial<Pick<AdminData, "contracts" | "duties">>) => Promise<void>; run: Run }) {
  const [edit, setEdit] = useState<Duty | null>(null), now = today(), known = data.duties.some((d) => d.id === edit?.id);
  const put = (d: Duty) => save({ duties: data.duties.some((x) => x.id === d.id) ? data.duties.map((x) => (x.id === d.id ? d : x)) : [...data.duties, d] });
  const blank: Duty = { id: newId(), name: "", every: 1, next: "", link: "", note: "", done: [], docs: [] };
  if (edit) return <DutyForm duty={edit} cancel={() => setEdit(null)} submit={(d) => { setEdit(null); void put(d); }} remove={known ? () => { setEdit(null); void save({ duties: data.duties.filter((d) => d.id !== edit.id) }); } : undefined} />;
  const left = DUTIES.filter((d) => !data.duties.some((x) => x.name === d.name));
  return <>
    <Head right={<button className={small} onClick={() => setEdit(blank)}><Plus size={15} strokeWidth={1.8} className="-mt-0.5 mr-1 inline" aria-hidden />Ajouter</button>}>{data.duties.length ? "À déclarer" : "Aucune déclaration suivie"}</Head>
    {[...data.duties].sort((a, b) => a.next.localeCompare(b.next)).map((d) => { const late = d.next < now, near = !late && daysTo(now, d.next) <= 10; return <Row key={d.id} title={d.name} tint={late ? "#fda4af" : near ? "#fbbf24" : undefined} detail={`${late ? "En retard, prévue" : "Au plus tard"} le ${day(d.next)}, ${EVERY.find((e) => e[0] === d.every)?.[1].toLowerCase() ?? `tous les ${d.every} mois`}${d.done[0] ? `. Dernière : ${day(d.done[0])}` : ""}`}>
      {d.link && <button className={quiet} aria-label={`Ouvrir le site : ${d.name}`} title="Ouvrir le site" onClick={() => void run("link", async () => { await openArticle(d.link); await hideWindow(); })}><ExternalLink size={16} strokeWidth={1.7} aria-hidden /></button>}
      <button className={quiet} aria-label={`Modifier ${d.name}`} title="Modifier" onClick={() => setEdit(d)}><Pencil size={15} strokeWidth={1.7} aria-hidden /></button>
      <button className={late || near ? strong : small} onClick={() => void put(dutyDone(d))}>C'est fait</button>
    </Row>; })}
    {!!left.length && <><Head>Modèles</Head>{left.map((m) => <Row key={m.name} title={m.name} detail={m.note}><button className={small} onClick={() => setEdit({ ...blank, name: m.name, every: m.every, link: m.link, note: m.note, next: m.day ? nextDay(m.day) : "" })}>Suivre</button></Row>)}</>}
    <p className="mt-4 text-[13px] text-white/55">SYNAPSE rappelle ces dates, il ne déclare rien à votre place. Vérifiez-les dans votre espace officiel.</p>
  </>;
}
function DutyForm({ duty, cancel, submit, remove }: { duty: Duty; cancel: () => void; submit: (d: Duty) => void; remove?: () => void }) {
  const [d, setD] = useState(duty), [sure, setSure] = useState(false), [error, setError] = useState<string | null>(null), set = (p: Partial<Duty>) => setD({ ...d, ...p });
  return <form onSubmit={(e) => { e.preventDefault(); const link = d.link.trim(); if (!d.name.trim() || !d.next) { setError("Il faut un nom et une date limite."); return; } if (link && !link.startsWith("https://")) { setError("Le lien doit commencer par https://."); return; } submit({ ...d, name: d.name.trim(), link }); }}>
    <div className="grid gap-3 sm:grid-cols-2">
      <label className={label}>Nom<input className="field" value={d.name} maxLength={80} onChange={(e) => set({ name: e.target.value })} /></label>
      <label className={label}>Fréquence<select className="field" value={d.every} onChange={(e) => set({ every: Number(e.target.value) })}>{EVERY.map(([v, n]) => <option key={v} value={v}>{n}</option>)}</select></label>
      <label className={label}>Prochaine date limite<input className="field" type="date" value={d.next} onChange={(e) => set({ next: e.target.value })} /></label>
      <label className={label}>Site<input className="field" inputMode="url" spellCheck={false} value={d.link} onChange={(e) => set({ link: e.target.value })} placeholder="https://" /></label>
    </div>
    <label className={`${label} mt-3`}>Note<textarea className="field resize-none !h-auto !py-2.5" rows={2} maxLength={1000} value={d.note} onChange={(e) => set({ note: e.target.value })} /></label>
    {error && <p role="alert" className="mt-3 text-[14px] text-[#fda4af]">{error}</p>}
    <Actions cancel={cancel} remove={remove} sure={sure} setSure={setSure} name="cette déclaration" />
  </form>;
}
