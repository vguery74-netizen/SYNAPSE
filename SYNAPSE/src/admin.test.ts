import { describe, expect, it } from "vitest";
import { addMonths, BLANK, contractState, documents, dues, DUTIES, dutyDone, merge, nextDay, regulDone, yearly } from "./admin";
import type { Contract, Duty } from "./backend";

const now = "2026-12-29", c = (p: Partial<Contract>): Contract => ({ ...BLANK, id: "1", name: "Électricité", end: "2027-06-15", ...p }), d = (p: Partial<Duty>): Duty => ({ id: "1", name: "CESU", every: 1, next: "2027-01-05", link: "", note: "", done: [], docs: [], ...p });

describe("échéances de l'administratif", () => {
  it("garde le jour d'un mois à l'autre", () => {
    expect(addMonths("2027-01-31", 1)).toBe("2027-02-28"); expect(addMonths("2027-03-31", -1)).toBe("2027-02-28"); expect(addMonths("2026-12-29", 1)).toBe("2027-01-29"); expect(addMonths("2028-02-29", 12)).toBe("2029-02-28"); expect(addMonths("2027-01-15", -13)).toBe("2025-12-15");
  });
  it("suit les règles de PRISM pour un contrat", () => {
    expect(contractState(c({}), now)).toMatchObject({ end: "2027-06-15", deadline: "2027-05-15", status: "fine" });
    expect(contractState(c({ end: "2027-02-10" }), now)).toMatchObject({ deadline: "2027-01-10", days: 12, status: "soon" });
    expect(contractState(c({ end: "2027-02-01" }), now)).toMatchObject({ days: 3, status: "urgent" });
    expect(contractState(c({ end: "2027-02-01", doneFor: "2027-02-01" }), now).status).toBe("done");
    expect(contractState(c({ end: "2027-01-10" }), now).status).toBe("missed"); expect(contractState(c({ end: "2027-01-10", renews: false }), now).status).toBe("ending");
    expect(contractState(c({ end: "2026-11-01", renews: false }), now).status).toBe("ended");
    expect(contractState(c({ end: "2024-01-31", period: 1, notice: 0 }), now).end).toBe("2026-12-31");
    expect(contractState(c({ kind: "Garantie", end: "2027-01-20" }), now)).toMatchObject({ deadline: null, days: 22, status: "soon" }); expect(contractState(c({ kind: "Garantie", end: "2026-12-01" }), now).status).toBe("ended");
  });
  it("met en avant ce qui presse, dans l'ordre", () => {
    const list = dues({ contracts: [c({ end: "2027-02-10" }), c({ id: "2", name: "Gaz", regul: "2026-12-20" }), c({ id: "3" })], duties: [d({}), d({ id: "2", name: "Caf", next: "2026-12-28" }), d({ id: "3", next: "2027-03-05" })] }, now);
    expect(list.map((x) => [x.title, x.days, x.urgent])).toEqual([["Gaz", -9, false], ["Caf", -1, true], ["CESU", 7, false], ["Électricité", 12, false]]);
    expect(list[1].detail).toBe("À déclarer en retard de 1 jour"); expect(dues({ contracts: [], duties: [] }, now)).toEqual([]);
  });
  it("passe à la déclaration suivante, sans accumuler les retards", () => {
    expect(dutyDone(d({}), now)).toMatchObject({ next: "2027-02-05", done: [now] }); expect(dutyDone(d({ next: "2026-08-05" }), now).next).toBe("2027-01-05"); expect(dutyDone(d({ next: "2026-10-31", every: 3 }), now).next).toBe("2027-01-31");
    expect(nextDay(5, now)).toBe("2027-01-05"); expect(nextDay(29, now)).toBe(now); expect(DUTIES.find((x) => x.name.startsWith("Caf"))?.day).toBeNull();
  });
  it("garde les régularisations", () => { expect(regulDone(c({ regul: "2026-12-20" }), -35.2, now)).toMatchObject({ regul: "2027-12-20", reguls: [{ date: now, amount: -35.2 }] }); });
  it("retrouve les documents d'un fournisseur", () => {
    const names = ["2026-12-02 EDF 84,00 EUR.pdf", "Facture edf_novembre.pdf", "2026 Bedford.pdf", "Contrat.pdf"];
    expect(documents(c({ provider: "EDF", docs: ["Contrat.pdf"] }), names)).toEqual(["Contrat.pdf", names[0], names[1]]); expect(documents(c({ provider: "Énergie fictive" }), ["2026-12 Energie Fictive.pdf"])).toHaveLength(1); expect(documents(c({ provider: "a+(" }), names)).toEqual([]);
  });
  it("reprend PRISM sans doubler ni écraser", () => {
    const from = [{ id: "x", name: "Box", end: "2027-05-10", notice: 1, period: 12, renews: true, amount: 29.99, freq: "monthly", kind: "Abonnement", provider: "T" }, { id: "y", name: "", end: "" }], first = merge([], from);
    expect(first).toHaveLength(1); expect(first[0]).toMatchObject({ id: "prism-x", regul: null, docs: [], doneFor: null }); const mine = [{ ...first[0], name: "Box modifiée" }]; expect(merge(mine, from)).toEqual(mine);
    expect(yearly(first[0])).toBeCloseTo(359.88); expect(yearly(c({ freq: "" }))).toBeNull();
  });
});
