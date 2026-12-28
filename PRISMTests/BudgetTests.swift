//
//  BudgetTests.swift
//  PRISMTests
//
//  Enveloppes, rattachement des dépenses et prévision de fin de période.
//

import Foundation
import Testing
@testable import PRISM

struct BudgetTests {

    private func flow(_ id: String, _ date: String, income: Bool = false, _ amount: Double, cat: String? = nil,
                      sub: String? = nil, account: String = "cc", transfer: String? = nil,
                      extra: [String: JSONValue] = [:]) -> Flow {
        Flow(id: id, date: date, accountID: account, isIncome: income, amount: amount, category: cat,
             subcategory: sub, label: nil, transferID: transfer, cleared: false, note: nil, extra: extra)
    }

    private func recurrence(_ id: String, type: String, _ amount: Double, day: Int, account: String = "cc",
                            dest: String? = nil, freq: String = "monthly", start: String = "2026-01") throws -> Recurrence {
        var record: [String: JSONValue] = [
            "id": .string(id), "type": .string(type), "amount": .number(amount), "label": .string(id),
            "account": .string(account), "freq": .string(freq), "day": .number(Double(day)),
            "start": .string(start), "active": .bool(true)
        ]
        if let dest { record["dest"] = .string(dest) }
        return try #require(Recurrence(record: record))
    }

    @Test func weeksAreCountedByTheirMonday() {
        #expect(Dates.monday(of: "2026-11-22") == "2026-11-16")   // un dimanche
        #expect(Dates.monday(of: "2026-11-16") == "2026-11-16")
        #expect(Dates.monday(of: "2026-11-01") == "2026-10-26")
        // Novembre 2026 : lundis 2, 9, 16, 23 et 30.
        #expect(Dates.mondays(from: "2026-11-01", to: "2026-11-30") == 5)
        #expect(Dates.mondays(from: "2026-10-01", to: "2026-10-31") == 4)
    }

    @Test func labelMonthIsTheOneWithMostDays() {
        #expect(BudgetReport.labelMonth(of: Period(start: "2026-10-28", end: "2026-11-27", mode: .salary)) == "2026-11")
        #expect(BudgetReport.labelMonth(of: Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar)) == "2026-11")
        // Égalité (15 jours chacun) : le mois de fin.
        #expect(BudgetReport.labelMonth(of: Period(start: "2026-11-16", end: "2026-12-15", mode: .fixed)) == "2026-12")
    }

    @Test func everyExpenseFallsInExactlyOneBucket() {
        let lines = [
            BudgetLine(id: "a", category: "Alimentation", subcategory: nil, isWeekly: false, amount: 400),
            BudgetLine(id: "b", category: "Alimentation", subcategory: "Courses", isWeekly: true, amount: 100),
            BudgetLine(id: "c", category: "Loisirs", subcategory: nil, isWeekly: false, amount: 80)
        ]
        let flows = [
            flow("f1", "2026-11-03", 60, cat: "Alimentation", sub: "Courses"),
            flow("f2", "2026-11-04", 45, cat: "alimentation ", sub: "Restaurant"),
            flow("f3", "2026-11-10", 120, cat: "Santé"),
            flow("f4", "2026-11-11", 15),
            flow("f5", "2026-11-12", income: true, 20, cat: "Revenus", extra: ["refundOf": .string("f3")]),
            flow("f6", "2026-11-13", 500, cat: "Virement", transfer: "t1"),
            // Dimanche 1er novembre : sa semaine commence le lundi 26 octobre, donc en octobre.
            flow("f7", "2026-11-01", 30, cat: "Alimentation", sub: "Courses"),
            // Mardi 1er décembre : semaine du lundi 30 novembre, donc en novembre.
            flow("f8", "2026-12-01", 25, cat: "Alimentation", sub: "Courses"),
            flow("f9", "2026-12-01", 40, cat: "Loisirs"),
            flow("f10", "2026-11-20", income: true, 10, cat: "Remboursement")
        ]
        let engine = PeriodEngine(config: .standard, flows: flows, today: "2026-11-22")
        let period = engine.current
        let report = BudgetReport(period: period, config: BudgetConfig(income: 2500, lines: lines, source: nil, isOwn: true),
                                  flows: flows, engine: engine, recurrences: [])
        #expect(report.weeks == 5)
        let byID = Dictionary(uniqueKeysWithValues: report.rows.map { ($0.line.id, $0) })
        #expect(abs((byID["b"]?.envelope ?? 0) - 500) < 0.001)
        #expect(abs((byID["b"]?.spent ?? 0) - 85) < 0.001)          // 60 + 25, pas les 30 du 1er
        #expect(abs((byID["a"]?.spent ?? 0) - 45) < 0.001)          // le restaurant seulement
        #expect(abs((byID["c"]?.spent ?? 0)) < 0.001)               // le 1er décembre est hors période
        #expect(report.outside == [CategoryTotal(name: "Santé", amount: 100)])
        #expect(abs(report.uncategorized - 15) < 0.001)
        #expect(abs(report.total - (85 + 45 + 100 + 15)) < 0.001)
        #expect(abs(report.total - report.spentInEnvelopes - report.spentOutside - report.uncategorized) < 0.001)
        #expect(abs(report.envelopeTotal - 980) < 0.001)
        #expect(abs(report.unassigned - 1520) < 0.001)
        #expect(!report.incomeIsAutomatic)
        #expect(report.rows.map { $0.line.id } == ["a", "b", "c"])
    }

