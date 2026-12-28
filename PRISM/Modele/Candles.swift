//
//  Candles.swift
//  PRISM
//
//  La séance complète d'un titre : ouverture, plus haut, plus bas, clôture, volume.
//  La clôture reste rangée avec l'historique des cours ; le reste de la séance est
//  rangé à part, pour ne rien changer à ce qui existait.
//

import Foundation

/// Ce qui complète la clôture d'une séance.
nonisolated struct DayBar: Equatable, Sendable {
    var date: String
    var open: Double
    var high: Double
    var low: Double
    var volume: Double
}

/// Une séance complète. `isFull` est faux quand seule la clôture est connue (cours saisi à la main, ou
/// séance que la source n'a pas détaillée) : ouverture, plus haut et plus bas valent alors la clôture.
nonisolated struct Candle: Identifiable, Equatable, Sendable {
    var date: String
    var open: Double
    var high: Double
    var low: Double
    var close: Double
    var volume: Double
    var isFull: Bool
    var id: String { date }

    var isRising: Bool { close >= open }
    var body: Double { abs(close - open) }
    var range: Double { high - low }
    var upperWick: Double { high - max(open, close) }
    var lowerWick: Double { min(open, close) - low }
}

/// Les séances d'un titre, rangées dans une seule cellule : « 2026-11-27:45.1,45.9,44.8,120000;… »
/// (ouverture, plus haut, plus bas, volume).
nonisolated enum BarArchive {
    private static func short(_ value: Double) -> String {
        String((value * 10000).rounded() / 10000)
    }

    static func encode(_ bars: [DayBar]) -> String {
        var pieces: [String] = []
        pieces.reserveCapacity(bars.count)
        for bar in bars where bar.open > 0 && bar.high > 0 && bar.low > 0 {
            pieces.append(bar.date + ":" + short(bar.open) + "," + short(bar.high) + "," + short(bar.low) + "," + String(Int(max(0, bar.volume).rounded())))
        }
        return pieces.joined(separator: ";")
    }

    static func decode(_ text: String) -> [DayBar] {
        MarketMemo.shared.value("bars|" + String(text.utf8.count) + "|" + String(text.hashValue)) { read(text) }
    }

    private static func read(_ text: String) -> [DayBar] {
        var days: [String: DayBar] = [:]
        for piece in text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ";") {
            guard let cut = piece.firstIndex(of: ":") else { continue }
            let date = String(piece[..<cut])
            let numbers = piece[piece.index(after: cut)...].split(separator: ",").map { Double($0) }
            guard date.count == 10, numbers.count == 4, let open = numbers[0], let high = numbers[1], let low = numbers[2],
                  open > 0, high > 0, low > 0 else { continue }
            days[date] = DayBar(date: date, open: open, high: high, low: low, volume: max(0, numbers[3] ?? 0))
        }
        return days.keys.sorted().compactMap { days[$0] }
    }
}

nonisolated extension Database {
    /// Les séances téléchargées, par titre.
    var downloadedBars: [String: [DayBar]] {
        var series: [String: [DayBar]] = [:]
        for record in otherSheets["InvBars"]?.records ?? [] {
            guard let ticker = record["id"]?.text, case .string(let data)? = record["data"], !data.isEmpty else { continue }
            series[ticker] = BarArchive.decode(data)
        }
        return series
    }

    /// Ajoute des séances téléchargées ; une séance déjà connue est remplacée par la nouvelle. Rend le nombre écrit.
    @discardableResult
    mutating func mergeBars(_ fetched: [String: [DayBar]]) -> Int {
        guard !fetched.isEmpty else { return 0 }
        let known = downloadedBars
        var written = 0
        for (ticker, bars) in fetched {
            let fresh = bars.filter { $0.open > 0 && $0.high > 0 && $0.low > 0 && $0.date.count == 10 }
            guard !fresh.isEmpty else { continue }
            var days: [String: DayBar] = [:]
            for bar in known[ticker] ?? [] { days[bar.date] = bar }
            for bar in fresh { days[bar.date] = bar }
            let merged = days.keys.sorted().compactMap { days[$0] }
            upsertRow(sheet: "InvBars", columns: ["id", "data"], id: ticker, values: ["data": .string(BarArchive.encode(merged))])
            written += fresh.count
        }
        return written
    }

    /// Titres dont les séances complètes ont déjà été téléchargées sur tout l'historique.
    var deepBarTickers: Set<String> {
        Set((meta("barsDeep")?.items ?? []).compactMap { $0.text })
    }

    mutating func markDeepBars(_ tickers: [String]) {
        let all = deepBarTickers.union(tickers)
        guard all != deepBarTickers else { return }
        setMeta("barsDeep", .array(all.sorted().map { .string($0) }))
    }

    /// Les séances d'un titre : la clôture de l'historique, complétée par le reste de la séance quand il est connu.
    func candles(for ticker: String) -> [Candle] {
        Candle.join(points: quoteSeries[ticker] ?? [], bars: downloadedBars[ticker] ?? [])
    }
}

