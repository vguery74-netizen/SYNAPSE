// La disposition des widgets : une grille fine de 12 points, accrochée au bord gauche ou au bord droit de l'écran.
// Accrochés à leur bord, les widgets gardent leur place quand la taille de l'écran change.
import type { WidgetId } from "./config";

export type Side = "left" | "right";
/** Position et taille, en pas de grille. */
export interface Slot { id: WidgetId; side: Side; col: number; row: number; w: number; h: number }
export interface Rect { x: number; y: number; w: number; h: number }
export interface Placed extends Rect { id: WidgetId; slot: Slot }

export const STEP = 12;
const GAP = 12, EDGE = 24, TOP = 76;
/** En dessous, un widget n'est plus lisible. */
export const MIN = { w: 18, h: 8 };
const at = (id: WidgetId, side: Side, row: number, h: number): Slot => ({ id, side, col: 0, row, w: 25, h });
export const DEFAULT_LAYOUT: Slot[] = [
  at("agenda", "left", 0, 13), at("mail", "left", 13, 19), at("maison", "left", 32, 13), at("kobo", "left", 45, 13),
  { id: "colis", side: "left", col: 25, row: 39, w: 25, h: 19 },
  { id: "admin", side: "right", col: 25, row: 39, w: 25, h: 19 },
  at("budget", "right", 0, 19), at("bourse", "right", 19, 19), at("actus", "right", 38, 19),
];

/** Le rectangle d'une case, en points. */
export function rect(s: Slot, width: number): Rect {
  const w = s.w * STEP - GAP, h = s.h * STEP - GAP, in_ = EDGE + s.col * STEP;
  return { w, h, x: s.side === "left" ? in_ : width - in_ - w, y: TOP + s.row * STEP };
}
const touch = (a: Rect, b: Rect, gap: number) => a.x < b.x + b.w + gap && b.x < a.x + a.w + gap && a.y < b.y + b.h + gap && b.y < a.y + a.h + gap;

/** Ce que les widgets ne recouvrent jamais : la recherche avec les routines, et le dock. */
export function reserved(w: number, h: number, tools: number): Rect[] {
  const half = Math.min(w / 2 - 320, tools * 27 + 45);
  return [{ x: w / 2 - 165, y: 0, w: 330, h: h * 0.115 + 118 }, { x: w / 2 - half, y: h - 132, w: half * 2, h: 132 }];
}

/** Place les widgets dans l'ordre. Une place prise ou hors de l'écran est remplacée par la place libre la plus proche. */
export function arrange(slots: Slot[], w: number, h: number, tools: number): { placed: Placed[]; missing: WidgetId[] } {
  const zones = reserved(w, h, tools), placed: Placed[] = [], missing: WidgetId[] = [];
  for (const slot of slots) {
    const want = rect(slot, w), free = (r: Rect) => r.x >= EDGE && r.x + r.w <= w - EDGE && r.y >= TOP && r.y + r.h <= h - 16 && !zones.some((z) => touch(r, z, 0)) && !placed.some((p) => touch(r, p, GAP - 1));
    let best: Placed | null = free(want) ? { id: slot.id, slot, ...want } : null;
    if (!best) {
      let least = Infinity;
      for (const side of ["left", "right"] as const) for (let col = 0; EDGE * 2 + col * STEP + want.w <= w; col++) for (let row = 0; TOP + row * STEP + want.h <= h - 16; row++) {
        const s = { ...slot, side, col, row }, r = rect(s, w), d = (r.x - want.x) ** 2 + (r.y - want.y) ** 2 + (side === slot.side ? 0 : 1);
        if (d < least && free(r)) { least = d; best = { id: slot.id, slot: s, ...r }; }
      }
    }
    if (best) placed.push(best); else missing.push(slot.id);
  }
  return { placed, missing };
}

/** La place visée quand un widget est lâché en (x, y). Le bord d'accroche est le plus proche. */
export function aim(slot: Slot, x: number, y: number, width: number): Slot {
  const w = slot.w * STEP - GAP, side: Side = x + w / 2 < width / 2 ? "left" : "right", from = side === "left" ? x - EDGE : width - EDGE - w - x;
  return { ...slot, side, col: Math.max(0, Math.round(from / STEP)), row: Math.max(0, Math.round((y - TOP) / STEP)) };
}

/** Tire un ou deux bords d'un widget de (dx, dy) points. `edges` : n, s, e, w, ou un coin comme « se ». Les autres bords ne bougent pas. */
export function stretch(slot: Slot, edges: string, dx: number, dy: number): Slot {
  const s = { ...slot }, cx = Math.round(dx / STEP), cy = Math.round(dy / STEP);
  if (/[ew]/.test(edges)) {
    s.w = Math.max(MIN.w, slot.w + (edges.includes("e") ? cx : -cx));
    // Le bord tiré est celui de l'accroche : la distance au bord de l'écran change aussi.
    if (edges.includes("w") === (slot.side === "left")) { s.col = slot.col + slot.w - s.w; if (s.col < 0) { s.w += s.col; s.col = 0; } }
  }
  if (edges.includes("s")) s.h = Math.max(MIN.h, slot.h + cy);
  if (edges.includes("n")) { s.h = Math.max(MIN.h, slot.h - cy); s.row = slot.row + slot.h - s.h; if (s.row < 0) { s.h += s.row; s.row = 0; } }
  return s;
}

/** Vrai si le widget tient exactement là, et si tous les autres trouvent encore une place. */
export function fits(slots: Slot[], w: number, h: number, tools: number, lost = 0): boolean {
  const { placed, missing } = arrange(slots, w, h, tools), first = placed.find((p) => p.id === slots[0].id)?.slot;
  return missing.length <= lost && !!first && first.side === slots[0].side && first.col === slots[0].col && first.row === slots[0].row;
}

/** Relit une disposition enregistrée. Un widget absent ou illisible reprend sa place de départ. */
export function readLayout(raw: unknown): Slot[] {
  const list = (Array.isArray(raw) ? raw : []).filter((x): x is Record<string, unknown> => !!x && typeof x === "object"), seen = new Set<string>();
  const cell = (v: unknown, min = 0): v is number => typeof v === "number" && Number.isInteger(v) && v >= min && v < 600;
  // La version 22 avait trois tailles, sur une grille plus large.
  const OLD: Record<string, [number, number]> = { s: [25, 13], m: [25, 19], l: [37, 25] };
  const kept = list.flatMap((x): Slot[] => {
    const base = DEFAULT_LAYOUT.find((d) => d.id === x.id), old = OLD[x.size as string];
    if (!base || seen.has(base.id) || !cell(x.col) || !cell(x.row) || (x.side !== "left" && x.side !== "right")) return [];
    const [w, h] = old ?? [x.w, x.h];
    if (!cell(w, MIN.w) || !cell(h, MIN.h)) return [];
    seen.add(base.id);
    return [{ id: base.id, side: x.side, col: old ? Math.ceil(x.col * 146 / STEP) : x.col, row: old ? Math.ceil(x.row * 76 / STEP) : x.row, w, h }];
  });
  return [...kept, ...DEFAULT_LAYOUT.filter((d) => !seen.has(d.id))];
}
