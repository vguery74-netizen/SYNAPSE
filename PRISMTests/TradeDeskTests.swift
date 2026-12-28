//
//  TradeDeskTests.swift
//  PRISMTests
//
//  Tendance par horizon, niveaux clés et rejeu des règles sur l'historique.
//

import Foundation
import Testing
@testable import PRISM

struct TradeDeskTests {

    private func close(_ a: Double?, _ b: Double, _ tolerance: Double = 0.0001) -> Bool {
        guard let a else { return false }
        return abs(a - b) <= tolerance
    }

    private func points(_ values: [Double]) -> [QuotePoint] {
        var result: [QuotePoint] = []
        var day = "2024-01-01"
        for value in values {
            result.append(QuotePoint(date: day, price: value))
            day = Dates.addDays(day, 1)
        }
        return result
    }

    private func growth(_ rate: Double, _ count: Int, from start: Double = 100) -> [Double] {
        var values: [Double] = [start]
        for _ in 1..<count { values.append((values.last ?? start) * (1 + rate)) }
        return values
    }

    @Test func trendByHorizon() {
        let trends = HorizonTrend.all(growth(0.003, 100))
        #expect(trends.map { $0.sessions } == [5, 21, 63, 126, 252])
        #expect(close(trends[0].change, pow(1.003, 5) - 1) && trends[0].direction == 1)
        #expect(trends[1].direction == 1 && trends[2].direction == 1)
        // Trop peu de cours pour six mois et un an.
        #expect(trends[3].change == nil && trends[3].direction == 0 && trends[4].change == nil)
        // Un mouvement de moins de 1 % ne compte pas comme une direction.
        let flat = HorizonTrend.all(Array(repeating: 50.0, count: 30) + [50.2])
        #expect(flat[0].direction == 0 && flat[1].direction == 0)
        #expect(HorizonTrend.all(growth(-0.003, 30))[0].direction == -1)
    }

    @Test func keyLevelsAreSortedAroundThePrice() {
        let levels = KeyLevel.all(points(growth(0.003, 300)))
        #expect(levels.map { $0.value } == levels.map { $0.value }.sorted().reversed())
        let price = levels.first { $0.isPrice }
        #expect(price?.name == "Dernier cours" && price?.distance == 0)
        // En hausse régulière, le cours est son plus haut d'un an : il passe en tête, et les moyennes sont dessous.
        #expect(levels.first?.name == "Bande haute de Bollinger" || levels.first?.isPrice == true)
        let below = Set(levels.filter { $0.distance < 0 }.map { $0.name })
        #expect(below.isSuperset(of: ["Moyenne 20 séances", "Moyenne 50 séances", "Moyenne 200 séances", "Clôture précédente", "Plus bas d'un an"]))
        #expect(close(levels.first { $0.name == "Clôture précédente" }?.distance, 1 / 1.003 - 1))
        #expect(Set(levels.map { $0.id }).count == levels.count)
        // Peu d'historique : seuls les niveaux connus figurent.
        let short = KeyLevel.all(points([10, 11, 12]))
        #expect(Set(short.map { $0.name }) == ["Dernier cours", "Plus haut d'un an", "Plus bas d'un an", "Clôture précédente"])
        #expect(KeyLevel.all([]).isEmpty)
    }

    @Test func scoreSeriesMatchesTheReading() {
        var values = growth(-0.002, 260, from: 200)
        values.append(contentsOf: growth(0.006, 60, from: values.last ?? 100))
        let scores = TrendScore.series(values)
        #expect(scores.count == values.count && scores[0] == nil)
        let latest: Int? = scores[scores.count - 1]
        #expect(latest == TechnicalReading(points: points(values)).score)
        #expect((scores[259] ?? 0) < 0 && (latest ?? 0) > 0)
    }

