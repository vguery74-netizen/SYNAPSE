import { describe, expect, it } from "vitest";
import { aim, arrange, DEFAULT_LAYOUT, fits, MIN, readLayout, rect, reserved, stretch, type Placed, type Rect, type Slot } from "./layout";

const hit = (a: Rect, b: Rect) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
const clean = (p: Placed[], w: number, h: number) => p.forEach((a, i) => {
  expect(a.x >= 0 && a.x + a.w <= w && a.y >= 70 && a.y + a.h <= h).toBe(true);
  expect(reserved(w, h, 3).some((z) => hit(a, z))).toBe(false);
  p.slice(i + 1).forEach((b) => expect(hit(a, b), `${a.id} ${b.id}`).toBe(false));
});
const [agenda] = DEFAULT_LAYOUT, budget = DEFAULT_LAYOUT.find((s) => s.id === "budget")!, bourse = DEFAULT_LAYOUT.find((s) => s.id === "bourse")!;

describe("disposition des widgets", () => {
  it("montre les neuf widgets de départ, à leur place, sur les écrans courants", () => {
    for (const [w, h] of [[1280, 800], [1440, 900], [1728, 1117], [2560, 1440]]) {
      const { placed, missing } = arrange(DEFAULT_LAYOUT, w, h, 3);
      expect(missing).toEqual([]); clean(placed, w, h);
      // Sur le plus petit écran, Colis et Administratif se décalent pour laisser le dock libre ; les autres ne bougent pas.
      const still = (l: Slot[]) => l.filter((s) => w > 1280 || (s.id !== "colis" && s.id !== "admin")); expect(still(placed.map((p) => p.slot))).toEqual(still(DEFAULT_LAYOUT));
    }
  });
  it("pousse les autres quand un widget prend leur place", () => {
    const { placed } = arrange([{ ...bourse, side: "left", row: 0 }, ...DEFAULT_LAYOUT.filter((s) => s.id !== "bourse")], 1728, 1117, 3);
    clean(placed, 1728, 1117); expect(placed).toHaveLength(9); expect(placed[0].slot).toMatchObject({ id: "bourse", side: "left", row: 0 });
  });
  it("dit ce qui ne tient pas, sans jamais superposer", () => {
    const { placed, missing } = arrange(DEFAULT_LAYOUT.map((s) => ({ ...s, w: 37, h: 25 })), 1280, 800, 3);
    clean(placed, 1280, 800); expect(missing.length).toBeGreaterThan(0); expect(placed.length + missing.length).toBe(9);
  });
  it("retrouve la place d'un widget lâché à côté", () => {
    for (const p of arrange(DEFAULT_LAYOUT, 1440, 900, 3).placed) expect(aim(p.slot, p.x + 5, p.y - 5, 1440)).toEqual(p.slot);
  });
  it("tire un bord sans bouger les autres", () => {
    for (const slot of [{ ...agenda, col: 10, row: 10 }, { ...budget, col: 10, row: 10 }]) for (const edges of ["n", "s", "e", "w", "ne", "nw", "se", "sw"]) for (const d of [-36, 36, 5000, -5000]) {
      const a = rect(slot, 1440), s = stretch(slot, edges, d, d), b = rect(s, 1440), why = `${slot.side} ${edges} ${d}`;
      if (!edges.includes("w")) expect(b.x, why).toBe(a.x);
      if (!edges.includes("e")) expect(b.x + b.w, why).toBe(a.x + a.w);
      if (!edges.includes("n")) expect(b.y, why).toBe(a.y);
      if (!edges.includes("s")) expect(b.y + b.h, why).toBe(a.y + a.h);
      expect(s.w >= MIN.w && s.h >= MIN.h && s.row >= 0, why).toBe(true);
    }
    expect(stretch(agenda, "e", 60, 60)).toEqual({ ...agenda, w: agenda.w + 5 }); expect(stretch(budget, "s", 60, 60)).toEqual({ ...budget, h: budget.h + 5 });
  });
  it("arrête l'agrandissement quand la place manque", () => {
    const rest = DEFAULT_LAYOUT.slice(1);
    expect(fits([{ ...agenda, w: 30 }, ...rest], 1440, 900, 3)).toBe(true);
    expect(fits([{ ...agenda, w: 60 }, ...rest], 1440, 900, 3)).toBe(false);
    expect(fits([{ ...agenda, h: 90 }, ...rest], 1440, 900, 3)).toBe(false);
  });
  it("relit une disposition abîmée, ou celle de la version 22", () => {
    expect(readLayout(undefined)).toEqual(DEFAULT_LAYOUT); expect(readLayout(DEFAULT_LAYOUT)).toEqual(DEFAULT_LAYOUT);
    const l = readLayout([{ id: "kobo", side: "right", col: 1, row: 2, w: 30, h: 9 }, { id: "mail", side: "haut", col: 0, row: 0, w: 25, h: 13 }, { id: "bourse", side: "left", col: 0, row: 0, w: 2, h: 13 }, { id: "x" }, 3, null]);
    expect(l).toHaveLength(9); expect(l[0]).toEqual({ id: "kobo", side: "right", col: 1, row: 2, w: 30, h: 9 }); expect(l.find((s) => s.id === "mail")).toEqual(DEFAULT_LAYOUT[1]); expect(l.find((s) => s.id === "bourse")).toEqual(bourse);
    const old = [["agenda", "left", 0, "s"], ["mail", "left", 2, "m"], ["maison", "left", 5, "s"], ["kobo", "left", 7, "s"], ["budget", "right", 0, "m"], ["bourse", "right", 3, "m"], ["actus", "right", 6, "m"]].map(([id, side, row, size]) => ({ id, side, col: 0, row, size }));
    const recent = (s: Slot) => s.id === "colis" || s.id === "admin";
    expect(readLayout(old)).toEqual([...DEFAULT_LAYOUT.filter((s) => !recent(s)), ...DEFAULT_LAYOUT.filter(recent)] satisfies Slot[]);
  });
});
