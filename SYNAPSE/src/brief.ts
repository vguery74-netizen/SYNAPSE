import { dues } from "./admin";
import type { Event } from "./backend";
import type { WidgetId } from "./config";
import type { Data } from "./widgets";

export const hour = (e: Event) => (e.allDay ? "Journée" : new Date(e.start * 1000).toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit" }));

/** Le résumé d'une routine : des chiffres lus, mis bout à bout. Aucune IA. */
export function brief(data: Data, widgets: WidgetId[], now = new Date()): string {
  const parts: string[] = [], n = (count: number, one: string, many: string) => (count === 0 ? null : `${count} ${count > 1 ? many : one}`);
  if (widgets.includes("agenda") && data.agenda?.state === "ok") {
    const today = (data.agenda.events ?? []).filter((e) => !e.tomorrow), next = today.find((e) => !e.allDay && e.start * 1000 > now.getTime());
    parts.push(today.length ? `${n(today.length, "rendez-vous", "rendez-vous")} aujourd'hui${next ? `, le prochain à ${hour(next)}` : ""}` : "Aucun rendez-vous aujourd'hui");
  }
  if (widgets.includes("mail") && data.mail?.state === "ok") parts.push(n(data.mail.unread ?? 0, "mail non lu", "mails non lus") ?? "Aucun mail non lu");
  const parcels = (data.colis?.parcels ?? []).filter((p) => !["delivered", "returned", "cancelled"].includes(p.step)), here = parcels.filter((p) => p.step === "pickup").length;
  if (widgets.includes("colis") && data.colis?.state === "ok") parts.push(parcels.length ? `${n(parcels.length, "colis attendu", "colis attendus")}${here ? `, dont ${here} à retirer` : ""}` : "Aucun colis attendu");
  if (widgets.includes("admin") && data.admin) { const list = dues(data.admin); if (list.length) parts.push(`${list[0].title} : ${list[0].detail.toLowerCase()}`); if (data.admin.invoices.length) parts.push(n(data.admin.invoices.length, "facture à ranger", "factures à ranger")!); }
  if (widgets.includes("budget") && data.budget) parts.push(`${data.budget.lead} : ${data.budget.amount}`);
  if (widgets.includes("bourse") && data.bourse) parts.push(`Bourse : ${data.bourse.value}`);
  return parts.join(". ") + (parts.length ? "." : "");
}
