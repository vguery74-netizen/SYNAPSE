//
//  Indicators.swift
//  PRISM
//
//  Analyse technique sur les cours de clôture : moyennes mobiles, RSI, MACD,
//  bandes de Bollinger, puis la lecture qu'on en tire (tendance, signaux).
//  Ce sont des aides à la lecture d'un graphique, pas des conseils : un signal
//  dit ce que le cours vient de faire, pas ce qu'il fera.
//

import Foundation

nonisolated enum Indicators {
    /// Moyenne mobile simple sur `length` séances ; nil tant qu'il n'y a pas assez de cours.
    static func sma(_ values: [Double], _ length: Int) -> [Double?] {
        guard length > 0 else { return values.map { _ in nil } }
        var result: [Double?] = []
        var sum = 0.0
        for (index, value) in values.enumerated() {
            sum += value
            if index >= length { sum -= values[index - length] }
            result.append(index >= length - 1 ? sum / Double(length) : nil)
        }
        return result
    }

    /// Moyenne mobile exponentielle, amorcée par la moyenne simple des `length` premiers cours.
    static func ema(_ values: [Double], _ length: Int) -> [Double?] {
        guard length > 0, values.count >= length else { return values.map { _ in nil } }
        var result: [Double?] = Array(repeating: nil, count: length - 1)
        var current = values.prefix(length).reduce(0, +) / Double(length)
        result.append(current)
        let weight = 2.0 / Double(length + 1)
        for value in values.dropFirst(length) {
            current += (value - current) * weight
            result.append(current)
        }
        return result
    }

    /// Indice de force relative (lissage de Wilder), de 0 à 100.
    static func rsi(_ values: [Double], _ length: Int = 14) -> [Double?] {
        guard length > 0, values.count > length else { return values.map { _ in nil } }
        var result: [Double?] = Array(repeating: nil, count: length)
        var gain = 0.0, loss = 0.0
        for index in 1...length {
            let change = values[index] - values[index - 1]
            if change > 0 { gain += change } else { loss -= change }
        }
        gain /= Double(length)
        loss /= Double(length)
        func level() -> Double { loss == 0 ? (gain == 0 ? 50 : 100) : 100 - 100 / (1 + gain / loss) }
        result.append(level())
        if values.count > length + 1 {
            for index in (length + 1)..<values.count {
                let change = values[index] - values[index - 1]
                gain = (gain * Double(length - 1) + max(0, change)) / Double(length)
                loss = (loss * Double(length - 1) + max(0, -change)) / Double(length)
                result.append(level())
            }
        }
        return result
    }

    /// MACD (12, 26, 9) : l'écart entre deux moyennes exponentielles, sa moyenne, et leur différence.
    static func macd(_ values: [Double], fast: Int = 12, slow: Int = 26, signal: Int = 9) -> (line: [Double?], signal: [Double?], histogram: [Double?]) {
        let quick = ema(values, fast), wide = ema(values, slow)
        var line: [Double?] = []
        for index in values.indices {
            if let a = quick[index], let b = wide[index] { line.append(a - b) } else { line.append(nil) }
        }
        let known: [Double] = line.compactMap { $0 }
        let smoothed = ema(known, signal)
        let lead = line.count - known.count
        var signalLine: [Double?] = Array(repeating: nil, count: lead)
        signalLine.append(contentsOf: smoothed)
        var histogram: [Double?] = []
        for index in values.indices {
            if let a = line[index], let b = signalLine[index] { histogram.append(a - b) } else { histogram.append(nil) }
        }
        return (line, signalLine, histogram)
    }

    /// Bandes de Bollinger : la moyenne sur `length` séances, plus ou moins `width` écarts types.
    static func bollinger(_ values: [Double], _ length: Int = 20, width: Double = 2) -> (upper: [Double?], lower: [Double?]) {
        let middle = sma(values, length)
        var upper: [Double?] = [], lower: [Double?] = []
        for index in values.indices {
            guard let mean = middle[index] else {
                upper.append(nil)
                lower.append(nil)
                continue
            }
            var squares = 0.0
            for value in values[(index - length + 1)...index] { squares += (value - mean) * (value - mean) }
            let deviation = (squares / Double(length)).squareRoot()
            upper.append(mean + width * deviation)
            lower.append(mean - width * deviation)
        }
        return (upper, lower)
    }
}

