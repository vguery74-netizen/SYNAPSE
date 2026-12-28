import { useEffect, useRef, useState } from "react";
import { copyText, isMac, stopWork, workText, type TextAction } from "./backend";
import { Modal } from "./Modal";

const LIMIT = 5000;
const ACTIONS: [TextAction, string][] = [["resumer", "Résumer"], ["reformuler", "Reformuler"], ["corriger", "Corriger"]];

/** Travailler un texte avec le modèle d'Apple. Rien n'est enregistré : fermer efface tout. */
export function TextPanel({ initial, close, busy }: { initial: string; close: () => void; busy: (on: boolean) => void }) {
  const [text, setText] = useState(initial), [action, setAction] = useState<TextAction | null>(null), [result, setResult] = useState("");
  const [state, setState] = useState<"idle" | "running" | "done" | "stopped">("idle"), [error, setError] = useState<string | null>(null), [copied, setCopied] = useState(false);
  const run = useRef(0);
  useEffect(() => { busy(state === "running"); }, [state, busy]);
  useEffect(() => () => { run.current = -1; busy(false); void stopWork(); }, [busy]);
  const length = [...text.trim()].length, blocked = !length || length > LIMIT;

  const start = async (a: TextAction) => {
    if (blocked) return;
    const n = ++run.current;
    setAction(a); setResult(""); setError(null); setCopied(false); setState("running");
    try { await workText(a, text, (t) => { if (run.current === n) setResult(t); }); if (run.current === n) setState("done"); }
    catch (e) { if (run.current === n) { setError(String(e instanceof Error ? e.message : e)); setState("idle"); } }
  };
  const stop = () => { run.current++; setState("stopped"); void stopWork(); };

  return (
    <Modal title="Travailler un texte" close={close} wide>
      <label className="grid gap-1.5 text-[13px] text-white/70">Texte
        <textarea className="field max-h-[30vh] min-h-28 resize-none !h-auto !py-3 leading-relaxed" rows={6} value={text} onChange={(e) => setText(e.target.value)} />
      </label>
      <p className={`mt-1.5 text-[13px] ${length > LIMIT ? "text-[#fda4af]" : "text-white/60"}`}>{length.toLocaleString("fr-FR")} caractères sur {LIMIT.toLocaleString("fr-FR")}{length > LIMIT ? " : traitez-le en plusieurs parties" : ""}</p>
      <div className="mt-3 flex flex-wrap gap-2">
        {ACTIONS.map(([a, name]) => <button key={a} disabled={blocked || state === "running"} aria-pressed={action === a} onClick={() => void start(a)} className={`h-11 rounded-full px-5 text-[15px] transition-colors duration-300 disabled:opacity-45 ${action === a ? "bg-white/90 font-medium text-[#05070d]" : "border border-white/15 text-white/85 hover:bg-white/10"}`}>{name}</button>)}
        {state === "running" && <button onClick={stop} className="h-11 rounded-full px-4 text-[15px] text-[#fda4af] hover:bg-white/8">Arrêter</button>}
      </div>
      {error && <p role="alert" className="mt-4 text-[15px] text-[#fda4af]">{error}</p>}
      {(state === "running" || result) && (
        <div className="rise mt-5 rounded-[20px] border border-white/14 bg-white/6 p-5">
          <p aria-live="polite" aria-busy={state === "running"} className="max-h-[30vh] overflow-y-auto whitespace-pre-wrap text-[16px] leading-relaxed select-text">{result || "Le modèle réfléchit…"}</p>
          <div className="mt-4 flex items-center justify-between gap-4">
            <p className="text-[13px] text-white/65">{isMac ? "Texte produit par l'IA d'Apple, sur ce Mac. Relisez-le avant de l'utiliser." : "Exemple : l'aperçu ne peut pas appeler l'IA d'Apple."}{state === "stopped" ? " Réponse interrompue." : ""}</p>
            <button disabled={!result || state === "running"} onClick={() => copyText(result).then(() => setCopied(true)).catch((e) => setError(String(e)))} className="h-11 shrink-0 rounded-full bg-white/12 px-5 text-[15px] hover:bg-white/20 disabled:opacity-45">{copied ? "Copié" : "Copier"}</button>
          </div>
        </div>
      )}
      <div className="mt-5 flex justify-end"><button onClick={close} className="h-11 rounded-full px-4 text-[15px] text-white/70 hover:bg-white/8">Fermer</button></div>
    </Modal>
  );
}
