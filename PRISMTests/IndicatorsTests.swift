//
//  IndicatorsTests.swift
//  PRISMTests
//
//  Les indicateurs techniques et la lecture qu'on en tire.
//

import Foundation
import Testing
@testable import PRISM

struct IndicatorsTests {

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

    @Test func movingAverages() {
        let values: [Double] = [1, 2, 3, 4, 5, 6]
        let simple = Indicators.sma(values, 3)
        #expect(simple[0] == nil && simple[1] == nil)
        #expect(close(simple[2], 2) && close(simple[3], 3) && close(simple[5], 5))
        #expect(Indicators.sma(values, 7).allSatisfy { $0 == nil })
        // Exponentielle 3 : amorce 2, puis poids 1/2.
        let smooth = Indicators.ema(values, 3)
        #expect(smooth[1] == nil && close(smooth[2], 2) && close(smooth[3], 3) && close(smooth[4], 4))
        #expect(Indicators.ema([1, 2], 3).allSatisfy { $0 == nil })
        #expect(Indicators.sma([], 3).isEmpty && Indicators.ema([], 3).isEmpty)
    }

    @Test func relativeStrength() {
        // Que des hausses : 100. Que des baisses : 0. Cours plat : 50.
        #expect(close(Indicators.rsi(Array(stride(from: 1.0, through: 20.0, by: 1.0))).last ?? nil, 100))
        #expect(close(Indicators.rsi(Array(stride(from: 20.0, through: 1.0, by: -1.0))).last ?? nil, 0))
        #expect(close(Indicators.rsi(Array(repeating: 10.0, count: 20)).last ?? nil, 50))
        #expect(Indicators.rsi([1, 2, 3]).allSatisfy { $0 == nil })
        // Exemple de référence de Wilder (14 séances) : premier RSI 70,46 puis 66,25.
        let wilder: [Double] = [44.34, 44.09, 44.15, 43.61, 44.33, 44.83, 45.10, 45.42, 45.84, 46.08, 45.89, 46.03, 45.61, 46.28, 46.28, 46.00]
        let levels = Indicators.rsi(wilder)
        #expect(levels[13] == nil)
        #expect(close(levels[14], 70.46, 0.05))
        #expect(close(levels[15], 66.25, 0.05))
    }

    @Test func macdAndBands() {
        let rising: [Double] = (0..<60).map { 100 + Double($0) }
        let momentum = Indicators.macd(rising)
        #expect(momentum.line[24] == nil && momentum.line[25] != nil)
        #expect(momentum.signal[32] == nil && momentum.signal[33] != nil)
        // Hausse régulière d'un point par séance : les deux moyennes s'écartent de (26 − 12) / 2 = 7.
        #expect(close(momentum.line[59], 7, 0.001) && close(momentum.histogram[59], 0, 0.001))
        let flat = Indicators.bollinger(Array(repeating: 50.0, count: 25))
        #expect(flat.upper[18] == nil && close(flat.upper[19], 50) && close(flat.lower[24], 50))
        // 1 à 20 : moyenne 10,5, écart type (population) 5,766.
        let bands = Indicators.bollinger(Array(stride(from: 1.0, through: 20.0, by: 1.0)))
        #expect(close(bands.upper[19], 10.5 + 2 * 5.7663, 0.001) && close(bands.lower[19], 10.5 - 2 * 5.7663, 0.001))
    }

