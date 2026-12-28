//
//  Chartism.swift
//  PRISM
//
//  Les figures que les analystes lisent sur un graphique : sommets et creux marquants,
//  double sommet (M), double creux (W), tête-épaules, triangles, canaux, drapeaux,
//  cassures, divergences, retracements de Fibonacci, force relative.
//
//  Chaque figure est reconnue par des seuils chiffrés, fixés ici une fois pour toutes :
//  deux analystes ne tracent pas le même M, PRISM trace toujours le même. Une figure
//  n'est signalée qu'à la séance où elle est validée, avec les seules séances connues
//  ce jour-là : l'historique peut donc être rejoué honnêtement, figure par figure.
//

import Foundation

/// Un sommet ou un creux marquant : le cours s'en est éloigné d'au moins le seuil de retournement.
nonisolated struct Pivot: Equatable, Sendable {
    var index: Int
    var price: Double
    var isHigh: Bool
    /// La séance à laquelle on a su que c'était un sommet (ou un creux) : pas avant.
    var confirmedAt: Int
}

nonisolated enum Swings {
    /// Seuil de retournement d'un titre : quatre fois sa variation quotidienne habituelle, entre 4 % et 12 %.
    /// Un titre nerveux demande un mouvement plus ample pour que l'on parle de sommet ou de creux.
    static func threshold(_ values: [Double]) -> Double {
        let recent = Array(values.suffix(500))
        guard recent.count > 30 else { return 0.06 }
        var moves: [Double] = []
        for index in 1..<recent.count where recent[index - 1] > 0 {
            moves.append(recent[index] / recent[index - 1] - 1)
        }
        guard !moves.isEmpty else { return 0.06 }
        let mean = moves.reduce(0, +) / Double(moves.count)
        let deviation = (moves.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(moves.count)).squareRoot()
        return min(0.12, max(0.04, deviation * 4))
    }

    /// Sommets et creux successifs (toujours alternés), dans l'ordre des séances.
    static func pivots(_ values: [Double], threshold: Double) -> [Pivot] {
        guard values.count > 2, threshold > 0 else { return [] }
        var pivots: [Pivot] = []
        var high = 0
        var low = 0
        var trend = 0
        for index in 1..<values.count {
            let value = values[index]
            if trend >= 0 && value > values[high] { high = index }
            if trend <= 0 && value < values[low] { low = index }
            if trend != -1 && value <= values[high] * (1 - threshold) {
                pivots.append(Pivot(index: high, price: values[high], isHigh: true, confirmedAt: index))
                trend = -1
                low = index
            } else if trend != 1 && value >= values[low] * (1 + threshold) {
                pivots.append(Pivot(index: low, price: values[low], isHigh: false, confirmedAt: index))
                trend = 1
                high = index
            }
        }
        return pivots
    }
}

