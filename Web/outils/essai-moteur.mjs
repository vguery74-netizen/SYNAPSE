// Essais du moteur compilé : les écrans, formulaires et actions de l'app, tels que la page les appelle.
import { readFileSync } from "node:fs";
import { loadEngine, minimalWasi } from "../app/engine.mjs";
const call = await loadEngine(readFileSync(process.argv[2]), minimalWasi);
const today = "2026-11-29";
let fails = 0, checks = 0;
const ok = (cond, what) => { checks++; if (!cond) { fails++; console.log("ÉCHEC :", what); } };
const ask = (req, mode = "solo") => call({ today, mode, ...req });
const rows = (scr) => scr.sections.flatMap((s) => s.items);
const plain = (v) => v === undefined ? undefined : JSON.parse(JSON.stringify(v).replace(/[\u202f\u00a0]/g, " "));
const find = (scr, title) => plain(rows(scr).find((r) => r.title === title));
const text = (scr) => JSON.stringify(scr);

// --- iPhone seul ---
ok(ask({ op: "screen", name: "home" }).error, "sans données, un écran est refusé");
let r = ask({ op: "create", values: { name: "Courant", balance: "1500,50" } });
ok(r.ok && r.data, "création de la base");
let home = ask({ op: "screen", name: "home" });
const cardsOf = (scr) => plain(scr.sections.flatMap((x) => x.items).find((x) => x.type === "cards").cards);
ok(cardsOf(home)[0].value === "1 500,50 €", "solde de départ : " + cardsOf(home)[0].value);
const cc = cardsOf(home)[0].action.params.id;
r = ask({ op: "do", name: "account.save", params: {}, values: { name: "Livret", type: "Épargne", start: "2000" } });
ok(r.ok, "compte d'épargne créé");
const acc = ask({ op: "screen", name: "accounts" });
const la = find(acc, "Livret").action.params.id;

let f = ask({ op: "form", name: "operation" });
ok(f.fields.find((x) => x.id === "categoryOut").options.some((o) => o.value === "Courses"), "catégories proposées");
r = ask({ op: "do", name: "op.save", params: {}, values: { kind: "expense", amount: "12,50+3", label: "Boulangerie", date: today, account: cc, categoryOut: "Courses", cleared: false } });
ok(r.ok, "dépense avec calcul : " + (r.error ?? ""));
r = ask({ op: "do", name: "op.save", params: {}, values: { kind: "income", amount: "2400", label: "Paie", date: "2026-11-28", account: cc, categoryIn: "Salaire" } });
ok(r.ok, "revenu");
r = ask({ op: "do", name: "op.save", params: {}, values: { kind: "transfer", amount: "200", label: "Épargne", date: today, account: cc, destination: la } });
ok(r.ok, "virement : " + (r.error ?? ""));
r = ask({ op: "do", name: "op.save", params: {}, values: { kind: "transfer", amount: "50", label: "x", date: today, account: cc, destination: "" } });
ok(r.error, "virement sans compte d'arrivée refusé");
r = ask({ op: "do", name: "op.save", params: {}, values: { kind: "expense", amount: "", label: "x", account: cc } });
ok(r.error === "Indiquez un montant.", "montant obligatoire");
home = ask({ op: "screen", name: "home" });
ok(cardsOf(home)[0].value === "3 685,00 €" && cardsOf(home)[0].right === "3 à pointer", "carte du compte courant : " + JSON.stringify(cardsOf(home)[0]));
ok(cardsOf(home)[1].name === "Livret" && cardsOf(home)[1].value === "2 200,00 €" && cardsOf(home)[1].style === "savings", "carte d'épargne après virement");
const monthOf = (scr) => plain(scr.sections.flatMap((x) => x.items).find((x) => x.type === "month"));
ok(monthOf(home).figures[1].value === "15,50 €" && monthOf(home).bands[0].name === "Courses", "le mois en une barre : " + monthOf(home).side);
ok(ask({ op: "form", name: "operation", params: { kind: "income" } }).fields.find((x) => x.id === "kind").value === "income", "action directe : nature préréglée");