/// Ce qu'un cours vient de faire, qui mérite un regard.
nonisolated struct TechnicalSignal: Identifiable, Equatable, Sendable {
    enum Side: String, Sendable { case buy, sell, watch }
    var date: String
    var side: Side
    var title: String
    var detail: String
    var id: String { date + "|" + title }
}

/// La lecture technique d'un titre ou d'un indice, à partir de ses cours de clôture.
nonisolated struct TechnicalReading: Sendable {
    enum Trend: String, Sendable {
        case up, down, flat, unknown

        var title: String {
            switch self {
            case .up: return "haussière"
            case .down: return "baissière"
            case .flat: return "indécise"
            case .unknown: return "trop peu de cours"
            }
        }
    }

    var count: Int
    var lastDate: String?
    var last: Double?
    var change: Double?
    var month: Double?
    var quarter: Double?
    var half: Double?
    var year: Double?
    var sma20: Double?
    var sma50: Double?
    var sma200: Double?
    var rsi: Double?
    var macd: Double?
    var macdSignal: Double?
    var upper: Double?
    var lower: Double?
    var high: Double?
    var low: Double?
    /// Repli depuis le plus haut d'un an, négatif ou nul.
    var drawdown: Double?
    /// Volatilité annualisée des variations quotidiennes.
    var volatility: Double?
    /// De −5 à +5 : ce qui est haussier moins ce qui est baissier, aujourd'hui.
    var score = 0
    var trend: Trend = .unknown
    /// Ce qui est haussier et ce qui est baissier aujourd'hui, en clair.
    var reasons: [String] = []
    /// Signaux des trente dernières séances, le plus récent d'abord.
    var signals: [TechnicalSignal] = []

    /// Performance sur `sessions` séances, ou nil si l'historique est trop court.
    private static func performance(_ values: [Double], _ sessions: Int) -> Double? {
        guard values.count > sessions, values[values.count - 1 - sessions] > 0 else { return nil }
        return values[values.count - 1] / values[values.count - 1 - sessions] - 1
    }

    /// +1 si le cours du jour dépasse tous ceux des 252 séances précédentes, −1 s'il est sous tous, 0 sinon.
    private static func extreme(_ values: [Double], _ index: Int) -> Int {
        guard index >= 252 else { return 0 }
        let before = values[(index - 252)..<index]
        if let top = before.max(), values[index] > top { return 1 }
        if let bottom = before.min(), values[index] < bottom { return -1 }
        return 0
    }

    /// La lecture d'un historique, mémorisée : les écrans la redemandent à chaque affichage pour chaque titre.
    init(points: [QuotePoint], window: Int = 30) {
        self = MarketMemo.shared.value("reading|" + String(window) + "|" + MarketMemo.print(points)) {
            TechnicalReading(computing: points, window: window)
        }
    }

    private init(computing points: [QuotePoint], window: Int) {
        let values: [Double] = points.map { $0.price }
        count = values.count
        guard let latest = values.last else { return }
        last = latest
        lastDate = points.last?.date
        change = TechnicalReading.performance(values, 1)
        month = TechnicalReading.performance(values, 21)
        quarter = TechnicalReading.performance(values, 63)
        half = TechnicalReading.performance(values, 126)
        year = TechnicalReading.performance(values, 252)

        let short = Indicators.sma(values, 20), middle = Indicators.sma(values, 50), long = Indicators.sma(values, 200)
        let strength = Indicators.rsi(values)
        let momentum = Indicators.macd(values)
        let bands = Indicators.bollinger(values)
        let end = values.count - 1
        sma20 = short[end]
        sma50 = middle[end]
        sma200 = long[end]
        rsi = strength[end]
        macd = momentum.line[end]
        macdSignal = momentum.signal[end]
        upper = bands.upper[end]
        lower = bands.lower[end]

        let recent = Array(values.suffix(252))
        high = recent.max()
        low = recent.min()
        if let high, high > 0 { drawdown = latest / high - 1 }
        if values.count > 20 {
            var moves: [Double] = []
            for index in max(1, values.count - 252)..<values.count where values[index - 1] > 0 {
                moves.append(values[index] / values[index - 1] - 1)
            }
            if moves.count > 1 {
                let mean = moves.reduce(0, +) / Double(moves.count)
                let variance = moves.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(moves.count - 1)
                volatility = variance.squareRoot() * (252.0).squareRoot()
            }
        }

        // L'état du jour : chaque critère connu compte pour ou contre.
        var total = 0, known = 0
        func judge(_ isUp: Bool?, _ up: String, _ down: String) {
            guard let isUp else { return }
            known += 1
            total += isUp ? 1 : -1
            reasons.append(isUp ? "+ " + up : "− " + down)
        }
        judge(sma200.map { latest > $0 }, "cours au-dessus de sa moyenne 200 séances", "cours sous sa moyenne 200 séances")
        judge(sma50.flatMap { a in sma200.map { a > $0 } }, "moyenne 50 au-dessus de la moyenne 200", "moyenne 50 sous la moyenne 200")
        judge(sma20.map { latest > $0 }, "cours au-dessus de sa moyenne 20 séances", "cours sous sa moyenne 20 séances")
        judge(macd.flatMap { a in macdSignal.map { a > $0 } }, "MACD au-dessus de son signal", "MACD sous son signal")
        judge(rsi.map { $0 > 50 }, "RSI au-dessus de 50", "RSI sous 50")
        score = total
        if known < 3 { trend = .unknown } else if total >= 3 { trend = .up } else if total <= -3 { trend = .down } else { trend = .flat }

        // Les signaux : un franchissement entre la veille et le jour, sur les dernières séances.
        var found: [TechnicalSignal] = []
        func crossed(_ before: (Double?, Double?), _ after: (Double?, Double?)) -> Int {
            guard let a0 = before.0, let b0 = before.1, let a1 = after.0, let b1 = after.1 else { return 0 }
            if a0 <= b0 && a1 > b1 { return 1 }
            if a0 >= b0 && a1 < b1 { return -1 }
            return 0
        }
        let start = max(1, values.count - window)
        if start <= end {
            for index in start...end {
                let date = points[index].date
                let price: (Double?, Double?) = (values[index - 1], values[index])
                switch crossed((middle[index - 1], long[index - 1]), (middle[index], long[index])) {
                case 1: found.append(TechnicalSignal(date: date, side: .buy, title: "Croix dorée", detail: "La moyenne 50 séances passe au-dessus de la moyenne 200."))
                case -1: found.append(TechnicalSignal(date: date, side: .sell, title: "Croix de la mort", detail: "La moyenne 50 séances passe sous la moyenne 200."))
                default: break
                }
                switch crossed((price.0, long[index - 1]), (price.1, long[index])) {
                case 1: found.append(TechnicalSignal(date: date, side: .buy, title: "Retour au-dessus de la moyenne 200", detail: "Le cours repasse au-dessus de sa tendance de fond."))
                case -1: found.append(TechnicalSignal(date: date, side: .sell, title: "Passage sous la moyenne 200", detail: "Le cours casse sa tendance de fond."))
                default: break
                }
                switch crossed((momentum.line[index - 1], momentum.signal[index - 1]), (momentum.line[index], momentum.signal[index])) {
                case 1: found.append(TechnicalSignal(date: date, side: .buy, title: "MACD haussier", detail: "Le MACD croise son signal à la hausse : l'élan repart."))
                case -1: found.append(TechnicalSignal(date: date, side: .sell, title: "MACD baissier", detail: "Le MACD croise son signal à la baisse : l'élan faiblit."))
                default: break
                }
                if let before = strength[index - 1], let now = strength[index] {
                    if before >= 30 && now < 30 {
                        found.append(TechnicalSignal(date: date, side: .watch, title: "RSI en survente", detail: "RSI sous 30 : la baisse est rapide, un rebond devient possible sans être acquis."))
                    } else if before < 30 && now >= 30 {
                        found.append(TechnicalSignal(date: date, side: .buy, title: "Sortie de survente", detail: "Le RSI repasse au-dessus de 30."))
                    } else if before <= 70 && now > 70 {
                        found.append(TechnicalSignal(date: date, side: .watch, title: "RSI en surachat", detail: "RSI au-dessus de 70 : la hausse est rapide, une pause devient possible."))
                    } else if before > 70 && now <= 70 {
                        found.append(TechnicalSignal(date: date, side: .sell, title: "Sortie de surachat", detail: "Le RSI repasse sous 70."))
                    }
                }
                if let floor = bands.lower[index], let previous = bands.lower[index - 1], values[index] < floor, values[index - 1] >= previous {
                    found.append(TechnicalSignal(date: date, side: .watch, title: "Sous la bande basse", detail: "Le cours sort par le bas de ses bandes de Bollinger : mouvement inhabituel."))
                }
                if let ceiling = bands.upper[index], let previous = bands.upper[index - 1], values[index] > ceiling, values[index - 1] <= previous {
                    found.append(TechnicalSignal(date: date, side: .watch, title: "Au-dessus de la bande haute", detail: "Le cours sort par le haut de ses bandes de Bollinger : mouvement inhabituel."))
                }
                // Plus haut ou plus bas d'un an : le jour où le cours y entre, pas chaque jour où il y reste.
                if index >= 253 {
                    let today = TechnicalReading.extreme(values, index), yesterday = TechnicalReading.extreme(values, index - 1)
                    if today == 1 && yesterday != 1 {
                        found.append(TechnicalSignal(date: date, side: .buy, title: "Plus haut d'un an", detail: "Le cours dépasse son sommet des 252 séances précédentes."))
                    }
                    if today == -1 && yesterday != -1 {
                        found.append(TechnicalSignal(date: date, side: .sell, title: "Plus bas d'un an", detail: "Le cours passe sous son creux des 252 séances précédentes."))
                    }
                }
            }
        }
        signals = found.reversed()
    }
}