    @Test func inactiveMonthAndAutomaticIncome() throws {
        var summer = BudgetLine(id: "v", category: "Vacances", subcategory: nil, isWeekly: false, amount: 300)
        summer.months = [false, false, false, false, false, true, true, true, false, false, false, false]
        let salary = try recurrence("Salaire", type: "in", 2400, day: 28)
        let bonus = try recurrence("Prime", type: "in", 1200, day: 15, freq: "yearly")
        let engine = PeriodEngine(config: .standard, flows: [], today: "2026-11-22")
        let report = BudgetReport(period: engine.current, config: BudgetConfig(income: nil, lines: [summer], source: "2026-06-01", isOwn: false),
                                  flows: [flow("f1", "2026-11-05", 50, cat: "Vacances")], engine: engine, recurrences: [salary, bonus])
        #expect(report.rows.first?.isActive == false)
        #expect(report.rows.first?.envelope == 0)
        #expect(abs((report.rows.first?.spent ?? 0) - 50) < 0.001)   // la dépense garde son étiquette
        #expect(report.incomeIsAutomatic)
        #expect(abs(report.income - 2500) < 0.001)                   // 2400 + 1200 / 12
        #expect(report.incomeIsKnown)
    }

    @Test func budgetIsInheritedThenSavedForThePeriod() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Budgets":{"columns":["id","data","savedAt"],"rows":[
            ["2026-09-01","[{\\"id\\":\\"l1\\",\\"cat\\":\\"Loisirs\\",\\"sub\\":\\"\\",\\"cad\\":\\"month\\",\\"amount\\":80,\\"months\\":[1,1,1,1,1,1,1,1,1,1,1,1]}]",null],
            ["2026-10-01","{\\"income\\":2600,\\"lines\\":[{\\"id\\":\\"l1\\",\\"cat\\":\\"Loisirs\\",\\"sub\\":\\"Sport\\",\\"cad\\":\\"week\\",\\"amount\\":20}]}",null]]}
        }}
        """
        var database = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        #expect(database.budgetConfig(for: "2026-08-01").lines.isEmpty)
        let september = database.budgetConfig(for: "2026-09-01")
        #expect(september.isOwn)
        #expect(september.income == nil)
        #expect(september.lines.first?.subcategory == nil)
        #expect(september.lines.first?.months.count == 12)
        let november = database.budgetConfig(for: "2026-11-01")
        #expect(!november.isOwn)
        #expect(november.source == "2026-10-01")
        #expect(november.income == 2600)
        #expect(november.lines.first?.isWeekly == true)
        #expect(november.lines.first?.subcategory == "Sport")

        var lines = november.lines
        lines.append(BudgetLine(id: "l2", category: "Santé", subcategory: nil, isWeekly: false, amount: 60))
        try database.saveBudget(key: "2026-11-01", income: nil, lines: lines, now: "2026-11-22T10:00:00Z")
        let saved = database.budgetConfig(for: "2026-11-01")
        #expect(saved.isOwn)
        #expect(saved.income == nil)
        #expect(saved.lines.map { $0.id } == ["l1", "l2"])
        // La période précédente n'a pas bougé.
        #expect(database.budgetConfig(for: "2026-10-01").lines.count == 1)
        // Et le ledger lit la même chose.
        let ledger = Ledger(database: database, today: "2026-12-05")
        #expect(ledger.budgetConfig("2026-12-01").lines.count == 2)
        #expect(ledger.budgetConfig("2026-12-01").isOwn == false)
    }

    @Test func forecastAddsWhatIsStillExpected() throws {
        let accounts = [
            try #require(Account(record: ["id": .string("cc"), "name": .string("Courant"), "type": .string("Courant"), "start": .number(1000)])),
            try #require(Account(record: ["id": .string("la"), "name": .string("Livret"), "type": .string("Épargne"), "start": .number(5000)])),
            try #require(Account(record: ["id": .string("pea"), "name": .string("PEA"), "class": .string("invest"), "start": .number(3000)]))
        ]
        let flows = [
            flow("f1", "2026-11-02", 780, cat: "Logement"),                       // le loyer est passé
            flow("f2", "2026-11-25", 90, cat: "Santé"),                           // saisie d'avance
            flow("f3", "2026-12-03", 40, cat: "Loisirs"),                         // après la période
            flow("f4", "2026-11-10", income: true, 200, cat: "Revenus", account: "pea")
        ]
        let recurrences = [
            try recurrence("Loyer", type: "out", 800, day: 2),                    // 780 ≈ 800 : déjà passé
            try recurrence("Électricité", type: "out", 60, day: 26),              // attendue
            try recurrence("Salaire", type: "in", 2400, day: 28),                 // attendu
            try recurrence("Épargne", type: "tr", 300, day: 27, dest: "la"),      // neutre entre comptes suivis
            try recurrence("Versement PEA", type: "tr", 100, day: 29, dest: "pea"), // sort de la trésorerie
            try recurrence("Assurance", type: "out", 400, day: 24, freq: "yearly", start: "2026-03"), // pas ce mois-ci
            try recurrence("Mutuelle", type: "out", 50, day: 5)                   // date passée : ignorée
        ]
        let forecast = Forecast(end: "2026-11-30", today: "2026-11-22", accounts: accounts, flows: flows, recurrences: recurrences)
        #expect(abs(forecast.balance - (1000 + 5000 - 780)) < 0.001)
        #expect(abs(forecast.incoming - (2400 + 300)) < 0.001)
        #expect(abs(forecast.outgoing - (90 + 60 + 300 + 100)) < 0.001)
        #expect(abs(forecast.projected - (5220 + 2700 - 550)) < 0.001)
        #expect(forecast.items.count == 6)
        #expect(forecast.items.first?.date == "2026-11-25")
    }

    @Test func sheetRowsAreUpdatedInPlace() {
        var database = Database(export: ExportFile(format: "balance-export", version: 1, exportedAt: nil, today: nil, timeZone: nil, sheets: [:]), importedAt: "x")
        database.setMeta("periodCfg", .object(["mode": .string("fixed"), "anchorDay": .number(5)]))
        #expect(database.periodConfig == PeriodConfig(mode: .fixed, anchorDay: 5))
        database.setMeta("periodCfg", .object(["mode": .string("salary")]))
        #expect(database.periodConfig.mode == .salary)
        #expect(database.otherSheets["Meta"]?.rows.count == 1)
        database.upsertRow(sheet: "Rules", columns: ["id", "match", "cat", "sub"], id: "r1", values: ["match": .string("lidl"), "cat": .string("Alimentation")])
        database.upsertRow(sheet: "Rules", columns: ["id", "match", "cat", "sub"], id: "r1", values: ["sub": .string("Courses")])
        #expect(database.otherSheets["Rules"]?.records.first?["match"]?.text == "lidl")
        #expect(database.otherSheets["Rules"]?.records.first?["sub"]?.text == "Courses")
        database.deleteRow(sheet: "Rules", id: "r1")
        #expect(database.otherSheets["Rules"]?.rows.isEmpty == true)
    }
}
