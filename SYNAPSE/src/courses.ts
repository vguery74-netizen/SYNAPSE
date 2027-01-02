// Les prix des courses : contenance lue dans le libellé, prix au kilo, au litre ou à la pièce, évolution. Des règles fixes, aucune IA.
import type { Fix, Ticket } from "./backend";
import { addMonths, today } from "./admin";

export type Unit = "kg" | "L" | "pièce";
export interface Size { n: number; unit: Unit }
/** Un achat : le prix en rayon, avant remise. `per` est le prix au kilo, au litre ou à la pièce, en euros. */
export interface Buy { ticket: string; store: string; date: string; at: string; price: number; per: number | null; qty: number; paid: number; promo: boolean }
export interface Product { key: string; label: string; name: string; aisle: string; size: Size | null; guessed: boolean; weighed: boolean; buys: Buy[] }

const MASS: Record<string, [number, Unit]> = { KG: [1, "kg"], GR: [0.001, "kg"], G: [0.001, "kg"], L: [1, "L"], DL: [0.1, "L"], CL: [0.01, "L"], ML: [0.001, "L"] };
const SIZE = /(?<![\w,.])(?:(\d{1,3})\s?[X*]\s?)?(\d+(?:[.,]\d+)?)\s?(KG|GR|G|CL|ML|DL|L)(?:\s?[X*]\s?(\d{1,2}))?(?![\w%])/g;
const COUNT = /X\s?(\d{1,3})(?![\d,.\w])|(?<![\w,.])(\d{1,3})\s?(?:OEUFS|PIECES|PCES|PCS|ROULEAUX|RLX|DOSES|CAPSULES|TRANCHES)\b/;
export const clean = (s: string) => s.toUpperCase().replace(/\s+/g, " ").trim();
const round = (n: number) => Math.round(n * 1e6) / 1e6;

/** « BIERE 6X25CL » contient 1,5 L ; « LEVURE STSX8 88G », 88 g en tout ; « OEUFS X6 », six pièces. */
export function sizeOf(label: string): Size | null {
  const text = clean(label), found = [...text.matchAll(SIZE)].at(-1);
  if (found) { const [factor, unit] = MASS[found[3]], n = round(Number(found[2].replace(",", ".")) * factor * Number(found[1] ?? 1) * Number(found[4] ?? 1)); if (n > 0) return { n, unit }; }
  const count = COUNT.exec(text), n = Number(count?.[1] ?? count?.[2] ?? 0);
  return n > 1 ? { n, unit: "pièce" } : null;
}
/** Le libellé sans sa contenance : sert à rapprocher deux formats du même article. */
export const family = (label: string) => clean(label).replace(SIZE, " ").replace(/X\s?\d{1,3}(?![\d\w])/g, " ").replace(/[^A-Z0-9%]+/g, " ").trim();
const number = (n: number, max = 2) => n.toLocaleString("fr-FR", { maximumFractionDigits: max });
export const sizeText = (s: Size) => s.unit === "pièce" ? `${number(s.n, 0)} pièces` : s.n < 1 ? `${number(s.n * (s.unit === "kg" ? 1000 : 100), 1)} ${s.unit === "kg" ? "g" : "cL"}` : `${number(s.n, 3)} ${s.unit}`;
export const nameOf = (label: string) => { const text = clean(label).replace(SIZE, " ").replace(/\s+/g, " ").trim() || clean(label); return text.charAt(0) + text.slice(1).toLowerCase(); };

/** Un article par libellé de ticket, ses achats du plus ancien au plus récent. */
export function products(tickets: Ticket[], fixes: Record<string, Fix>): Product[] {
  const all = new Map<string, Product>();
  for (const t of [...tickets].filter((x) => !x.hidden).sort((a, b) => `${a.date}${a.time}`.localeCompare(`${b.date}${b.time}`))) for (const l of t.lines) {
    if (l.unit <= 0 || l.total <= 0) continue;
    const key = clean(l.label), fix = fixes[key]; let p = all.get(key);
    if (!p) { const mine = fix?.n ? { n: fix.n, unit: fix.unit as Unit } : null; all.set(key, (p = { key, label: l.label, name: fix?.name || nameOf(l.label), aisle: "", size: mine ?? sizeOf(l.label), guessed: !mine, weighed: l.kg, buys: [] })); }
    // Le rayon choisi par l'utilisateur, sinon le dernier imprimé.
    p.aisle = fix?.aisle || l.aisle || p.aisle; p.weighed ||= l.kg;
    const price = l.unit / 100;
    p.buys.push({ ticket: t.id, store: t.store, date: t.date, at: t.time, price, per: l.kg ? price : p.size ? price / p.size.n : null, qty: l.qty, paid: (l.total + l.off) / 100, promo: l.off < 0 });
  }
  return [...all.values()];
}
export const unitOf = (p: Product): Unit | null => (p.weighed ? "kg" : p.size?.unit ?? null);
/** Ce que l'on compare : le prix ramené à l'unité, sinon le prix de l'article. */
export const worth = (b: Buy) => b.per ?? b.price;

