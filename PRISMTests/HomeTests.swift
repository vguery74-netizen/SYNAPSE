//
//  HomeTests.swift
//  PRISMTests
//
//  Courbe du solde, balance de la période, semaine en cours, dispositions enregistrées.
//

import Foundation
import Testing
@testable import PRISM

struct HomeTests {

    private func flow(_ id: String, _ date: String, income: Bool = false, _ amount: Double, cat: String? = "Divers",
                      sub: String? = nil, account: String = "cc", transfer: String? = nil, extra: [String: JSONValue] = [:]) -> Flow {
        Flow(id: id, date: date, accountID: account, isIncome: income, amount: amount, category: cat, subcategory: sub,
             label: nil, transferID: transfer, cleared: false, note: nil, extra: extra)
    }

    private func account(_ id: String, _ type: String, _ start: Double) throws -> Account {
        try #require(Account(record: ["id": .string(id), "name": .string(id), "type": .string(type), "start": .number(start)]))
    }

    @Test func balanceCurveIsActualThenProjected() throws {
        let accounts = [try account("cc", "Courant", 1000)]
        let flows = [
            flow("a", "2026-10-20", 200),                                     // avant la période
            flow("b", "2026-11-02", 300),
            flow("c", "2026-11-10", income: true, 500),
            flow("d", "2026-11-25", 50),                                      // saisie d'avance
            flow("e", "2026-11-12", 999, account: "autre")                    // autre compte
        ]
        let rent = Recurrence(id: "r", kind: .expense, amount: 100, label: "Box", category: nil, subcategory: nil, accountID: "cc",
                              destinationID: nil, frequency: "monthly", day: 27, start: "2026-01", end: nil, isActive: true)
        let period = Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar)
        let curve = BalanceCurve(period: period, today: "2026-11-22", accounts: accounts, flows: flows, recurrences: [rent])
        #expect(curve.actual.count == 22)
        #expect(curve.actual.first?.value == 800)
        #expect(curve.actual[1].value == 500)
        #expect(curve.actual.last?.value == 1000)
        #expect(curve.todayValue == 1000)
        #expect(curve.projected.first?.date == "2026-11-22")
        #expect(curve.projected.count == 9)
        #expect(curve.projected.last?.value == 850)                           // − 50 saisis, − 100 attendus
        #expect(curve.endValue == 850)
        #expect(curve.expected.map { $0.date } == ["2026-11-27"])
        #expect(curve.expected.first?.value == 850)
        #expect(curve.expectedCount == 1)
        // Période terminée : tout est constaté.
        let october = BalanceCurve(period: Period(start: "2026-10-01", end: "2026-10-31", mode: .calendar), today: "2026-11-22",
                                   accounts: accounts, flows: flows, recurrences: [rent])
        #expect(october.projected.isEmpty)
        #expect(october.actual.count == 31)
        #expect(october.endValue == 800)
        // Période à venir : tout est prévu, en partant du solde attendu à son ouverture.
        let december = BalanceCurve(period: Period(start: "2026-12-01", end: "2026-12-31", mode: .calendar), today: "2026-11-22",
                                    accounts: accounts, flows: flows, recurrences: [rent])
        #expect(december.actual.isEmpty)
        #expect(december.projected.count == 31)
        #expect(december.projected.first?.value == 850)
        #expect(december.endValue == 750)
    }

    @Test func periodScoreCountsWhatIsStillEngaged() {
        let flows = [
            flow("a", "2026-11-03", income: true, 3000, cat: "Revenus"),
            flow("b", "2026-11-05", 1200, cat: "Logement"),
            flow("c", "2026-11-06", 400, cat: "Virement", transfer: "t"),
            flow("d", "2026-10-10", 3500, cat: "Travaux"),
            flow("e", "2026-10-03", income: true, 3000, cat: "Revenus")
        ]
        let power = Recurrence(id: "r", kind: .expense, amount: 80, label: "Électricité", category: nil, subcategory: nil, accountID: "cc",
                               destinationID: nil, frequency: "monthly", day: 26, start: "2026-01", end: nil, isActive: true)
        let saving = Recurrence(id: "s", kind: .transfer, amount: 300, label: "Épargne", category: nil, subcategory: nil, accountID: "cc",
                                destinationID: "la", frequency: "monthly", day: 27, start: "2026-01", end: nil, isActive: true)
        let period = Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar)
        let accounts = [Account(record: ["id": .string("cc"), "name": .string("cc"), "type": .string("Courant")])].compactMap { $0 }
        let forecast = Forecast(end: period.end, today: "2026-11-22", accounts: accounts, flows: flows, recurrences: [power, saving])
        let score = PeriodScore(summary: PeriodSummary(period: period, flows: flows), forecast: forecast, recent: [])
        #expect(score.income == 3000)
        #expect(score.spent == 1200)
        #expect(score.engaged == 80)                                          // le virement d'épargne n'est pas une sortie
        #expect(score.net == 1720)
        #expect(PeriodScore(summary: PeriodSummary(period: period, flows: flows), forecast: nil, recent: []).engaged == 0)
    }

    private func database(_ json: String) throws -> Database {
        Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    /// Mois civil, salaire le 28 : ce qui « reste » se lit le 27, sans le salaire attendu.
    @Test func whatIsLeftIsReadOnTheEveOfTheSalary() throws {
        let data = try database("""
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,500,null,null],["la",null,"Livret","Épargne",null,null,9000,null,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer"],"rows":[
            ["s9","2026-09-28","cc","in",2400,"Revenus","Salaire","Paie ACME",null],
            ["d9","2026-10-05","cc","out",2600,"Logement",null,"Travaux",null],
            ["s10","2026-10-28","cc","in",2400,"Revenus","Salaire","Paie ACME",null],
            ["d10","2026-11-05","cc","out",1500,"Logement",null,"Loyer et courses",null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["r1","in",2400,"Paie ACME","Revenus","Salaire","cc",null,"monthly",28,"2026-01",null,true,null],
            ["r2","out",100,"Électricité","Énergie",null,"cc",null,"monthly",26,"2026-01",null,true,null],
            ["r3","out",50,"Box","Abonnements",null,"cc",null,"monthly",29,"2026-01",null,true,null]]}
        }}
        """)
        let ledger = Ledger(database: data, today: "2026-11-22")
        let period = ledger.periods.current
        #expect(period.start == "2026-11-01")
        let curve = ledger.balanceCurve(of: period)
        // Aujourd'hui : 500 + 2400 − 2600 + 2400 − 1500 = 1 200 €.
        #expect(curve.todayValue == 1200)
        #expect(curve.cut == SalaryCut(date: "2026-11-28", amount: 2400, hasArrived: false))
        #expect(curve.headValue == 1100)                                      // 1 200 − 100 d'électricité, sans le salaire
        #expect(curve.endValue == 3450)                                       // la courbe, elle, va jusqu'au 30
        #expect(curve.pending == -100)                                        // la box du 29 est après le salaire
        #expect(curve.expectedCount == 1)
        #expect(!curve.isSalaryLate)

        // Octobre : le salaire du 28 est arrivé ; il restait 300 € la veille.
        let october = ledger.balanceCurve(of: ledger.periods.previous(of: period))
        #expect(october.cut == SalaryCut(date: "2026-10-28", amount: 2400, hasArrived: true))
        #expect(october.headValue == 300)

        // Bilan par période, d'un salaire à la veille du suivant :
        // 28 sept. – 27 oct. : 2 400 − 2 600 = −200 ; 28 oct. – 27 nov. : 2 400 − 1 500 = +900.
        let nets = ledger.windowNets(endingWith: period, count: 3)
        #expect(nets.count == 3)
        #expect(nets[1].net == -200)
        #expect(nets[2].net == 900)
        #expect(nets[2].key == "2026-11-01")
        #expect(nets[2].month == "2026-11")
        #expect(ledger.periodScore(of: period).recent.count == 6)
    }

    /// Période calée sur la paie : le salaire attendu en fin de période provisoire n'est pas compté non plus.
    @Test func salaryModeAlsoStopsBeforeTheNextPay() throws {
        let data = try database("""
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["cc",null,"Courant","Courant",null,null,0,null,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer"],"rows":[
            ["s9","2026-09-28","cc","in",2400,"Revenus","Salaire","Paie",null],
            ["d9","2026-10-10","cc","out",2000,"Divers",null,null,null],
            ["s10","2026-10-28","cc","in",2400,"Revenus","Salaire","Paie",null],
            ["d10","2026-11-10","cc","out",1000,"Divers",null,null,null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["r1","in",2400,"Paie","Revenus","Salaire","cc",null,"monthly",26,"2026-01",null,true,null]]},
          "Meta":{"columns":["key","value"],"rows":[["periodCfg","{\\"mode\\":\\"salary\\"}"]]}
        }}
        """)
        let ledger = Ledger(database: data, today: "2026-11-22")
        let period = ledger.periods.current
        #expect(period == Period(start: "2026-10-28", end: "2026-11-27", mode: .salary))
        let curve = ledger.balanceCurve(of: period)
        #expect(curve.cut?.date == "2026-11-26")                              // salaire attendu, avant la fin provisoire
        #expect(curve.headValue == 1800)                                      // 400 + 2 400 − 1 000, sans le salaire attendu
        #expect(curve.endValue == 4200)
        let nets = ledger.windowNets(endingWith: period, count: 2)
        #expect(nets.map { $0.net } == [400, 1400])
        // Salaire en retard : la période se prolonge, et l'on affiche ce qu'il reste aujourd'hui.
        let late = Ledger(database: data, today: "2026-12-03")
        let lateCurve = late.balanceCurve(of: late.periods.current)
        #expect(late.periods.current.end == "2026-12-03")
        #expect(lateCurve.headValue == lateCurve.todayValue)
    }

    @Test func weekEnvelopesCountMondayToSunday() {
        let config = BudgetConfig(income: nil, lines: [
            BudgetLine(id: "w", category: "Alimentation", subcategory: "Courses", isWeekly: true, amount: 100),
            BudgetLine(id: "m", category: "Alimentation", subcategory: nil, isWeekly: false, amount: 400)
        ], source: nil, isOwn: true)
        let flows = [
            flow("a", "2026-11-16", 40, cat: "Alimentation", sub: "Courses"),          // lundi
            flow("b", "2026-11-22", 25, cat: "Alimentation", sub: "Courses"),          // dimanche
            flow("c", "2026-11-15", 60, cat: "Alimentation", sub: "Courses"),          // semaine d'avant
            flow("d", "2026-11-18", 30, cat: "Alimentation", sub: "Restaurant"),       // enveloppe par période
            flow("e", "2026-11-20", income: true, 10, cat: "Revenus", extra: ["refundOf": .string("a")])
        ]
        let week = WeekEnvelope.current(config: config, flows: flows, today: "2026-11-22")
        #expect(week.count == 1)
        #expect(week.first?.spent == 55)                                      // 40 + 25 − 10 remboursés
        #expect(week.first?.remaining == 45)
        #expect(WeekEnvelope.current(config: BudgetConfig(income: nil, lines: [], source: nil, isOwn: true), flows: flows, today: "2026-11-22").isEmpty)
    }

    @Test func envelopeTotalsAndFlowsByLine() {
        let line = BudgetLine(id: "w", category: "Courses", subcategory: nil, isWeekly: true, amount: 100)
        let config = BudgetConfig(income: nil, lines: [line], source: nil, isOwn: true)
        let november = Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar)
        #expect(BudgetReport.envelopeTotal(period: november, config: config) == 500)        // cinq lundis
        #expect(BudgetReport.envelopeTotal(period: Period(start: "2026-10-01", end: "2026-10-31", mode: .calendar), config: config) == 400)
        let flows = [flow("a", "2026-11-03", 30, cat: "Courses"), flow("b", "2026-11-04", 20, cat: "Autre")]
        let engine = PeriodEngine(config: .standard, flows: flows, today: "2026-11-22")
        let report = BudgetReport(period: november, config: config, flows: flows, engine: engine, recurrences: [])
        #expect(report.flowsByLine["w"]?.map { $0.id } == ["a"])
        let database = Database(export: ExportFile(format: "balance-export", version: 1, exportedAt: nil, today: nil, timeZone: nil, sheets: [:]), importedAt: "x")
        let year = Ledger(database: database, today: "2026-11-22").yearEnvelopes(containing: "2026-11-22")
        #expect(year.count == 12)
        #expect(year.first?.period.start == "2026-01-01")
        #expect(year.last?.period.end == "2026-12-31")
    }

    @Test func homeLayoutIsEditedAndSurvivesUnknownModules() {
        var layout = HomeLayout.standard
        #expect(layout.modules.first?.module == .balanceCurve)
        #expect(layout.modules.first?.size == .large)
        #expect(layout.available.contains(.reserve))
        layout.add(.reserve)
        layout.add(.reserve)                                                  // pas de doublon
        #expect(layout.modules.last?.module == .reserve)
        layout.resize(.reserve, to: .small)
        layout.shift(.reserve, by: -1)
        #expect(layout.modules[layout.modules.count - 2].module == .reserve)
        layout.shift(.balanceCurve, by: -1)                                   // déjà en tête : sans effet
        #expect(layout.modules.first?.module == .balanceCurve)
        layout.move(.reserve, before: .balanceCurve)
        #expect(layout.modules.first?.module == .reserve)
        layout.remove(.budget)
        #expect(!layout.modules.contains { $0.module == .budget })
        #expect(HomeLayout.decode(layout.encoded) == layout)
        // Un module inconnu ou une taille inconnue ne font pas perdre le reste.
        let stored = "{\"modules\":[{\"module\":\"futur\",\"size\":\"large\"},{\"module\":\"budget\",\"size\":\"géant\"},{\"module\":\"budget\",\"size\":\"small\"}]}"
        let decoded = HomeLayout.decode(stored)
        #expect(decoded.modules == [HomeLayout.Placed(module: .budget, size: .medium)])
        #expect(HomeLayout.decode("illisible") == .standard)
        #expect(HomeLayout.Size.small.span + HomeLayout.Size.medium.span <= 12)
    }

    @Test func sidebarFavoritesAndHiddenSections() {
        var sidebar = SidebarLayout.standard
        #expect(sidebar.isFavorite("budget"))
        sidebar.toggleFavorite("portfolio")
        #expect(sidebar.favorites.last == "portfolio")
        sidebar.toggleHidden("portfolio")                                     // masquer retire des favoris
        #expect(sidebar.isHidden("portfolio"))
        #expect(!sidebar.isFavorite("portfolio"))
        sidebar.toggleHidden("portfolio")
        #expect(!sidebar.isHidden("portfolio"))
        #expect(SidebarLayout.decode(sidebar.encoded) == sidebar)
        #expect(SidebarLayout.decode("") == .standard)
        // Chaque rubrique réglable appartient à un groupe, une seule fois.
        #expect(Set(AppSection.adjustable).count == AppSection.adjustable.count)
        #expect(AppSection.adjustable.count == AppSection.allCases.count - 2)
    }
}