let ops = ask({ op: "screen", name: "operations" });
const bread = find(ops, "Boulangerie");
ok(bread?.value === "−15,50 €", "ligne d'opération : " + bread?.value);
ok(ask({ op: "screen", name: "operations", params: { filter: "transfer" } }).sections[0].items[0].figures[0].title === "2 opérations", "filtre virements : deux écritures");
ok(rows(ask({ op: "screen", name: "operations", params: { query: "boulang" } })).filter((x) => x.type === "row").length === 1, "recherche");
f = ask({ op: "form", name: "operation", params: { id: bread.action.params.id } });
ok(f.fields.find((x) => x.id === "amount").value === "15,5" || f.fields.find((x) => x.id === "amount").value === "15,50", "reprise du montant : " + f.fields.find((x) => x.id === "amount").value);
r = ask({ op: "do", name: "op.save", params: f.params, values: { kind: "expense", amount: "16", label: "Boulangerie", date: today, account: cc, categoryOut: "Courses", cleared: true } });
ok(r.ok && r.message === "Opération modifiée", "modification");
ops = ask({ op: "screen", name: "operations" });
ok(find(ops, "Boulangerie").value === "−16,00 €" && find(ops, "Boulangerie").checked === true, "modifiée et pointée");
r = ask({ op: "do", name: "op.toggle", params: { id: bread.action.params.id } });
ok(r.ok && !find(ask({ op: "screen", name: "operations" }), "Boulangerie").checked, "dépointée");

// Budget
r = ask({ op: "do", name: "budget.save", params: {}, values: { category: "Courses", amount: "10", cadence: "month" } });
ok(r.ok, "enveloppe créée : " + (r.error ?? ""));
let budget = ask({ op: "screen", name: "budget" });
const env = find(budget, "Courses");
ok(env?.type === "bar" && env.tone === "bad" && env.value === "-6,00 €" || env?.value === "−6,00 €", "enveloppe dépassée : " + env?.value + " " + env?.tone);
r = ask({ op: "do", name: "budget.save", params: {}, values: { category: "Courses", amount: "10", cadence: "month" } });
ok(r.error, "pas deux enveloppes pour la même catégorie");
r = ask({ op: "do", name: "budget.save", params: env.action.params, values: { category: "Courses", amount: "400", cadence: "month" } });
ok(r.ok && find(ask({ op: "screen", name: "budget" }), "Courses").tone !== "bad", "enveloppe modifiée");

// Charges fixes
r = ask({ op: "do", name: "rec.save", params: {}, values: { kind: "out", label: "Loyer", amount: "980", account: cc, categoryOut: "Logement", frequency: "monthly", day: "5", active: true } });
ok(r.ok, "charge fixe créée");
r = ask({ op: "do", name: "rec.save", params: {}, values: { kind: "tr", label: "Épargne auto", amount: "100", account: cc, destination: "", frequency: "monthly", day: "10", active: true } });
ok(r.error, "épargne programmée sans compte d'arrivée refusée");
let rec = ask({ op: "screen", name: "recurring" });
ok(rec.sections.some((s) => s.title === "En attente") && find(rec, "Loyer")?.tone === "warn", "loyer en attente");
home = ask({ op: "screen", name: "home" });
ok(find(home, "1 charge fixe en attente"), "rappel sur l'Accueil");
r = ask({ op: "do", name: "rec.book", params: {} });
ok(r.ok && r.message === "1 opération créée", "saisie groupée : " + (r.message ?? r.error));
rec = ask({ op: "screen", name: "recurring" });
ok(!rec.sections.some((s) => s.title === "En attente") && find(rec, "Loyer")?.badge?.tone === "good", "loyer reconnu comme passé");

