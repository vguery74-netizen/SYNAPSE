//
//  PeriodTests.swift
//  PRISMTests
//
//  Vérifie les périodes (mois civil, jour fixe, salaire), le bilan d'une
//  période et les échéances des charges fixes. Les résultats attendus sont
//  ceux que donne l'appli Balance avec les mêmes données.
//

import Foundation
import Testing
@testable import PRISM

struct PeriodTests {

    private func flow(_ id: String, _ date: String, income: Bool, _ amount: Double, cat: String? = nil,
                      sub: String? = nil, label: String? = nil, transfer: String? = nil,
                      extra: [String: JSONValue] = [:]) -> Flow {
        Flow(id: id, date: date, accountID: "ac", isIncome: income, amount: amount, category: cat,
             subcategory: sub, label: label, transferID: transfer, cleared: false, note: nil, extra: extra)
    }

    private func salaries(_ dates: [String]) -> [Flow] {
        dates.enumerated().map { flow("s\($0.offset)", $0.element, income: true, 2500, cat: "Revenus", sub: "Salaire", label: "Paie") }
    }

    private func engine(_ mode: PeriodConfig.Mode, day: Int = 1, flows: [Flow] = [], today: String = "2026-11-22") -> PeriodEngine {
        PeriodEngine(config: PeriodConfig(mode: mode, anchorDay: day), flows: flows, today: today)
    }

    // MARK: Dates

    @Test func dateArithmeticMatchesTheOriginal() {
        #expect(Dates.addDays("2026-02-28", 1) == "2026-03-01")
        #expect(Dates.addDays("2026-01-01", -1) == "2025-12-31")
        #expect(Dates.addDays("2024-02-28", 1) == "2024-02-29")
        #expect(Dates.daysInMonth(year: 2026, month: 2) == 28)
        #expect(Dates.daysInMonth(year: 2024, month: 2) == 29)
        #expect(Dates.daysInMonth(year: 2026, month: 12) == 31)
        #expect(Dates.daysBetween("2026-03-28", "2026-03-30") == 2)   // changement d'heure
        #expect(Dates.daysBetween("2026-11-22", "2026-11-01") == -21)
        #expect(Dates.addMonths("2026-11", 3) == "2027-02")
        #expect(Dates.addMonths("2026-01", -1) == "2025-12")
        #expect(Dates.monthsBetween("2026-02", "2026-11") == 9)
        // Dépassement reporté comme en JavaScript.
        #expect(Dates.make(year: 2026, month: 2, day: 31) == "2026-03-03")
        #expect(Dates.make(year: 2026, month: 13, day: 1) == "2027-01-01")
    }

    // MARK: Mois civil et jour fixe

    @Test func calendarMonth() {
        let e = engine(.calendar)
        let p = e.period(containing: "2026-11-22")
        #expect(p.start == "2026-11-01")
        #expect(p.end == "2026-11-30")
        #expect(p.days == 30)
        #expect(e.previous(of: p).start == "2026-10-01")
        #expect(e.next(of: p).end == "2026-12-31")
        #expect(e.period(containing: "2024-02-10").end == "2024-02-29")
    }

    @Test func fixedDay() {
        let e = engine(.fixed, day: 5)
        #expect(e.period(containing: "2026-11-22") == Period(start: "2026-11-05", end: "2026-12-04", mode: .fixed))
        #expect(e.period(containing: "2026-11-04") == Period(start: "2026-10-05", end: "2026-11-04", mode: .fixed))
        #expect(e.period(containing: "2026-01-02").start == "2025-12-05")
    }

    @Test func fixedDayAtMonthEnd() {
        // Avec le 31, février commence le 28 : chaque jour appartient à une seule période.
        let e = engine(.fixed, day: 31)
        #expect(e.period(containing: "2026-02-27") == Period(start: "2026-01-31", end: "2026-02-27", mode: .fixed))
        #expect(e.period(containing: "2026-02-28") == Period(start: "2026-02-28", end: "2026-03-30", mode: .fixed))
        let p = e.period(containing: "2026-02-10")
        #expect(e.next(of: p).start == "2026-02-28")
        #expect(e.previous(of: e.next(of: p)) == p)
    }

    // MARK: Salaire

    @Test func salaryPeriodsRunFromOnePayToTheNext() {
        let e = engine(.salary, flows: salaries(["2026-08-27", "2026-09-25", "2026-10-28"]), today: "2026-11-10")
        #expect(e.salaryAnchors == ["2026-08-27", "2026-09-25", "2026-10-28"])
        #expect(e.period(containing: "2026-09-10") == Period(start: "2026-08-27", end: "2026-09-24", mode: .salary))
        #expect(e.period(containing: "2026-09-25").end == "2026-10-27")
        // Dernière période : un mois moins un jour tant que le salaire suivant n'est pas saisi.
        #expect(e.current == Period(start: "2026-10-28", end: "2026-11-27", mode: .salary))
    }

    @Test func lateSalaryExtendsTheCurrentPeriod() {
        let e = engine(.salary, flows: salaries(["2026-09-25", "2026-10-28"]), today: "2026-12-02")
        #expect(e.current == Period(start: "2026-10-28", end: "2026-12-02", mode: .salary))
        // Au-delà : périodes projetées d'un mois.
        #expect(e.next(of: e.current) == Period(start: "2026-12-03", end: "2027-01-02", mode: .salary))
    }

