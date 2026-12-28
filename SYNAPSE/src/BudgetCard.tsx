import { useEffect, useState } from "react";
import { budgetGlance, isMac, type Glance } from "./backend";

let kept: { at: number; glance: Glance } | null = null;

/** Le coup d'œil au survol de Budget : les chiffres de l'Accueil de PRISM, relus à chaque survol. */
export function BudgetCard({ on }: { on: boolean }) {
  const [glance, setGlance] = useState<Glance | null>(kept?.glance ?? null), [error, setError] = useState<string | null>(null);
  useEffect(() => {
    if (!on || (kept && Date.now() - kept.at < 5000)) return;
    let live = true;
    budgetGlance().then((g) => { kept = { at: Date.now(), glance: g }; if (live) { setGlance(g); setError(null); } }).catch((e) => { if (live) { setGlance(null); setError(String(e)); } });
    return () => { live = false; };
  }, [on]);
  return (
    <div aria-hidden={!on} className={`fade pointer-events-none absolute inset-x-0 bottom-[190px] z-10 flex justify-center px-6 ${on ? "" : "gone translate-y-2"}`}>
      <div role="group" aria-label="Budget en bref" className="glass w-full max-w-[400px] rounded-[26px] px-6 py-5">
        {error ? <p className="text-[15px] text-white/80">{error}</p> : !glance ? <p className="text-[15px] text-white/70">Lecture de PRISM…</p> : <>
          <p className="text-[14px] text-white/70">{glance.lead}</p>
          <p className={`text-[34px] leading-tight font-medium tabular-nums ${glance.isNegative ? "text-[#fda4af]" : "text-white"}`}>{glance.amount}</p>
          {glance.perDay && <p className="text-[15px] text-white/80 tabular-nums">{glance.perDay}</p>}
          {glance.next && <p className="mt-3 border-t border-white/10 pt-3 text-[14px] text-white/80"><span className="text-white/60">Prochaine charge</span><br />{glance.next}</p>}
          {glance.alerts.length > 0 && <p className="mt-3 border-t border-white/10 pt-3 text-[14px] text-[#fbbf24]">{glance.alerts[0]}{glance.alerts.length > 1 && <span className="text-white/65"> et {glance.alerts.length - 1} autre{glance.alerts.length > 2 ? "s" : ""}</span>}</p>}
          {!isMac && <p className="mt-3 text-[13px] text-white/60">Exemple, montants fictifs</p>}
        </>}
      </div>
    </div>
  );
}
