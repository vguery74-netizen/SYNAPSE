import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Orbit, Plus, Search, Settings, X } from "lucide-react";
import { Brain } from "./brain";
import { applySystem, hideWindow, isMac, launchTool, onShown, saveConfig, trace } from "./backend";
import { magnify, newId, search, sectorSpots, targetProblem, WIDGETS, type Config, type Hit, type LobeId, type Mode, type Routine, type Tool, type ToolType } from "./config";
import { Icon, ICONS } from "./icons";
import { BudgetCard } from "./BudgetCard";
import { Modal } from "./Modal";
import { TextPanel } from "./TextPanel";
import { AdminPanel, type AdminTab } from "./AdminPanel";
import { CoursesPanel } from "./CoursesPanel";
import { UpdateRow } from "./UpdateRow";
import { brief } from "./brief";
import { Desktop, useDesk, WidgetsPanel } from "./widgets";

const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
let audio: AudioContext | null = null;
function chime(step = 0) {
  try {
    audio ??= new AudioContext();
    const t = audio.currentTime, o = audio.createOscillator(), g = audio.createGain();
    o.type = "sine"; o.frequency.setValueAtTime(420 * 1.122 ** (step * 2), t); o.frequency.exponentialRampToValueAtTime(840 * 1.122 ** (step * 2), t + 0.09);
    g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(0.05, t + 0.015); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.38);
    o.connect(g).connect(audio.destination); o.start(t); o.stop(t + 0.4);
  } catch { /* pas de son disponible */ }
}

type Panel = null | { kind: "tool"; tool: Tool | null } | { kind: "routine"; routine: Routine | null } | { kind: "text"; text: string } | { kind: "settings" } | { kind: "widgets" } | { kind: "admin"; tab: AdminTab } | { kind: "courses" };
/** Courses est un écran de SYNAPSE, pas une app à lancer. */
const inside = (t: Tool) => t.type === "module" && t.target === "courses";

