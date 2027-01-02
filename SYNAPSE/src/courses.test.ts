import { describe, expect, it } from "vitest";
import type { Ticket } from "./backend";
import { aisleName, aislesOf, basket, byStore, change, nameOf, percent, products, shrunk, sizeOf, sizeText, storeName, storesOf, typed } from "./courses";

const ticket = (date: string, lines: [string, number, number?, boolean?, number?][]): Ticket => ({ id: date, store: "VILLE FICTIVE", date, time: "10:00", total: 0, gap: 0, file: "", hidden: false, edited: false, lines: lines.map(([label, unit, qty = 1, kg = false, off = 0]) => ({ aisle: "RAYON", label, qty, kg, unit, total: Math.round(unit * qty), off })) });

describe("contenance", () => {
  it("lit les libellés des tickets", () => {
    const is: [string, number, string][] = [["LEVURE FICTIVE STSX8 88G", 0.088, "kg"], ["BOISSON SNACKING 25CL", 0.25, "L"], ["PETIT FROMAGE L.PAST.27%MG 500G", 0.5, "kg"], ["LT UHT 1,2% FICTIF LEG.BLE 1L", 1, "L"], ["OEUFS F.PL.AIR.CALIBR.MOYEN X6", 6, "pièce"],
      ["EAU 6X1,5L", 9, "L"], ["BIERE 6 X 25CL", 1.5, "L"], ["YAOURT NATURE 4X125G", 0.5, "kg"], ["COMPOTE 90GX12", 1.08, "kg"], ["RIZ 1KG", 1, "kg"], ["SIROP 75 CL", 0.75, "L"], ["12 OEUFS BIO", 12, "pièce"], ["PAPIER 12 ROULEAUX", 12, "pièce"]];
    for (const [label, n, unit] of is) expect(sizeOf(label), label).toEqual({ n, unit });
    for (const none of ["BAGUETTE", "JAMBON 2% SEL", "FROMAGE 27%MG", "PILE LR6", "VIN 2024", "CAFE N7 LOT X1"]) expect(sizeOf(none), none).toBeNull();
  });
  it("se lit bien", () => {
    expect(sizeText({ n: 0.088, unit: "kg" })).toBe("88 g"); expect(sizeText({ n: 0.25, unit: "L" })).toBe("25 cL"); expect(sizeText({ n: 1.5, unit: "L" })).toBe("1,5 L"); expect(sizeText({ n: 6, unit: "pièce" })).toBe("6 pièces");
    expect(nameOf("PETIT FROMAGE 500G")).toBe("Petit fromage"); expect(nameOf("500G")).toBe("500g");
  });
});

describe("évolution", () => {
  const tickets = [ticket("2026-12-30", [["PATES 500G", 120, 2], ["POMME VRAC", 300, 0.5, true], ["PAIN", 100]]), ticket("2026-06-01", [["PATES 500G", 100, 2], ["POMME VRAC", 250, 1, true]]), ticket("2026-11-15", [["PATES  500g", 110, 1, false, -20]])];
  const list = products(tickets, {}), by = (k: string) => list.find((p) => p.key === k)!;
  it("ramène au kilo, sans compter la remise", () => {
    expect(by("PATES 500G").buys.map((b) => [b.date, b.per, b.promo])).toEqual([["2026-06-01", 2, false], ["2026-11-15", 2.2, true], ["2026-12-30", 2.4, false]]);
    expect(by("PATES 500G").buys[1].paid).toBe(0.9); expect(by("POMME VRAC").buys.at(-1)?.per).toBe(3); expect(by("PAIN").buys[0].per).toBeNull();
  });
  it("compare sur la période choisie", () => {
    const now = "2027-01-01";
    expect(change(by("PATES 500G"), 0, now)?.rate).toBeCloseTo(0.2); expect(change(by("PATES 500G"), 3, now)?.from.date).toBe("2026-06-01");
    expect(change(by("PAIN"), 0, now)).toBeNull(); expect(change(by("PATES 500G"), 3, "2027-06-01")).toBeNull();
    // Pâtes : 5 paquets à 1 €, +20 %. Pommes : 1,5 kg à 2,50 €, +20 %.
    expect(basket(list, 0, now)).toEqual({ rate: expect.closeTo(0.2), count: 2 }); expect(basket(products([tickets[0]], {}), 0, now)).toBeNull();
  });
  it("suit une correction et ignore un ticket retiré", () => {
    const fixed = products(tickets, { PAIN: { name: "Pain de campagne", n: 0.4, unit: "kg", aisle: "" } }).find((p) => p.key === "PAIN")!;
    expect([fixed.name, fixed.buys[0].per, fixed.guessed]).toEqual(["Pain de campagne", 2.5, false]);
    expect(products([{ ...tickets[0], hidden: true }], {})).toEqual([]);
  });
  it("repère un format réduit", () => {
    const all = products([ticket("2026-01-01", [["BISCUIT 300G", 200], ["CAFE 250G", 400], ["CAFE 500G", 700]]), ticket("2026-05-01", [["BISCUIT 250G", 200], ["CAFE 500G", 700]])], {});
    const p = (k: string) => all.find((x) => x.key === k)!;
    expect(shrunk(p("BISCUIT 250G"), all)?.key).toBe("BISCUIT 300G"); expect(shrunk(p("CAFE 250G"), all)).toBeNull();
  });
  it("ne compare un prix qu'au même magasin", () => {
    const at = (store: string, t: Ticket): Ticket => ({ ...t, id: store + t.date, store });
    const all = [at("A", ticket("2026-01-01", [["RIZ 1KG", 200]])), at("B", ticket("2026-03-01", [["RIZ 1KG", 300]])), at("A", ticket("2026-06-01", [["RIZ 1KG", 210]]))], [riz] = products(all, {});
    expect(change(riz, 0)?.rate).toBeCloseTo(0.05); expect(byStore(riz).map((b) => [b.store, b.per])).toEqual([["A", 2.1], ["B", 3]]); expect(storesOf(all)).toEqual(["A", "B"]);
    expect(change(products(all.slice(0, 2), {})[0], 0)).toBeNull();
  });
  it("classe par rayon, au choix de l'utilisateur", () => {
    const list2 = products(tickets, { PAIN: { name: "", n: 0, unit: "", aisle: "Boulangerie" } });
    expect(list2.find((p) => p.key === "PAIN")?.aisle).toBe("Boulangerie"); expect(aislesOf(list2)).toEqual(["Boulangerie", "Rayon"]);
    expect([aisleName("FROMAGE LS"), aisleName(""), aisleName("Petit déj"), storeName("SAINT-FICTIF L'EXEMPLE")]).toEqual(["Fromage ls", "Sans rayon", "Petit déj", "Saint-Fictif L'Exemple"]);
  });
  it("lit les nombres tapés", () => { expect(["1,38 €", "0.5", "-2", "", "abc", "1,2,3"].map(typed)).toEqual([1.38, 0.5, -2, null, null, null]); });
  it("écrit les pourcentages", () => { expect(percent(0.123)).toBe("+12,3 %"); expect(percent(-0.05)).toBe("−5 %"); expect(percent(0.0001)).toBe("stable"); });
});
