//
//  SpeedTests.swift
//  PRISMTests
//
//  Les raccourcis de calcul (dates en arithmétique entière, lecture rapide des historiques,
//  résultats mémorisés) doivent rendre exactement ce que rendait le calcul d'origine.
//

import Foundation
import Testing
@testable import PRISM

struct SpeedTests {

    @Test func datesFollowTheCalendar() {
        // Années bissextiles, y compris les siècles.
        #expect(Dates.addDays("2024-02-28", 1) == "2024-02-29" && Dates.addDays("2024-02-28", 2) == "2024-03-01")
        #expect(Dates.addDays("2023-02-28", 1) == "2023-03-01" && Dates.addDays("2100-02-28", 1) == "2100-03-01")
        #expect(Dates.addDays("2000-02-28", 1) == "2000-02-29" && Dates.addDays("2026-01-01", -1) == "2025-12-31")
        #expect(Dates.addDays("2026-12-01", 400) == "2028-01-05" && Dates.addDays("pas une date", 3) == "pas une date")
        // Les dépassements sont reportés : 31 février, jour 0, mois 13, mois 0.
        #expect(Dates.make(year: 2026, month: 2, day: 31) == "2026-03-03" && Dates.make(year: 2026, month: 3, day: 0) == "2026-02-28")
        #expect(Dates.make(year: 2026, month: 13, day: 1) == "2027-01-01" && Dates.make(year: 2026, month: 0, day: 15) == "2025-12-15")
        #expect(Dates.make(year: 2026, month: -11, day: 1) == "2025-01-01")
        #expect(Dates.daysInMonth(year: 2024, month: 2) == 29 && Dates.daysInMonth(year: 2026, month: 2) == 28 && Dates.daysInMonth(year: 2026, month: 12) == 31)
        #expect(Dates.daysBetween("2026-01-01", "2026-12-31") == 364 && Dates.daysBetween("2024-01-01", "2025-01-01") == 366)
        #expect(Dates.daysBetween("2026-03-10", "2026-03-01") == -9 && Dates.daysBetween("rien", "2026-03-01") == 0)
        // Le 1er décembre 2026 est un mardi ; le 1er janvier 1970 était un jeudi.
        #expect(Dates.monday(of: "2026-12-01") == "2026-11-30" && Dates.monday(of: "2026-11-30") == "2026-11-30")
        #expect(Dates.monday(of: "2026-12-06") == "2026-11-30" && Dates.monday(of: "1970-01-01") == "1969-12-29")
        #expect(Dates.monday(of: "rien") == "rien" && Dates.mondays(from: "2026-12-01", to: "2026-12-31") == 4)
        #expect(Formats.isoString(year: 2026, month: 3, day: 7) == "2026-03-07" && Formats.isoString(year: 987, month: 12, day: 31) == "0987-12-31")
    }

    @Test func datesMatchTheSystemCalendarDayByDay() {
        // Dix ans de jours consécutifs, comparés au calendrier du système.
        let calendar = Calendar(identifier: .gregorian)
        var day = "2019-12-25"
        var mismatches = 0
        for _ in 0..<3700 {
            guard let date = Formats.date(fromISO: day), let next = calendar.date(byAdding: .day, value: 1, to: date) else { mismatches += 1; break }
            let expected = Formats.iso(from: next)
            let weekday = calendar.component(.weekday, from: date)
            let monday = calendar.date(byAdding: .day, value: -((weekday + 5) % 7), to: date).map { Formats.iso(from: $0) }
            if Dates.addDays(day, 1) != expected || Dates.monday(of: day) != monday || Dates.daysBetween(day, expected) != 1 { mismatches += 1 }
            day = expected
        }
        #expect(mismatches == 0 && day > "2029-12-31")
    }

    @Test func quoteHistoriesReadTheSameBothWays() {
        let texts = ["2026-01-02:101.5;2026-01-05:102;2026-01-06:99.1234", "", ";", "2026-01-02:;2026-01-05:abc;2026-01-06:7",
                     "2026-01-06:7;2026-01-02:3;2026-01-06:8", "2026-01-02:1e2;2026-01-05:.5;2026-01-06:5.;2026-01-07:-1;2026-01-08:0",
                     "2026-1-2:5;2026-01-05:00012.3400;2026-01-06:12345678901234567890.5", "  2026-01-02:4;2026-01-05:5\n",
                     "2026-01-02:1,5;2026-01-05:5:6;x;:9;2026-01-06: 3"]
        for text in texts {
            #expect(QuoteArchive.decode(text) == QuoteArchive.referenceRead(text), "écart sur « \(text) »")
            // Relu une seconde fois, depuis la mémoire : même résultat.
            #expect(QuoteArchive.decode(text) == QuoteArchive.referenceRead(text))
        }
        let points = [QuotePoint(date: "2026-01-02", price: 101.5), QuotePoint(date: "2026-01-05", price: 0.0001), QuotePoint(date: "2026-01-06", price: 98765.4321)]
        #expect(QuoteArchive.decode(QuoteArchive.encode(points)) == points)
    }

