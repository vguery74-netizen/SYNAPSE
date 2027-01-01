import { describe, expect, it } from "vitest";
import { DEFAULT_CONFIG, magnify, newId, readConfig, search, sectorSpots, targetProblem } from "./config";
import { buildNet } from "./brain";
import { brief } from "./brief";
import type { Config, Tool } from "./config";

// Un exemple bien garni, pour les tests seulement.
const many = (n: number): Tool[] => DEFAULT_CONFIG.lobes.flatMap((l) => Array.from({ length: n }, (_, i): Tool => ({ id: `${l.id}${i}`, name: `Outil ${l.id} ${i}`, lobeId: l.id, type: "app", target: `App ${i}`, icon: "circle" })));
const SAMPLE: Config = { ...DEFAULT_CONFIG, tools: [...DEFAULT_CONFIG.tools, { id: "claude", name: "Claude", lobeId: "ai", type: "url", target: "https://claude.ai", icon: "sparkles" }], routines: [{ id: "r1", name: "Studio Créa", icon: "zap", toolIds: ["budget"], widgets: [] }] };

describe("config.json", () => {
  it("relit ce qu'il écrit", () => expect(readConfig(JSON.parse(JSON.stringify(DEFAULT_CONFIG)))).toEqual(DEFAULT_CONFIG));
  it("résiste à un fichier vide ou abîmé", () => { for (const x of [null, 3, "x", [], {}]) expect(readConfig(x)).toEqual(DEFAULT_CONFIG); });
  it("écarte un outil invalide et garde les autres", () => {
    const ok = DEFAULT_CONFIG.tools[0];
    const c = readConfig({ version: 2, tools: [ok, ok, { ...ok, id: "b", type: "url", target: "javascript:alert(1)" }, { ...ok, id: "c", lobeId: "zzz" }], routines: [{ id: "r", name: "R", toolIds: [ok.id, "absent"] }] });
    expect(c.tools.map((x) => x.id)).toEqual([ok.id, "kobo", "courses"]); expect(c.routines.find((r) => r.id === "r")?.toolIds).toEqual([ok.id]);
  });
  it("n'installe que Budget, Bourse, Kobo et Courses, et la routine Matin", () => { expect(DEFAULT_CONFIG.tools.map((x) => x.name)).toEqual(["Budget", "Bourse", "Kobo", "Courses"]); expect(DEFAULT_CONFIG.routines.map((r) => r.name)).toEqual(["Matin"]); });
  it("ajoute les widgets et Matin une seule fois, sans toucher au reste", () => {
    const mine = { id: "r", name: "R", toolIds: ["budget"] }, first = readConfig({ version: 2, tools: DEFAULT_CONFIG.tools, routines: [mine] });
    expect(first.routines.map((r) => r.id)).toEqual(["matin", "r"]); expect(first.widgets).toHaveLength(9);
    expect(readConfig({ ...first, routines: first.routines.slice(1), widgets: [] })).toMatchObject({ widgets: [], routines: [{ id: "r" }] });
    expect(readConfig({ version: 2, routines: [1, 2, 3, 4].map((n) => ({ ...mine, id: `r${n}` })) }).routines).toHaveLength(4);
  });
  it("ajoute Kobo une seule fois, sans remettre un widget retiré", () => {
    const before = { ...DEFAULT_CONFIG, version: 3, tools: DEFAULT_CONFIG.tools.slice(0, 2), widgets: ["agenda"] }, after = readConfig(before);
    expect(after.tools.at(-2)).toMatchObject({ id: "kobo", type: "module" }); expect(after.widgets).toEqual(["agenda", "colis", "admin", "kobo"]);
    expect(readConfig({ ...after, tools: after.tools.slice(0, 2), widgets: [] })).toMatchObject({ widgets: [], tools: [{ id: "budget" }, { id: "bourse" }] });
    expect(targetProblem("module", "autre")).not.toBeNull();
  });
  it("ajoute Courses une seule fois", () => {
    const after = readConfig({ ...DEFAULT_CONFIG, version: 6, tools: DEFAULT_CONFIG.tools.slice(0, 3) }); expect(after.tools).toEqual(DEFAULT_CONFIG.tools);
    expect(readConfig({ ...after, tools: after.tools.slice(0, 3) }).tools).toHaveLength(3); expect(targetProblem("module", "courses")).toBeNull();
  });
  it("ajoute Colis et Administratif une seule fois à une installation d'avant", () => {
    const after = readConfig({ ...DEFAULT_CONFIG, version: 4, widgets: ["mail", "kobo"] }); expect(after.widgets).toEqual(["mail", "colis", "admin", "kobo"]);
    expect(readConfig({ ...after, widgets: ["mail"] }).widgets).toEqual(["mail"]); expect(after.tools).toEqual(DEFAULT_CONFIG.tools);
    const one = (step: "pickup" | "delivered") => ({ id: step, merchant: "M", step, date: 0, isLive: false, isTracked: false });
    expect(brief({ colis: { state: "ok", parcels: [one("pickup"), one("delivered")] } }, ["colis"])).toBe("1 colis attendu, dont 1 à retirer.");
  });
  it("garde une source d'actualité valable, sinon remet celle de départ", () => {
    const f = readConfig({ version: 3, feeds: [{ id: "une", url: "https://a.fr/rss" }, { id: "eco", url: "http://b.fr" }] }).feeds;
    expect(f[0].url).toBe("https://a.fr/rss"); expect(f[1].url).toBe(DEFAULT_CONFIG.feeds[1].url);
  });
  it("retire une seule fois ce que la version 0.1 avait ajouté d'office", () => {
    const tools = [...SAMPLE.tools, { ...SAMPLE.tools.at(-1)!, id: "slack", name: "Slack", target: "Slack" }, { ...SAMPLE.tools.at(-1)!, id: "mail", target: "https://mon-courrier.example" }, ...many(1)];
    const routines = [{ id: "morning", name: "Matin", toolIds: ["mail", "budget"] }, { id: "soir", name: "Soir", toolIds: ["budget", "slack"] }];
    const c = readConfig({ tools, routines });
    expect(c.tools.map((x) => x.id)).toEqual(["budget", "bourse", "kobo", "courses", "mail", ...many(1).map((x) => x.id)]);
    expect(c.routines.map((x) => [x.id, x.toolIds])).toEqual([["matin", []], ["soir", ["budget"]]]);
    expect(readConfig({ ...c, tools: [...c.tools, SAMPLE.tools.at(-1)!] }).tools.at(-1)?.id).toBe("claude");
  });
  it("accepte de n'avoir aucun outil", () => expect(readConfig({ version: 7, tools: [] }).tools).toEqual([]));
});
describe("résumé d'une routine", () => {
  const at = (h: number) => new Date(2026, 11, 28, h).getTime() / 1000, event = (h: number, tomorrow = false) => ({ title: "x", start: at(h), end: at(h + 1), allDay: false, tomorrow, color: "#fff" });
  it("met bout à bout les chiffres lus", () => {
    const text = brief({ agenda: { state: "ok", events: [event(9), event(14), event(33, true)] }, mail: { state: "ok", unread: 1 }, bourse: undefined }, ["agenda", "mail", "bourse"], new Date(2026, 11, 28, 10));
    expect(text).toBe("2 rendez-vous aujourd'hui, le prochain à 14:00. 1 mail non lu.");
  });
  it("ne dit rien de ce qu'il n'a pas pu lire", () => { expect(brief({ agenda: { state: "denied" }, mail: { state: "closed" } }, ["agenda", "mail", "budget"])).toBe(""); expect(brief({ mail: { state: "ok", unread: 0 } }, ["agenda"])).toBe(""); });
});
describe("cibles", () => {
  it("contrôle adresses, scripts et apps", () => {
    expect(targetProblem("url", "https://claude.ai")).toBeNull(); expect(targetProblem("url", "file:///etc/passwd")).not.toBeNull();
    expect(targetProblem("script", "~/a.sh")).toBeNull(); expect(targetProblem("script", "rm -rf ~")).not.toBeNull();
    expect(targetProblem("app", "PRISM")).toBeNull(); expect(targetProblem("app", "-b x")).not.toBeNull();
  });
  it("donne un identifiant unique", () => expect(newId("Claude", SAMPLE.tools)).toBe("claude-2"));
});
describe("recherche", () => {
  const names = (q: string) => search(SAMPLE, q).map((h) => h.name);
  it("classe le début du nom d'abord", () => expect(names("cl")[0]).toBe("Claude"));
  it("ignore les accents et trouve les routines", () => { expect(names("créa")).toContain("Studio Créa"); expect(names("crea")).toContain("Studio Créa"); });
  it("trouve par nom d'app", () => expect(names("prism")[0]).toBe("Budget"));
  it("ouvre la bourse de PRISM, pas celle d'Apple", () => expect(DEFAULT_CONFIG.tools.find((t) => t.id === "bourse")?.target).toBe("PRISM Bourse"));
  it("est vide sans saisie", () => expect(names("  ")).toEqual([]));
});
describe("géométrie", () => {
  it("grossit sous le curseur seulement", () => { expect(magnify(0)).toBe(1.75); expect(magnify(150)).toBe(1); expect(magnify(60)).toBeGreaterThan(magnify(100)); });
  it("garde les capsules à l'écran, sans chevauchement", () => {
    for (const [w, h] of [[1280, 800], [1440, 900], [1728, 1117], [2560, 1440]]) {
      const all = DEFAULT_CONFIG.lobes.flatMap((l) => sectorSpots(l.sectorAngle, 6, w, h));
      all.forEach((a, i) => { expect(a.x).toBeGreaterThan(60); expect(a.x).toBeLessThan(w - 60); all.slice(i + 1).forEach((b) => expect(Math.abs(a.x - b.x) > 148 || Math.abs(a.y - b.y) > 40, `${w}x${h} ${JSON.stringify([a, b])}`).toBe(true)); });
    }
  });
  it("ouvre une deuxième colonne quand un lobe est très garni", () => {
    const s = sectorSpots(140, 11, 1440, 900);
    s.forEach((a, i) => { expect(a.x).toBeGreaterThan(60); s.slice(i + 1).forEach((b) => expect(Math.abs(a.x - b.x) > 148 || Math.abs(a.y - b.y) > 40).toBe(true)); });
  });
  it("construit toujours le même cerveau, avec ses cinq lobes", () => {
    const a = buildNet(), b = buildNet(); expect(a.points).toEqual(b.points); expect(a.nEdges).toBeGreaterThan(8000);
    const seen = new Set<number>(); for (let i = 3; i < a.points.length; i += 6) seen.add(a.points[i]); expect(seen.size).toBe(5);
    expect(a.points.every(Number.isFinite)).toBe(true);
  });
});
