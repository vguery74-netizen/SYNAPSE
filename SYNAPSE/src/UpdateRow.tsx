import { useEffect, useRef, useState } from "react";
import { checkUpdate, installUpdate, isMac, loginGitHub, restoreVersion, stopLogin, updateStatus, type Release, type UpdateStatus } from "./backend";

const button = "h-11 shrink-0 rounded-full bg-white/12 px-5 text-[15px] hover:bg-white/20 disabled:opacity-45";

/** Les mises à jour, dans les paramètres : se connecter une fois, chercher, installer. Rien ne se fait sans un clic. */
export function UpdateRow() {
  const [status, setStatus] = useState<UpdateStatus | null>(null), [found, setFound] = useState<Release | null | undefined>(undefined);
  const [busy, setBusy] = useState<string | null>(null), [code, setCode] = useState<string | null>(null), [error, setError] = useState<string | null>(null);
  const live = useRef(true);
  useEffect(() => {
    live.current = true;
    updateStatus().then((s) => live.current && setStatus(s)).catch((e) => live.current && setError(String(e)));
    return () => { live.current = false; void stopLogin(); };
  }, []);
  if (!status && !error) return <div className="min-h-13 border-b border-white/8" />;

  const run = async (label: string, work: () => Promise<void>) => {
    setBusy(label); setError(null);
    try { await work(); } catch (e) { if (live.current) setError(String(e instanceof Error ? e.message : e)); }
    if (live.current) { setBusy(null); setCode(null); }
  };
  const refresh = async () => { const s = await updateStatus(); if (live.current) setStatus(s); };
  const check = () => run("Recherche…", async () => { const r = await checkUpdate(); if (live.current) setFound(r); });
  const login = () => run("En attente de GitHub…", async () => { await loginGitHub((c) => live.current && setCode(c)); await refresh(); });
  const version = status?.build ? `Version ${status.build}` : "Version d'essai";
  const day = (iso: string) => new Date(`${iso}T12:00:00`).toLocaleDateString("fr-FR", { day: "numeric", month: "long" });

  return (
    <div className="border-b border-white/8 py-3 text-[15px]">
      <div className="flex items-center justify-between gap-4">
        <div>
          <p>Mises à jour</p>
          <p role="status" className="text-[13px] text-white/65">{!status?.connected ? `${version}, GitHub à connecter une fois` : found ? `Version ${found.build} du ${day(found.date)} disponible` : found === null ? `${version}, à jour` : version}</p>
        </div>
        {!status?.connected ? (code ? <button className={button} onClick={() => void stopLogin()}>Annuler</button> : <button className={button} disabled={!!busy} onClick={() => void login()}>{busy ?? "Se connecter"}</button>)
          : found ? <button className={`${button} !bg-white/90 font-medium text-[#05070d] hover:!bg-white`} disabled={!!busy} onClick={() => void run("Installation…", installUpdate)}>{busy ?? "Installer et relancer"}</button>
          : <button className={button} disabled={!!busy} onClick={() => void check()}>{busy ?? "Rechercher"}</button>}
      </div>
      {code && <div className="rise mt-3 rounded-[20px] border border-white/14 bg-white/6 p-4">
        <p className="text-[28px] font-medium tracking-wide tabular-nums select-text">{code}</p>
        <p className="mt-1 text-[14px] text-white/75">Code copié. Collez-le dans la page de GitHub qui vient de s'ouvrir, puis autorisez « GitHub CLI ».</p>
      </div>}
      {error && <p role="alert" className="mt-2 text-[14px] text-[#fda4af]">{error}</p>}
      {status?.previous && !busy && <button className="mt-2 min-h-9 text-[14px] text-white/70 underline underline-offset-4 hover:text-white" onClick={() => void run("Installation…", restoreVersion)}>Revenir à la version précédente</button>}
      {!isMac && <p className="mt-2 text-[13px] text-white/60">Exemple : l'aperçu n'installe rien.</p>}
    </div>
  );
}