/// Une figure validée à une séance donnée.
nonisolated struct ChartPattern: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case doubleTop, doubleBottom, headShoulders, inverseHeadShoulders
        case ascendingTriangle, descendingTriangle, symmetricalTriangle, risingChannel, fallingChannel
        case bullFlag, bearFlag, breakoutHigh, breakdownLow, bullishDivergence, bearishDivergence

        var title: String {
            switch self {
            case .doubleTop: return "Double sommet (M)"
            case .doubleBottom: return "Double creux (W)"
            case .headShoulders: return "Tête-épaules"
            case .inverseHeadShoulders: return "Tête-épaules inversée"
            case .ascendingTriangle: return "Triangle ascendant"
            case .descendingTriangle: return "Triangle descendant"
            case .symmetricalTriangle: return "Triangle symétrique"
            case .risingChannel: return "Sortie d'un canal haussier"
            case .fallingChannel: return "Sortie d'un canal baissier"
            case .bullFlag: return "Drapeau haussier"
            case .bearFlag: return "Drapeau baissier"
            case .breakoutHigh: return "Cassure d'un plus haut de six mois"
            case .breakdownLow: return "Cassure d'un plus bas de six mois"
            case .bullishDivergence: return "Divergence haussière"
            case .bearishDivergence: return "Divergence baissière"
            }
        }

        var meaning: String {
            switch self {
            case .doubleTop: return "Deux sommets à la même hauteur : les acheteurs ont échoué deux fois. La figure est validée quand le cours passe sous le creux qui les sépare (la ligne de cou)."
            case .doubleBottom: return "Deux creux à la même hauteur : les vendeurs ont échoué deux fois. La figure est validée quand le cours passe au-dessus du sommet qui les sépare."
            case .headShoulders: return "Trois sommets, celui du milieu plus haut : la hausse s'essouffle. Validée quand le cours passe sous la ligne qui joint les deux creux."
            case .inverseHeadShoulders: return "Trois creux, celui du milieu plus bas : la baisse s'essouffle. Validée quand le cours passe au-dessus de la ligne qui joint les deux sommets."
            case .ascendingTriangle: return "Des sommets à la même hauteur et des creux de plus en plus hauts : la pression monte sous une résistance."
            case .descendingTriangle: return "Des creux à la même hauteur et des sommets de plus en plus bas : la pression pèse sur un support."
            case .symmetricalTriangle: return "Des sommets de plus en plus bas et des creux de plus en plus hauts : le cours se comprime, la sortie donne le sens."
            case .risingChannel: return "Le cours montait entre deux droites parallèles et vient de sortir par le bas."
            case .fallingChannel: return "Le cours baissait entre deux droites parallèles et vient de sortir par le haut."
            case .bullFlag: return "Une forte hausse, une courte pause resserrée, puis une sortie par le haut : la hausse reprend."
            case .bearFlag: return "Une forte baisse, une courte pause resserrée, puis une sortie par le bas : la baisse reprend."
            case .breakoutHigh: return "Le cours clôture au-dessus de tout ce qu'il a fait depuis six mois."
            case .breakdownLow: return "Le cours clôture sous tout ce qu'il a fait depuis six mois."
            case .bullishDivergence: return "Le cours fait un creux plus bas que le précédent, mais le RSI un creux plus haut : la baisse perd de sa force."
            case .bearishDivergence: return "Le cours fait un sommet plus haut que le précédent, mais le RSI un sommet plus bas : la hausse perd de sa force."
            }
        }
    }

    /// Un point remarquable de la figure, pour la tracer.
    struct Mark: Equatable, Sendable {
        var index: Int
        var price: Double
    }

    var kind: Kind
    /// +1 : signal d'achat ; −1 : signal de vente.
    var direction: Int
    /// La séance de validation.
    var index: Int
    var date: String
    /// Le niveau franchi (ligne de cou, bord du triangle, ancien plus haut).
    var level: Double
    /// L'objectif théorique : la hauteur de la figure reportée depuis la cassure.
    var target: Double?
    /// Le niveau qui invalide la figure.
    var stop: Double?
    var marks: [Mark]
    var id: String { kind.rawValue + "|" + date + "|" + String(direction) }
}

/// Ce qu'une figure a donné par le passé sur ce titre.
nonisolated struct PatternStats: Equatable, Sendable {
    /// Séances après lesquelles on regarde où en est le cours.
    static let horizon = 20
    /// Nombre de cas à partir duquel le bilan compte.
    static let enough = 4

    var kind: ChartPattern.Kind
    /// Cas assez anciens pour être jugés (vingt séances se sont écoulées depuis).
    var count = 0
    /// Cas où le cours est allé dans le sens annoncé, vingt séances plus tard.
    var wins = 0
    /// Variation moyenne dans le sens annoncé.
    var average = 0.0

    var winRate: Double? { count > 0 ? Double(wins) / Double(count) : nil }
    var isReliable: Bool { count >= PatternStats.enough && (winRate ?? 0) >= 0.55 }
    var isUnreliable: Bool { count >= PatternStats.enough && (winRate ?? 0) < 0.45 }

    var summary: String {
        guard count > 0, let rate = winRate else { return "jamais vue sur ce titre" }
        let cases = String(count) + " cas"
        let text = cases + ", " + String(Int((rate * 100).rounded())) + " % dans le bon sens à vingt séances"
        return count < PatternStats.enough ? text + " (trop peu pour juger)" : text
    }
}