    @Test func typedQuotesTakeTheirPlaceInTheHistory() {
        var data = Database.empty(today: "2026-12-01")
        _ = data.mergeQuotes(["AI.PA": [QuotePoint(date: "2026-01-02", price: 10), QuotePoint(date: "2026-01-05", price: 11), QuotePoint(date: "2026-01-07", price: 12)]])
        let before = data.quoteSeries["AI.PA"] ?? []
        // Un cours saisi remplace celui du jour, s'insère entre deux jours, ou s'ajoute à la fin.
        data.setQuote(ticker: "AI.PA", date: "2026-01-05", price: 50)
        data.setQuote(ticker: "AI.PA", date: "2026-01-06", price: 60)
        data.setQuote(ticker: "AI.PA", date: "2026-01-09", price: 70)
        data.setQuote(ticker: "MC.PA", date: "2026-01-03", price: 600)
        let after = data.quoteSeries["AI.PA"] ?? []
        #expect(before.map { $0.date } == ["2026-01-02", "2026-01-05", "2026-01-07"])
        #expect(after.map { $0.date } == ["2026-01-02", "2026-01-05", "2026-01-06", "2026-01-07", "2026-01-09"])
        #expect(after.map { $0.price } == [10, 50, 60, 12, 70])
        #expect(data.quoteSeries["MC.PA"] == [QuotePoint(date: "2026-01-03", price: 600)])
    }

    private func flow(_ id: String, _ date: String, _ amount: Double, income: Bool = false) -> Flow {
        Flow(id: id, date: date, accountID: "cc", isIncome: income, amount: amount, category: income ? "Salaire" : "Courses", subcategory: nil,
             label: income ? "Salaire" : "Marché", transferID: nil, cleared: true, note: nil, extra: [:])
    }

    @Test func rememberedResultsFollowTheData() {
        var data = Database.empty(today: "2026-12-01")
        data.addFirstAccount(name: "Courant", bank: "", balance: 1000)
        let account = data.accounts[0].id
        var first = flow("f1", "2026-12-02", 40)
        first.accountID = account
        data.flows = [first]
        let ledger = Ledger(database: data, today: "2026-12-10")
        let period = ledger.periods.current
        // Demandé deux fois, un résultat mémorisé est le même ; y compris quand il n'y a « rien ».
        #expect(ledger.summary(of: period).expenses == 40 && ledger.summary(of: period).expenses == 40)
        #expect(ledger.salaryCut(of: period) == nil && ledger.salaryCut(of: period) == nil)
        #expect(ledger.subscriptions.count == ledger.subscriptions.count && ledger.portfolios.isEmpty && ledger.portfolios.isEmpty)
        // Deux périodes différentes ne se confondent pas.
        let previous = ledger.periods.previous(of: period)
        #expect(ledger.summary(of: previous).expenses == 0 && ledger.summary(of: period).expenses == 40)
        // Une modification donne de nouveaux soldes, sans rien garder des anciens résultats.
        var second = flow("f2", "2026-12-03", 60)
        second.accountID = account
        data.flows.append(second)
        let updated = Ledger(database: data, today: "2026-12-10")
        #expect(updated.summary(of: period).expenses == 100 && ledger.summary(of: period).expenses == 40)
        #expect(updated.spending(of: period).expenses == 100 && updated.forecast(until: period).balance == 900)
    }

    @Test func marketReadingsAreTheSameWhenAskedAgain() {
        var points: [QuotePoint] = []
        var day = "2022-01-03"
        var price = 100.0
        for index in 0..<600 {
            price *= 1.001 + 0.004 * sin(Double(index) / 7)
            points.append(QuotePoint(date: day, price: price))
            day = Dates.addDays(day, 1)
        }
        let reading = TechnicalReading(points: points)
        #expect(TechnicalReading(points: points).score == reading.score && TechnicalReading(points: points).last == reading.last)
        #expect(BacktestResult.ranking(points, last: 252) == BacktestResult.ranking(points, last: 252))
        #expect(StrategyAlert(points: points, last: 252) == StrategyAlert(points: points, last: 252))
        // Un seul cours qui change donne une autre lecture, pas celle gardée en mémoire.
        var changed = points
        changed[changed.count - 1].price = price * 0.5
        #expect(TechnicalReading(points: changed).last != reading.last)
        #expect(BacktestResult.ranking(points, last: 252) != BacktestResult.ranking(points, last: nil) || BacktestResult.ranking(points, last: nil).isEmpty)
        // Les clés de libellé, mémorisées elles aussi.
        #expect(Labels.key("PRLV SEPA NETFLIX 202606") == "netflix" && Labels.key("PRLV SEPA NETFLIX 202606") == "netflix")
        #expect(Labels.key(nil) == "" && Labels.key("") == "")
    }
}
