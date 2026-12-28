//
//  QuoteFetcherTests.swift
//  PRISMTests
//

import Foundation
import Testing
@testable import PRISM

struct QuoteFetcherTests {

    @Test func symbolsAreTranslated() {
        #expect(QuoteFetcher.symbol(for: "EPA:AI") == "AI.PA")
        #expect(QuoteFetcher.symbol(for: "epa:mc") == "MC.PA")
        #expect(QuoteFetcher.symbol(for: "AMS:ASML") == "ASML.AS")
        #expect(QuoteFetcher.symbol(for: "CURRENCY:BTCEUR") == "BTC-EUR")
        #expect(QuoteFetcher.symbol(for: "NASDAQ:AAPL") == "AAPL")
        #expect(QuoteFetcher.symbol(for: "CW8.PA") == "CW8.PA")
    }

    @Test func responseIsReadDayByDay() throws {
        // 1 763 971 200 = 24 novembre 2025 à 08:00 UTC ; avec le décalage de Paris, toujours le 24.
        let json = """
        {"chart":{"result":[{"meta":{"currency":"EUR","gmtoffset":3600},
          "timestamp":[1763971200,1764057600,1764144000],
          "indicators":{"quote":[{"close":[170.5,null,172.25]}]}}],"error":null}}
        """
        let result = try QuoteFetcher.parse(Data(json.utf8))
        #expect(result.currency == "EUR")
        #expect(result.points.count == 2)                              // le jour sans cours est ignoré
        #expect(result.points.first?.date == "2025-11-24")
        #expect(result.points.first?.price == 170.5)
        #expect(result.points.last?.price == 172.25)
        #expect(Dates.daysBetween(result.points[0].date, result.points[1].date) == 2)

        let unknown = "{\"chart\":{\"result\":null,\"error\":{\"code\":\"Not Found\",\"description\":\"No data found\"}}}"
        #expect(throws: (any Error).self) { try QuoteFetcher.parse(Data(unknown.utf8)) }
        #expect(throws: (any Error).self) { try QuoteFetcher.parse(Data("<html>".utf8)) }
    }

    @Test func downloadedQuotesKeepWhatWasAlreadyRecorded() {
        var database = Database(export: ExportFile(format: "balance-export", version: 1, exportedAt: nil, today: nil, timeZone: nil, sheets: [:]), importedAt: "x")
        database.setQuote(ticker: "EPA:AI", date: "2026-11-18", price: 160)
        database.setQuote(ticker: "EPA:AI", date: "2026-11-20", price: 165)       // dernier relevé : peut-être en séance
        let written = database.mergeQuotes(["EPA:AI": [
            QuotePoint(date: "2026-11-17", price: 158),                           // manquant : ajouté
            QuotePoint(date: "2026-11-18", price: 999),                           // déjà relevé : conservé
            QuotePoint(date: "2026-11-20", price: 166),                           // dernier jour : remplacé
            QuotePoint(date: "2026-11-23", price: 168),                           // nouveau
            QuotePoint(date: "2026-11-24", price: 0)                              // invalide : ignoré
        ], "EPA:MC": [QuotePoint(date: "2026-11-23", price: 600)]])
        #expect(written == 4)
        #expect(database.quoteSeries["EPA:AI"]?.map { $0.price } == [158, 160, 166, 168])
        #expect(database.quoteSeries["EPA:MC"]?.count == 1)
        // Les cours téléchargés vont dans l'historique compact, une cellule par titre ; seul le cours saisi et conservé reste à part.
        #expect(database.otherSheets["InvQuotes"]?.rows.count == 1)
        #expect(database.otherSheets["InvHistory"]?.rows.count == 2)
        #expect(database.lastQuotes["EPA:AI"]?.date == "2026-11-23" && database.lastQuotes["EPA:AI"]?.price == 168)
        #expect(database.mergeQuotes([:]) == 0)
        // Un second téléchargement ne réécrit que le dernier jour connu et les jours nouveaux.
        #expect(database.mergeQuotes(["EPA:AI": [QuotePoint(date: "2026-11-17", price: 1), QuotePoint(date: "2026-11-23", price: 169),
                                                 QuotePoint(date: "2026-11-24", price: 170)]]) == 2)
        #expect(database.quoteSeries["EPA:AI"]?.map { $0.price } == [158, 160, 166, 169, 170])
        // Un cours saisi à la main après coup l'emporte sur le cours téléchargé du même jour.
        database.setQuote(ticker: "EPA:AI", date: "2026-11-17", price: 157.5)
        #expect(database.quoteSeries["EPA:AI"]?.first == QuotePoint(date: "2026-11-17", price: 157.5))
        #expect(database.quoteSeries["EPA:AI"]?.count == 5)
    }

    @Test func archiveKeepsTwentyYearsInOneCell() {
        var points: [QuotePoint] = []
        var day = "2006-11-27"
        var price = 40.0
        for step in 0..<5200 {
            points.append(QuotePoint(date: day, price: (price * 10000).rounded() / 10000))
            day = Dates.addDays(day, 1)
            price *= step % 2 == 0 ? 1.0031 : 0.9979
        }
        let text = QuoteArchive.encode(points)
        #expect(text.hasPrefix("2006-11-27:40.0;") && text.count < 5200 * 22)
        #expect(QuoteArchive.decode(text) == points)
        // Désordre, doublon et entrées illisibles : remis en ordre, le dernier l'emporte, le reste est ignoré.
        let messy = QuoteArchive.decode("2026-01-03:3;2026-01-01:1;abc;2026-01-02:x;2026-01-03:3.5;2026-01-02:-4;:9")
        #expect(messy == [QuotePoint(date: "2026-01-01", price: 1), QuotePoint(date: "2026-01-03", price: 3.5)])
        #expect(QuoteArchive.decode("").isEmpty && QuoteArchive.encode([]).isEmpty)
        // Vingt ans passent par la base et en ressortent entiers.
        var database = Database.empty(today: "2026-11-26")
        #expect(database.mergeQuotes(["EPA:AI": points]) == 5200)
        #expect(database.quoteSeries["EPA:AI"] == points)
        #expect(database.otherSheets["InvHistory"]?.rows.count == 1)
    }

    @Test func firstDownloadAsksForTwentyYears() {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        #expect(QuoteFetcher.query(deep: false, now: now) == "?range=3mo&interval=1d")
        let deep = QuoteFetcher.query(deep: true, now: now)
        #expect(deep == "?period1=\(1_795_000_000 - 20 * 366 * 86_400)&period2=1795000000&interval=1d")
        var database = Database.empty(today: "2026-11-26")
        #expect(database.deepQuoteTickers.isEmpty)
        database.markDeepQuotes(["EPA:AI", "INDEX:^FCHI"])
        database.markDeepQuotes(["EPA:AI"])
        #expect(database.deepQuoteTickers == ["EPA:AI", "INDEX:^FCHI"])
    }
}
