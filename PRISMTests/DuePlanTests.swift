//
//  DuePlanTests.swift
//  PRISMTests
//
//  La période de chaque échéance d'une charge fixe, et celle où compte chaque
//  opération : le paiement d'une charge suit son échéance, une dépense peut être
//  déplacée à la main, une période clôturée garde ses chiffres.
//

import Foundation
import Testing
@testable import PRISM

struct DuePlanTests {

    /// Loyer le 30, assurance le 5, salaires fin octobre et (en retard) le 1er décembre.
    private func database(mode: String = "payMonth", flows extra: String = "", salaries: String? = nil) throws -> Database {
        let pay = salaries ?? """
            ["s1","2026-09-28","cc","in",2500,"Revenus","Salaire","Salaire",null,false,null],
            ["s2","2026-10-28","cc","in",2500,"Revenus","Salaire","Salaire",null,false,null],
            ["s3","2026-12-01","cc","in",2500,"Revenus","Salaire","Salaire",null,false,null]
        """
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["cc",null,"Courant","Courant",null,null,1000,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["in","Revenus",null],["in","Revenus","Salaire"],["out","Logement",null],["out","Courses",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            \(pay),
            ["l1","2026-10-30","cc","out",900,"Logement",null,"Loyer",null,false,null],
            ["l2","2026-11-30","cc","out",900,"Logement",null,"Loyer",null,false,null],
            ["a1","2026-11-05","cc","out",40,"Logement",null,"Assurance",null,false,null],
            ["c1","2026-11-26","cc","out",80,"Courses",null,"Marché",null,false,null]\(extra)]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["loyer","out",900,"Loyer","Logement",null,"cc",null,"monthly",30,"2026-01",null,true,null],
            ["assu","out",40,"Assurance","Logement",null,"cc",null,"monthly",5,"2026-01",null,true,null]]},
          "Meta":{"columns":["key","value"],"rows":[["periodCfg","{\\"mode\\":\\"\(mode)\\",\\"anchorDay\\":1}"]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    private let today = "2026-12-06"

    private func recurrence(_ data: Database, _ id: String) -> Recurrence { data.recurrences.first { $0.id == id }! }

    // MARK: La période d'une échéance

    @Test func aChargeAfterPayDayFollowsTheFinancedMonth() throws {
        let data = try database()
        let plan = data.duePlan(today: today)
        // Paies les 28 : le jour habituel est le 28, et la paie finance le mois suivant.
        #expect(plan.usual?.day == 28)
        #expect(plan.usual?.lag == 1)
        #expect(plan.shift(recurrence(data, "loyer")) == 1)
        #expect(plan.shift(recurrence(data, "assu")) == 0)
        #expect(plan.isDoubtful(recurrence(data, "loyer")))      // le 30, à deux jours de la paie
        #expect(!plan.isDoubtful(recurrence(data, "assu")))
    }

    @Test func theDueOfTheLastDayBelongsToTheNextMonthEvenWhenTheSalaryIsLate() throws {
        let data = try database()
        let plan = data.duePlan(today: today)
        let november = plan.engine.period(forMonth: "2026-11")
        let december = plan.engine.period(forMonth: "2026-12")
        // Le salaire de décembre n'est arrivé que le 1er : la période de novembre court jusqu'au 30.
        #expect(november == Period(start: "2026-10-28", end: "2026-11-30", mode: .payMonth, month: "2026-11"))
        #expect(december.start == "2026-12-01")
        // Le loyer du 30 novembre compte pourtant dans décembre, à la suite de celui du 30 octobre (novembre).
        #expect(plan.period(of: recurrence(data, "loyer"), slot: "2026-11").month == "2026-12")
        #expect(plan.period(of: recurrence(data, "loyer"), slot: "2026-10").month == "2026-11")
        #expect(plan.slots(of: recurrence(data, "loyer"), in: december) == ["2026-11"])
        #expect(plan.slots(of: recurrence(data, "loyer"), in: november) == ["2026-10"])
        #expect(plan.slots(of: recurrence(data, "assu"), in: november) == ["2026-11"])
    }

    @Test func thePaymentCountsInThePeriodOfItsDue() throws {
        let ledger = Ledger(database: try database(), today: today)
        let november = ledger.periods.period(forMonth: "2026-11")
        let december = ledger.periods.period(forMonth: "2026-12")
        let rent = ledger.flows.first { $0.id == "l2" }!
        #expect(november.contains(rent.date))
        #expect(ledger.countedPeriod(of: rent).month == "2026-12")
        // Budget : un loyer attendu et un loyer payé dans chaque période, jamais deux ni zéro.
        for period in [november, december] {
            let row = ledger.budgetReport(of: period).fixed.first { $0.recurrence.id == "loyer" }
            #expect(row?.due.count == 1)
            #expect(row?.paid.count == 1)
        }
        #expect(ledger.budgetReport(of: december).fixed.first { $0.recurrence.id == "loyer" }?.paid.first?.id == "l2")
        // Synthèse : les 900 € du 30 novembre sont dans décembre ; la date de l'opération n'a pas changé.
        #expect(ledger.summary(of: december).flows.contains { $0.id == "l2" && $0.date == "2026-11-30" })
        #expect(!ledger.summary(of: november).flows.contains { $0.id == "l2" })
        #expect(ledger.summary(of: november).expenses == 900 + 40 + 80)
    }

    @Test func aChosenShiftOverridesTheDefault() throws {
        var data = try database()
        data.setRecurrenceShift(0, for: "loyer")
        var plan = data.duePlan(today: today)
        #expect(!plan.isDoubtful(recurrence(data, "loyer")))
        #expect(plan.period(of: recurrence(data, "loyer"), slot: "2026-11").month == "2026-11")
        data.setRecurrenceShift(nil, for: "loyer")
        plan = data.duePlan(today: today)
        #expect(plan.shift(recurrence(data, "loyer")) == 1)
    }

    @Test func aMissingDueIsCountedAtClosing() throws {
        // Aucun loyer payé pour l'échéance du 30 novembre : décembre a une échéance en attente une fois sa date passée.
        var data = try database()
        data.flows.removeAll { $0.id == "l2" }
        let ledger = Ledger(database: data, today: today)
        let december = ledger.periods.period(forMonth: "2026-12")
        let check = ClosingCheck(period: december, flows: ledger.periodFlows, recurrences: ledger.recurrences, matching: ledger.matching,
                                 today: today, plan: ledger.plan)
        // Le loyer du 30 novembre (passé) ; l'assurance du 5 décembre aussi est passée et n'a pas été payée.
        #expect(check.items.first { $0.id == "fixed" }?.count == 2)
        let november = ledger.periods.period(forMonth: "2026-11")
        let before = ClosingCheck(period: november, flows: ledger.periodFlows, recurrences: ledger.recurrences, matching: ledger.matching,
                                  today: today, plan: ledger.plan)
        #expect(before.items.first { $0.id == "fixed" }?.count == 0)
    }

    // MARK: Déplacement à la main

    @Test func anExpenseCanBeMovedToTheNeighbouringPeriod() throws {
        var data = try database()
        var draft = OperationDraft(flow: data.flow(id: "c1")!, in: data)
        #expect(draft.periodShift == nil)
        draft.periodShift = 1
        try data.save(draft, now: "x")
        let ledger = Ledger(database: data, today: today)
        let moved = ledger.flows.first { $0.label == "Marché" }!
        #expect(moved.date == "2026-11-26")
        #expect(ledger.countedPeriod(of: moved).month == "2026-12")
        #expect(ledger.summary(of: ledger.periods.period(forMonth: "2026-11")).expenses == 900 + 40)
        #expect(ledger.summary(of: ledger.periods.period(forMonth: "2026-12")).flows.contains { $0.label == "Marché" })
        // Retour à la période de sa date.
        draft = OperationDraft(flow: data.flow(id: moved.id)!, in: data)
        #expect(draft.periodShift == 1)
        draft.periodShift = nil
        try data.save(draft, now: "x")
        #expect(data.flow(id: moved.id)?.extra["periodShift"] == nil)
    }

    // MARK: Clôture

    @Test func closingKeepsTheFiguresWhateverHappensNext() throws {
        var data = try database()
        var ledger = Ledger(database: data, today: today)
        let november = ledger.periods.period(forMonth: "2026-11")
        let expenses = ledger.summary(of: november).expenses
        data.setClosed(november, true, today: today)
        // Le loyer du 30 novembre, daté dans la période mais compté dans la suivante, garde ce rangement par écrit.
        #expect(data.flow(id: "l2")?.extra["periodShift"]?.number == 1)
        #expect(data.flow(id: "l1")?.extra["periodShift"] == nil)
        ledger = Ledger(database: data, today: today)
        #expect(ledger.summary(of: ledger.periods.period(forMonth: "2026-11")).expenses == expenses)
        // La charge fixe est supprimée : les chiffres de la période clôturée ne bougent pas.
        data.deleteRow(sheet: "Recurrences", id: "loyer")
        ledger = Ledger(database: data, today: today)
        #expect(ledger.summary(of: ledger.periods.period(forMonth: "2026-11")).expenses == expenses)
        // Une opération comptée dans une période clôturée ne se déplace plus vers elle, ni ne se modifie.
        var draft = OperationDraft(kind: .expense, date: "2026-12-02", accountID: "cc")
        draft.amount = 10
        draft.category = "Courses"
        draft.periodShift = -1
        #expect(throws: (any Error).self) { try data.save(draft, now: "x") }
    }

    @Test func aPeriodClosedBeforeKeepsItsDates() throws {
        // Période clôturée sans rangement écrit (clôture d'avant ce lot) : le loyer y reste compté à sa date.
        var data = try database()
        let november = data.periodEngine(today: today).period(forMonth: "2026-11")
        data.setMeta("closedEnds", .object([november.start: .string(november.end)]))
        data.setMeta("closed", .array([.string(november.start)]))
        let ledger = Ledger(database: data, today: today)
        #expect(ledger.closures.covers(november))
        let rent = ledger.flows.first { $0.id == "l2" }!
        #expect(ledger.countedPeriod(of: rent).start == november.start)
    }

    // MARK: Autres découpages

    @Test func inCalendarMonthsAPaymentADayLateStillCountsWithItsDue() throws {
        let late = """
        ,["l3","2027-01-02","cc","out",900,"Logement",null,"Loyer",null,false,null]
        """
        let ledger = Ledger(database: try database(mode: "calendar", flows: late), today: "2027-01-10")
        let december = ledger.periods.period(containing: "2026-12-15")
        let january = ledger.periods.period(containing: "2027-01-15")
        // Le loyer du 30 décembre, réglé le 2 janvier, compte dans décembre.
        #expect(ledger.plan.shift(ledger.recurrences[0]) == 0)
        #expect(ledger.budgetReport(of: december).fixed.first { $0.recurrence.id == "loyer" }?.paid.map { $0.id } == ["l3"])
        #expect(ledger.budgetReport(of: january).fixed.first { $0.recurrence.id == "loyer" }?.paid.isEmpty == true)
        #expect(ledger.summary(of: january).expenses == 0)
    }
}