/// Un indice de marché suivi.
nonisolated struct MarketIndex: Identifiable, Hashable, Sendable {
    var ticker: String
    var name: String
    var place: String
    var id: String { ticker }

    static let all: [MarketIndex] = [
        MarketIndex(ticker: "INDEX:^FCHI", name: "CAC 40", place: "Paris"),
        MarketIndex(ticker: "INDEX:^STOXX50E", name: "Euro Stoxx 50", place: "Zone euro"),
        MarketIndex(ticker: "INDEX:^GDAXI", name: "DAX", place: "Francfort"),
        MarketIndex(ticker: "INDEX:^FTSE", name: "FTSE 100", place: "Londres"),
        MarketIndex(ticker: "INDEX:^GSPC", name: "S&P 500", place: "New York"),
        MarketIndex(ticker: "INDEX:^IXIC", name: "Nasdaq Composite", place: "New York"),
        MarketIndex(ticker: "INDEX:^N225", name: "Nikkei 225", place: "Tokyo")
    ]

    static func isIndex(_ ticker: String) -> Bool { ticker.uppercased().hasPrefix("INDEX:") }

    /// L'indice auquel comparer un titre, d'après sa place de cotation (« AI.PA » ou « EPA:AI » : le CAC 40).
    /// Rien pour un indice.
    static func benchmark(for ticker: String) -> MarketIndex? {
        let code = ticker.uppercased()
        guard !isIndex(code) else { return nil }
        var place = ""
        if let colon = code.firstIndex(of: ":") {
            place = String(code[..<colon])
        } else if let dot = code.lastIndex(of: ".") {
            place = String(code[code.index(after: dot)...])
        }
        let symbol: String
        switch place {
        case "PA", "EPA": symbol = "^FCHI"
        case "DE", "F", "ETR", "FRA": symbol = "^GDAXI"
        case "L", "LON": symbol = "^FTSE"
        case "", "NASDAQ", "NYSE", "NYSEARCA", "NYSEAMERICAN": symbol = "^GSPC"
        default: symbol = "^STOXX50E"
        }
        return all.first { $0.ticker == "INDEX:" + symbol }
    }
}