/// Retracements de Fibonacci du dernier grand mouvement.
nonisolated struct Fibonacci: Equatable, Sendable {
    struct Level: Identifiable, Equatable, Sendable {
        var ratio: Double
        var price: Double
        var id: Double { ratio }
        var title: String { String(format: "%.1f %%", ratio * 100).replacingOccurrences(of: ".", with: ",") }
    }

    var start: ChartPattern.Mark
    var end: ChartPattern.Mark
    var isRise: Bool
    var levels: [Level]
    /// Part du mouvement déjà reprise par le cours (0 = au bout du mouvement, 1 = tout repris).
    var retraced: Double

    static let ratios: [Double] = [0.236, 0.382, 0.5, 0.618, 0.786]

    /// Le dernier grand mouvement : entre les deux derniers sommets et creux d'un seuil deux fois plus large.
    init?(values: [Double], threshold: Double) {
        let pivots = Swings.pivots(values, threshold: min(0.3, threshold * 2))
        guard pivots.count >= 2, let last = values.last else { return nil }
        let from = pivots[pivots.count - 2]
        let to = pivots[pivots.count - 1]
        let span = to.price - from.price
        guard abs(span) > 0 else { return nil }
        start = ChartPattern.Mark(index: from.index, price: from.price)
        end = ChartPattern.Mark(index: to.index, price: to.price)
        isRise = span > 0
        levels = Fibonacci.ratios.map { Level(ratio: $0, price: to.price - span * $0) }
        retraced = (to.price - last) / span
    }

    /// Le niveau le plus proche du cours, et sa lecture.
    func reading(last: Double) -> String {
        let move = isRise ? "la dernière grande hausse" : "la dernière grande baisse"
        if retraced < 0 { return "Le cours a dépassé l'extrémité de " + move + " : le mouvement se poursuit." }
        if retraced > 1 { return "Le cours a effacé toute " + move + "." }
        let percent = String(Int((retraced * 100).rounded())) + " %"
        guard let nearest = levels.min(by: { abs($0.price - last) < abs($1.price - last) }) else { return "" }
        return "Le cours a repris " + percent + " de " + move + " ; niveau le plus proche : " + nearest.title + "."
    }
}

/// L'action comparée à un indice : fait-elle mieux ou moins bien que le marché ?
nonisolated struct RelativeStrength: Equatable, Sendable {
    var benchmark: String
    /// Écart de performance sur trois mois et sur six mois (0,05 = cinq points de mieux que l'indice).
    var quarter: Double?
    var half: Double?

    init?(points: [QuotePoint], index: [QuotePoint], benchmark: String) {
        var reference: [String: Double] = [:]
        for point in index { reference[point.date] = point.price }
        let paired: [(Double, Double)] = points.compactMap { point in reference[point.date].map { (point.price, $0) } }
        guard paired.count > 70 else { return nil }
        func gap(_ sessions: Int) -> Double? {
            guard paired.count > sessions else { return nil }
            let then = paired[paired.count - 1 - sessions]
            let now = paired[paired.count - 1]
            guard then.0 > 0, then.1 > 0 else { return nil }
            return (now.0 / then.0 - 1) - (now.1 / then.1 - 1)
        }
        self.benchmark = benchmark
        quarter = gap(63)
        half = gap(126)
    }
}