// Suppression, corbeille
const id = find(ask({ op: "screen", name: "operations" }), "Boulangerie").action.params.id;
r = ask({ op: "do", name: "op.delete", params: { id } });
ok(r.ok && !find(ask({ op: "screen", name: "operations" }), "Boulangerie"), "suppression");
let data = ask({ op: "screen", name: "data" });
const trashed = find(data, "Boulangerie");
ok(trashed, "dans la corbeille");
r = ask({ op: "do", name: "trash.restore", params: trashed.action.params });
ok(r.ok && find(ask({ op: "screen", name: "operations" }), "Boulangerie"), "remise à sa place");

// Réglages, catégories, note, aide
r = ask({ op: "do", name: "category.add", params: { income: false }, values: { name: "Animaux", parent: "" } });
r = ask({ op: "do", name: "category.add", params: { income: false }, values: { name: "Vétérinaire", parent: "Animaux" } });
f = ask({ op: "form", name: "operation" });
ok(f.fields.find((x) => x.id === "categoryOut").options.some((o) => o.label === "Animaux › Vétérinaire"), "sous-catégorie proposée");
r = ask({ op: "do", name: "period.set", params: { mode: "fixed" } });
ok(r.ok && find(ask({ op: "screen", name: "settings" }), "Jour fixe").icon === "check", "découpage changé");
ask({ op: "do", name: "period.set", params: { mode: "calendar" } });
r = ask({ op: "do", name: "note.save", params: { key: "account:" + cc }, values: { text: "Conseillère : Mme Martin" } });
ok(r.ok && text(ask({ op: "screen", name: "account", params: { id: cc } })).includes("Mme Martin"), "note du compte");
const help = ask({ op: "screen", name: "help", params: { query: "budget" } });
ok(rows(help).length > 1, "aide : recherche");
ok(ask({ op: "screen", name: "helpTopic", params: { id: rows(help)[0].action.params.id } }).sections[0].items[0].text.length > 40, "aide : réponse");
for (const name of ["home", "operations", "accounts", "budget", "recurring", "more", "settings", "data", "help"]) ok(!ask({ op: "screen", name }).error, "écran " + name);
ok(text(ask({ op: "screen", name: "home", hide: true })).includes("••••") && !text(ask({ op: "screen", name: "home", hide: true })).includes("3 685"), "montants masqués");

// Reprise après rechargement : les données rendues par la dernière action suffisent à tout retrouver.
const last = ask({ op: "do", name: "op.toggle", params: { id } });
ask({ op: "unload" });
ok(ask({ op: "load", data: last.data }).ok, "rechargement");
ok(cardsOf(ask({ op: "screen", name: "home" })).length === 2, "comptes retrouvés");