nonisolated extension Candle {
    /// Assemble clôtures et séances. Le plus haut et le plus bas englobent toujours l'ouverture et la clôture :
    /// une clôture corrigée à la main ne peut pas sortir de sa séance.
    static func join(points: [QuotePoint], bars: [DayBar]) -> [Candle] {
        var byDate: [String: DayBar] = [:]
        for bar in bars { byDate[bar.date] = bar }
        return points.map { point in
            guard let bar = byDate[point.date] else {
                return Candle(date: point.date, open: point.price, high: point.price, low: point.price, close: point.price, volume: 0, isFull: false)
            }
            return Candle(date: point.date, open: bar.open, high: max(bar.high, bar.open, point.price), low: min(bar.low, bar.open, point.price),
                          close: point.price, volume: bar.volume, isFull: true)
        }
    }

    /// Part des séances complètes sur les dernières séances : les outils qui en dépendent demandent qu'elle soit élevée.
    static func coverage(_ candles: [Candle], last: Int = 120) -> Double {
        let recent = candles.suffix(last)
        guard !recent.isEmpty else { return 0 }
        return Double(recent.filter { $0.isFull }.count) / Double(recent.count)
    }
}

/// Indicateurs qui demandent la séance complète.
nonisolated enum CandleIndicators {
    /// Amplitude vraie : la plus grande de (haut − bas), |haut − clôture de la veille|, |bas − clôture de la veille|.
    static func trueRanges(_ candles: [Candle]) -> [Double] {
        candles.indices.map { index in
            let candle = candles[index]
            guard index > 0 else { return candle.high - candle.low }
            let previous = candles[index - 1].close
            return max(candle.high - candle.low, abs(candle.high - previous), abs(candle.low - previous))
        }
    }

    /// Lissage de Wilder : moyenne simple des `length` premières valeurs, puis moyenne glissante.
    private static func wilder(_ values: [Double], _ length: Int, from start: Int = 0) -> [Double?] {
        var result: [Double?] = Array(repeating: nil, count: values.count)
        guard length > 0, values.count >= start + length else { return result }
        var average = values[start..<(start + length)].reduce(0, +) / Double(length)
        result[start + length - 1] = average
        for index in (start + length)..<values.count {
            average = (average * Double(length - 1) + values[index]) / Double(length)
            result[index] = average
        }
        return result
    }

    /// Amplitude moyenne (ATR) : l'ampleur habituelle d'une séance, en euros.
    static func atr(_ candles: [Candle], _ length: Int = 14) -> [Double?] {
        guard candles.count > length else { return Array(repeating: nil, count: candles.count) }
        return wilder(trueRanges(candles), length, from: 1)
    }

    /// Force de la tendance (ADX) et ses deux composantes : +DI (pression acheteuse), −DI (pression vendeuse).
    static func adx(_ candles: [Candle], _ length: Int = 14) -> (adx: [Double?], plus: [Double?], minus: [Double?]) {
        let count = candles.count
        let empty: [Double?] = Array(repeating: nil, count: count)
        guard count > length * 2 else { return (empty, empty, empty) }
        var plusMoves: [Double] = [0]
        var minusMoves: [Double] = [0]
        for index in 1..<count {
            let up = candles[index].high - candles[index - 1].high
            let down = candles[index - 1].low - candles[index].low
            plusMoves.append(up > down && up > 0 ? up : 0)
            minusMoves.append(down > up && down > 0 ? down : 0)
        }
        let ranges = wilder(trueRanges(candles), length, from: 1)
        let plusSmooth = wilder(plusMoves, length, from: 1)
        let minusSmooth = wilder(minusMoves, length, from: 1)
        var plus = empty
        var minus = empty
        var spread: [Double] = Array(repeating: 0, count: count)
        for index in 0..<count {
            guard let range = ranges[index], range > 0, let up = plusSmooth[index], let down = minusSmooth[index] else { continue }
            let plusValue = 100 * up / range
            let minusValue = 100 * down / range
            plus[index] = plusValue
            minus[index] = minusValue
            spread[index] = plusValue + minusValue > 0 ? 100 * abs(plusValue - minusValue) / (plusValue + minusValue) : 0
        }
        return (wilder(spread, length, from: length), plus, minus)
    }

    /// Stochastique : où se situe la clôture dans la fourchette des `length` dernières séances (0 à 100),
    /// et sa moyenne sur `smooth` séances.
    static func stochastic(_ candles: [Candle], _ length: Int = 14, smooth: Int = 3) -> (k: [Double?], d: [Double?]) {
        var k: [Double?] = Array(repeating: nil, count: candles.count)
        guard length > 0, candles.count >= length else { return (k, k) }
        for index in (length - 1)..<candles.count {
            let window = candles[(index - length + 1)...index]
            let high = window.map { $0.high }.max() ?? 0
            let low = window.map { $0.low }.min() ?? 0
            k[index] = high > low ? 100 * (candles[index].close - low) / (high - low) : 50
        }
        var d: [Double?] = Array(repeating: nil, count: candles.count)
        for index in candles.indices where index >= length - 1 + smooth - 1 {
            let window = k[(index - smooth + 1)...index].compactMap { $0 }
            if window.count == smooth { d[index] = window.reduce(0, +) / Double(smooth) }
        }
        return (k, d)
    }

    /// Milieu de la fourchette (plus haut + plus bas) / 2 sur `length` séances.
    private static func middle(_ candles: [Candle], _ length: Int) -> [Double?] {
        var result: [Double?] = Array(repeating: nil, count: candles.count)
        guard length > 0, candles.count >= length else { return result }
        for index in (length - 1)..<candles.count {
            let window = candles[(index - length + 1)...index]
            result[index] = ((window.map { $0.high }.max() ?? 0) + (window.map { $0.low }.min() ?? 0)) / 2
        }
        return result
    }

    /// Ichimoku : ligne rapide (9), ligne lente (26), et les deux bords du nuage, déjà décalés de 26 séances
    /// (la valeur à l'indice i est celle du nuage qui se trouve sous le cours du jour i).
    static func ichimoku(_ candles: [Candle]) -> (fast: [Double?], slow: [Double?], spanA: [Double?], spanB: [Double?]) {
        let fast = middle(candles, 9)
        let slow = middle(candles, 26)
        let wide = middle(candles, 52)
        var spanA: [Double?] = Array(repeating: nil, count: candles.count)
        var spanB: [Double?] = Array(repeating: nil, count: candles.count)
        for index in candles.indices where index >= 26 {
            if let a = fast[index - 26], let b = slow[index - 26] { spanA[index] = (a + b) / 2 }
            spanB[index] = wide[index - 26]
        }
        return (fast, slow, spanA, spanB)
    }

    /// SAR parabolique : un stop suiveur qui se rapproche du cours à mesure que la tendance dure.
    /// Rend le niveau du stop et le sens (vrai = tendance haussière, stop sous le cours).
    static func parabolicSAR(_ candles: [Candle], step: Double = 0.02, limit: Double = 0.2) -> (level: [Double?], isLong: [Bool]) {
        let count = candles.count
        var levels: [Double?] = Array(repeating: nil, count: count)
        var sides: [Bool] = Array(repeating: true, count: count)
        guard count >= 3 else { return (levels, sides) }
        var isLong = candles[1].close >= candles[0].close
        var sar = isLong ? min(candles[0].low, candles[1].low) : max(candles[0].high, candles[1].high)
        var extreme = isLong ? max(candles[0].high, candles[1].high) : min(candles[0].low, candles[1].low)
        var factor = step
        levels[1] = sar
        sides[1] = isLong
        for index in 2..<count {
            sar += factor * (extreme - sar)
            if isLong {
                sar = min(sar, candles[index - 1].low, candles[index - 2].low)
                if candles[index].low < sar {
                    isLong = false
                    sar = extreme
                    extreme = candles[index].low
                    factor = step
                } else if candles[index].high > extreme {
                    extreme = candles[index].high
                    factor = min(limit, factor + step)
                }
            } else {
                sar = max(sar, candles[index - 1].high, candles[index - 2].high)
                if candles[index].high > sar {
                    isLong = true
                    sar = extreme
                    extreme = candles[index].high
                    factor = step
                } else if candles[index].low < extreme {
                    extreme = candles[index].low
                    factor = min(limit, factor + step)
                }
            }
            levels[index] = sar
            sides[index] = isLong
        }
        return (levels, sides)
    }

    /// Volume cumulé (OBV) : le volume s'ajoute les jours de hausse et se retranche les jours de baisse.
    static func obv(_ candles: [Candle]) -> [Double] {
        var total = 0.0
        return candles.indices.map { index in
            if index > 0 {
                if candles[index].close > candles[index - 1].close { total += candles[index].volume }
                if candles[index].close < candles[index - 1].close { total -= candles[index].volume }
            }
            return total
        }
    }

    /// Volume de la séance rapporté à sa moyenne sur `length` séances précédentes (1 = volume habituel).
    static func volumeRatio(_ candles: [Candle], _ length: Int = 20) -> [Double?] {
        candles.indices.map { index in
            guard index >= length else { return nil }
            let average = candles[(index - length)..<index].map { $0.volume }.reduce(0, +) / Double(length)
            return average > 0 ? candles[index].volume / average : nil
        }
    }
}