    @Test func buyAndHoldIsTheReference() throws {
        let values = growth(0.002, 400)
        let hold = try #require(BacktestResult.run(.buyHold, values))
        // Du cours 200 au dernier : 199 séances de hausse.
        #expect(close(hold.total, pow(1.002, 199) - 1, 0.000001))
        #expect(hold.trades == 1 && hold.wins == 1 && hold.isOpen && close(hold.exposure, 1) && hold.maxDrawdown == 0)
        #expect(hold.winRate == 1)
        // En hausse continue, rester au-dessus de sa moyenne 200 revient au même.
        let above = try #require(BacktestResult.run(.aboveSMA200, values))
        #expect(close(above.total, hold.total, 0.000001) && above.trades == 1)
        // Trop peu d'historique : pas de résultat.
        #expect(BacktestResult.run(.buyHold, growth(0.002, 210)) == nil)
        #expect(BacktestResult.ranking(points(growth(0.002, 100))).isEmpty)
    }

    @Test func aTrendRuleStepsAsideInAFall() throws {
        // 260 séances de hausse, puis 140 de baisse marquée.
        var values = growth(0.003, 260)
        values.append(contentsOf: growth(-0.004, 141, from: values.last ?? 100).dropFirst())
        let hold = try #require(BacktestResult.run(.buyHold, values))
        let trend = try #require(BacktestResult.run(.aboveSMA50, values))
        // Garder traverse toute la baisse ; la règle en sort après quelques séances.
        #expect(hold.maxDrawdown < -0.40 && trend.maxDrawdown > -0.15)
        #expect(trend.total > hold.total && !trend.isOpen && trend.trades == 1 && trend.wins == 1)
        #expect(trend.exposure < 0.5)
        // La position décidée à la clôture ne vaut que pour la séance suivante : pas de gain rétroactif.
        let wanted = BacktestResult.positions(.aboveSMA50, values)
        #expect(wanted[259] && !wanted[values.count - 1] && wanted.prefix(49).allSatisfy { !$0 })
        let ranking = BacktestResult.ranking(points(values))
        #expect(ranking.count == SignalStrategy.allCases.count)
        #expect(ranking.map { $0.total } == ranking.map { $0.total }.sorted().reversed())
    }

    @Test func rsiRuleBuysWeaknessAndSellsStrength() throws {
        // Baisse (RSI sous 30 : entrée), puis hausse (RSI au-dessus de 70 : sortie), puis plat.
        var values = growth(0.001, 220)
        values.append(contentsOf: growth(-0.01, 21, from: values.last ?? 100).dropFirst())
        values.append(contentsOf: growth(0.012, 31, from: values.last ?? 100).dropFirst())
        values.append(contentsOf: Array(repeating: values.last ?? 100, count: 30))
        let wanted = BacktestResult.positions(.rsi, values)
        #expect(!wanted[219] && wanted[239] && !wanted[values.count - 1])
        let result = try #require(BacktestResult.run(.rsi, values))
        #expect(result.trades == 1 && !result.isOpen)
        #expect(result.total != 0)
    }

    @Test func aPeriodReplaysOnlyItsLastSessions() throws {
        // Dix ans : sept de hausse, puis trois de baisse.
        var values = growth(0.0008, 1764)
        values.append(contentsOf: growth(-0.0006, 757, from: values.last ?? 100).dropFirst())
        let all = try #require(BacktestResult.ranking(points(values)).first { $0.strategy == .buyHold })
        #expect(all.sessions == values.count - 1 - BacktestResult.warmup)
        let year = try #require(BacktestResult.ranking(points(values), last: 252).first { $0.strategy == .buyHold })
        #expect(year.sessions == 252 && close(year.total, pow(1 - 0.0006, 252) - 1, 0.000001))
        // Sur un an, « par an » est le résultat lui-même ; sur tout l'historique, il le ramène à l'année.
        #expect(close(year.annualized, year.total, 0.000001))
        #expect(close(all.annualized, pow(1 + all.total, 252.0 / Double(all.sessions)) - 1, 0.000001))
        #expect((all.annualized ?? 0) > 0 && (year.annualized ?? 0) < 0)
        // Une période plus longue que l'historique rejoue tout ; moins d'un an de recul ne s'annualise pas.
        #expect(BacktestResult.ranking(points(values), last: 5000).first { $0.strategy == .buyHold }?.sessions == all.sessions)
        #expect(try #require(BacktestResult.run(.buyHold, growth(0.001, 300))).annualized == nil)
    }

