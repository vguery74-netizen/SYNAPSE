//
//  RecurrenceMatchingTests.swift
//  PRISMTests
//
//  Rapprochement des opérations et des charges fixes, et sa place dans le budget.
//

import Foundation
import Testing
@testable import PRISM

struct RecurrenceMatchingTests {

    private func flow(_ id: String, _ date: String, income: Bool = false, _ amount: Double, cat: String? = nil,
                      label: String? = nil, account: String = "cc", transfer: String? = nil,
                      extra: [String: JSONValue] = [:]) -> Flow {
        Flow(id: id, date: date, accountID: account, isIncome: income, amount: amount, category: cat, subcategory: nil,
             label: label, transferID: transfer, cleared: false, note: nil, extra: extra)
    }

    private func charge(_ id: String, _ amount: Double, kind: Recurrence.Kind = .expense, label: String, cat: String? = nil,
                        day: Int = 5, dest: String? = nil, frequency: String = "monthly", active: Bool = true) -> Recurrence {
        Recurrence(id: id, kind: kind, amount: amount, label: label, category: cat, subcategory: nil, accountID: "cc",
                   destinationID: dest, frequency: frequency, day: day, start: "2026-01", end: nil, isActive: active)
    }

    @Test func labelAmountAndCategoryDecide() {
        let rent = charge("loyer", 800, label: "Loyer", cat: "Logement")
        let power = charge("edf", 60, label: "EDF", cat: "Logement", day: 26)
        let flows = [
            flow("a", "2026-11-04", 790, cat: "Logement", label: "PRLV SEPA LOYER 202611"),
            flow("b", "2026-11-06", 800, cat: "Loisirs", label: "Voyage"),             // même montant, autre libellé
            flow("c", "2026-11-26", 62, cat: "Logement", label: "EDF"),
            flow("d", "2026-11-27", 65, cat: "Logement", label: "EDF"),                // l'échéance est déjà prise
            flow("e", "2026-11-10", 800, cat: "Santé", label: "Loyer")                 // autre catégorie
        ]
        let matching = RecurrenceMatching(flows: flows, recurrences: [rent, power])
        #expect(matching.byFlow == ["a": "loyer", "c": "edf"])
        #expect(matching.isPaid(rent, month: "2026-11"))
        #expect(!matching.isPaid(rent, month: "2026-12"))
    }

    @Test func eachPaymentGoesToTheClosestCharge() {
        let first = charge("a", 50, label: "Assurance auto")
        let second = charge("b", 52, label: "Assurance habitation")
        let flows = [flow("x", "2026-11-05", 52, label: "Assurance habitation"), flow("y", "2026-11-05", 50, label: "Assurance")]
        let matching = RecurrenceMatching(flows: flows, recurrences: [first, second])
        #expect(matching.byFlow["x"] == "b")
        #expect(matching.byFlow["y"] == "a")
    }

    @Test func transfersIncomesRefundsAndFrequency() {
        let saving = charge("ep", 300, kind: .transfer, label: "Épargne", day: 27, dest: "la")
        let salary = charge("sal", 2400, kind: .income, label: "Salaire", day: 28)
        let yearly = charge("an", 400, label: "Assurance", frequency: "yearly")        // due en janvier seulement
        let flows = [
            flow("out", "2026-11-27", 300, cat: "Épargne", label: "Épargne", transfer: "t"),
            flow("in", "2026-11-27", income: true, 300, cat: "Virement", label: "Épargne", account: "la", transfer: "t"),
            flow("pay", "2026-11-28", income: true, 2450, label: "Salaire novembre"),
            flow("back", "2026-11-12", income: true, 400, cat: "Remboursement", label: "Assurance"),
            flow("nov", "2026-11-05", 400, label: "Assurance"),
            flow("jan", "2026-01-05", 400, label: "Assurance")
        ]
        let matching = RecurrenceMatching(flows: flows, recurrences: [saving, salary, yearly])
        #expect(matching.byFlow == ["out": "ep", "pay": "sal", "jan": "an"])
    }

    @Test func splitPartsPayTogether() {
        let rent = charge("loyer", 800, label: "Loyer")
        let flows = [
            flow("p1", "2026-11-04", 500, cat: "Logement", label: "Loyer", extra: ["split": .string("s")]),
            flow("p2", "2026-11-04", 300, cat: "Charges", label: "Loyer", extra: ["split": .string("s")])
        ]
        let matching = RecurrenceMatching(flows: flows, recurrences: [rent])
        #expect(matching.byFlow == ["p1": "loyer", "p2": "loyer"])
    }