/// Une figure de chandeliers reconnue sur les dernières séances.
nonisolated struct CandleSignal: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case hammer, shootingStar, bullishEngulfing, bearishEngulfing, morningStar, eveningStar, doji

        var title: String {
            switch self {
            case .hammer: return "Marteau"
            case .shootingStar: return "Étoile filante"
            case .bullishEngulfing: return "Avalement haussier"
            case .bearishEngulfing: return "Avalement baissier"
            case .morningStar: return "Étoile du matin"
            case .eveningStar: return "Étoile du soir"
            case .doji: return "Doji"
            }
        }

        /// +1 : retournement à la hausse ; −1 : à la baisse ; 0 : indécision.
        var direction: Int {
            switch self {
            case .hammer, .bullishEngulfing, .morningStar: return 1
            case .shootingStar, .bearishEngulfing, .eveningStar: return -1
            case .doji: return 0
            }
        }

        var meaning: String {
            switch self {
            case .hammer: return "après une baisse, les vendeurs ont poussé le cours loin avant d'être repoussés : petit corps en haut, longue mèche basse."
            case .shootingStar: return "après une hausse, les acheteurs ont poussé le cours loin avant d'être repoussés : petit corps en bas, longue mèche haute."
            case .bullishEngulfing: return "après une baisse, une séance de hausse recouvre entièrement le corps de la séance précédente."
            case .bearishEngulfing: return "après une hausse, une séance de baisse recouvre entièrement le corps de la séance précédente."
            case .morningStar: return "une forte baisse, une séance d'hésitation, puis une forte hausse qui reprend plus de la moitié de la baisse."
            case .eveningStar: return "une forte hausse, une séance d'hésitation, puis une forte baisse qui efface plus de la moitié de la hausse."
            case .doji: return "ouverture et clôture presque égales : acheteurs et vendeurs se neutralisent."
            }
        }
    }

    var kind: Kind
    var index: Int
    var date: String
    var id: String { date + "|" + kind.rawValue }

    /// Variation sur les `length` séances précédentes : situe la figure après une hausse ou après une baisse.
    private static func drift(_ candles: [Candle], before index: Int, _ length: Int = 5) -> Double {
        guard index >= length, candles[index - length].close > 0 else { return 0 }
        return candles[index - 1].close / candles[index - length].close - 1
    }

    /// La ou les figures que forme la séance `index` avec celles qui la précèdent.
    static func at(_ index: Int, _ candles: [Candle]) -> [CandleSignal] {
        guard index >= 6, index < candles.count else { return [] }
        let candle = candles[index]
        let previous = candles[index - 1]
        guard candle.isFull, previous.isFull, candle.range > 0 else { return [] }
        let average = candles[(index - 6)..<index].map { $0.range }.reduce(0, +) / 6
        guard average > 0 else { return [] }
        let before = drift(candles, before: index)
        var kinds: [Kind] = []
        let isSmallBody = candle.body <= candle.range * 0.35
        if isSmallBody && candle.lowerWick >= candle.body * 2 && candle.upperWick <= candle.range * 0.15 && before < -0.02 && candle.range >= average * 0.7 {
            kinds.append(.hammer)
        }
        if isSmallBody && candle.upperWick >= candle.body * 2 && candle.lowerWick <= candle.range * 0.15 && before > 0.02 && candle.range >= average * 0.7 {
            kinds.append(.shootingStar)
        }
        if candle.isRising && !previous.isRising && candle.close >= previous.open && candle.open <= previous.close
            && candle.body > previous.body && previous.body > 0 && before < -0.01 {
            kinds.append(.bullishEngulfing)
        }
        if !candle.isRising && previous.isRising && candle.close <= previous.open && candle.open >= previous.close
            && candle.body > previous.body && previous.body > 0 && before > 0.01 {
            kinds.append(.bearishEngulfing)
        }
        let first = candles[index - 2]
        if first.isFull && first.range > 0 {
            let firstMiddle = (first.open + first.close) / 2
            let isPause = previous.body <= first.body * 0.4
            if !first.isRising && first.body >= average * 0.6 && isPause && candle.isRising && candle.close > firstMiddle
                && drift(candles, before: index - 1) < -0.02 {
                kinds.append(.morningStar)
            }
            if first.isRising && first.body >= average * 0.6 && isPause && !candle.isRising && candle.close < firstMiddle
                && drift(candles, before: index - 1) > 0.02 {
                kinds.append(.eveningStar)
            }
        }
        if kinds.isEmpty && candle.body <= candle.range * 0.08 && candle.range >= average * 0.6 {
            kinds.append(.doji)
        }
        return kinds.map { CandleSignal(kind: $0, index: index, date: candle.date) }
    }

    /// Toutes les figures de l'historique, de la plus ancienne à la plus récente.
    static func all(_ candles: [Candle]) -> [CandleSignal] {
        MarketMemo.shared.value("candlesigns|" + Candle.print(candles)) {
            candles.indices.flatMap { at($0, candles) }
        }
    }
}

nonisolated extension Candle {
    /// Empreinte d'une suite de séances, pour mémoriser les calculs (voir `MarketMemo`).
    static func print(_ candles: [Candle]) -> String {
        var hasher = Hasher()
        for candle in candles {
            hasher.combine(candle.close.bitPattern)
            hasher.combine(candle.high.bitPattern)
            hasher.combine(candle.low.bitPattern)
            hasher.combine(candle.open.bitPattern)
            hasher.combine(candle.volume.bitPattern)
        }
        hasher.combine(candles.first?.date)
        return String(candles.count) + ":" + (candles.last?.date ?? "") + ":" + String(hasher.finalize())
    }
}