    @Test func readingOfASteadyRise() {
        // Hausse de 0,3 % par séance : elle accélère en valeur, le MACD reste au-dessus de son signal.
        var values: [Double] = [100]
        for _ in 1..<300 { values.append((values.last ?? 100) * 1.003) }
        let reading = TechnicalReading(points: points(values))
        #expect(reading.count == 300 && close(reading.last, values[299]) && reading.lastDate != nil)
        #expect(reading.trend == .up && reading.score == 5 && reading.reasons.count == 5)
        #expect(reading.reasons.allSatisfy { $0.hasPrefix("+") })
        #expect(close(reading.rsi, 100) && (reading.sma200 ?? 0) < (reading.sma50 ?? 0) && (reading.sma50 ?? 0) < (reading.sma20 ?? 0))
        #expect(close(reading.drawdown, 0) && close(reading.high, values[299]))
        #expect(close(reading.change, 0.003) && close(reading.month, pow(1.003, 21) - 1) && close(reading.year, pow(1.003, 252) - 1))
        #expect((reading.volatility ?? 1) < 0.0001)
        // La baisse symétrique ralentit en valeur : le MACD repasse au-dessus de son signal, seul critère haussier.
        let falling = TechnicalReading(points: points(values.reversed()))
        #expect(falling.trend == .down && falling.score == -3)
        #expect(falling.reasons.filter { $0.hasPrefix("+") } == ["+ MACD au-dessus de son signal"])
        #expect((falling.drawdown ?? 0) < -0.5)
        // Une droite parfaite laisse le MACD égal à son signal : la lecture reste haussière, sans l'unanimité.
        let line = TechnicalReading(points: points((0..<300).map { 100 + Double($0) * 0.5 }))
        #expect(line.trend == .up && close(line.sma200, 199.75))
    }

    @Test func readingNeedsEnoughHistory() {
        let empty = TechnicalReading(points: [])
        #expect(empty.count == 0 && empty.last == nil && empty.trend == .unknown && empty.signals.isEmpty)
        let short = TechnicalReading(points: points([10, 11, 12, 11, 12]))
        #expect(short.trend == .unknown && short.sma20 == nil && short.rsi == nil && short.year == nil)
        #expect(close(short.change, 12.0 / 11.0 - 1))
        let single = TechnicalReading(points: points([10]))
        #expect(single.last == 10 && single.change == nil && single.signals.isEmpty)
    }

    @Test func signalsAppearWhenLinesCross() {
        // 260 séances de baisse qui s'accélère, puis une hausse vive : le cours repasse ses moyennes, le MACD se retourne.
        var values: [Double] = []
        for step in 0..<260 {
            let x = Double(step)
            values.append(200 - x * 0.3 - x * x * 0.0005)
        }
        for step in 1...40 { values.append((values.last ?? 0) + Double(step) * 0.6) }
        let reading = TechnicalReading(points: points(values), window: 45)
        let titles = Set(reading.signals.map { $0.title })
        #expect(titles.contains("MACD haussier"))
        #expect(titles.contains("Retour au-dessus de la moyenne 200"))
        #expect(titles.contains("RSI en surachat"))
        #expect(titles.contains("Au-dessus de la bande haute"))
        #expect(!titles.contains("Croix de la mort") && !titles.contains("Plus bas d'un an"))
        // Un plus haut d'un an se signale le jour où il est atteint, pas chaque jour de la hausse qui suit.
        var breakout: [Double] = Array(repeating: 100, count: 260)
        for step in 1...10 { breakout.append(100 + Double(step)) }
        let highs = TechnicalReading(points: points(breakout)).signals.filter { $0.title == "Plus haut d'un an" }
        #expect(highs.count == 1 && highs.first?.date == points(breakout)[260].date)
        // Le plus récent d'abord, tous dans la fenêtre demandée.
        let dates = reading.signals.map { $0.date }
        #expect(dates == dates.sorted().reversed())
        #expect(dates.allSatisfy { $0 >= points(values)[values.count - 45].date })
        #expect(reading.signals.filter { $0.title == "MACD haussier" }.allSatisfy { $0.side == .buy })
        // Un cours plat ne donne aucun signal.
        #expect(TechnicalReading(points: points(Array(repeating: 50.0, count: 300))).signals.isEmpty)
    }

    @Test func indicesKeepTheirSourceCode() {
        #expect(QuoteFetcher.symbol(for: "INDEX:^FCHI") == "^FCHI")
        #expect(QuoteFetcher.symbol(for: "EPA:AI") == "AI.PA")
        #expect(MarketIndex.isIndex("INDEX:^GSPC") && !MarketIndex.isIndex("EPA:AI"))
        #expect(Set(MarketIndex.all.map { $0.ticker }).count == MarketIndex.all.count)
    }
}