    @Test func guideCoversEveryTermOnce() {
        #expect(Set(ReadingGuide.glossary.map { $0.term }).count == ReadingGuide.glossary.count)
        #expect(ReadingGuide.glossary.allSatisfy { $0.what.count > 20 && $0.how.count > 30 })
        for text in [ReadingGuide.bias, ReadingGuide.trend, ReadingGuide.levels, ReadingGuide.signals, ReadingGuide.backtest, ReadingGuide.indices] {
            #expect(text.count > 120)
        }
        #expect(Set(SignalStrategy.allCases.map { $0.title }).count == SignalStrategy.allCases.count)
        #expect(SignalStrategy.allCases.allSatisfy { !$0.rule.isEmpty })
    }
}

struct StrategyAlertTests {
    /// Des séances de bourse consécutives (du lundi au vendredi) à partir d'une date.
    private func points(_ values: [Double]) -> [QuotePoint] {
        var day = "2020-01-01"
        var list: [QuotePoint] = []
        for value in values {
            // Samedi et dimanche sont à cinq et six jours du lundi de leur semaine.
            while Dates.daysBetween(Dates.monday(of: day), day) > 4 { day = Dates.addDays(day, 1) }
            list.append(QuotePoint(date: day, price: value))
            day = Dates.addDays(day, 1)
        }
        return list
    }

    /// Une longue hausse en dents de scie, puis la fin que l'on veut étudier.
    private func series(ending: [Double]) -> [QuotePoint] {
        var values: [Double] = []
        var price = 100.0
        for index in 0..<420 {
            price *= 1.0012 + 0.006 * sin(Double(index) / 9)
            values.append(price)
        }
        var last = price
        for change in ending {
            last *= change
            values.append(last)
        }
        return points(values)
    }

    @Test func theBestRuleReportsAFreshSell() throws {
        // Une chute brutale en fin de série : toute règle de tendance finit par sortir.
        let fall = series(ending: Array(repeating: 0.97, count: 30))
        let alert = try #require(StrategyAlert(points: fall))
        #expect(alert.strategy != .buyHold && alert.result.strategy == alert.strategy)
        let moves = StrategyAlert.switches(alert.strategy, points: fall)
        #expect(!moves.isEmpty && alert.last == moves.last)
        // Les bascules alternent entrée et sortie, et la première est une entrée.
        #expect(moves.first?.isBuy == true)
        for index in moves.indices.dropFirst() { #expect(moves[index].isBuy != moves[index - 1].isBuy) }
        // La dernière bascule décide de l'état : sortie récente ou sortie plus ancienne.
        #expect(alert.last?.isBuy == false && (alert.kind == .sell || alert.kind == .waiting))
        #expect(alert.isFresh == (alert.sessionsAgo <= StrategyAlert.recent))
    }

    @Test func aSwitchIsAnAlertForFiveSessionsOnly() throws {
        let base = series(ending: Array(repeating: 0.97, count: 30))
        let alert = try #require(StrategyAlert(points: base))
        let move = try #require(alert.last)
        let index = try #require(base.firstIndex { $0.date == move.date })
        // À la clôture de la bascule : alerte, « à la dernière clôture ». Six séances plus tard : plus d'alerte.
        let atSwitch = StrategyAlert.switches(alert.strategy, points: Array(base.prefix(index + 1)))
        #expect(atSwitch.last?.date == move.date)
        var fresh = alert
        fresh.sessionsAgo = 0
        #expect(fresh.when == "à la dernière clôture")
        fresh.sessionsAgo = 1
        #expect(fresh.when == "il y a 1 séance")
        #expect(StrategyAlert.recent == 5 && alert.title.isEmpty == false)
    }

    @Test func tooShortAHistoryGivesNoAlert() {
        #expect(StrategyAlert(points: points(Array(repeating: 100, count: 120))) == nil)
        #expect(StrategyAlert.switches(.aboveSMA50, points: []).isEmpty)
    }

    @Test func theRuleIsComparedWithBuyAndHold() throws {
        let rise = series(ending: Array(repeating: 1.004, count: 40))
        let alert = try #require(StrategyAlert(points: rise, last: 252))
        #expect(alert.reference != nil)
        #expect(alert.beatsHolding == (alert.result.total > (alert.reference ?? 0) + 0.0005))
        // En pleine hausse, la meilleure règle est investie.
        #expect(alert.kind == .holding || alert.kind == .buy)
    }
}