    @Test func beforeTheFirstSalaryPeriodsGoBackMonthByMonth() {
        let e = engine(.salary, flows: salaries(["2026-09-25"]), today: "2026-10-01")
        #expect(e.period(containing: "2026-09-10") == Period(start: "2026-08-25", end: "2026-09-24", mode: .salary))
        #expect(e.period(containing: "2026-07-01") == Period(start: "2026-06-25", end: "2026-07-24", mode: .salary))
    }

    @Test func secondPayOfTheMonthDoesNotOpenAPeriod() {
        var flows = salaries(["2026-09-25", "2026-10-28"])
        flows.append(flow("c1", "2026-10-02", income: true, 1800, cat: "Revenus", label: "Salaire conjoint"))
        flows.append(flow("t1", "2026-10-15", income: true, 300, cat: "Virement", label: "Salaire", transfer: "tr"))
        let e = engine(.salary, flows: flows, today: "2026-11-10")
        #expect(e.salaryAnchors == ["2026-09-25", "2026-10-28"])
    }

    @Test func withoutSalaryFallsBackToTheMonth() {
        let p = engine(.salary).period(containing: "2026-11-22")
        #expect(p.start == "2026-11-01")
        #expect(p.end == "2026-11-30")
    }

    // MARK: Bilan

    @Test func summaryIgnoresTransfersAndDeductsRefunds() {
        let flows = [
            flow("a", "2026-11-02", income: true, 2500, cat: "Revenus", sub: "Salaire"),
            flow("b", "2026-11-05", income: false, 80, cat: "Alimentation"),
            flow("c", "2026-11-06", income: false, 120, cat: "Santé"),
            flow("d", "2026-11-12", income: true, 30, cat: "Revenus", extra: ["refundOf": .string("c")]),
            flow("e", "2026-11-10", income: false, 300, cat: "Virement", transfer: "tr1"),
            flow("f", "2026-11-15", income: false, 12),
            flow("g", "2026-10-30", income: false, 999, cat: "Alimentation")
        ]
        let period = engine(.calendar).period(containing: "2026-11-22")
        let s = PeriodSummary(period: period, flows: flows)
        #expect(abs(s.income - 2500) < 0.001)
        #expect(abs(s.expenses - (80 + 120 - 30 + 12)) < 0.001)
        #expect(abs(s.net - (2500 - 182)) < 0.001)
        #expect(s.byCategory.map { $0.name } == ["Santé", "Alimentation", "Sans catégorie"])
        #expect(abs((s.byCategory.first?.amount ?? 0) - 90) < 0.001)
        #expect(s.uncategorizedCount == 1)
        #expect(s.flows.count == 6)
    }

    // MARK: Charges fixes

    @Test func recurrenceDueDates() throws {
        let quarterly = try #require(Recurrence(record: [
            "id": .string("r1"), "type": .string("out"), "amount": .number(168), "label": .string("Assurance"),
            "freq": .string("quarterly"), "day": .number(31), "start": .string("2026-02"), "active": .bool(true)
        ]))
        #expect(quarterly.step == 3)
        #expect(abs(quarterly.monthlyAmount - 56) < 0.001)
        #expect(quarterly.isDue(in: "2026-05"))
        #expect(!quarterly.isDue(in: "2026-06"))
        #expect(!quarterly.isDue(in: "2026-01"))
        // Le 31 est ramené à la fin du mois.
        #expect(quarterly.dueDate(in: "2026-02") == "2026-02-28")
        #expect(quarterly.nextDueDate(from: "2026-11-22") == "2026-11-30")
        #expect(quarterly.nextDueDate(from: "2026-12-01") == "2027-02-28")

        let ended = try #require(Recurrence(record: [
            "id": .string("r2"), "type": .string("out"), "amount": .number(10), "freq": .string("monthly"),
            "day": .number(5), "start": .string("2026-01"), "end": .string("2026-06"), "active": .string("TRUE")
        ]))
        #expect(ended.isActive(in: "2026-06"))
        #expect(!ended.isActive(in: "2026-07"))
        #expect(ended.nextDueDate(from: "2026-11-22") == nil)
    }

    @Test func readsThePeriodSettingFromMeta() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Meta":{"columns":["key","value"],"rows":[["theme","\\"dark\\""],["periodCfg","{\\"mode\\":\\"fixed\\",\\"anchorDay\\":5}"]]},
          "Recurrences":{"columns":["id","type","amount","label","freq","day","start","active"],
                         "rows":[["r1","out",780,"Loyer","monthly",1,"2026-01",true]]}
        }}
        """
        let database = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "2026-11-22")
        #expect(database.periodConfig == PeriodConfig(mode: .fixed, anchorDay: 5))
        #expect(database.recurrences.count == 1)
        #expect(database.recurrences.first?.label == "Loyer")
        // Sans réglage : mois civil.
        let empty = Database(export: ExportFile(format: "balance-export", version: 1, exportedAt: nil, today: nil, timeZone: nil, sheets: [:]), importedAt: "x")
        #expect(empty.periodConfig == .standard)
    }
}