export type Span = 3 | 12 | 0;
/** Les relevés comparables au dernier prix : ceux du même magasin. */
export const sameStore = (p: Product) => p.buys.filter((b) => b.store === p.buys.at(-1)!.store);
/** L'évolution sur une période, dans un même magasin : du dernier prix connu à son début (sinon le premier relevé) au dernier prix. */
export function change(p: Product, span: Span, now = today()): { from: Buy; to: Buy; rate: number } | null {
  const start = span ? addMonths(now, -span) : "", all = sameStore(p), to = all.at(-1)!;
  if (to.date < start) return null;
  const from = all.filter((b) => b.date <= start).at(-1) ?? all[0];
  return from.date === to.date ? null : { from, to, rate: worth(to) / worth(from) - 1 };
}
/** Le panier habituel : les articles achetés à deux dates au moins, chacun pesant selon ce que vous en achetez. Chaque magasin est comparé à lui-même. */
export function basket(list: Product[], span: Span, now = today()): { rate: number; count: number } | null {
  const start = span ? addMonths(now, -span) : ""; let before = 0, after = 0; const counted = new Set<string>();
  for (const p of list) { const c = change(p, span, now); if (!c) continue; const qty = p.buys.filter((b) => b.date >= start).reduce((a, b) => a + b.qty, 0); before += qty * c.from.price; after += qty * c.from.price * (1 + c.rate); counted.add(p.key); }
  return before > 0 ? { rate: after / before - 1, count: counted.size } : null;
}
/** Un format plus petit a remplacé l'ancien, sans baisse de prix. Rend l'ancien article. */
export function shrunk(p: Product, list: Product[]): Product | null {
  if (!p.size) return null;
  const f = family(p.label), first = p.buys[0];
  return list.find((o) => o !== p && o.size?.unit === p.size!.unit && o.size.n > p.size!.n && family(o.label) === f && o.buys.at(-1)!.store === first.store && o.buys.at(-1)!.date < first.date && first.price >= o.buys.at(-1)!.price * 0.97) ?? null;
}
export const percent = (rate: number) => { const n = Math.round(rate * 1000) / 10; return n === 0 ? "stable" : `${n > 0 ? "+" : "−"}${number(Math.abs(n), 1)} %`; };

/** « FROMAGE LS » devient « Fromage ls », « VILLE FICTIVE » devient « Ville Fictive ». */
export const aisleName = (s: string) => { const t = s.trim(); return !t ? "Sans rayon" : t === t.toUpperCase() ? t.charAt(0) + t.slice(1).toLowerCase() : t; };
export const storeName = (s: string) => s.toLowerCase().replace(/(^|[\s'-])(\p{L})/gu, (_, a: string, b: string) => a + b.toUpperCase());
const unique = (list: string[]) => [...new Set(list)].sort((a, b) => a.localeCompare(b, "fr"));
export const storesOf = (tickets: Ticket[]) => unique(tickets.map((t) => t.store));
export const aislesOf = (list: Product[]) => unique(list.filter((p) => p.aisle).map((p) => aisleName(p.aisle)));
/** Le dernier prix connu dans chaque magasin, du moins cher au plus cher. */
export const byStore = (p: Product): Buy[] => [...new Map(p.buys.map((b) => [b.store, b])).values()].sort((a, b) => worth(a) - worth(b));
/** Ce que l'utilisateur tape pour un montant ou un poids. Rien si ce n'est pas un nombre. */
export const typed = (s: string) => { const t = s.replace(/[\s€]/g, "").replace(",", "."); return /^-?\d+(\.\d+)?$/.test(t) ? Number(t) : null; };
