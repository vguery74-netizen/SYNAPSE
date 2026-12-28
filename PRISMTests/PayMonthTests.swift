//
//  PayMonthTests.swift
//  PRISMTests
//
//  Salaire calendaire : le mois que finance chaque salaire, les périodes qui en
//  découlent, les clôtures qui gardent leurs bornes, et le passage depuis
//  l'ancien découpage « arrivée du salaire ».
//

import Foundation
import Testing
@testable import PRISM

struct PayMonthTests {

    private func pay(_ id: String, _ date: String, label: String = "Salaire", account: String = "cc", month: String? = nil) -> Flow {
        Flow(id: id, date: date, accountID: account, isIncome: true, amount: 2500, category: "Revenus", subcategory: "Salaire",
             label: label, transferID: nil, cleared: false, note: nil, extra: month.map { ["payMonth": .string($0)] } ?? [:])
    }

    private func engine(_ flows: [Flow], today: String, frozen: [FrozenPeriod] = []) -> PeriodEngine {
        PeriodEngine(config: PeriodConfig(mode: .payMonth, anchorDay: 1), flows: flows, today: today, frozen: frozen)
    }

    private func database(_ rows: [(String, String, String)], mode: String = "salary") throws -> Database {
        let lines = rows.map { "[\"\($0.0)\",\"\($0.1)\",\"cc\",\"in\",2500,\"Revenus\",\"Salaire\",\"\($0.2)\",null,false,null]" }.joined(separator: ",")
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["cc",null,"Courant","Courant",null,null,1000,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["in","Revenus",null],["in","Revenus","Salaire"],["out","Courses",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[\(lines)]},
          "Meta":{"columns":["key","value"],"rows":[["periodCfg","{\\"mode\\":\\"\(mode)\\",\\"anchorDay\\":1}"]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    // MARK: Le mois de chaque salaire

    @Test func theFirstSalaryFinancesTheNextMonthFromThe15th() {
        #expect(PayMonths.firstMonth(for: "2026-11-27") == "2026-12")
        #expect(PayMonths.firstMonth(for: "2026-12-02") == "2026-12")
        #expect(PayMonths.firstMonth(for: "2026-12-28") == "2027-01")
    }

    @Test func eachSalaryFollowsThePreviousOneOfTheSamePay() {
        let choices = PayMonths.assign([pay("a", "2026-10-28"), pay("b", "2026-11-27"), pay("c", "2026-12-24")])
        #expect(choices.map { $0.month } == ["2026-11", "2026-12", "2027-01"])
        #expect(choices.allSatisfy { !$0.isConfirmed })
    }

    @Test func aChosenMonthIsKeptAndTheNextOneFollowsIt() {
        // Le salaire de novembre arrive le 2 décembre : il finance décembre, et le suivant janvier.
        let choices = PayMonths.assign([pay("a", "2026-10-28", month: "2026-11"), pay("b", "2026-12-02", month: "2026-12"), pay("c", "2026-12-29")])
        #expect(choices.map { $0.month } == ["2026-11", "2026-12", "2027-01"])
        #expect(choices.map { $0.isConfirmed } == [true, true, false])
    }

    @Test func twoPaysEachFollowTheirOwnSuite() {
        let mine = [pay("a", "2026-10-28"), pay("b", "2026-11-27")]
        let other = [pay("x", "2026-11-05", label: "Salaire Camille"), pay("y", "2026-12-04", label: "Salaire Camille")]
        let choices = PayMonths.assign(mine + other)
        let byID = Dictionary(uniqueKeysWithValues: choices.map { ($0.flowID, $0.month) })
        #expect(byID["a"] == "2026-11")
        #expect(byID["b"] == "2026-12")
        #expect(byID["x"] == "2026-11")
        #expect(byID["y"] == "2026-12")
    }

    // MARK: Les périodes

    @Test func aPeriodRunsFromTheFirstSalaryOfItsMonthToTheNext() {
        let e = engine([pay("a", "2026-10-28"), pay("b", "2026-11-27")], today: "2026-12-06")
        #expect(e.period(containing: "2026-11-10") == Period(start: "2026-10-28", end: "2026-11-26", mode: .payMonth, month: "2026-11"))
        #expect(e.current == Period(start: "2026-11-27", end: "2026-12-26", mode: .payMonth, month: "2026-12"))
        #expect(e.current.key == "2026-12")
        #expect(BudgetReport.labelMonth(of: e.current) == "2026-12")
        // Avant le premier salaire, et après le dernier : des périodes d'un mois, qui portent leur mois.
        #expect(e.previous(of: e.period(containing: "2026-11-10")) == Period(start: "2026-09-28", end: "2026-10-27", mode: .payMonth, month: "2026-10"))
        #expect(e.next(of: e.current) == Period(start: "2026-12-27", end: "2027-01-26", mode: .payMonth, month: "2027-01"))
    }

    @Test func theFirstSalaryOfAMonthOpensItAndASecondOneJoinsIt() {
        // Deux salaires à neuf jours d'écart, rattachés au même mois : aucune règle des vingt jours, une seule période.
        let flows = [pay("a", "2026-10-28"), pay("x", "2026-11-06", label: "Salaire Camille", month: "2026-11"), pay("b", "2026-11-27")]
        let e = engine(flows, today: "2026-12-06")
        #expect(e.salaryAnchors == ["2026-10-28", "2026-11-27"])
        #expect(e.period(containing: "2026-11-06").month == "2026-11")
    }

    @Test func correctingASalaryDateKeepsTheMonth() {
        // Le salaire de décembre, saisi le 27 novembre puis corrigé au 30 : la période s'appelle toujours décembre.
        let before = engine([pay("a", "2026-10-28", month: "2026-11"), pay("b", "2026-11-27", month: "2026-12")], today: "2026-12-06")
        let after = engine([pay("a", "2026-10-28", month: "2026-11"), pay("b", "2026-11-30", month: "2026-12")], today: "2026-12-06")
        #expect(before.current.key == after.current.key)
        #expect(after.current.start == "2026-11-30")
        #expect(after.period(containing: "2026-11-28").month == "2026-11")
    }

    @Test func aLateSalaryExtendsTheMonthAndAMissingMonthGetsItsOwnPeriod() {
        let late = engine([pay("a", "2026-10-28")], today: "2026-12-03")
        #expect(late.current == Period(start: "2026-10-28", end: "2026-12-03", mode: .payMonth, month: "2026-11"))
        // Aucun salaire rattaché à décembre : sa période commence d'office un mois après celle de novembre.
        let gap = engine([pay("a", "2026-10-28", month: "2026-11"), pay("c", "2026-12-28", month: "2027-01")], today: "2027-01-05")
        #expect(gap.period(containing: "2026-12-10") == Period(start: "2026-11-28", end: "2026-12-27", mode: .payMonth, month: "2026-12"))
        #expect(gap.current.month == "2027-01")
    }

    @Test func withoutAnySalaryThePeriodIsTheCalendarMonth() {
        let e = engine([], today: "2026-12-06")
        #expect(e.current == Period(start: "2026-12-01", end: "2026-12-31", mode: .payMonth, month: "2026-12"))
    }

    @Test func aClosedPeriodKeepsItsDatesAndItsNeighboursStopAtIt() {
        let kept = FrozenPeriod(start: "2026-10-28", end: "2026-11-24", month: nil)
        let e = engine([pay("a", "2026-10-28", month: "2026-11"), pay("b", "2026-11-27", month: "2026-12")], today: "2026-12-06", frozen: [kept])
        #expect(e.period(containing: "2026-11-10") == Period(start: "2026-10-28", end: "2026-11-24", mode: .salary))
        // Les deux jours laissés libres reviennent à la période de novembre, sans mordre sur la clôture.
        #expect(e.period(containing: "2026-11-25") == Period(start: "2026-11-25", end: "2026-11-26", mode: .payMonth, month: "2026-11"))
        #expect(e.current.start == "2026-11-27")
    }

    // MARK: Budget

    @Test func aMonthInheritsTheLastBudgetBeforeIt() {
        let keys = ["2026-08-27", "2026-10-28", "2026-12"]
        #expect(PayMonths.previousBudgetKey(before: "2026-11", among: keys) == "2026-10-28")
        #expect(PayMonths.previousBudgetKey(before: "2026-10", among: keys) == "2026-08-27")
        #expect(PayMonths.previousBudgetKey(before: "2027-02", among: keys) == "2026-12")
        #expect(PayMonths.previousBudgetKey(before: "2026-08", among: keys) == nil)
        // Pour une période désignée par sa date, rien ne change.
        #expect(PayMonths.previousBudgetKey(before: "2026-11-01", among: keys) == "2026-10-28")
    }

    // MARK: Passage depuis l'ancien découpage

    @Test func adoptingKeepsEveryPeriodWhereItWas() throws {
        var data = try database([("a", "2026-08-27", "Salaire"), ("b", "2026-09-25", "Salaire"), ("c", "2026-10-28", "Salaire"), ("d", "2026-11-27", "Salaire")])
        let old = data.periodEngine(today: "2026-12-06")
        let dates = ["2026-08-30", "2026-09-24", "2026-09-25", "2026-10-15", "2026-11-26", "2026-11-27", "2026-12-06"]
        let before = dates.map { old.period(containing: $0) }
        #expect(data.adoptPayMonths(today: "2026-12-06") == 4)
        #expect(data.periodConfig.mode == .payMonth)
        let new = data.periodEngine(today: "2026-12-06")
        let after = dates.map { new.period(containing: $0) }
        #expect(after.map { $0.start } == before.map { $0.start })
        #expect(after.map { $0.end } == before.map { $0.end })
        #expect(data.payMonthChoices.map { $0.month } == ["2026-09", "2026-10", "2026-11", "2026-12"])
        #expect(data.payMonthChoices.allSatisfy { $0.isConfirmed })
        #expect(new.current.month == "2026-12")
    }

    @Test func adoptingLeavesClosedPeriodsUntouchedAndTheyCanBeConverted() throws {
        var data = try database([("a", "2026-09-25", "Salaire"), ("b", "2026-10-28", "Salaire"), ("c", "2026-11-27", "Salaire")])
        let closed = data.periodEngine(today: "2026-12-06").period(containing: "2026-10-01")
        data.setClosed(closed, true)
        data.adoptPayMonths(today: "2026-12-06")
        #expect(data.closures.spans == [ClosedSpan(start: "2026-09-25", end: "2026-10-27")])
        #expect(data.closedMonths.isEmpty)
        var engine = data.periodEngine(today: "2026-12-06")
        #expect(engine.period(containing: "2026-10-01") == Period(start: "2026-09-25", end: "2026-10-27", mode: .salary))
        #expect(throws: (any Error).self) { try data.requireUnlocked(["2026-10-01"], today: "2026-12-06") }
        // Conversion de cette période passée : mêmes dates ici, et désormais son mois.
        let converted = data.convertClosedPeriod(start: "2026-09-25", today: "2026-12-06")
        #expect(converted == Period(start: "2026-09-25", end: "2026-10-27", mode: .payMonth, month: "2026-10"))
        #expect(data.closedMonths == ["2026-09-25": "2026-10"])
        #expect(data.budgetIsLocked("2026-10"))
        #expect(!data.budgetIsLocked("2026-11"))
        engine = data.periodEngine(today: "2026-12-06")
        #expect(engine.period(containing: "2026-10-01").month == "2026-10")
        #expect(throws: (any Error).self) { try data.requireUnlocked(["2026-10-01"], today: "2026-12-06") }
        // Une seconde conversion ne fait rien ; rouvrir retire aussi le mois.
        #expect(data.convertClosedPeriod(start: "2026-09-25", today: "2026-12-06") == nil)
        data.reopen("2026-09-25")
        #expect(data.closedMonths.isEmpty)
        #expect(data.closures.spans.isEmpty)
    }

    @Test func aSalaryMonthCanBeSetAndProposalsConfirmed() throws {
        var data = try database([("a", "2026-10-28", "Salaire"), ("b", "2026-11-27", "Salaire")], mode: "payMonth")
        #expect(data.payMonthChoices.map { $0.isConfirmed } == [false, false])
        try data.setPayMonth("2026-12", for: "a")
        #expect(data.payMonthChoices.map { $0.month } == ["2026-12", "2027-01"])
        #expect(data.confirmPayMonths() == 1)
        #expect(data.payMonthChoices.allSatisfy { $0.isConfirmed })
        #expect(throws: (any Error).self) { try data.setPayMonth("décembre", for: "a") }
        #expect(throws: (any Error).self) { try data.setPayMonth("2026-12", for: "inconnu") }
    }

    @Test func theEditorProposesTheMonthOfANewSalary() throws {
        let data = try database([("a", "2026-10-28", "Salaire"), ("b", "2026-11-27", "Salaire")], mode: "payMonth")
        var draft = OperationDraft(kind: .income, date: "2026-12-24", accountID: "cc")
        draft.amount = 2500
        draft.category = "Revenus"
        draft.subcategory = "Salaire"
        draft.label = "Salaire"
        #expect(data.proposedPayMonth(for: draft) == "2027-01")
        draft.subcategory = nil
        draft.label = "Vente"
        #expect(data.proposedPayMonth(for: draft) == nil)
    }
}