    @Test func budgetSetsFixedChargesApart() {
        let rent = charge("loyer", 800, label: "Loyer", cat: "Logement")
        let phone = charge("tel", 20, label: "Mobile", cat: "Abonnements", day: 12)
        let late = charge("gym", 30, label: "Salle de sport", cat: "Loisirs", day: 3)
        let saving = charge("ep", 300, kind: .transfer, label: "Épargne", day: 27, dest: "la")
        let flows = [
            flow("a", "2026-11-04", 800, cat: "Logement", label: "Loyer"),
            flow("b", "2026-11-09", 45, cat: "Logement", label: "Bricolage"),
            flow("c", "2026-11-12", 20, cat: "Abonnements", label: "Mobile"),
            flow("r", "2026-11-20", income: true, 5, cat: "Abonnements", label: "Geste commercial", extra: ["refundOf": .string("c")])
        ]
        let recurrences = [rent, phone, late, saving]
        let period = Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar)
        let engine = PeriodEngine(config: PeriodConfig(mode: .calendar, anchorDay: 1), flows: flows, today: "2026-11-22")
        let config = BudgetConfig(income: nil, lines: [BudgetLine(id: "l", category: "Logement", subcategory: nil, isWeekly: false, amount: 200)],
                                  source: nil, isOwn: true)
        let report = BudgetReport(period: period, config: config, flows: flows, engine: engine, recurrences: recurrences,
                                  matching: RecurrenceMatching(flows: flows, recurrences: recurrences))
        #expect(report.rows.first?.spent == 45)                       // le loyer ne consomme plus l'enveloppe
        #expect(report.total == 45)
        #expect(report.fixedCounted == 815)                           // loyer + mobile − geste commercial
        #expect(report.grandTotal == 860)
        #expect(report.fixed(on: "l").map { $0.id } == ["loyer"])
        #expect(report.fixedGroups.map { $0.name } == ["Loisirs", "Abonnements", BudgetReport.savingGroup])
        let gym = report.fixed.first { $0.id == "gym" }
        #expect(gym?.status(today: "2026-11-22").isLate == true)
        #expect(gym?.planned == 30)
        let mobile = report.fixed.first { $0.id == "tel" }
        #expect(mobile?.spent == 15)
        #expect(report.fixedPlanned == 1150)
        // Sans rapprochement, rien ne change : toutes les dépenses restent dans les enveloppes.
        let plain = BudgetReport(period: period, config: config, flows: flows, engine: engine, recurrences: [])
        #expect(plain.rows.first?.spent == 845)
        #expect(plain.fixed.isEmpty)
    }

    @Test func paymentOnTheWrongSideOfTheMonthStillPaysItsDueDate() {
        // Loyer dû le 1er, souvent débité le dernier jour du mois précédent.
        let rent = charge("loyer", 800, label: "Loyer", day: 1)
        // Mobile dû le 31 (ramené au 30 en novembre), débité au début du mois suivant.
        let phone = charge("tel", 20, label: "Mobile", day: 31)
        let flows = [
            flow("r1", "2026-10-01", 800, label: "Loyer"),
            flow("r2", "2026-10-31", 800, label: "Loyer"),      // règle novembre
            flow("r3", "2026-11-30", 800, label: "Loyer"),      // règle décembre
            flow("m1", "2026-10-31", 20, label: "Mobile"),
            flow("m2", "2026-12-02", 20, label: "Mobile")       // règle novembre, pas décembre
        ]
        let matching = RecurrenceMatching(flows: flows, recurrences: [rent, phone])
        #expect(matching.byFlow.count == 5)
        #expect(matching.isPaid(rent, month: "2026-10") && matching.isPaid(rent, month: "2026-11") && matching.isPaid(rent, month: "2026-12"))
        #expect(matching.isPaid(phone, month: "2026-10") && matching.isPaid(phone, month: "2026-11"))
        #expect(!matching.isPaid(phone, month: "2026-12"))
        // Sans voisin proche, rien ne change : un second paiement dans le mois reste une dépense libre.
        let twice = RecurrenceMatching(flows: [flow("a", "2026-11-05", 20, label: "Mobile"), flow("b", "2026-11-12", 20, label: "Mobile")],
                                       recurrences: [charge("x", 20, label: "Mobile", day: 5)])
        #expect(twice.byFlow == ["a": "x"])
        #expect(RecurrenceMatching.reachable(rent, date: "2026-10-31").map { $0.month } == ["2026-10", "2026-11"])
        #expect(RecurrenceMatching.reachable(rent, date: "2026-10-15").map { $0.month } == ["2026-10"])
    }

    @Test func aLinkedOperationPaysWhateverItLooksLike() {
        let power = charge("edf", 60, label: "Électricité", cat: "Logement", day: 26)
        let gone = ["rec": JSONValue.string("supprimée")]
        let flows = [
            // Autre compte, autre libellé, autre catégorie, montant 40 % plus haut : rattachée à la main.
            flow("a", "2026-11-28", 84, cat: "Énergie", label: "PRLV SEPA TOTALENERGIES", account: "joint", extra: ["rec": .string("edf")]),
            flow("b", "2026-10-26", 60, cat: "Logement", label: "Électricité", extra: gone)
        ]
        let matching = RecurrenceMatching(flows: flows, recurrences: [power])
        #expect(matching.byFlow == ["a": "edf", "b": "edf"])
        #expect(matching.isPaid(power, month: "2026-11") && matching.isPaid(power, month: "2026-10"))
        // Sans rattachement, la même opération n'est pas reconnue.
        let plain = RecurrenceMatching(flows: [flow("a", "2026-11-28", 84, cat: "Énergie", label: "PRLV SEPA TOTALENERGIES", account: "joint")],
                                       recurrences: [power])
        #expect(plain.byFlow.isEmpty && !plain.isPaid(power, month: "2026-11"))
    }

    @Test func candidatesForAWaitingDueDate() {
        let power = charge("edf", 60, label: "Électricité", day: 26)
        let rent = charge("loyer", 800, label: "Loyer", day: 5)
        let flows = [
            flow("loyer", "2026-11-05", 800, label: "Loyer"),                               // déjà prise par le loyer
            flow("proche", "2026-11-28", 84, label: "PRLV TOTALENERGIES"),
            flow("exact", "2026-11-20", 60, label: "Divers", account: "joint"),
            flow("loin", "2026-10-01", 60, label: "Divers"),                                // à plus de quinze jours
            flow("revenu", "2026-11-26", income: true, 60, label: "Remboursement"),
            flow("virement", "2026-11-26", 60, label: "Épargne", transfer: "t")
        ]
        let matching = RecurrenceMatching(flows: flows, recurrences: [power, rent])
        #expect(matching.candidates(for: power, due: "2026-11-26", flows: flows).map { $0.id } == ["exact", "proche"])
        #expect(matching.candidates(for: power, due: "2026-11-26", flows: flows, limit: 1).map { $0.id } == ["exact"])
        #expect(matching.candidates(for: power, due: "2026-11-26", flows: flows).allSatisfy { $0.shape == .simple })
    }

    @Test func bookingFromADueDateLinksTheOperation() throws {
        var database = Database.empty(today: "2026-11-23")
        database.addFirstAccount(name: "Courant", bank: "", balance: 0)
        let account = try #require(database.accounts.first?.id)
        var draft = OperationDraft(kind: .expense, date: "2026-11-20", accountID: account)
        draft.amount = 84
        draft.label = "Totalenergies"
        draft.recurrenceID = "edf"
        try database.save(draft, now: "n")
        let saved = try #require(database.flows.first)
        #expect(saved.extra["rec"]?.text == "edf")
        database.linkFlow(saved.id, toRecurrence: nil)
        #expect(database.flows.first?.extra["rec"] == nil)
        database.linkFlow(saved.id, toRecurrence: "loyer")
        #expect(database.flows.first?.extra["rec"]?.text == "loyer")
    }

    private func part(_ id: String, _ amount: Double, cat: String, split: String = "s", rec: String? = nil, date: String = "2026-11-04",
                      label: String = "PRLV AGENCE") -> Flow {
        var extra: [String: JSONValue] = ["split": .string(split)]
        if let rec { extra["rec"] = .string(rec) }
        return flow(id, date, amount, cat: cat, label: label, extra: extra)
    }

    @Test func oneSplitPartCanPayOnItsOwn() {
        // Un prélèvement de 1 000 ventilé en loyer 800 et charges 200 : seule la part de 800 est le loyer.
        let rent = charge("loyer", 800, label: "Agence", cat: "Logement")
        let flows = [part("p1", 800, cat: "Logement"), part("p2", 200, cat: "Charges")]
        let matching = RecurrenceMatching(flows: flows, recurrences: [rent])
        #expect(matching.byFlow == ["p1": "loyer"])
        // Deux charges fixes, une par part.
        let fees = charge("charges", 200, label: "Agence", cat: "Charges")
        let both = RecurrenceMatching(flows: flows, recurrences: [rent, fees])
        #expect(both.byFlow == ["p1": "loyer", "p2": "charges"])
        // Le total a le bon montant et l'une des parts la bonne catégorie : le tout paie, pas une part.
        let whole = RecurrenceMatching(flows: [part("p1", 500, cat: "Charges"), part("p2", 300, cat: "Logement")], recurrences: [rent])
        #expect(whole.byFlow == ["p1": "loyer", "p2": "loyer"])
        // Aucune part n'a la catégorie de la charge fixe : rien n'est reconnu.
        let other = RecurrenceMatching(flows: [part("p1", 500, cat: "Charges"), part("p2", 300, cat: "Divers")], recurrences: [rent])
        #expect(other.byFlow.isEmpty)
    }

    @Test func splitOperationsAreOfferedWholeAndPartByPart() {
        let power = charge("edf", 60, label: "Électricité", day: 6)
        let flows = [part("p1", 58, cat: "Énergie"), part("p2", 30, cat: "Abonnements"), part("p3", 12, cat: "Divers"),
                     flow("simple", "2026-11-07", 61, label: "Autre")]
        let none = RecurrenceMatching(flows: flows, recurrences: [])
        let found = none.candidates(for: power, due: "2026-11-06", flows: flows)
        #expect(found.map { $0.id } == ["simple", "p1", "p2", "tout:p1", "p3"])
        #expect(found.map { $0.amount } == [61, 58, 30, 100, 12])
        #expect(found[3].shape == .whole(parts: 3) && found[1].shape == .part && found[0].shape == .simple)
    }

    @Test func linkingOnePartLeavesTheOthersFree() throws {
        let power = charge("edf", 60, label: "Électricité", day: 6)
        // La part de 30, qui ne ressemble en rien à la charge fixe, est rattachée seule.
        let alone = [part("p1", 58, cat: "Énergie"), part("p2", 30, cat: "Abonnements", rec: "edf"), part("p3", 12, cat: "Divers")]
        #expect(RecurrenceMatching(flows: alone, recurrences: [power]).byFlow == ["p2": "edf"])
        // Toute l'opération rattachée : les trois parts sortent des dépenses libres.
        let all = [part("p1", 58, cat: "Énergie", rec: "edf"), part("p2", 30, cat: "Abonnements", rec: "edf"), part("p3", 12, cat: "Divers", rec: "edf")]
        let matching = RecurrenceMatching(flows: all, recurrences: [power])
        #expect(matching.byFlow == ["p1": "edf", "p2": "edf", "p3": "edf"])
        #expect(matching.isPaid(power, month: "2026-11"))
        #expect(matching.candidates(for: power, due: "2026-11-06", flows: all).isEmpty)
    }

    @Test func everyOperationOfTheOpenPeriodCanBeChosen() {
        let power = charge("edf", 60, label: "Électricité", day: 26)
        let flows = [
            flow("debut", "2026-11-01", 300, label: "Divers"),                               // à 25 jours de l'échéance
            flow("proche", "2026-11-28", 84, label: "PRLV TOTALENERGIES"),
            flow("avant", "2026-10-20", 60, label: "Divers"),                                // hors période, à plus de quinze jours
            flow("veille", "2026-10-31", 61, label: "Divers"),                               // hors période, mais à 26 jours : non plus
            flow("revenu", "2026-11-10", income: true, 60, label: "Remboursement")
        ]
        let matching = RecurrenceMatching(flows: flows, recurrences: [power])
        let period = Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar)
        // Sans la période : seulement ce qui est à quinze jours de l'échéance, comme avant.
        #expect(matching.candidates(for: power, due: "2026-11-26", flows: flows).map { $0.id } == ["proche"])
        // Avec la période ouverte : toutes ses dépenses libres, les montants les plus proches d'abord.
        #expect(matching.candidates(for: power, due: "2026-11-26", flows: flows, limit: 500, period: period).map { $0.id } == ["proche", "debut"])
        // Une dépense déjà prise par une charge fixe n'est plus proposée.
        let rent = charge("loyer", 300, label: "Divers", day: 1)
        let taken = RecurrenceMatching(flows: flows, recurrences: [power, rent])
        #expect(taken.candidates(for: power, due: "2026-11-26", flows: flows, limit: 500, period: period).map { $0.id } == ["proche"])
    }

    @Test func aLinkedOperationPaysTheChosenDueDate() {
        // Échéance le 26 ; l'opération du 2 novembre, rattachée sans précision, réglerait celle d'octobre (la plus proche).
        let power = charge("edf", 60, label: "Électricité", day: 26)
        let early = flow("a", "2026-11-02", 84, label: "PRLV TOTALENERGIES", extra: ["rec": .string("edf")])
        let nearest = RecurrenceMatching(flows: [early], recurrences: [power])
        #expect(nearest.isPaid(power, month: "2026-10") && !nearest.isPaid(power, month: "2026-11"))
        // Avec l'échéance choisie, c'est bien celle de novembre qui est réglée.
        var chosen = early
        chosen.extra["recMonth"] = .string("2026-11")
        let exact = RecurrenceMatching(flows: [chosen], recurrences: [power])
        #expect(exact.isPaid(power, month: "2026-11") && !exact.isPaid(power, month: "2026-10") && exact.byFlow["a"] == "edf")
        // Un mois où la charge n'a pas d'échéance est ignoré : retour à la plus proche.
        chosen.extra["recMonth"] = .string("2025-06")
        #expect(RecurrenceMatching(flows: [chosen], recurrences: [power]).isPaid(power, month: "2026-10"))
    }

    @Test func linkingTeachesTheRealLabel() throws {
        var database = Database.empty(today: "2026-11-23")
        database.addFirstAccount(name: "Courant", bank: "", balance: 0)
        let account = try #require(database.accounts.first?.id)
        var power = charge("edf", 60, label: "Électricité", cat: "Logement", day: 26)
        power.accountID = account
        database.saveRecurrence(power)
        database.flows = [flow("nov", "2026-11-28", 84, cat: "Énergie", label: "PRLV SEPA TOTALENERGIES 0042", account: account),
                          flow("dec", "2026-12-27", 71, cat: "Énergie", label: "PRLV SEPA TOTALENERGIES 0057", account: account),
                          flow("autre", "2026-12-20", 70, cat: "Énergie", label: "PRLV SEPA ENGIE", account: account),
                          flow("cher", "2026-12-28", 400, cat: "Énergie", label: "PRLV SEPA TOTALENERGIES 0058", account: account),
                          flow("ailleurs", "2026-12-26", 71, cat: "Énergie", label: "PRLV SEPA TOTALENERGIES 0059", account: "joint")]
        // Avant : rien ne ressemble à « Électricité », 60 €, catégorie Logement.
        #expect(Ledger(database: database, today: "2026-12-30").matching.byFlow.isEmpty && database.learnedLabels.isEmpty)
        // Le rattachement de novembre retient le libellé réel et l'échéance choisie.
        database.linkFlow("nov", toRecurrence: "edf", month: "2026-11")
        #expect(database.flow(id: "nov")?.extra["recMonth"]?.text == "2026-11")
        #expect(database.learnedLabels["edf"] == [LearnedLabel(key: "totalenergies", label: "PRLV SEPA TOTALENERGIES 0042", accountID: account)])
        // Décembre se rattache tout seul : même libellé réel, même compte, malgré un autre montant et une autre catégorie.
        let ledger = Ledger(database: database, today: "2026-12-30")
        #expect(ledger.matching.byFlow == ["nov": "edf", "dec": "edf"])
        #expect(ledger.matching.isPaid(power, month: "2026-11") && ledger.matching.isPaid(power, month: "2026-12"))
        // Un autre fournisseur, un montant sans rapport (plus de 50 % d'écart) ou un autre compte ne sont pas pris.
        #expect(ledger.matching.byFlow["autre"] == nil && ledger.matching.byFlow["cher"] == nil && ledger.matching.byFlow["ailleurs"] == nil)
        #expect(ledger.learnedLabels["edf"]?.count == 1)
        // Rattacher deux fois le même libellé ne l'inscrit qu'une fois ; un libellé sans lettres n'apprend rien.
        database.linkFlow("dec", toRecurrence: "edf")
        #expect(database.learnedLabels["edf"]?.count == 1)
        database.flows.append(flow("vide", "2026-12-05", 60, label: "CB 1234", account: account))
        database.linkFlow("vide", toRecurrence: "edf")
        #expect(database.learnedLabels["edf"]?.count == 1 && !LearnedLabel.isUsable("") && !LearnedLabel.isUsable("ab") && LearnedLabel.isUsable("edf"))
        // Détacher : le libellé reste tant qu'une autre opération rattachée le porte, puis il est oublié.
        database.linkFlow("dec", toRecurrence: nil)
        #expect(database.learnedLabels["edf"]?.count == 1 && database.flow(id: "dec")?.extra["rec"] == nil)
        database.linkFlow("nov", toRecurrence: nil)
        #expect(database.learnedLabels["edf"] == nil && database.flow(id: "nov")?.extra["recMonth"] == nil)
        #expect(Ledger(database: database, today: "2026-12-30").matching.byFlow["dec"] == nil)
        // On peut aussi oublier un libellé sans détacher l'opération.
        database.linkFlow("nov", toRecurrence: "edf")
        database.forgetLabel(key: "totalenergies", accountID: account, for: "edf")
        database.forgetLabel(key: "inconnu", accountID: account, for: "edf")
        #expect(database.learnedLabels.isEmpty && database.flow(id: "nov")?.extra["rec"]?.text == "edf")
    }

    @Test func learnedLabelsAlsoFeedSubscriptions() {
        let power = charge("edf", 60, label: "Électricité", cat: "Logement", day: 26)
        let flows = [flow("oct", "2026-10-27", 66, cat: "Énergie", label: "PRLV SEPA TOTALENERGIES 0031"),
                     flow("nov", "2026-11-28", 84, cat: "Énergie", label: "PRLV SEPA TOTALENERGIES 0042")]
        #expect(Subscription.list(recurrences: [power], flows: flows, today: "2026-12-01").first?.payments.isEmpty == true)
        let learned = ["edf": [LearnedLabel(key: "totalenergies", label: "PRLV SEPA TOTALENERGIES", accountID: "cc")]]
        #expect(Subscription.list(recurrences: [power], flows: flows, today: "2026-12-01", learned: learned).first?.payments.count == 2)
        // Appris sur un autre compte : sans effet ici.
        let elsewhere = ["edf": [LearnedLabel(key: "totalenergies", label: "x", accountID: "joint")]]
        #expect(Subscription.list(recurrences: [power], flows: flows, today: "2026-12-01", learned: elsewhere).first?.payments.isEmpty == true)
    }

    @Test func aLearnedLabelDoesNotTakeTheOtherPartsOfASplit() {
        // Un prélèvement de l'assureur, ventilé en deux contrats. Les échéances tombent le 28 : celle de novembre,
        // restée sans opération, est à quatre jours du prélèvement du 2 décembre.
        var car = charge("auto", 30, label: "Assurance auto", cat: "Assurance", day: 28)
        var home = charge("habitation", 25, label: "Assurance habitation", cat: "Assurance", day: 28)
        car.start = "2026-10"
        home.start = "2026-10"
        let first = flow("p30", "2026-12-02", 30, cat: "Assurance", label: "PRLV SEPA MAIF",
                         extra: ["split": .string("s"), "rec": .string("auto"), "recMonth": .string("2026-12")])
        let second = flow("p25", "2026-12-02", 25, cat: "Assurance", label: "PRLV SEPA MAIF", extra: ["split": .string("s")])
        let learned = ["auto": [LearnedLabel(key: "maif", label: "PRLV SEPA MAIF", accountID: "cc")]]
        let matching = RecurrenceMatching(flows: [first, second], recurrences: [car, home], learned: learned)
        // La première part règle l'assurance auto de décembre. La seconde porte le même libellé, mais c'est une autre
        // part du même prélèvement : elle n'est pas prise pour l'échéance auto de novembre, et reste libre.
        #expect(matching.byFlow == ["p30": "auto"] && !matching.isPaid(car, month: "2026-11"))
        let due = home.dueDate(in: "2026-12") ?? ""
        let december = Period(start: "2026-12-01", end: "2026-12-31", mode: .calendar)
        #expect(matching.candidates(for: home, due: due, flows: [first, second], limit: 50, period: december).map { $0.id } == ["p25"])
        // Hors ventilation, rien ne change : une autre opération au même libellé peut régler l'échéance voisine.
        let alone = flow("seule", "2026-12-02", 31, cat: "Assurance", label: "PRLV SEPA MAIF")
        let other = RecurrenceMatching(flows: [first, alone], recurrences: [car, home], learned: learned)
        #expect(other.byFlow == ["p30": "auto", "seule": "auto"] && other.isPaid(car, month: "2026-11"))
        // Et une part dont aucune voisine n'est rattachée à la charge profite toujours du libellé appris.
        let fresh = [flow("q30", "2027-01-02", 30, cat: "Assurance", label: "PRLV SEPA MAIF", extra: ["split": .string("t")]),
                     flow("q25", "2027-01-02", 25, cat: "Assurance", label: "PRLV SEPA MAIF", extra: ["split": .string("t")])]
        let next = RecurrenceMatching(flows: fresh, recurrences: [car, home], learned: learned)
        #expect(next.byFlow == ["q30": "auto"])
    }

    @Test func theSelectorShowsEveryOperationOfThePeriod() throws {
        let power = charge("edf", 60, label: "Électricité", day: 26)
        let rent = charge("loyer", 800, label: "Loyer", day: 5)
        let flows = [
            flow("loyer", "2026-11-05", 800, label: "Loyer"),                                // tenue par le loyer
            flow("libre", "2026-11-28", 84, label: "PRLV TOTALENERGIES"),
            flow("debut", "2026-11-01", 300, label: "Divers"),
            flow("virement", "2026-11-20", 60, label: "Vers le compte joint", transfer: "t"),  // sortie par virement
            flow("recu", "2026-11-20", income: true, 60, label: "Vers le compte joint", account: "joint", transfer: "t"),
            flow("revenu", "2026-11-10", income: true, 60, label: "Remboursement"),
            flow("avant", "2026-10-31", 60, label: "Divers"),
            flow("p1", "2026-11-12", 50, label: "PRLV ASSUREUR", extra: ["split": .string("s")]),
            flow("p2", "2026-11-12", 20, label: "PRLV ASSUREUR", extra: ["split": .string("s")])
        ]
        let matching = RecurrenceMatching(flows: flows, recurrences: [power, rent])
        let all = matching.choices(for: power, due: "2026-11-26", flows: flows, from: "2026-11-01", to: "2026-11-30")
        // Toutes les sorties du mois : libres, déjà tenues, virements, et la ventilation en entier puis part par part.
        #expect(Set(all.map { $0.id }) == ["loyer", "libre", "debut", "virement", "tout:p1", "p1", "p2"])
        // Les montants les plus proches de 60 € d'abord.
        #expect(all.first?.id == "virement" && all.last?.id == "loyer")
        #expect(all.first { $0.id == "loyer" }?.takenBy == "loyer" && all.first { $0.id == "libre" }?.takenBy == nil)
        #expect(all.first { $0.id == "tout:p1" }?.amount == 70 && all.first { $0.id == "tout:p1" }?.shape == .whole(parts: 2))
        // Pour un revenu : les entrées d'argent, virements reçus compris.
        let salary = charge("paie", 60, kind: .income, label: "Paie")
        #expect(Set(matching.choices(for: salary, due: "2026-11-05", flows: flows, from: "2026-11-01", to: "2026-11-30").map { $0.id }) == ["recu", "revenu"])
        // L'ancienne liste (opérations libres et proches seulement) reste ce qu'elle était.
        #expect(Set(matching.candidates(for: power, due: "2026-11-26", flows: flows).map { $0.id }) == ["libre", "tout:p1", "p1", "p2"])
    }

    @Test func choosingATakenOperationMovesIt() throws {
        var database = Database.empty(today: "2026-11-23")
        database.addFirstAccount(name: "Courant", bank: "", balance: 0)
        let account = try #require(database.accounts.first?.id)
        var rent = charge("loyer", 800, label: "Loyer", day: 5)
        var agency = charge("agence", 790, label: "Frais d'agence", day: 5)
        rent.accountID = account
        agency.accountID = account
        database.saveRecurrence(rent)
        database.saveRecurrence(agency)
        database.flows = [flow("a", "2026-11-05", 800, label: "Loyer", account: account),
                          flow("v", "2026-11-06", 790, label: "VIR SEPA AGENCE DUPONT", account: account, transfer: "t")]
        // Reconnue d'elle-même comme le loyer ; on la donne aux frais d'agence : elle quitte le loyer.
        #expect(Ledger(database: database, today: "2026-11-23").matching.byFlow == ["a": "loyer"])
        database.linkFlow("a", toRecurrence: "agence", month: "2026-11")
        var matching = Ledger(database: database, today: "2026-11-23").matching
        #expect(matching.byFlow == ["a": "agence"] && !matching.isPaid(rent, month: "2026-11") && matching.isPaid(agency, month: "2026-11"))
        // Puis au loyer, à la main : les frais d'agence la perdent, et oublient son libellé.
        #expect(database.learnedLabels["agence"]?.count == 1)
        database.linkFlow("a", toRecurrence: "loyer", month: "2026-11")
        #expect(database.learnedLabels["agence"] == nil && database.learnedLabels["loyer"]?.first?.key == "loyer")
        // Un virement rattaché à la main règle une dépense, ce qu'il ne fait jamais de lui-même.
        database.linkFlow("v", toRecurrence: "agence", month: "2026-11")
        matching = Ledger(database: database, today: "2026-11-23").matching
        #expect(matching.byFlow == ["a": "loyer", "v": "agence"] && matching.isPaid(agency, month: "2026-11"))
        // La plage proposée : depuis le début de la période précédente tant qu'elle n'est pas clôturée.
        let ledger = Ledger(database: database, today: "2026-11-23")
        let range = ledger.linkRange(due: "2026-11-05")
        #expect(range.start == "2026-10-01" && range.end == "2026-11-30")
        #expect(ledger.linkRange(due: "2026-09-05").start == "2026-08-01" && ledger.linkRange(due: "2026-12-05").end == "2026-12-05")
    }

    @Test func theChargeCanBeChosenWhenEnteringAnOperation() throws {
        var database = Database.empty(today: "2026-11-23")
        database.addFirstAccount(name: "Courant", bank: "", balance: 0)
        let account = try #require(database.accounts.first?.id)
        var power = charge("edf", 60, label: "Électricité", cat: "Logement", day: 26)
        var rent = charge("loyer", 800, label: "Loyer", cat: "Logement", day: 30)
        power.accountID = account
        rent.accountID = account
        database.saveRecurrence(power)
        database.saveRecurrence(rent)
        // Saisie d'une dépense en désignant sa charge fixe : rattachée, et son libellé retenu.
        var draft = OperationDraft(kind: .expense, date: "2026-11-28", accountID: account)
        draft.amount = 84
        draft.label = "Totalenergies"
        draft.category = "Énergie"
        draft.recurrenceID = "edf"
        try database.save(draft, now: "n")
        let saved = try #require(database.flows.first)
        #expect(saved.extra["rec"]?.text == "edf" && database.learnedLabels["edf"]?.map { $0.key } == ["totalenergies"])
        #expect(Ledger(database: database, today: "2026-11-30").matching.isPaid(power, month: "2026-11"))
        // Un libellé qui dit la même chose que la charge n'apprend rien : la reconnaissance habituelle suffit.
        var plain = OperationDraft(kind: .expense, date: "2026-11-30", accountID: account)
        plain.amount = 800
        plain.label = "Loyer"
        plain.recurrenceID = "loyer"
        try database.save(plain, now: "n")
        #expect(database.learnedLabels["loyer"] == nil)
        // Rouvrir l'opération sans toucher au choix ne change rien.
        var again = OperationDraft(flow: try #require(database.flow(id: saved.id)), in: database)
        #expect(again.recurrenceID == "edf")
        again.amount = 86
        try database.save(again, now: "n")
        #expect(database.flow(id: saved.id)?.extra["rec"]?.text == "edf" && database.learnedLabels["edf"]?.count == 1)
        // Changer de charge : l'ancienne oublie le libellé, la nouvelle le retient, l'échéance choisie est levée.
        database.linkFlow(saved.id, toRecurrence: "edf", month: "2026-11")
        var moved = OperationDraft(flow: try #require(database.flow(id: saved.id)), in: database)
        moved.recurrenceID = "loyer"
        try database.save(moved, now: "n")
        #expect(database.flow(id: saved.id)?.extra["rec"]?.text == "loyer" && database.flow(id: saved.id)?.extra["recMonth"] == nil)
        #expect(database.learnedLabels["edf"] == nil && database.learnedLabels["loyer"]?.map { $0.key } == ["totalenergies"])
        // « Aucune » détache l'opération et fait oublier son libellé.
        var freed = OperationDraft(flow: try #require(database.flow(id: saved.id)), in: database)
        freed.recurrenceID = nil
        try database.save(freed, now: "n")
        #expect(database.flow(id: saved.id)?.extra["rec"] == nil && database.learnedLabels.isEmpty)
        #expect(Ledger(database: database, today: "2026-11-30").matching.byFlow[saved.id] == nil)
    }
}