/// Lectures de marché déjà calculées, par historique. Les mêmes historiques sont relus à chaque affichage
/// (liste des titres, fiche, graphique, règles rejouées) : chaque calcul n'est fait qu'une fois par historique.
nonisolated final class MarketMemo: @unchecked Sendable {
    static let shared = MarketMemo()

    nonisolated private final class Box<T> {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private let lock = NSLock()
    private var boxes: [String: AnyObject] = [:]

    /// Empreinte d'un historique : nombre de cours, premier et dernier jour, et tous les cours. Un cours qui
    /// change, s'ajoute ou disparaît donne une autre empreinte, donc un nouveau calcul.
    static func print(_ points: [QuotePoint]) -> String {
        var hasher = Hasher()
        for point in points { hasher.combine(point.price.bitPattern) }
        hasher.combine(points.first?.date)
        hasher.combine(points.last?.date)
        return String(points.count) + ":" + (points.last?.date ?? "") + ":" + String(hasher.finalize())
    }

    func value<T>(_ key: String, _ make: () -> T) -> T {
        lock.lock()
        let known = boxes[key] as? Box<T>
        lock.unlock()
        if let known { return known.value }
        let made = make()
        lock.lock()
        if boxes.count >= 3000 { boxes.removeAll() }
        boxes[key] = Box(made)
        lock.unlock()
        return made
    }
}
