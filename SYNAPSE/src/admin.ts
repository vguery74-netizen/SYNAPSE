// Les échéances de l'administratif : contrats, régularisations, déclarations. Des dates calculées, aucune IA.
import type { AdminData, Contract, Duty } from "./backend";

export const pad = (n: number) => String(n).padStart(2, "0");
export const today = (now = new Date()) => `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
const utc = (iso: string) => { const [y, m, d] = iso.split("-").map(Number); return Date.UTC(y, m - 1, d); };
export const daysTo = (from: string, to: string) => Math.round((utc(to) - utc(from)) / 864e5);
/** Ajoute des mois en gardant le jour, ramené à la longueur du mois. */
export function addMonths(iso: string, count: number): string {
  const [y, m, d] = iso.split("-").map(Number), total = y * 12 + m - 1 + count, year = Math.floor(total / 12), month = total - year * 12;
  return `${year}-${pad(month + 1)}-${pad(Math.min(d, new Date(Date.UTC(year, month + 1, 0)).getUTCDate()))}`;
}
export const day = (iso: string, now = new Date()) => new Date(`${iso}T12:00:00`).toLocaleDateString("fr-FR", { day: "numeric", month: "short", ...(iso.slice(0, 4) === String(now.getFullYear()) ? {} : { year: "numeric" }) });
export const euros = (n: number) => n.toLocaleString("fr-FR", { style: "currency", currency: "EUR" });

export type Status = "fine" | "soon" | "urgent" | "missed" | "ending" | "ended" | "done";
export interface ContractState { end: string; deadline: string | null; days: number; status: Status }
/** Les mêmes règles que PRISM : la date limite est l'échéance moins le préavis ; un contrat reconduit avance de période en période. */
export function contractState(c: Contract, now: string): ContractState {
  if (c.kind === "Garantie") { const days = daysTo(now, c.end); return { end: c.end, deadline: null, days, status: days < 0 ? "ended" : days <= 30 ? (c.doneFor === c.end ? "done" : "soon") : "fine" }; }
  let end = c.end;
  if (c.renews) for (let i = 1; end < now && i < 600; i++) end = addMonths(c.end, c.period * i);
  const deadline = addMonths(end, -c.notice), days = daysTo(now, deadline);
  if (!c.renews && end < now) return { end, deadline, days, status: "ended" };
  return { end, deadline, days, status: days < 0 ? (c.renews ? "missed" : "ending") : c.doneFor === end ? "done" : days <= 7 ? "urgent" : days <= 45 ? "soon" : "fine" };
}

export interface Due { key: string; tab: "contrats" | "declarations"; title: string; detail: string; days: number; urgent: boolean }
const when = (days: number) => (days < 0 ? `en retard de ${-days} jour${days < -1 ? "s" : ""}` : days === 0 ? "aujourd'hui" : days === 1 ? "demain" : `dans ${days} jours`);
/** Ce qui demande une action bientôt, du plus pressé au moins pressé. */
export function dues(data: Pick<AdminData, "contracts" | "duties">, now = today()): Due[] {
  const list: Due[] = [];
  for (const d of data.duties) { const days = daysTo(now, d.next); if (days <= 10) list.push({ key: `d${d.id}`, tab: "declarations", title: d.name, detail: `À déclarer ${when(days)}`, days, urgent: days <= 2 }); }
  for (const c of data.contracts) {
    const s = contractState(c, now);
    if (s.status === "soon" || s.status === "urgent") list.push({ key: `c${c.id}`, tab: "contrats", title: c.name, detail: s.deadline ? `Résiliable ${s.days === 0 ? "jusqu'à aujourd'hui" : `jusqu'au ${day(s.deadline)}`}` : `Fin de garantie ${when(s.days)}`, days: s.days, urgent: s.days <= 7 });
    if (c.regul) { const days = daysTo(now, c.regul); if (days <= 15) list.push({ key: `r${c.id}`, tab: "contrats", title: c.name, detail: days <= 0 ? "Régularisation à contrôler" : `Régularisation ${when(days)}`, days, urgent: false }); }
  }
  return list.sort((a, b) => a.days - b.days);
}
/** Une déclaration faite passe à la suivante. Un long retard ne crée pas une file de rappels. */
export function dutyDone(d: Duty, now = today()): Duty {
  let next = addMonths(d.next, d.every);
  for (let i = 2; next < now && i < 600; i++) next = addMonths(d.next, d.every * i);
  return { ...d, next, done: [now, ...d.done].slice(0, 60) };
}
/** La régularisation contrôlée est gardée avec son montant ; la prochaine est un an plus tard. */
export function regulDone(c: Contract, amount: number, now = today()): Contract {
  let next = addMonths(c.regul ?? now, 12);
  for (let i = 2; next < now && i < 50; i++) next = addMonths(c.regul ?? now, 12 * i);
  return { ...c, reguls: [{ date: now, amount }, ...c.reguls].slice(0, 40), regul: next };
}
/** Le coût d'une année, quand la fréquence est connue. */
export const yearly = (c: Contract) => (c.freq === "monthly" ? c.amount * 12 : c.freq === "quarterly" ? c.amount * 4 : c.freq === "yearly" ? c.amount : null);

const plain = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
/** Les documents d'un contrat : ceux qui y sont joints, puis ceux dont le nom cite le fournisseur. */
export function documents(c: Contract, names: string[]): string[] {
  const word = plain(c.provider || c.name).trim(), test = word.length >= 3 ? new RegExp(`(^|[^a-z0-9])${word.replace(/[^a-z0-9]+/g, "[^a-z0-9]+")}([^a-z0-9]|$)`) : null;
  return [...c.docs, ...names.filter((n) => !c.docs.includes(n) && !!test?.test(plain(n)))];
}
/** Reprend les contrats de PRISM. Un contrat déjà repris n'est ni doublé ni écrasé. */
export function merge(mine: Contract[], prism: Partial<Contract>[]): Contract[] {
  const known = new Set(mine.map((c) => c.id));
  return [...mine, ...prism.filter((c) => c.id && c.name && c.end && !known.has(`prism-${c.id}`)).map((c) => ({ ...BLANK, ...c, provider: c.provider ?? "", doneFor: c.doneFor || null, id: `prism-${c.id}` }))];
}
export const BLANK: Contract = { id: "", name: "", provider: "", kind: "Autre", end: "", notice: 1, period: 12, renews: true, amount: 0, freq: "monthly", doneFor: null, regul: null, reguls: [], docs: [], note: "" };
/** Le prochain jour du mois donné, aujourd'hui compris. */
export function nextDay(n: number, now = today()): string { const here = `${now.slice(0, 8)}${pad(n)}`; return here >= now ? here : addMonths(here, 1); }
/** Les déclarations demandées. La date de la Caf dépend du dossier : elle reste à saisir. */
export const DUTIES: { name: string; every: number; day: number | null; link: string; note: string }[] = [
  { name: "CESU", every: 1, day: 5, link: "https://www.cesu.urssaf.fr", note: "Salaire du mois précédent, au plus tard le 5." },
  { name: "Pajemploi", every: 1, day: 5, link: "https://www.pajemploi.urssaf.fr", note: "Du 25 du mois travaillé au 5 du mois suivant, une déclaration par enfant." },
  { name: "Caf, ressources", every: 3, day: null, link: "https://www.caf.fr", note: "Tous les trois mois pour la prime d'activité ou le RSA. Prenez la date indiquée dans votre espace Caf." },
];
export const size = (bytes: number) => (bytes < 1e6 ? `${Math.max(1, Math.round(bytes / 1e3))} Ko` : `${(bytes / 1e6).toLocaleString("fr-FR", { maximumFractionDigits: 1 })} Mo`);