/// Toutes les figures d'un titre, sur tout son historique, avec ce qu'elles ont donné.
nonisolated struct ChartAnalysis: Sendable {
    /// Séances pendant lesquelles une figure validée reste d'actualité.
    static let fresh = 15

    var threshold: Double
    var pivots: [Pivot]
    /// De la plus ancienne à la plus récente.
    var patterns: [ChartPattern]
    var stats: [ChartPattern.Kind: PatternStats]
    var fibonacci: Fibonacci?
    private var count: Int
    private var lastClose: Double

    /// Les figures validées récemment et que le cours n'a pas invalidées depuis.
    var recent: [ChartPattern] {
        patterns.filter { pattern in
            guard count - 1 - pattern.index <= ChartAnalysis.fresh else { return false }
            guard let stop = pattern.stop else { return true }
            return pattern.direction > 0 ? lastClose > stop : lastClose < stop
        }.reversed()
    }

    func stats(for kind: ChartPattern.Kind) -> PatternStats {
        stats[kind] ?? PatternStats(kind: kind)
    }

    init(candles: [Candle]) {
        self = MarketMemo.shared.value("chart|" + Candle.print(candles)) { ChartAnalysis(computing: candles) }
    }

    private init(computing candles: [Candle]) {
        let closes = candles.map { $0.close }
        let dates = candles.map { $0.date }
        let limit = Swings.threshold(closes)
        let swings = Swings.pivots(closes, threshold: limit)
        threshold = limit
        pivots = swings
        count = closes.count
        lastClose = closes.last ?? 0
        fibonacci = Fibonacci(values: closes, threshold: limit)
        var found: [ChartPattern] = []
        found += ChartAnalysis.reversals(closes, dates, swings)
        found += ChartAnalysis.lines(closes, dates, swings)
        found += ChartAnalysis.flags(closes, dates, minimumPole: max(0.08, limit * 1.5))
        found += ChartAnalysis.breakouts(closes, dates)
        found += ChartAnalysis.divergences(closes, dates, swings)
        // Une même figure peut être retrouvée par deux chemins : une seule est gardée par nature et par séance.
        var seen: Set<String> = []
        patterns = found.sorted { $0.index != $1.index ? $0.index < $1.index : $0.kind.rawValue < $1.kind.rawValue }
            .filter { seen.insert($0.id).inserted }
        var table: [ChartPattern.Kind: PatternStats] = [:]
        var sums: [ChartPattern.Kind: Double] = [:]
        for pattern in patterns where pattern.index + PatternStats.horizon < closes.count && closes[pattern.index] > 0 {
            let change = (closes[pattern.index + PatternStats.horizon] / closes[pattern.index] - 1) * Double(pattern.direction)
            var entry = table[pattern.kind] ?? PatternStats(kind: pattern.kind)
            entry.count += 1
            if change > 0 { entry.wins += 1 }
            sums[pattern.kind, default: 0] += change
            table[pattern.kind] = entry
        }
        for (kind, total) in sums {
            if let count = table[kind]?.count, count > 0 { table[kind]?.average = total / Double(count) }
        }
        stats = table
    }

    /// Séances au plus entre la formation d'une figure et sa validation.
    private static let patience = 60

    private static func near(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool {
        abs(a - b) <= tolerance * max(abs(a), abs(b))
    }

    /// Double sommet, double creux, tête-épaules et son inverse.
    private static func reversals(_ closes: [Double], _ dates: [String], _ pivots: [Pivot]) -> [ChartPattern] {
        var found: [ChartPattern] = []
        guard pivots.count >= 4 else { return found }
        for last in 3..<pivots.count {
            let third = pivots[last]
            let middle = pivots[last - 1]
            let first = pivots[last - 2]
            let before = pivots[last - 3]
            let sign: Double = third.isHigh ? 1 : -1
            let end = min(closes.count - 1, third.index + patience)
            guard third.index + 1 <= end else { continue }
            // Double sommet (ou double creux) : deux extrêmes à 3 % près, précédés d'un mouvement venu de plus loin.
            if near(first.price, third.price, 0.03) && (middle.price - before.price) * sign > 0 {
                let extreme = third.isHigh ? max(first.price, third.price) : min(first.price, third.price)
                for index in (third.index + 1)...end {
                    if (closes[index] - extreme) * sign > 0 { break }
                    if (closes[index] - middle.price) * sign < 0 {
                        let height = abs(extreme - middle.price)
                        found.append(ChartPattern(kind: third.isHigh ? .doubleTop : .doubleBottom, direction: third.isHigh ? -1 : 1, index: index,
                                                  date: dates[index], level: middle.price, target: middle.price - sign * height, stop: extreme,
                                                  marks: [first, middle, third].map { ChartPattern.Mark(index: $0.index, price: $0.price) }))
                        break
                    }
                }
            }
            // Tête-épaules : cinq points, celui du milieu plus marqué d'au moins 2 %, épaules et creux à 6 % près.
            guard last >= 4 else { continue }
            let head = first
            let leftNeck = before
            let rightNeck = middle
            let leftShoulder = pivots[last - 4]
            guard (head.price - leftShoulder.price) * sign > 0.02 * head.price, (head.price - third.price) * sign > 0.02 * head.price,
                  near(leftShoulder.price, third.price, 0.06), near(leftNeck.price, rightNeck.price, 0.06),
                  rightNeck.index > leftNeck.index else { continue }
            let slope = (rightNeck.price - leftNeck.price) / Double(rightNeck.index - leftNeck.index)
            for index in (third.index + 1)...end {
                if (closes[index] - third.price) * sign > 0 { break }
                let neck = rightNeck.price + slope * Double(index - rightNeck.index)
                if (closes[index] - neck) * sign < 0 {
                    let neckUnderHead = rightNeck.price + slope * Double(head.index - rightNeck.index)
                    let height = abs(head.price - neckUnderHead)
                    found.append(ChartPattern(kind: third.isHigh ? .headShoulders : .inverseHeadShoulders, direction: third.isHigh ? -1 : 1, index: index,
                                              date: dates[index], level: neck, target: neck - sign * height, stop: third.price,
                                              marks: [leftShoulder, leftNeck, head, rightNeck, third].map { ChartPattern.Mark(index: $0.index, price: $0.price) }))
                    break
                }
            }
        }
        return found
    }

    /// Triangles et canaux : deux sommets et deux creux successifs dessinent deux droites ; la figure est validée
    /// à la séance où le cours sort d'entre elles.
    private static func lines(_ closes: [Double], _ dates: [String], _ pivots: [Pivot]) -> [ChartPattern] {
        var found: [ChartPattern] = []
        guard pivots.count >= 4 else { return found }
        for last in 3..<pivots.count {
            let four = Array(pivots[(last - 3)...last])
            let highs = four.filter { $0.isHigh }
            let lows = four.filter { !$0.isHigh }
            guard highs.count == 2, lows.count == 2, four[3].index - four[0].index >= 15 else { continue }
            let highChange = highs[1].price / highs[0].price - 1
            let lowChange = lows[1].price / lows[0].price - 1
            let isHighFlat = abs(highChange) <= 0.015
            let isLowFlat = abs(lowChange) <= 0.015
            var kind: ChartPattern.Kind?
            if isHighFlat && lowChange >= 0.02 { kind = .ascendingTriangle }
            else if isLowFlat && highChange <= -0.02 { kind = .descendingTriangle }
            else if highChange <= -0.02 && lowChange >= 0.02 { kind = .symmetricalTriangle }
            else if highChange >= 0.02 && lowChange >= 0.02 && highChange / lowChange > 0.5 && highChange / lowChange < 2 { kind = .risingChannel }
            else if highChange <= -0.02 && lowChange <= -0.02 && highChange / lowChange > 0.5 && highChange / lowChange < 2 { kind = .fallingChannel }
            guard let kind else { continue }
            let highSlope = (highs[1].price - highs[0].price) / Double(highs[1].index - highs[0].index)
            let lowSlope = (lows[1].price - lows[0].price) / Double(lows[1].index - lows[0].index)
            func upper(_ index: Int) -> Double { highs[1].price + highSlope * Double(index - highs[1].index) }
            func lower(_ index: Int) -> Double { lows[1].price + lowSlope * Double(index - lows[1].index) }
            let height = upper(four[0].index) - lower(four[0].index)
            guard height > 0 else { continue }
            // La figure vaut jusqu'au sommet ou creux suivant, qui en redessine une autre.
            let next = last + 1 < pivots.count ? pivots[last + 1].confirmedAt : closes.count - 1
            let start = four[3].confirmedAt + 1
            let end = min(closes.count - 1, next, four[3].confirmedAt + 40)
            guard start <= end else { continue }
            for index in start...end {
                let top = upper(index)
                let bottom = lower(index)
                guard top > bottom else { break }
                var direction = 0
                if closes[index] > top * 1.005 { direction = 1 }
                if closes[index] < bottom * 0.995 { direction = -1 }
                guard direction != 0 else { continue }
                // Un canal ne donne un signal que s'il est quitté à contresens ; un triangle, dans les deux sens.
                if kind == .risingChannel && direction > 0 { break }
                if kind == .fallingChannel && direction < 0 { break }
                let level = direction > 0 ? top : bottom
                found.append(ChartPattern(kind: kind, direction: direction, index: index, date: dates[index], level: level,
                                          target: level + Double(direction) * height, stop: direction > 0 ? bottom : top,
                                          marks: four.map { ChartPattern.Mark(index: $0.index, price: $0.price) }))
                break
            }
        }
        return found
    }

    /// Drapeaux : un mouvement vif (le mât), une pause courte et resserrée, puis une sortie dans le sens du mât.
    private static func flags(_ closes: [Double], _ dates: [String], minimumPole: Double) -> [ChartPattern] {
        var found: [ChartPattern] = []
        var lastIndex: [Int: Int] = [:]
        guard closes.count > 40 else { return found }
        for index in 36..<closes.count {
            for direction in [1, -1] {
                if let previous = lastIndex[direction], index - previous < 20 { continue }
                let sign = Double(direction)
                for width in [5, 8, 12, 16, 20] {
                    let start = index - width
                    let pause = closes[start..<index]
                    guard let pauseHigh = pause.max(), let pauseLow = pause.min(), closes[start] > 0 else { continue }
                    let poleWindow = closes[(start - 15)...start]
                    guard let origin = direction > 0 ? poleWindow.min() : poleWindow.max(), origin > 0 else { continue }
                    let pole = (closes[start] - origin) * sign
                    guard pole / origin >= minimumPole, (pauseHigh - pauseLow) <= pole * 0.4 else { continue }
                    // La pause part du bout du mât et n'en reprend pas plus de la moitié.
                    let tip = direction > 0 ? pauseHigh : pauseLow
                    let floor = direction > 0 ? pauseLow : pauseHigh
                    guard abs(closes[start] - tip) <= pole * 0.15, (closes[start] - floor) * sign <= pole * 0.5,
                          (closes[index] - tip) * sign > 0 else { continue }
                    found.append(ChartPattern(kind: direction > 0 ? .bullFlag : .bearFlag, direction: direction, index: index, date: dates[index],
                                              level: tip, target: closes[index] + sign * pole, stop: floor,
                                              marks: [ChartPattern.Mark(index: start, price: closes[start]), ChartPattern.Mark(index: index - 1, price: closes[index - 1])]))
                    lastIndex[direction] = index
                    break
                }
            }
        }
        return found
    }

    /// Cassures : une clôture au-delà de toutes celles des six derniers mois, la première depuis vingt séances.
    private static func breakouts(_ closes: [Double], _ dates: [String], window: Int = 120) -> [ChartPattern] {
        var found: [ChartPattern] = []
        var lastHigh = -100
        var lastLow = -100
        guard closes.count > window + 1 else { return found }
        for index in window..<closes.count {
            let past = closes[(index - window)..<index]
            guard let high = past.max(), let low = past.min() else { continue }
            let recent = closes[max(0, index - 20)..<index]
            if closes[index] > high {
                if index - lastHigh > 20 {
                    found.append(ChartPattern(kind: .breakoutHigh, direction: 1, index: index, date: dates[index], level: high, target: nil,
                                              stop: recent.min(), marks: [ChartPattern.Mark(index: index, price: closes[index])]))
                }
                lastHigh = index
            }
            if closes[index] < low {
                if index - lastLow > 20 {
                    found.append(ChartPattern(kind: .breakdownLow, direction: -1, index: index, date: dates[index], level: low, target: nil,
                                              stop: recent.max(), marks: [ChartPattern.Mark(index: index, price: closes[index])]))
                }
                lastLow = index
            }
        }
        return found
    }

    /// Divergences : deux sommets (ou deux creux) successifs où le cours et le RSI ne racontent pas la même chose.
    /// Signalée à la séance où le second sommet est reconnu comme tel.
    private static func divergences(_ closes: [Double], _ dates: [String], _ pivots: [Pivot]) -> [ChartPattern] {
        var found: [ChartPattern] = []
        let rsi = Indicators.rsi(closes)
        guard pivots.count >= 3 else { return found }
        for last in 2..<pivots.count {
            let second = pivots[last]
            let first = pivots[last - 2]
            guard second.confirmedAt < closes.count, let before = rsi[first.index], let after = rsi[second.index] else { continue }
            if second.isHigh && second.price > first.price * 1.005 && before >= 60 && after <= before - 3 {
                found.append(ChartPattern(kind: .bearishDivergence, direction: -1, index: second.confirmedAt, date: dates[second.confirmedAt],
                                          level: second.price, target: nil, stop: second.price,
                                          marks: [first, second].map { ChartPattern.Mark(index: $0.index, price: $0.price) }))
            }
            if !second.isHigh && second.price < first.price * 0.995 && before <= 40 && after >= before + 3 {
                found.append(ChartPattern(kind: .bullishDivergence, direction: 1, index: second.confirmedAt, date: dates[second.confirmedAt],
                                          level: second.price, target: nil, stop: second.price,
                                          marks: [first, second].map { ChartPattern.Mark(index: $0.index, price: $0.price) }))
            }
        }
        return found
    }
}
