//
//  UnifiedCalendarTests.swift
//  PRISMTests
//
//  Calendrier unique : « ce mois-ci », les échéances, le calendrier, l'analyse et
//  le bilan annuel suivent le découpage choisi. En mois civil, rien ne change.
//

import Foundation
import Testing
@testable import PRISM

struct UnifiedCalendarTests {

    private func database(mode: String, day: Int = 1) throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["cc",null,"Courant","Courant",null,null,1000,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["in","Revenus",null],["in","Revenus","Salaire"],["out","Logement",null],["out","Courses",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["s0","2026-08-28","cc","in",2500,"Revenus","Salaire","Salaire",null,false,null],
            ["s1","2026-09-28","cc","in",2500,"Revenus","Salaire","Salaire",null,false,null],
            ["s2","2026-10-28","cc","in",2500,"Revenus","Salaire","Salaire",null,false,null],
            ["s3","2026-11-27","cc","in",2600,"Revenus","Salaire","Salaire",null,false,null],
            ["l0","2026-09-30","cc","out",900,"Logement",null,"Loyer",null,false,null],
            ["l1","2026-10-30","cc","out",900,"Logement",null,"Loyer",null,false,null],
            ["c0","2026-10-05","cc","out",120,"Courses",null,"Marché",null,false,null],
            ["c1","2026-11-10","cc","out",80,"Courses",null,"Marché",null,false,null],
            ["c2","2026-11-28","cc","out",60,"Courses",null,"Marché",null,false,null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["loyer","out",900,"Loyer","Logement",null,"cc",null,"monthly",30,"2026-01",null,true,null],
            ["assu","out",40,"Assurance","Logement",null,"cc",null,"monthly",5,"2026-01",null,true,null]]},
          "Meta":{"columns":["key","value"],"rows":[["periodCfg","{\\"mode\\":\\"\(mode)\\",\\"anchorDay\\":\(day)}"]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    private let today = "2026-11-29"

    @Test func thisMonthIsTheMonthOfTheCurrentPeriod() throws {
        // Le 29 novembre, la paie du 27 a ouvert décembre : « ce mois-ci », c'est décembre.
        #expect(Ledger(database: try database(mode: "payMonth"), today: today).currentMonth == "2026-12")
        #expect(Ledger(database: try database(mode: "calendar"), today: today).currentMonth == "2026-11")
        // Jour fixe le 25 : la période du 25 novembre au 24 décembre passe plus de jours en décembre.
        let fixed = Ledger(database: try database(mode: "fixed", day: 25), today: today)
        #expect(fixed.currentMonth == "2026-12")
        #expect(fixed.periods.period(forMonth: "2026-12").start == "2026-11-25")
        #expect(fixed.periods.period(forMonth: "2026-11").start == "2026-10-25")
    }

    @Test func theScheduleOfAPeriodHoldsOneDuePerCharge() throws {
        let ledger = Ledger(database: try database(mode: "payMonth"), today: today)
        let period = ledger.periods.current
        #expect(period == Period(start: "2026-11-27", end: "2026-12-26", mode: .payMonth, month: "2026-12"))
        let schedule = ledger.schedule(of: period)
        #expect(schedule.month == "2026-12")
        // Le loyer du 30 novembre et l'assurance du 5 décembre : une échéance chacun, toutes deux à venir.
        #expect(schedule.entries.map { $0.recurrence.id + " " + $0.date } == ["loyer 2026-11-30", "assu 2026-12-05"])
        #expect(schedule.entries(.upcoming).count == 2)
        #expect(schedule.days.first == "2026-11-27")
        #expect(schedule.days.last == "2026-12-26")
        #expect(schedule.statuses(onDate: "2026-11-30") == [.upcoming])
        // La période d'avant : le loyer du 30 octobre, payé ; l'assurance du 5 novembre, restée en attente.
        let before = ledger.schedule(of: ledger.periods.previous(of: period))
        #expect(before.entries(.paid).map { $0.recurrence.id } == ["loyer"])
        #expect(before.entries(.waiting).map { $0.recurrence.id } == ["assu"])
    }

    @Test func inCalendarMonthsTheScheduleIsTheOneOfTheMonth() throws {
        let ledger = Ledger(database: try database(mode: "calendar"), today: today)
        let byPeriod = ledger.schedule(of: ledger.periods.current)
        let byMonth = FixedSchedule(month: "2026-11", recurrences: ledger.recurrences, matching: ledger.matching, today: today)
        #expect(byPeriod.entries.map { $0.recurrence.id + $0.date } == byMonth.entries.map { $0.recurrence.id + $0.date })
        #expect(byPeriod.entries.map { $0.status } == byMonth.entries.map { $0.status })
        #expect(byPeriod.days == byMonth.days)
        #expect(byMonth.days.count == 30)
    }

    @Test func theCalendarShowsTheDaysOfThePeriod() throws {
        let ledger = Ledger(database: try database(mode: "payMonth"), today: today)
        let calendar = ledger.calendar(of: ledger.periods.current)
        #expect(calendar.days.count == 30)
        #expect(calendar.days.first?.date == "2026-11-27")
        #expect(calendar.leadingBlanks == 4)       // le 27 novembre 2026 est un vendredi
        #expect(calendar.days.first { $0.date == "2026-11-28" }?.flows.map { $0.id } == ["c2"])
        #expect(calendar.days.first { $0.date == "2026-11-30" }?.events.map { $0.label } == ["Loyer"])
        #expect(calendar.days.first { $0.date == "2026-12-05" }?.events.map { $0.label } == ["Assurance"])
    }

    @Test func theAnalysisCountsByPeriod() throws {
        let ledger = Ledger(database: try database(mode: "payMonth"), today: today)
        let analysis = ledger.analysis(count: 2)
        // Les deux périodes closes avant décembre : octobre (28 sept. – 27 oct.) et novembre (28 oct. – 26 nov.).
        #expect(analysis.months.map { $0.month } == ["2026-10", "2026-11"])
        #expect(analysis.months.map { $0.income } == [2500, 2500])
        // Le loyer du 30 septembre compte dans octobre, celui du 30 octobre dans novembre.
        #expect(analysis.months.map { $0.expenses } == [1020.0, 980.0])
        // En mois civil : le calcul d'origine, sur octobre et novembre... dont novembre est le mois en cours, exclu.
        let civil = Ledger(database: try database(mode: "calendar"), today: today).analysis(count: 2)
        #expect(civil.months.map { $0.month } == ["2026-09", "2026-10"])
        #expect(civil.months.map { $0.expenses } == [900.0, 1020.0])
    }

    @Test func theYearReportFollowsThePeriods() throws {
        let ledger = Ledger(database: try database(mode: "payMonth"), today: today)
        let report = ledger.yearReport("2026")
        #expect(report.months.last?.month == "2026-12")
        #expect(report.months.first { $0.month == "2026-11" }?.expenses == 980.0)
        #expect(report.months.first { $0.month == "2026-12" }?.income == 2600.0)
        #expect(report.months.first { $0.month == "2026-12" }?.expenses == 60.0)
    }

    @Test func theYearReportCountsEverySalaryOnce() throws {
        let ledger = Ledger(database: try database(mode: "payMonth"), today: today)
        #expect(ledger.yearReport("2026").income == 10100.0)
    }

    @Test func inCalendarMonthsTheYearReportIsUnchanged() throws {
        let civil = Ledger(database: try database(mode: "calendar"), today: today)
        let before = YearReport(year: "2026", flows: civil.householdFlows, history: [], today: today)
        #expect(civil.yearReport("2026").months.map { $0.expenses } == before.months.map { $0.expenses })
        #expect(civil.yearReport("2026").months.count == 11)
    }

    @Test func theYearsOfTheReport() throws {
        #expect(Ledger(database: try database(mode: "calendar"), today: today).reportYears == ["2026"])
        #expect(Ledger(database: try database(mode: "payMonth"), today: today).reportYears == ["2026"])
    }

    @Test func anAccountMovesSinceTheStartOfThePeriod() throws {
        let ledger = Ledger(database: try database(mode: "payMonth"), today: today)
        let flows = ledger.flows.filter { $0.accountID == "cc" }
        let byPeriod = AccountActivity(balance: 0, flows: flows, today: today, since: ledger.periods.current.start)
        #expect(byPeriod.monthNet == 2600 - 60)
        #expect(AccountActivity(balance: 0, flows: flows, today: today).monthNet == 2600 - 80 - 60)
    }
}
