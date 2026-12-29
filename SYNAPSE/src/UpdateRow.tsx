import { useEffect, useRef, useState } from "react";
import { checkUpdate, identityCreate, identityStatus, installUpdate, isMac, loginGitHub, restoreVersion, stopLogin, updateStatus, type AppId, type Release, type UpdateStatus } from "./backend";

const button = "h-11 shrink-0 rounded-full bg-white/12 px-5 text-[15px] hover:bg-white/20 disabled:opacity-45";

/** Les mises à jour de SYNAPSE, de PRISM et de PRISM Bourse, dans les paramètres : se connecter une fois, chercher, installer. Rien ne se fait sans un clic. */
export function UpdateRow() {
  const [status, setStatus] = useState<UpdateStatus | null>(null), [found, setFound] = useState<Release[] | null>(null), [note, setNote] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null), [code, setCode] = useState<string | null>(null), [error, setError] = useState<string | null>(null);
  const [who, setWho] = useState<{ stable: boolean; prepared: boolean } | null>(null);
  const live = useRef(true);
  useEffect(() => {
    live.current = true;
    identityStatus().then((w) => live.current && setWho(w)).catch(() => undefined);
    updateStatus().then((s) => live.current && setStatus(s)).catch((e) => live.current && setError(String(e)));
    return () => { live.current = false; void stopLogin(); };
  }, []);
  if (!status && !error) return <div className="min-h-13 border-b border-white/8" />;

  const run = async (label: string, work: () => Promise<void>) => {
    setBusy(label); setError(null); setNote(null);
    try { await work(); } catch (e) { if (live.current) setError(String(e instanceof Error ? e.message : e)); }
    if (live.current) { setBusy(null); setCode(null); }
  };
  const refresh = async () => { const s = await updateStatus(); if (live.current) setStatus(s); };
  const check = () => run("Recherche…", async () => { const r = await checkUpdate(); if (live.current) setFound(r); });
  const login = () => run("En attente de GitHub…", async () => { await loginGitHub((c) => live.current && setCode(c)); await refresh(); });
  /** SYNAPSE en dernier : installer SYNAPSE la ferme et la relance. */
  const nameOf = (app: AppId) => status?.apps.find((a) => a.app === app)?.name ?? app;
  const install = () => run("Installation…", async () => {
    for (const r of found ?? []) {
      if (live.current) setBusy(`Installation de ${nameOf(r.app)}…`);
      await installUpdate(r.app);
      if (live.current) { setFound((f) => f?.filter((x) => x.app !== r.app) ?? null); if (r.app !== "synapse") setNote("Installation terminée. Si macOS demande l'accès aux données à la prochaine ouverture, autorisez-le : ce sont les vôtres."); }
      await refresh();
    }
  });
  const restore = (app: AppId, name: string) => run("Installation…", async () => { await restoreVersion(app); setFound(null); if (live.current && app !== "synapse") setNote(`${name} est revenue à la version précédente.`); await refresh(); });
  const state = (a: UpdateStatus["apps"][number]) => {
    const next = found?.find((r) => r.app === a.app), now = a.build === null ? `${a.name} absente d'Applications` : `${a.name} ${a.build || "(essai)"}`;
    return next ? `${now} : version ${next.build} disponible` : found && a.build !== null ? `${now}, à jour` : now;
  };

  return (
    <div className="border-b border-white/8 py-3 text-[15px]">
      <div className="flex items-center justify-between gap-4">
        <div>
          <p>Mises à jour</p>
          <div role="status" className="text-[13px] text-white/65">{status?.apps.map((a) => <p key={a.app}>{state(a)}</p>)}{!status?.connected && <p>GitHub à connecter une fois</p>}</div>
        </div>
        {!status?.connected ? (code ? <button className={button} onClick={() => void stopLogin()}>Annuler</button> : <button className={button} disabled={!!busy} onClick={() => void login()}>{busy ?? "Se connecter"}</button>)
          : found?.length ? <button className={`${button} !bg-white/90 font-medium text-[#05070d] hover:!bg-white`} disabled={!!busy} onClick={() => void install()}>{busy ?? (found.some((r) => r.app === "synapse") ? "Installer et relancer" : "Installer")}</button>
          : <button className={button} disabled={!!busy} onClick={() => void check()}>{busy ?? "Rechercher"}</button>}
      </div>
      {code && <div className="rise mt-3 rounded-[20px] border border-white/14 bg-white/6 p-4">
        <p className="text-[28px] font-medium tracking-wide tabular-nums select-text">{code}</p>
        <p className="mt-1 text-[14px] text-white/75">Code copié. Collez-le dans la page de GitHub qui vient de s'ouvrir, puis autorisez « GitHub CLI ».</p>
      </div>}
      {error && <p role="alert" className="mt-2 text-[14px] text-[#fda4af]">{error}</p>}
      {note && <p role="status" className="mt-2 text-[14px] text-white/80">{note}</p>}
      {!busy && status?.apps.filter((a) => a.previous).map((a) => <button key={a.app} className="mt-2 mr-5 min-h-9 text-[14px] text-white/70 underline underline-offset-4 hover:text-white" onClick={() => void restore(a.app, a.name)}>Revenir à la version précédente de {a.name}</button>)}
      {status?.connected && who && !who.stable && !busy && (who.prepared ? <p className="mt-2 text-[14px] text-white/70">Certificat créé : macOS gardera vos autorisations à partir de la prochaine version.</p>
        : <div className="mt-3 rounded-[20px] border border-white/14 bg-white/6 p-4"><p className="text-[14px] text-white/80">macOS oublie l'accès au calendrier à chaque mise à jour. Un certificat personnel, créé une seule fois, règle le problème pour SYNAPSE, PRISM et PRISM Bourse.</p><button className={`${button} mt-3 !h-10`} onClick={() => void run("Création…", async () => { await identityCreate(); const w = await identityStatus(); if (live.current) setWho(w); })}>Créer mon certificat</button></div>)}
      {!isMac && <p className="mt-2 text-[13px] text-white/60">Exemple : l'aperçu n'installe rien.</p>}
    </div>
  );
}