// --- Avec le Mac : lecture seule, dépôt d'opérations ---
const mac = (req) => ask(req, "mac");
ok(mac({ op: "do", name: "op.delete", params: { id } }).error, "mode Mac : pas de suppression");
ok(!find(mac({ op: "screen", name: "operations" }), "Boulangerie").action, "mode Mac : les lignes ne s'ouvrent pas en modification");
ok(!mac({ op: "screen", name: "budget" }).primary && !mac({ op: "screen", name: "accounts" }).primary, "mode Mac : pas de création hors opérations");
r = mac({ op: "do", name: "op.save", params: {}, values: { kind: "expense", amount: "45", label: "Essence", date: today, account: cc, categoryOut: "Transports", note: "plein" } });
ok(r.deposit && r.deposit.type === "depense" && r.deposit.montant === 45 && r.deposit.compte === "Courant" && r.deposit.categorie === "Transports" && !r.data, "dépôt d'une dépense : " + JSON.stringify(r.deposit));
r = mac({ op: "do", name: "op.save", params: {}, values: { kind: "transfer", amount: "100", label: "Épargne", date: today, account: cc, destination: la } });
ok(r.deposit?.type === "virement" && r.deposit.vers === "Livret", "dépôt d'un virement");
// Catégorie devinée, règles, clôture, contrats, objectifs
r = ask({ op: "do", name: "op.save", params: {}, values: { kind: "expense", amount: "9", label: "Boulangerie", date: today, account: cc, categoryOut: "" } });
ok(r.ok && r.message.includes("classée en Courses"), "catégorie reprise des opérations semblables : " + r.message);
r = ask({ op: "do", name: "rule.save", params: {}, values: { match: "netflix", category: "Abonnements" } });
ok(r.ok && text(ask({ op: "screen", name: "settings" })).includes("netflix"), "règle créée");
r = ask({ op: "do", name: "op.save", params: {}, values: { kind: "expense", amount: "13,49", label: "NETFLIX.COM", date: today, account: cc, categoryOut: "" } });
ok(r.message?.includes("Abonnements"), "règle appliquée à la saisie : " + r.message);
r = ask({ op: "do", name: "period.close", params: { start: "2026-10-01", closed: true } });
ok(r.ok && ask({ op: "do", name: "op.save", params: {}, values: { kind: "expense", amount: "5", label: "x", date: "2026-10-15", account: cc, categoryOut: "Courses" } }).error, "période clôturée : saisie refusée");
ask({ op: "do", name: "period.close", params: { start: "2026-10-01", closed: false } });
ok(ask({ op: "do", name: "op.save", params: {}, values: { kind: "expense", amount: "5", label: "Octobre", date: "2026-10-15", account: cc, categoryOut: "Courses" } }).ok, "période rouverte : saisie acceptée");
r = ask({ op: "do", name: "contract.save", params: {}, values: { name: "Assurance auto", provider: "Maif", kindOf: "Assurance", end: "2027-01-31", notice: "2", period: "12", renews: true, cost: "420" } });
let ct = ask({ op: "screen", name: "contracts" });
ok(r.ok && find(ct, "Assurance auto")?.value.startsWith("plus que"), "contrat créé, dernière semaine : " + find(ct, "Assurance auto")?.value);
const ctId = find(ct, "Assurance auto").action.params.id;
ok(ask({ op: "form", name: "contract", params: { id: ctId } }).extra.length === 2, "fiche du contrat : traiter, supprimer");
r = ask({ op: "do", name: "contract.done", params: { id: ctId, end: "2027-01-31" } });
ok(find(ask({ op: "screen", name: "contracts" }), "Assurance auto").value === "traité", "contrat traité");
r = ask({ op: "do", name: "goal.save", params: {}, values: { name: "Vacances", target: "2000", saved: "500", account: la } });
ok(r.ok && find(ask({ op: "screen", name: "wealth" }), "Vacances")?.value === "25 %", "objectif créé");
ok(ask({ op: "do", name: "goal.save", params: {}, values: { name: "", target: "" } }).error, "objectif incomplet refusé");
const hues = ask({ op: "screen", name: "budget" }).sections.flatMap((x) => x.items).filter((x) => x.badge?.hue !== undefined).map((x) => x.badge.hue);
ok(new Set(hues).size === hues.length || hues.length > 8, "teintes distinctes pour des catégories voisines");

