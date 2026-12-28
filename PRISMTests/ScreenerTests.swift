//
//  ScreenerTests.swift
//  PRISMTests
//
//  La recherche d'actions bien orientées dans un indice.
//

import Foundation
import Testing
@testable import PRISM

struct ScreenerTests {

    private func points(_ values: [Double]) -> [QuotePoint] {
        var day = "2022-01-03"
        var list: [QuotePoint] = []
        for value in values {
            while Dates.daysBetween(Dates.monday(of: day), day) > 4 { day = Dates.addDays(day, 1) }
            list.append(QuotePoint(date: day, price: value))
            day = Dates.addDays(day, 1)
        }
        return list
    }

    private func series(drift: Double, count: Int = 520, ending: [Double] = []) -> [QuotePoint] {
        var values: [Double] = []
        var price = 100.0
        for index in 0..<count {
            price *= drift + 0.005 * sin(Double(index) / 8)
            values.append(price)
        }
        for change in ending {
            price *= change
            values.append(price)
        }
        return points(values)
    }

    @Test func builtInIndicesAreCompleteAndClean() {
        let sizes = Dictionary(uniqueKeysWithValues: IndexUniverse.builtIn.map { ($0.id, $0.members.count) })
        #expect(sizes == ["cac40": 40, "next20": 20, "mid60": 60, "sbf120": 120, "small": 95, "alltradable": 215,
                          "aex": 30, "bel20": 20, "dax": 40, "stoxx50": 50])
        // Les indices de Paris s'emboîtent sans doublon.
        let codes: (String) -> Set<String> = { id in Set(IndexUniverse.builtIn.first { $0.id == id }?.members.map { $0.ticker } ?? []) }
        #expect(codes("sbf120") == codes("cac40").union(codes("next20")).union(codes("mid60")))
        #expect(codes("alltradable") == codes("sbf120").union(codes("small")) && codes("small").isDisjoint(with: codes("sbf120")))
        #expect(codes("cac40").contains("MC.PA") && codes("next20").contains("ALO.PA") && codes("small").contains("AUB.PA"))
        for universe in IndexUniverse.builtIn {
            #expect(Set(universe.members.map { $0.ticker }).count == universe.members.count)
            #expect(universe.members.allSatisfy { $0.ticker.contains(".") && !$0.name.isEmpty && $0.ticker == $0.ticker.uppercased() })
            #expect(!universe.source.isEmpty)
        }
    }

    @Test func aCompositionCanBeCorrectedAndRestored() throws {
        var data = Database.empty(today: "2026-11-30")
        #expect(data.universe("cac40")?.members.count == 40 && data.universe("absent") == nil)
        data.setUniverse("cac40", text: "ai.pa|Air Liquide\nMC.PA|LVMH\nAI.PA|Doublon\n\nmal formé")
        let corrected = try #require(data.universe("cac40"))
        #expect(corrected.members == [WatchedStock(ticker: "AI.PA", name: "Air Liquide"), WatchedStock(ticker: "MC.PA", name: "LVMH")])
        #expect(corrected.source.contains("corrigée") && data.universe("dax")?.members.count == 40)
        // Le texte d'une composition se relit tel quel ; un texte vide revient à la composition fournie.
        #expect(IndexUniverse.members(from: IndexUniverse.text(corrected.members)) == corrected.members)
        data.setUniverse("cac40", text: "  ")
        #expect(data.universe("cac40")?.members.count == 40)
    }

    @Test func peaEligibilityFollowsTheListingPlace() {
        #expect(Screener.isLikelyPEA("AI.PA") && Screener.isLikelyPEA("sap.de") && Screener.isLikelyPEA("ASML.AS") && Screener.isLikelyPEA("ITX.MC"))
        // Hors d'Europe, sans place connue, ou exclu par son statut.
        #expect(!Screener.isLikelyPEA("AAPL") && !Screener.isLikelyPEA("SHEL.L") && !Screener.isLikelyPEA("NESN.SW") && !Screener.isLikelyPEA("URW.PA"))
        // Foncières à régime propre et sièges hors d'Europe, même cotés à Paris, Amsterdam ou Bruxelles.
        #expect(!Screener.isLikelyPEA("LI.PA") && !Screener.isLikelyPEA("GFC.PA") && !Screener.isLikelyPEA("WDP.BR"))
        #expect(!Screener.isLikelyPEA("SHELL.AS") && !Screener.isLikelyPEA("UNA.AS") && !Screener.isLikelyPEA("EC.PA"))
    }

    @Test func onlyWellOrientedStocksAreKept() throws {
        let rising = try #require(Screener.evaluate(WatchedStock(ticker: "AI.PA", name: "Hausse"), points: series(drift: 1.0016)))
        let falling = try #require(Screener.evaluate(WatchedStock(ticker: "MC.PA", name: "Baisse"), points: series(drift: 1.0012, ending: Array(repeating: 0.985, count: 60))))
        let abroad = try #require(Screener.evaluate(WatchedStock(ticker: "AAPL", name: "Ailleurs"), points: series(drift: 1.0016)))
        #expect(Screener.evaluate(WatchedStock(ticker: "X.PA", name: "Trop court"), points: series(drift: 1.001, count: 150)) == nil)
        // Une hausse régulière réunit les critères et laisse la meilleure règle investie ; une chute fait l'inverse.
        #expect(rising.score >= 3 && rising.ruleIsLong && rising.isLikelyPEA)
        #expect(falling.score < 3 && !falling.ruleIsLong)
        let all = [falling, abroad, rising]
        #expect(Screener.select(all, minimumScore: 3, onlyPEA: false).map { $0.ticker }.sorted() == ["AAPL", "AI.PA"])
        #expect(Screener.select(all, minimumScore: 3, onlyPEA: true).map { $0.ticker } == ["AI.PA"])
        #expect(Screener.select(all, minimumScore: 6, onlyPEA: false).isEmpty)
        // Un signal d'achat tout frais passe devant une position tenue depuis longtemps.
        var fresh = rising
        fresh.ticker = "SU.PA"
        fresh.alert?.kind = .buy
        var held = rising
        held.alert?.kind = .holding
        #expect(Screener.select([held, fresh], minimumScore: 3, onlyPEA: true).first?.ticker == "SU.PA")
    }
}