export function App({ initial, notice }: { initial: Config; notice: string | null }) {
  const [config, setConfig] = useState(initial);
  const [mode, setMode] = useState<Mode>(initial.preferences.defaultMode);
  const [query, setQuery] = useState("");
  const [searching, setSearching] = useState(false);
  const [pick, setPick] = useState(0);
  const [hover, setHover] = useState<{ tool: string | null; lobe: LobeId } | null>(null);
  const [filter, setFilter] = useState<LobeId | null>(null);
  const [zen, setZen] = useState(false);
  const [panel, setPanel] = useState<Panel>(null);
  const [toast, setToast] = useState<{ n: number; text: string; color: string } | null>(null);
  const [flat, setFlat] = useState(false);
  const [thinking, setThinking] = useState(false);
  const [focus, setFocus] = useState<Routine | null>(null);
  const [editing, setEditing] = useState(false);
  const desk = useDesk(config, mode === "hud" && !zen), { loadAll } = desk;
  const canvas = useRef<HTMLDivElement>(null), brain = useRef<Brain | null>(null), input = useRef<HTMLInputElement>(null), busy = useRef(false);
  const lobe = useCallback((id: LobeId) => config.lobes.find((l) => l.id === id)!, [config]);
  const hits = useMemo(() => search(config, query), [config, query]);

  const say = useCallback((text: string, color = "#e8edf6") => setToast({ n: Date.now(), text, color }), []);
  useEffect(() => { if (!toast) return; const t = setTimeout(() => setToast(null), 2600); return () => clearTimeout(t); }, [toast]);
  useEffect(() => { if (notice) say(notice, "#F59E0B"); }, [notice, say]);

  useEffect(() => {
    const colors = Object.fromEntries(initial.lobes.map((l) => [l.id, l.color])) as Record<LobeId, string>;
    const b = new Brain(canvas.current!, colors);
    brain.current = b; setFlat(b.unavailable); b.onUnavailable = () => setFlat(true);
    const size = () => b.resize(), move = (e: PointerEvent) => b.pointer(e.clientX, e.clientY), seen = () => (document.hidden ? b.stop() : b.start());
    const wake = () => b.start();
    addEventListener("focus", wake); addEventListener("resize", size); addEventListener("pointermove", move); document.addEventListener("visibilitychange", seen);
    const watch = setInterval(() => b.watch(), 1000), probe = setTimeout(() => void trace(() => b.report()), 9000);
    void onShown(() => { b.start(); setQuery(""); input.current?.focus(); });
    void applySystem(initial.preferences).then((m) => m && say(m, "#F59E0B"));
    return () => { clearInterval(watch); clearTimeout(probe); b.stop(); removeEventListener("focus", wake); removeEventListener("resize", size); removeEventListener("pointermove", move); document.removeEventListener("visibilitychange", seen); };
  }, [initial, say]);

  // Ce qui éclaire le cerveau : la recherche, sinon le survol, sinon le filtre du dock.
  useEffect(() => {
    const found = query && hits.length ? [...new Set(hits.map((h) => h.lobeId).filter((x): x is LobeId => !!x))] : null;
    brain.current?.focus(thinking ? ["ai"] : found ?? (hover ? [hover.lobe] : filter ? [filter] : []), thinking || hover || found ? 0.42 : 0.6);
  }, [query, hits, hover, filter, thinking]);
  useEffect(() => { brain.current?.setFree(zen); brain.current?.frame(zen ? 0 : mode === "hud" ? 0.02 : -0.06, zen ? 2.7 : mode === "hud" ? 2.3 : 2.05); }, [zen, mode]);

  const save = useCallback((next: Config) => { setConfig(next); saveConfig(next).catch((e) => say(`Enregistrement impossible : ${e}`, "#F43F5E")); }, [say]);
  const closeSearch = useCallback(() => { setSearching(false); setQuery(""); setPick(0); input.current?.blur(); }, []);
  const leave = useCallback(async () => { if (isMac && config.preferences.hideAfterLaunch) { await wait(650); brain.current?.stop(); await hideWindow(); } }, [config]);

  const launch = useCallback(async (tool: Tool) => {
    const l = lobe(tool.lobeId);
    brain.current?.shock(tool.lobeId); if (config.preferences.soundEnabled) chime();
    closeSearch();
    if (inside(tool)) { setPanel({ kind: "courses" }); return; }
    try { await launchTool(tool); say(isMac ? `${tool.name} est lancé` : `Aperçu : ${tool.name} s'ouvrirait ici`, l.color); await leave(); }
    catch (e) { say(String(e), "#F43F5E"); }
  }, [config, lobe, closeSearch, say, leave]);

  const runRoutine = useCallback(async (r: Routine) => {
    if (busy.current) return;
    busy.current = true; closeSearch();
    if (r.widgets.length) { setZen(false); setMode("hud"); setFocus(r); brain.current?.shock("comms"); if (config.preferences.soundEnabled) chime(); void loadAll(true, true, r.widgets); await wait(500); }
    const tools = r.toolIds.map((id) => config.tools.find((t) => t.id === id)).filter((t): t is Tool => !!t), failed: string[] = [];
    for (const [i, t] of tools.entries()) {
      if (i) { brain.current?.arc(tools[i - 1].lobeId, t.lobeId); await wait(320); }
      brain.current?.shock(t.lobeId); if (config.preferences.soundEnabled) chime(i);
      try { await launchTool(t); } catch { failed.push(t.name); }
      await wait(380);
    }
    busy.current = false;
    if (tools.some(inside)) { if (failed.length) say(`${r.name} : ${failed.join(", ")} introuvable`, "#F43F5E"); setPanel({ kind: "courses" }); return; }
    if (r.widgets.length) { if (failed.length) say(`${r.name} : ${failed.join(", ")} introuvable`, "#F43F5E"); return; }
    say(failed.length ? `${r.name} : ${failed.join(", ")} introuvable` : isMac ? `${r.name} est prêt` : `Aperçu : ${tools.map((t) => t.name).join(", ")}`, failed.length ? "#F43F5E" : "#e8edf6");
    if (!failed.length) await leave();
  }, [config, closeSearch, say, leave, loadAll]);

  const open = useCallback((h: Hit | undefined) => {
    if (!h) return;
    if (h.kind === "tool") void launch(config.tools.find((t) => t.id === h.id)!);
    else void runRoutine(config.routines.find((r) => r.id === h.id)!);
  }, [config, launch, runRoutine]);

  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      const typing = e.target instanceof HTMLElement && /INPUT|SELECT|TEXTAREA/.test(e.target.tagName);
      if (e.key === "Escape") {
        e.preventDefault();
        if (panel) setPanel(null); else if (query || searching) closeSearch(); else if (editing) setEditing(false); else if (zen) setZen(false); else if (focus) setFocus(null); else if (filter) setFilter(null); else void hideWindow();
        return;
      }
      if (panel || editing) return;
      if (((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") || (e.key === "/" && !typing)) { e.preventDefault(); setZen(false); setSearching(true); requestAnimationFrame(() => input.current?.focus()); return; }
      if (typing || e.metaKey || e.ctrlKey || e.altKey) return;
      if (e.key === "1" || e.code === "Digit1") setMode("hud");
      if (e.key === "2" || e.code === "Digit2") setMode("constellation");
    };
    addEventListener("keydown", key); return () => removeEventListener("keydown", key);
  }, [panel, query, searching, editing, zen, focus, filter, closeSearch]);

  const drag = useRef<{ x: number; y: number } | null>(null);
  const barShown = !zen && (mode === "hud" || searching);
  const hovered = hover?.tool ? config.tools.find((t) => t.id === hover.tool) : null;
  const matched = query ? new Set(hits.map((h) => h.id)) : null;

  return (
    <main className="fixed inset-0 overflow-clip" onContextMenu={(e) => { if (isMac) e.preventDefault(); }}>
      <div className="sky absolute inset-0" />
      <div ref={canvas} role="img" aria-label="Cerveau neural en trois dimensions, en cinq lobes" className={`absolute inset-0 h-full w-full ${zen ? "cursor-grab active:cursor-grabbing" : ""}`} style={{ touchAction: "none" }}
        onPointerDown={(e) => { if (zen) { drag.current = { x: e.clientX, y: e.clientY }; e.currentTarget.setPointerCapture(e.pointerId); } else if (searching && !query) closeSearch(); }}
        onPointerMove={(e) => { if (drag.current) { brain.current?.drag(e.clientX - drag.current.x, e.clientY - drag.current.y); drag.current = { x: e.clientX, y: e.clientY }; } }}
        onPointerUp={() => { drag.current = null; }} onPointerCancel={() => { drag.current = null; }}
        onWheel={(e) => { if (zen) brain.current?.zoomBy(e.deltaY); }} />
      {flat && <p className="absolute inset-x-0 top-[45%] text-center text-sm text-white/60">Le rendu 3D n'est pas disponible sur cet écran.</p>}

      <Threads brain={brain} config={config} on={mode === "constellation" && !zen} hover={hover} matched={matched} />
      <Constellation config={config} on={mode === "constellation" && !zen} hover={hover} matched={matched} setHover={setHover} launch={launch} edit={(tool) => setPanel({ kind: "tool", tool })} />

      {editing && <div aria-hidden className="absolute inset-0 z-[21] bg-[#05070d]/45" />}
      <TopBar mode={mode} setMode={setMode} zen={zen} setZen={(z) => { setZen(z); closeSearch(); setHover(null); }} add={() => setPanel({ kind: "tool", tool: null })} settings={() => setPanel({ kind: "settings" })} />

      <Desktop config={config} desk={desk} on={mode === "hud" && !zen} focus={focus?.widgets ?? null} say={say} leave={leave} settings={() => setPanel({ kind: "widgets" })} admin={(tab) => setPanel({ kind: "admin", tab })}
        editing={editing} edit={(on) => { if (on) { closeSearch(); setFocus(null); } setEditing(on); }} change={(p) => save({ ...config, ...p })} />

      <div className={`fade absolute left-1/2 top-[calc(11.5%+66px)] z-10 flex -translate-x-1/2 justify-center gap-2 ${mode === "hud" && !zen && !query ? "" : "gone -translate-y-3"}`}>
        {config.routines.slice(0, 4).map((r) => (
          <button key={r.id} onClick={() => void runRoutine(r)} onContextMenu={(e) => { e.preventDefault(); setPanel({ kind: "routine", routine: r }); }} aria-label={`Lancer la routine ${r.name}`}
            onPointerEnter={() => { const t = config.tools.find((x) => x.id === r.toolIds[0]); if (t) setHover({ tool: null, lobe: t.lobeId }); }} onPointerLeave={() => setHover(null)} aria-pressed={focus?.id === r.id}
            className={`glass group flex h-11 w-fit items-center gap-2.5 whitespace-nowrap rounded-full px-4 text-[14px] transition-colors duration-300 hover:bg-white/10 hover:text-white ${focus?.id === r.id ? "!border-white/40 text-white" : "text-white/80"}`}>
            <Icon name={r.icon} size={17} /><span>{r.name}</span>
            {!!r.toolIds.length && <span className="flex gap-1" aria-hidden>{r.toolIds.map((id) => { const t = config.tools.find((x) => x.id === id); return t && <i key={id} className="size-1.5 rounded-full" style={{ background: lobe(t.lobeId).color }} />; })}</span>}
          </button>
        ))}
      </div>

      <div className={`fade absolute left-1/2 top-[11.5%] z-20 w-[min(460px,calc(100vw-48px))] -translate-x-1/2 ${barShown ? "" : "gone -translate-y-3"}`}>
        <div className={`glass mx-auto flex h-[52px] items-center gap-3 rounded-full px-5 transition-[width] duration-500 ease-syn ${searching || query ? "w-full" : "w-[min(300px,100%)]"}`}>
          <Search size={18} strokeWidth={1.5} className="shrink-0 text-white/60" aria-hidden />
          <input ref={input} value={query} role="combobox" aria-expanded={!!query} aria-controls="resultats" aria-label="Rechercher un outil ou une routine, ou coller un texte" placeholder={searching ? "Rechercher, ou coller un texte" : "Rechercher"} spellCheck={false} autoComplete="off"
            onFocus={() => setSearching(true)} onBlur={() => { if (!query) setSearching(false); }} onChange={(e) => { setQuery(e.target.value); setPick(0); }}
            onPaste={(e) => { const text = e.clipboardData.getData("text/plain"); if (text.trim().length > 40 || /\S\s*\n\s*\S/.test(text)) { e.preventDefault(); closeSearch(); setPanel({ kind: "text", text }); } }}
            onKeyDown={(e) => {
              const n = Math.min(6, hits.length);
              if (e.key === "ArrowDown" && n) { e.preventDefault(); setPick((p) => (p + 1) % n); }
              if (e.key === "ArrowUp" && n) { e.preventDefault(); setPick((p) => (p - 1 + n) % n); }
              if (e.key === "Enter" && !e.nativeEvent.isComposing) { e.preventDefault(); open(hits[pick]); }
            }}
            className="min-w-0 flex-1 bg-transparent text-[17px] outline-none" />
          {query ? <button onClick={closeSearch} aria-label="Effacer la recherche" className="text-white/60 hover:text-white"><X size={17} strokeWidth={1.5} /></button> : <span className="text-[13px] text-white/60">⌘K</span>}
        </div>
        {query && (
          <div id="resultats" role="listbox" aria-label="Résultats" className="rise mt-3 flex flex-col items-center gap-1.5">
            {hits.slice(0, 6).map((h, i) => (
              <button key={h.kind + h.id} role="option" aria-selected={i === pick} onPointerMove={() => setPick(i)} onMouseDown={(e) => e.preventDefault()} onClick={() => open(h)}
                className={`flex h-11 items-center gap-3 rounded-full px-5 text-[15px] transition-all duration-300 ease-syn ${i === pick ? "glass scale-100 text-white" : "scale-[.96] border border-transparent text-white/70"}`}>
                <Icon name={h.icon} size={18} /><span>{h.name}</span>
                {h.lobeId ? <i className="size-1.5 rounded-full" style={{ background: lobe(h.lobeId).color }} aria-hidden /> : <span className="text-[13px] text-white/60">Routine</span>}
              </button>
            ))}
            {!hits.length && (query.trim().length > 25
              ? <button onMouseDown={(e) => e.preventDefault()} onClick={() => { const text = query; closeSearch(); setPanel({ kind: "text", text }); }} className="glass flex h-11 items-center gap-3 rounded-full px-5 text-[15px]"><Icon name="sparkles" size={18} />Travailler ce texte</button>
              : <p className="py-3 text-[15px] text-white/65">Aucun outil trouvé. Ajoutez-le avec le bouton +.</p>)}
          </div>
        )}
      </div>

      <Dock config={config} on={mode === "hud" && !zen} filter={filter} setFilter={setFilter} setHover={setHover} launch={launch} edit={(tool) => setPanel({ kind: "tool", tool })} />

      <BudgetCard on={(mode === "constellation" || !config.widgets.includes("budget")) && !focus && hovered?.type === "app" && hovered.target === "PRISM" && !zen && !panel && !query && !toast} />

      {focus && mode === "hud" && !zen && (
        <div className="pointer-events-none absolute inset-x-0 bottom-[178px] z-10 flex justify-center px-6 max-lg:top-[250px] max-lg:bottom-auto">
          <section aria-label={focus.name} className="glass rise pointer-events-auto w-full max-w-[min(480px,calc(100vw-660px))] min-w-[300px] rounded-[26px] px-6 py-5">
            <p className="text-[22px] font-medium">{focus.name}</p>
            <p aria-live="polite" className="mt-1 text-[16px] leading-relaxed text-white/85">{brief(desk.data, focus.widgets) || "Lecture en cours…"}</p>
            <button onClick={() => setFocus(null)} className="mt-3 h-10 rounded-full bg-white/12 px-5 text-[14px] hover:bg-white/20">Terminer</button>
          </section>
        </div>
      )}

      <div role="status" className="pointer-events-none absolute inset-x-0 bottom-[168px] z-30 flex justify-center">
        {toast && <div key={toast.n} className="glass rise flex items-center gap-2.5 rounded-full px-5 py-2.5 text-[14px]"><i className="size-1.5 rounded-full" style={{ background: toast.color, boxShadow: `0 0 10px ${toast.color}` }} aria-hidden />{toast.text}</div>}
      </div>
      {zen && <p className="rise pointer-events-none absolute inset-x-0 bottom-8 text-center text-[14px] text-white/60">Glisser pour tourner, molette pour zoomer, Échap pour revenir</p>}

      {panel?.kind === "tool" && <ToolPanel key={panel.tool?.id ?? "new"} config={config} tool={panel.tool} close={() => setPanel(null)} toRoutine={() => setPanel({ kind: "routine", routine: null })}
        remove={(t) => { save({ ...config, tools: config.tools.filter((x) => x.id !== t.id), routines: config.routines.map((r) => ({ ...r, toolIds: r.toolIds.filter((i) => i !== t.id) })).filter((r) => r.toolIds.length || r.widgets.length) }); setPanel(null); say(`${t.name} est retiré`); }}
        submit={(t) => { const known = config.tools.some((x) => x.id === t.id); save({ ...config, tools: known ? config.tools.map((x) => (x.id === t.id ? t : x)) : [...config.tools, t] }); setPanel(null); brain.current?.shock(t.lobeId); say(known ? `${t.name} est modifié` : `${t.name} est ajouté`, lobe(t.lobeId).color); }} />}
      {panel?.kind === "routine" && <RoutinePanel key={panel.routine?.id ?? "new"} config={config} routine={panel.routine} close={() => setPanel(null)} toTool={() => setPanel({ kind: "tool", tool: null })}
        remove={(r) => { save({ ...config, routines: config.routines.filter((x) => x.id !== r.id) }); setPanel(null); say(`${r.name} est retirée`); }}
        submit={(r) => { const known = config.routines.some((x) => x.id === r.id); save({ ...config, routines: known ? config.routines.map((x) => (x.id === r.id ? r : x)) : [...config.routines, r] }); setPanel(null); say(known ? `${r.name} est modifiée` : `${r.name} est ajoutée`); }} />}
      {panel?.kind === "text" && <TextPanel initial={panel.text} close={() => setPanel(null)} busy={setThinking} />}
      {panel?.kind === "admin" && <AdminPanel data={desk.data.admin} tab={panel.tab} close={() => setPanel(null)} reload={desk.admin} say={say} />}
      {panel?.kind === "courses" && <CoursesPanel close={() => setPanel(null)} say={say} />}
      {panel?.kind === "widgets" && <WidgetsPanel config={config} reload={(id) => void desk.load(id, { force: true })} place={() => { setPanel(null); closeSearch(); setFocus(null); setZen(false); setMode("hud"); setEditing(true); }} close={() => setPanel(null)} change={(p) => save({ ...config, ...p })} />}
      {panel?.kind === "settings" && <SettingsPanel config={config} widgets={() => setPanel({ kind: "widgets" })} close={() => setPanel(null)} change={(p) => { const next = { ...config, preferences: { ...config.preferences, ...p } }; save(next); void applySystem(next.preferences).then((m) => m && say(m, "#F59E0B")); }} />}
    </main>
  );
}

function TopBar({ mode, setMode, zen, setZen, add, settings }: { mode: Mode; setMode: (m: Mode) => void; zen: boolean; setZen: (z: boolean) => void; add: () => void; settings: () => void }) {
  const [now, setNow] = useState(new Date());
  useEffect(() => { const t = setInterval(() => setNow(new Date()), 5000); return () => clearInterval(t); }, []);
  const tool = "flex size-11 items-center justify-center rounded-full text-white/65 transition-colors duration-300 hover:bg-white/10 hover:text-white";
  return (
    <header className="absolute inset-x-6 top-5 z-10 grid grid-cols-[1fr_auto_1fr] items-center">
      <p className={`fade hidden text-[14px] text-white/65 sm:block ${zen ? "gone" : ""}`}><span className="text-white/90">{now.toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit" })}</span>&ensp;{now.toLocaleDateString("fr-FR", { weekday: "long", day: "numeric", month: "long" })}</p>
      <div className={`glass fade relative col-start-2 grid grid-cols-2 rounded-full p-1 text-[14px] ${zen ? "gone -translate-y-3" : ""}`}>
        <span aria-hidden className="absolute inset-y-1 left-1 w-[calc(50%-4px)] rounded-full bg-white/12 transition-transform duration-500 ease-syn" style={{ transform: `translateX(${mode === "hud" ? 0 : 100}%)` }} />
        {([["hud", "HUD & Dock"], ["constellation", "Constellation"]] as const).map(([m, n]) => <button key={m} onClick={() => setMode(m)} aria-pressed={mode === m} className={`relative h-9 whitespace-nowrap rounded-full px-4 transition-colors duration-300 sm:px-5 ${mode === m ? "text-white" : "text-white/65 hover:text-white"}`}>{n}</button>)}
      </div>
      <div className="col-start-3 flex justify-end">
        <button className={tool} aria-pressed={zen} aria-label={zen ? "Quitter le mode Zen" : "Mode Zen"} title="Mode Zen" onClick={() => setZen(!zen)}><Orbit size={19} strokeWidth={1.5} /></button>
        <button className={`${tool} fade ${zen ? "gone" : ""}`} aria-label="Ajouter" title="Ajouter" onClick={add}><Plus size={20} strokeWidth={1.5} /></button>
        <button className={`${tool} fade ${zen ? "gone" : ""}`} aria-label="Paramètres" title="Paramètres" onClick={settings}><Settings size={19} strokeWidth={1.5} /></button>
      </div>
    </header>
  );
}

interface Zone { config: Config; on: boolean; setHover: (h: { tool: string | null; lobe: LobeId } | null) => void; launch: (t: Tool) => void; edit: (t: Tool) => void }

function Dock({ config, on, filter, setFilter, setHover, launch, edit }: Zone & { filter: LobeId | null; setFilter: (f: LobeId | null) => void }) {
  const bar = useRef<HTMLDivElement>(null), [tip, setTip] = useState<string | null>(null);
  const tools = config.lobes.flatMap((l) => config.tools.filter((t) => t.lobeId === l.id && (!filter || filter === l.id)));
  const [vw, setVw] = useState(innerWidth);
  useEffect(() => { const f = () => setVw(innerWidth); addEventListener("resize", f); return () => removeEventListener("resize", f); }, []);
  const base = Math.max(30, Math.min(50, (vw - 90) / Math.max(1, tools.length) - 4));
  // Le grossissement se calcule sur les positions au repos : les icônes ne fuient pas sous le curseur.
  const shape = (x: number | null) => {
    const items = [...(bar.current?.querySelectorAll<HTMLElement>("[data-item]") ?? [])], n = items.length, mid = vw / 2;
    items.forEach((el, i) => {
      const c = mid + (i - (n - 1) / 2) * (base + 4), s = x === null ? 1 : magnify(Math.abs(x - c));
      el.style.transition = x === null ? "width .4s var(--ease-syn), height .4s var(--ease-syn)" : "width .09s linear, height .09s linear";
      el.style.width = el.style.height = `${base * s}px`; el.style.fontSize = `${base * s * 0.46}px`;
    });
  };
  return (
    <div className={`fade absolute inset-x-0 bottom-6 flex flex-col items-center gap-3 ${on ? "" : "gone translate-y-6"}`}>
      <div className="flex" role="group" aria-label="Filtrer par lobe">
        {config.lobes.map((l) => (
          <button key={l.id} aria-pressed={filter === l.id} aria-label={`Lobe ${l.name}`} title={l.name} onClick={() => setFilter(filter === l.id ? null : l.id)} onPointerEnter={() => setHover({ tool: null, lobe: l.id })} onPointerLeave={() => setHover(null)} className="group grid h-8 w-9 place-items-center rounded-full">
            <i className={`rounded-full transition-all duration-500 ease-syn group-hover:scale-125 ${filter === l.id ? "h-2.5 w-6" : "size-2.5"}`} style={{ background: l.color, opacity: filter && filter !== l.id ? 0.35 : 1, boxShadow: filter === l.id ? `0 0 14px ${l.color}` : "none" }} />
          </button>
        ))}
      </div>
      <div ref={bar} onPointerMove={(e) => { if (e.pointerType === "mouse") shape(e.clientX); }} onPointerLeave={() => { shape(null); setTip(null); setHover(null); }} className="glass flex max-w-[calc(100vw-24px)] items-end gap-1 rounded-[24px] px-3 py-2.5" style={{ height: base + 22 }}>
        {tools.map((t) => {
          const c = config.lobes.find((l) => l.id === t.lobeId)!.color, show = () => { setTip(t.id); setHover({ tool: t.id, lobe: t.lobeId }); };
          return (
            <button key={t.id} data-item aria-label={t.name} onPointerEnter={show} onFocus={show} onBlur={() => { setTip(null); setHover(null); }} onClick={() => launch(t)} onContextMenu={(e) => { e.preventDefault(); edit(t); }}
              className="relative grid shrink-0 place-items-center rounded-[28%] active:brightness-150" style={{ width: base, height: base, fontSize: base * 0.46, color: tip === t.id ? "#fff" : `color-mix(in oklab, ${c} 62%, white)` }}>
              {tip === t.id && <span className="glass pointer-events-none absolute bottom-[calc(100%+12px)] flex items-center gap-2 whitespace-nowrap rounded-full px-3.5 py-1.5 text-[13px] text-white"><i className="size-1.5 rounded-full" style={{ background: c }} />{t.name}</span>}
              <Icon name={t.icon} />
            </button>
          );
        })}
      </div>
    </div>
  );
}

function useSpots(config: Config) {
  const [size, setSize] = useState([innerWidth, innerHeight]);
  useEffect(() => { const f = () => setSize([innerWidth, innerHeight]); addEventListener("resize", f); return () => removeEventListener("resize", f); }, []);
  return useMemo(() => config.lobes.flatMap((l) => { const ts = config.tools.filter((t) => t.lobeId === l.id), s = sectorSpots(l.sectorAngle, ts.length, size[0], size[1]); return ts.map((tool, i) => ({ tool, lobe: l, ...s[i] })); }), [config, size]);
}

function Threads({ brain, config, on, hover, matched }: { brain: React.RefObject<Brain | null>; config: Config; on: boolean; hover: { tool: string | null; lobe: LobeId } | null; matched: Set<string> | null }) {
  const spots = useSpots(config), svg = useRef<SVGSVGElement>(null);
  useEffect(() => {
    if (!on) return;
    const paths = [...svg.current!.querySelectorAll("path")], dots = [...svg.current!.querySelectorAll("circle")];
    const draw = () => {
      const b = brain.current; if (!b) return;
      const at = Object.fromEntries(config.lobes.map((l) => [l.id, b.project(l.id)]));
      spots.forEach((s, i) => { const p = at[s.lobe.id], x = s.x - s.side * 70, m = x + (p.x - x) * 0.45; paths[i]?.setAttribute("d", `M${x.toFixed(1)} ${s.y.toFixed(1)}C${m.toFixed(1)} ${s.y.toFixed(1)} ${(p.x - (p.x - x) * 0.3).toFixed(1)} ${p.y.toFixed(1)} ${p.x.toFixed(1)} ${p.y.toFixed(1)}`); });
      config.lobes.forEach((l, i) => { dots[i]?.setAttribute("cx", at[l.id].x.toFixed(1)); dots[i]?.setAttribute("cy", at[l.id].y.toFixed(1)); });
    };
    if (brain.current) brain.current.onFrame = draw;
    return () => { if (brain.current) brain.current.onFrame = null; };
  }, [on, spots, config, brain]);
  return (
    <svg ref={svg} aria-hidden className={`fade pointer-events-none absolute inset-0 h-full w-full ${on ? "" : "gone"}`} fill="none">
      {spots.map(({ tool, lobe }) => { const hot = hover?.tool === tool.id || matched?.has(tool.id), low = matched ? !hot : hover && hover.lobe !== lobe.id; return <path key={tool.id} stroke={lobe.color} strokeWidth={hot ? 1.8 : 1} style={{ transition: "opacity .4s", opacity: hot ? 1 : low ? 0.1 : 0.34, filter: hot ? `drop-shadow(0 0 5px ${lobe.color})` : "none" }} />; })}
      {config.lobes.map((l) => <circle key={l.id} r={hover?.lobe === l.id ? 4 : 2.4} fill={l.color} opacity={0.9} />)}
    </svg>
  );
}

function Constellation({ config, on, hover, matched, setHover, launch, edit }: Zone & { hover: { tool: string | null; lobe: LobeId } | null; matched: Set<string> | null }) {
  const spots = useSpots(config);
  return (
    <div className={`fade pointer-events-none absolute inset-0 ${on ? "" : "gone scale-[1.03]"}`}>
      {spots.map(({ tool, lobe, x, y }) => {
        const hot = hover?.tool === tool.id || matched?.has(tool.id), low = matched ? !hot : hover && hover.lobe !== lobe.id;
        return (
          <button key={tool.id} onPointerEnter={() => setHover({ tool: tool.id, lobe: lobe.id })} onPointerLeave={() => setHover(null)} onFocus={() => setHover({ tool: tool.id, lobe: lobe.id })} onBlur={() => setHover(null)} onClick={() => launch(tool)} onContextMenu={(e) => { e.preventDefault(); edit(tool); }}
            className={`glass absolute flex h-10 w-[148px] items-center gap-2 rounded-full px-3.5 text-[14px] transition-[opacity,transform,border-color] duration-500 ease-syn ${on ? "pointer-events-auto" : ""}`}
            style={{ left: x, top: y, transform: `translate(-50%,-50%) scale(${hot ? 1.06 : 1})`, opacity: low ? 0.35 : 1, borderColor: hot ? lobe.color : undefined }}>
            <Icon name={tool.icon} size={17} /><span className="min-w-0 flex-1 truncate text-left">{tool.name}</span><i className="size-1.5 shrink-0 rounded-full" style={{ background: lobe.color }} aria-hidden />
          </button>
        );
      })}
    </div>
  );
}

function AddSwitch({ routine, other }: { routine: boolean; other: () => void }) {
  const cls = (on: boolean) => `h-9 rounded-full text-[14px] transition-colors duration-300 ${on ? "bg-white/12 text-white" : "text-white/65 hover:text-white"}`;
  return <div className="mb-4 grid grid-cols-2 rounded-full bg-white/5 p-1"><button type="button" aria-pressed={!routine} onClick={routine ? other : undefined} className={cls(!routine)}>Outil</button><button type="button" aria-pressed={routine} onClick={routine ? undefined : other} className={cls(routine)}>Routine</button></div>;
}
function IconPicker({ value, set }: { value: string; set: (n: string) => void }) {
  return (
    <fieldset className="mb-4"><legend className="mb-1.5 text-[13px] text-white/70">Icône</legend>
      <div className="flex flex-wrap gap-0.5">{Object.keys(ICONS).map((n) => <button type="button" key={n} aria-label={`Icône ${n}`} aria-pressed={value === n} onClick={() => set(n)} className={`grid size-9 place-items-center rounded-xl ${value === n ? "bg-white/15 text-white" : "text-white/60 hover:text-white"}`}><Icon name={n} size={18} /></button>)}</div>
    </fieldset>
  );
}
function PanelButtons({ known, close, remove }: { known: boolean; close: () => void; remove: () => void }) {
  return (
    <div className="flex items-center justify-end gap-2">
      {known && <button type="button" onClick={remove} className="mr-auto h-11 rounded-full px-3 text-[15px] text-[#fda4af] hover:bg-white/8">Retirer</button>}
      <button type="button" onClick={close} className="h-11 rounded-full px-4 text-[15px] text-white/70 hover:bg-white/8">Annuler</button>
      <button className="h-11 rounded-full bg-white/90 px-5 text-[15px] font-medium text-[#05070d] hover:bg-white">{known ? "Enregistrer" : "Ajouter"}</button>
    </div>
  );
}

function RoutinePanel({ config, routine, close, toTool, submit, remove }: { config: Config; routine: Routine | null; close: () => void; toTool: () => void; submit: (r: Routine) => void; remove: (r: Routine) => void }) {
  const [name, setName] = useState(routine?.name ?? ""), [icon, setIcon] = useState(routine?.icon ?? "zap"), [ids, setIds] = useState(routine?.toolIds ?? []), [shown, setShown] = useState(routine?.widgets ?? []), [error, setError] = useState<string | null>(null);
  return (
    <Modal title={routine ? "Modifier la routine" : "Ajouter"} close={close}>
      <form onSubmit={(e) => {
        e.preventDefault(); const n = name.trim();
        const problem = !n ? "Donnez un nom à la routine." : !ids.length && !shown.length ? "Choisissez au moins un widget ou un outil." : !routine && config.routines.length >= 4 ? "Quatre routines au plus : retirez-en une d'abord." : null;
        if (problem) setError(problem); else submit({ id: routine?.id ?? newId(n, config.routines), name: n, icon, toolIds: ids, widgets: shown });
      }}>
        {!routine && <AddSwitch routine other={toTool} />}
        <label className="mb-3.5 grid gap-1.5 text-[13px] text-white/70">Nom<input className="field" maxLength={40} value={name} onChange={(e) => { setName(e.target.value); setError(null); }} /></label>
        <fieldset className="mb-4"><legend className="mb-1.5 text-[13px] text-white/70">Widgets mis en avant</legend>
          <div className="flex flex-wrap gap-2">{WIDGETS.map((w) => { const on = shown.includes(w.id); return <button type="button" key={w.id} aria-pressed={on} onClick={() => { setShown(on ? shown.filter((x) => x !== w.id) : [...shown, w.id]); setError(null); }} className={`h-10 rounded-full border px-3.5 text-[14px] ${on ? "border-white/40 bg-white/12 text-white" : "border-white/12 text-white/70 hover:text-white"}`}>{w.name}</button>; })}</div>
        </fieldset>
        <fieldset className="mb-4"><legend className="mb-1.5 text-[13px] text-white/70">Outils à ouvrir, dans l'ordre</legend>
          <div className="flex flex-wrap gap-2">{config.tools.map((t) => { const at = ids.indexOf(t.id); return <button type="button" key={t.id} aria-pressed={at >= 0} onClick={() => { setIds(at >= 0 ? ids.filter((i) => i !== t.id) : [...ids, t.id]); setError(null); }} className={`flex h-10 items-center gap-2 rounded-full border px-3.5 text-[14px] ${at >= 0 ? "border-white/40 bg-white/12 text-white" : "border-white/12 text-white/70 hover:text-white"}`}><Icon name={t.icon} size={16} />{t.name}{at >= 0 && <span className="text-white/65">{at + 1}</span>}</button>; })}</div>
        </fieldset>
        <IconPicker value={icon} set={setIcon} />
        {error && <p role="alert" className="mb-3 text-[14px] text-[#fda4af]">{error}</p>}
        <PanelButtons known={!!routine} close={close} remove={() => routine && remove(routine)} />
      </form>
    </Modal>
  );
}

function ToolPanel({ config, tool, close, toRoutine, submit, remove }: { config: Config; tool: Tool | null; close: () => void; toRoutine: () => void; submit: (t: Tool) => void; remove: (t: Tool) => void }) {
  const [f, setF] = useState<Tool>(tool ?? { id: "", name: "", lobeId: "code", type: "app", target: "", icon: "circle" }), [error, setError] = useState<string | null>(null);
  const put = (p: Partial<Tool>) => { setF((x) => ({ ...x, ...p })); setError(null); };
  const lab = "mb-3.5 grid gap-1.5 text-[13px] text-white/70";
  return (
    <Modal title={tool ? "Modifier l'outil" : "Ajouter"} close={close}>
      <form onSubmit={(e) => { e.preventDefault(); const name = f.name.trim(), problem = name ? targetProblem(f.type, f.target) : "Donnez un nom à l'outil."; if (problem) { setError(problem); return; } submit({ ...f, name, target: f.target.trim(), id: tool?.id ?? newId(name, config.tools) }); }}>
        {!tool && <AddSwitch routine={false} other={toRoutine} />}
        <label className={lab}>Nom<input className="field" maxLength={40} value={f.name} onChange={(e) => put({ name: e.target.value })} /></label>
        <div className="grid grid-cols-2 gap-3">
          <label className={lab}>Lobe<select className="field" value={f.lobeId} onChange={(e) => put({ lobeId: e.target.value as LobeId })}>{config.lobes.map((l) => <option key={l.id} value={l.id}>{l.name}</option>)}</select></label>
          <label className={lab}>Type<select className="field" value={f.type} onChange={(e) => put({ type: e.target.value as ToolType })}><option value="app">App Mac</option><option value="url">Adresse web</option><option value="script">Script</option>{tool?.type === "module" && <option value="module">Intégré à SYNAPSE</option>}</select></label>
        </div>
        {f.type !== "module" && <label className={lab}>{f.type === "app" ? "Nom de l'app" : f.type === "url" ? "Adresse" : "Fichier du script"}<input className="field" value={f.target} spellCheck={false} placeholder={f.type === "app" ? "Visual Studio Code" : f.type === "url" ? "https://" : "~/Scripts/matin.sh"} onChange={(e) => put({ target: e.target.value })} /></label>}
        {f.type === "script" && <p className="mb-3.5 text-[13px] text-[#fbbf24]">Ce script aura les mêmes droits que vous sur ce Mac. N'ajoutez que des fichiers que vous connaissez.</p>}
        <IconPicker value={f.icon} set={(icon) => put({ icon })} />
        {error && <p role="alert" className="mb-3 text-[14px] text-[#fda4af]">{error}</p>}
        <PanelButtons known={!!tool} close={close} remove={() => tool && remove(tool)} />
      </form>
    </Modal>
  );
}

function SettingsPanel({ config, widgets, close, change }: { config: Config; widgets: () => void; close: () => void; change: (p: Partial<Config["preferences"]>) => void }) {
  const p = config.preferences, row = "flex min-h-13 w-full items-center justify-between gap-4 border-b border-white/8 text-left text-[15px]";
  const toggle = (label: string, on: boolean, set: (v: boolean) => void) => (
    <button role="switch" aria-checked={on} onClick={() => set(!on)} className={row}>{label}<span className={`flex h-6 w-10 shrink-0 rounded-full p-0.5 transition-colors duration-300 ${on ? "bg-[#38bdf8]" : "bg-white/20"}`}><i className={`size-5 rounded-full bg-white transition-transform duration-300 ease-syn ${on ? "translate-x-4" : ""}`} /></span></button>
  );
  const pickRow = (label: string, value: string, options: [string, string][], set: (v: string) => void) => (
    <label className={row}>{label}<select className="field !w-auto" value={value} onChange={(e) => set(e.target.value)}>{options.map(([v, n]) => <option key={v} value={v}>{n}</option>)}</select></label>
  );
  return (
    <Modal title="Paramètres" close={close}>
      {pickRow("Mode à l'ouverture", p.defaultMode, [["hud", "HUD & Dock"], ["constellation", "Constellation"]], (v) => change({ defaultMode: v as Mode }))}
      {pickRow("Raccourci global", p.globalShortcut, [["Alt+Space", "⌥ Espace"], ["Super+Shift+Space", "⌘ ⇧ Espace"]], (v) => change({ globalShortcut: v }))}
      {toggle("Ouvrir au démarrage du Mac", p.launchAtLogin, (v) => change({ launchAtLogin: v }))}
      {toggle("Ouvrir Kobo quand la liseuse est branchée", p.openKoboOnPlug, (v) => change({ openKoboOnPlug: v }))}
      {toggle("Masquer après un lancement", p.hideAfterLaunch, (v) => change({ hideAfterLaunch: v }))}
      {toggle("Sons", p.soundEnabled, (v) => change({ soundEnabled: v }))}
      <button onClick={widgets} className={row}>Widgets et actualités<span className="text-white/65">{config.widgets.length} affiché{config.widgets.length > 1 ? "s" : ""}</span></button>
      <UpdateRow />
      <p className="my-4 text-[13px] text-white/65">Pour modifier ou retirer un outil ou une routine, faites un clic droit dessus.</p>
      <div className="flex justify-end"><button onClick={close} className="h-11 rounded-full bg-white/90 px-5 text-[15px] font-medium text-[#05070d] hover:bg-white">Fermer</button></div>
    </Modal>
  );
}