// Marché et signaux : un titre suivi, des cours saisis, la lecture technique
r = ask({ op: "do", name: "watch.save", params: {}, values: { name: "Air Liquide", ticker: "ai.pa" } });
ok(r.ok && find(ask({ op: "screen", name: "market" }), "Air Liquide")?.detail === "aucun cours connu", "titre suivi, sans cours");
ok(ask({ op: "do", name: "watch.save", params: {}, values: { name: "Air Liquide", ticker: "AI.PA" } }).error, "pas deux fois le même titre");
{ // 320 séances d'une hausse régulière, puis un repli : de quoi nourrir moyennes, RSI, MACD et stratégies
  let day = new Date("2025-08-01T12:00:00Z"), price = 100, n = 0;
  while (n < 320) { const wd = day.getUTCDay(); if (wd !== 0 && wd !== 6) { price *= n < 280 ? 1.0022 + 0.004 * Math.sin(n / 3) : 0.996; const iso = day.toISOString().slice(0, 10); if (iso <= today) { r = ask({ op: "do", name: "quote.save", params: { ticker: "AI.PA" }, values: { price: price.toFixed(2).replace(".", ","), date: iso } }); } n++; } day = new Date(day.getTime() + 86400000); }
}
ok(r.ok, "cours saisis : " + (r.error ?? ""));
ok(ask({ op: "do", name: "quote.save", params: { ticker: "AI.PA" }, values: { price: "10", date: "2027-01-05" } }).error, "cours daté du futur refusé");
const mk = find(ask({ op: "screen", name: "market" }), "Air Liquide");
ok(mk.detail.startsWith("Tendance ") && mk.detail.includes("RSI") && mk.value.includes("€"), "ligne du marché : " + mk.detail + " | " + mk.value);
const st = ask({ op: "screen", name: "stock", params: { ticker: "AI.PA" } });
const titles = st.sections.map((x) => x.title).filter(Boolean);
ok(["Un an de cours", "Lecture du jour", "Tendance par horizon", "Indicateurs", "Niveaux clés", "Signaux récents", "Stratégies rejouées sur l'historique"].every((x) => titles.includes(x)), "fiche du titre : " + titles.join(", "));
ok(find(st, "Acheter et garder") && find(st, "RSI 14 séances")?.type === "bar" && find(st, "Moyenne 200 séances"), "indicateurs et stratégies présents");
ok(st.sections[0].items[0].figures[2].title === "Biais", "biais affiché : " + st.sections[0].items[0].figures[2].value);
ok(rows(ask({ op: "screen", name: "glossary" })).length >= 6, "lexique des indicateurs");
ok(!find(mac({ op: "screen", name: "market" }), "Suivre un titre") && mac({ op: "do", name: "quote.save", params: { ticker: "AI.PA" }, values: { price: "10", date: today } }).error, "mode Mac : marché en lecture seule");
r = ask({ op: "do", name: "watch.remove", params: { ticker: "AI.PA" } });
ok(r.ok && !find(ask({ op: "screen", name: "market" }), "Air Liquide"), "titre retiré");
ok(Array.isArray(ask({ op: "tokens" }).tokens), "jetons des dépôts traités");
ok(rows(ask({ op: "screen", name: "help" }))[0].what === "tour", "visite guidée proposée dans l'Aide");

// --- Autres rubriques : chacune se dessine, sur une base neuve comme sur une base fournie ---
const extra = ["calendar", "analysis", "yearReport", "wealth", "loans", "portfolio", "market", "glossary", "contracts", "tax", "sharing", "homeHelp"];
for (const name of extra) { const scr = mac({ op: "screen", name }); ok(!scr.error && scr.sections.length > 0, "rubrique " + name + " : " + (scr.error ?? "")); }
ok(rows(ask({ op: "screen", name: "more" })).length >= 14, "toutes les rubriques sont dans « Plus »");
const cal = ask({ op: "screen", name: "calendar" });
ok(text(cal).includes("Paie") && cal.nav.previous.params.month === "2026-10", "calendrier : opérations du mois et navigation");
ok(ask({ op: "screen", name: "analysis", params: { count: "3" } }).sections[0].items[1].chips[0].on === true, "analyse : durée choisie");
ok(plain(ask({ op: "screen", name: "yearReport", params: { year: "2026" } })).sections[0].items[0].figures[0].value === "2 400,00 €", "bilan annuel : revenus");
ok(plain(ask({ op: "screen", name: "wealth" })).sections[0].items[0].figures[0].value.includes("€"), "patrimoine net");
if (process.argv[3]) {
  // Avec une base fournie (jamais versionnée) : chaque écran doit se dessiner sans erreur.
  ask({ op: "unload" });
  const loaded = ask({ op: "load", data: readFileSync(process.argv[3], "utf8") });
  ok(loaded.ok, "base fournie chargée");
  for (const name of ["home", "operations", "accounts", "budget", "recurring", "data", ...extra]) ok(!ask({ op: "screen", name }).error, "base fournie, écran " + name);
}
console.log(`${checks} vérifications, ${fails} échec(s)`);
process.exit(fails ? 1 : 0);
