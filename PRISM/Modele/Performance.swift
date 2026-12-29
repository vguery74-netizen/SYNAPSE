//
//  Performance.swift
//  PRISM
//
//  Ce qu'a vraiment rapporté un portefeuille, jour par jour : la part des versements est
//  séparée de celle des marchés. Rendement pondéré par le temps (celui que l'on compare à un
//  indice), rendement pondéré par l'argent (celui de vos versements), pertes maximales,
//  volatilité, comparaison à un indice. Tout est calculé sur les cours de clôture relevés.
//

import Foundation

/// La valeur d'un portefeuille à la clôture d'un jour.
nonisolated struct PerformanceDay: Identifiable, Equatable, Sendable {
    var date: String
    var value: Double
    /// Argent entré (positif) ou sorti (négatif) ce jour-là.
    var flow: Double
    /// Versements moins retraits depuis le début.
    var invested: Double
    /// 100 au départ, puis multiplié chaque jour par la seule variation des marchés.
    var index: Double
    var id: String { date }
}

/// Une baisse depuis un sommet.
nonisolated struct Drawdown: Equatable, Sendable {
    /// Négative ou nulle.
    var depth: Double
    var peak: String
    var trough: String
    /// Le jour où le sommet a été retrouvé ; nil si ce n'est pas encore le cas.
    var recovery: String?
}

nonisolated struct RiskReport: Equatable, Sendable {
    /// Amplitude habituelle ramenée à l'année.
    var volatility: Double?
    /// Rendement annualisé divisé par la volatilité.
    var efficiency: Double?
    var worst: Drawdown?
    /// Baisse en cours depuis le dernier sommet, négative ou nulle.
    var current: Double
    /// Perte d'une séance dépassée une fois sur vingt.
    var valueAtRisk: Double?
    var bestDay: QuotePoint?
    var worstDay: QuotePoint?
}

/// Le portefeuille face à un indice, sur la même durée.
nonisolated struct BenchmarkReport: Equatable, Sendable {
    /// L'indice ramené à 100 le premier jour, aux mêmes dates que le portefeuille.
    var index: [QuotePoint]
    var portfolioReturn: Double
    var benchmarkReturn: Double
    /// Ce que vaudraient les mêmes versements, placés sur l'indice aux mêmes dates.
    var sameDeposits: Double?
    /// Sensibilité aux mouvements de l'indice, et corrélation avec lui.
    var beta: Double?
    var correlation: Double?
}

nonisolated struct PerformanceReport: Sendable {
    enum Span: String, CaseIterable, Identifiable, Sendable {
        case month, quarter, yearToDate, year, threeYears, fiveYears, all
        var id: String { rawValue }
        var title: String {
            switch self {
            case .month: return "1 mois"
            case .quarter: return "3 mois"
            case .yearToDate: return "Cette année"
            case .year: return "1 an"
            case .threeYears: return "3 ans"
            case .fiveYears: return "5 ans"
            case .all: return "Depuis le début"
            }
        }
    }

    var days: [PerformanceDay]
    /// Achats sans versement enregistré : comptés comme versés le jour même.
    var impliedDeposits: Double
    /// Ajustements de liquidités saisis à la main, comptés comme présents dès le départ.
    var adjustments: Double
    /// Entrées et sorties d'argent datées, pour le rendement pondéré par l'argent.
    var flows: [QuotePoint]

    var first: PerformanceDay? { days.first }
    var last: PerformanceDay? { days.last }
    /// Gain total : valeur du jour moins l'argent versé net.
    var gain: Double { (last?.value ?? 0) - (last?.invested ?? 0) }

    // MARK: Construction

    /// `accounts` : les comptes suivis titre par titre. `flows` : leurs versements et retraits.
    init(accounts: [Account], flows: [Flow], trades: [Trade], quotes: [String: [QuotePoint]], adjustments: [String: Double], today: String) {
        let ids = Set(accounts.map { $0.id })
        let ownTrades = trades.filter { ids.contains($0.accountID) && $0.date <= today && $0.date.count == 10 }
        let ownFlows = flows.filter { ids.contains($0.accountID) && $0.date <= today && $0.date.count == 10 }
        var firstDay: [String: String] = [:]
        for (account, date) in ownTrades.map({ ($0.accountID, $0.date) }) + ownFlows.map({ ($0.accountID, $0.date) }) {
            firstDay[account] = min(firstDay[account] ?? date, date)
        }
        self.adjustments = adjustments.reduce(0) { ids.contains($1.key) ? $0 + $1.value : $0 }
        guard let start = firstDay.values.min() else {
            days = []; impliedDeposits = 0; self.flows = []
            return
        }

        // L'argent apporté chaque jour, par compte. Le solde de départ et l'ajustement comptent dès le premier jour du compte.
        var deposits: [String: [String: Double]] = [:]
        for flow in ownFlows { deposits[flow.date, default: [:]][flow.accountID, default: 0] += flow.isIncome ? flow.amount : -flow.amount }
        for account in accounts {
            guard let day = firstDay[account.id] else { continue }
            let opening = account.start + (adjustments[account.id] ?? 0)
            if abs(opening) > 0.004 { deposits[day, default: [:]][account.id, default: 0] += opening }
        }
        let tradesByDay = Dictionary(grouping: ownTrades, by: { $0.date })
        let tickers = Set(ownTrades.map { $0.ticker }).sorted()
        let series = tickers.map { quotes[$0] ?? [] }
        let hasListed = tickers.contains { !AssetClass.isCrypto($0) }

        // Les jours utiles : ceux où un cours a été relevé, ceux où quelque chose s'est passé, et aujourd'hui.
        var calendar: Set<String> = []
        for (position, points) in series.enumerated() {
            let skipsWeekends = hasListed && AssetClass.isCrypto(tickers[position])
            for point in points where point.date >= start && point.date <= today {
                if skipsWeekends, PerformanceReport.isWeekend(point.date) { continue }
                calendar.insert(point.date)
            }
        }
        calendar.formUnion(tradesByDay.keys)
        calendar.formUnion(deposits.keys)
        calendar.insert(today)

        var quantity = Array(repeating: 0.0, count: tickers.count)
        var price = Array(repeating: 0.0, count: tickers.count)
        var cursor = Array(repeating: 0, count: tickers.count)
        let position = Dictionary(uniqueKeysWithValues: tickers.enumerated().map { ($0.element, $0.offset) })
        var cash: [String: Double] = [:], owed: [String: Double] = [:]
        var result: [PerformanceDay] = [], dated: [QuotePoint] = []
        var previous = 0.0, invested = 0.0, index = 100.0, implied = 0.0
        result.reserveCapacity(calendar.count)

        for date in calendar.sorted() {
            // D'abord ce que le marché a fait de ce qui était déjà placé, avant tout mouvement du jour.
            var before = cash.values.reduce(0, +)
            for slot in tickers.indices {
                while cursor[slot] < series[slot].count, series[slot][cursor[slot]].date <= date {
                    price[slot] = series[slot][cursor[slot]].price
                    cursor[slot] += 1
                }
                before += quantity[slot] * price[slot]
            }
            if previous > 0.01, before >= 0 { index *= before / previous }
            var flow = 0.0
            for (account, amount) in deposits[date] ?? [:] {
                var added = amount
                // Un versement enregistré après l'achat qu'il a payé ne compte pas deux fois.
                if added > 0, let debt = owed[account], debt > 0 {
                    let repaid = min(debt, added)
                    owed[account] = debt - repaid
                    implied -= repaid
                    added -= repaid
                }
                cash[account, default: 0] += added
                flow += added
            }
            for trade in tradesByDay[date] ?? [] {
                guard let slot = position[trade.ticker] else { continue }
                switch trade.type {
                case "buy":
                    quantity[slot] += trade.quantity
                    cash[trade.accountID, default: 0] -= trade.quantity * trade.price + trade.fees
                    if price[slot] == 0 { price[slot] = trade.price }
                case "sell":
                    quantity[slot] = max(0, quantity[slot] - trade.quantity)
                    if quantity[slot] < 1e-9 { quantity[slot] = 0 }
                    cash[trade.accountID, default: 0] += trade.quantity * trade.price - trade.fees
                case "div": cash[trade.accountID, default: 0] += trade.amount
                case "fee": cash[trade.accountID, default: 0] -= trade.amount
                default: break
                }
            }
            for (account, amount) in cash where amount < -0.004 {
                owed[account, default: 0] += -amount
                implied += -amount
                flow += -amount
                cash[account] = 0
            }
            var value = cash.values.reduce(0, +)
            for slot in tickers.indices { value += quantity[slot] * price[slot] }
            // Ensuite les ordres du jour : frais, dividendes, écart entre le prix payé et la clôture.
            let base = before + flow
            if base > 0.01, value >= 0 { index *= value / base }
            if index <= 0 { index = 1e-9 }
            invested += flow
            if abs(flow) > 0.004 { dated.append(QuotePoint(date: date, price: flow)) }
            result.append(PerformanceDay(date: date, value: value, flow: flow, invested: invested, index: index))
            previous = value
        }
        days = result
        impliedDeposits = max(0, implied)
        self.flows = dated
    }

    private static func isWeekend(_ iso: String) -> Bool { Dates.daysBetween(Dates.monday(of: iso), iso) >= 5 }

    // MARK: Rendements

    /// Le premier jour d'une durée ; nil si le portefeuille est plus jeune.
    func start(of span: Span) -> String? {
        guard let first, let last else { return nil }
        let day: String
        switch span {
        case .month: day = Dates.addDays(last.date, -30)
        case .quarter: day = Dates.addDays(last.date, -91)
        case .yearToDate: day = String((Int(last.date.prefix(4)) ?? 2000) - 1) + "-12-31"
        case .year: day = Dates.addDays(last.date, -365)
        case .threeYears: day = Dates.addDays(last.date, -1096)
        case .fiveYears: day = Dates.addDays(last.date, -1826)
        case .all: return first.date
        }
        // Cette année se mesure depuis l'ouverture si le portefeuille est né dans l'année.
        if day < first.date { return span == .yearToDate ? first.date : nil }
        return day
    }

    /// Rendement pondéré par le temps sur une durée, en proportion.
    func timeWeighted(_ span: Span) -> Double? {
        guard let last, days.count > 1, let from = start(of: span) else { return nil }
        // Depuis le début : l'indice part de 100 avant le premier jour, dont les frais comptent.
        let base: Double = span == .all || from == first?.date ? 100 : (days.last { $0.date <= from }?.index ?? 100)
        return base > 0 ? last.index / base - 1 : nil
    }

    /// Le même, ramené à l'année ; nil sous un an, où il ne voudrait rien dire.
    func annualized(_ span: Span) -> Double? {
        guard let total = timeWeighted(span), let from = start(of: span), let last else { return nil }
        let length = Dates.daysBetween(from, last.date)
        guard length >= 365, total > -1 else { return nil }
        return pow(1 + total, 365.25 / Double(length)) - 1
    }

    /// Rendement annuel pondéré par l'argent : le taux qui, appliqué à chaque versement depuis sa date, donne la
    /// valeur d'aujourd'hui. Nil sous un an.
    var moneyWeighted: Double? {
        guard let first, let last, Dates.daysBetween(first.date, last.date) >= 365, last.value > 0 else { return nil }
        return PerformanceReport.internalRate(flows.map { ($0.date, -$0.price) } + [(last.date, last.value)])
    }

    /// Taux annuel qui annule la somme actualisée des montants datés ; nil s'il n'existe pas entre −99,9 % et +1000 %.
    static func internalRate(_ amounts: [(date: String, amount: Double)]) -> Double? {
        guard let origin = amounts.map({ $0.date }).min(), amounts.contains(where: { $0.amount > 0 }), amounts.contains(where: { $0.amount < 0 }) else { return nil }
        let dated = amounts.map { (Double(Dates.daysBetween(origin, $0.date)) / 365.25, $0.amount) }
        func present(_ rate: Double) -> Double { dated.reduce(0) { $0 + $1.1 * pow(1 + rate, -$1.0) } }
        var low = -0.999, high = 10.0
        let atLow = present(low), atHigh = present(high)
        guard atLow.isFinite, atHigh.isFinite, atLow * atHigh <= 0 else { return nil }
        for _ in 0..<200 {
            let middle = (low + high) / 2, value = present(middle)
            if value * atLow > 0 { low = middle } else { high = middle }
            if high - low < 1e-10 { break }
        }
        return (low + high) / 2
    }

    /// Rendement de chaque mois, par année : « 2026 » puis douze cases, vides quand le portefeuille n'existait pas.
    var monthly: [(year: String, months: [Double?], total: Double)] {
        var closing: [String: Double] = [:]
        for day in days { closing[Dates.month(of: day.date)] = day.index }
        var years: [String: [Double?]] = [:]
        var previous = 100.0
        for month in closing.keys.sorted() {
            guard let level = closing[month], let number = Int(month.suffix(2)), (1...12).contains(number) else { continue }
            years[String(month.prefix(4)), default: Array(repeating: nil, count: 12)][number - 1] = level / previous - 1
            previous = level
        }
        return years.keys.sorted(by: >).map { year in
            let months = years[year] ?? []
            return (year, months, months.reduce(1.0) { $0 * (1 + ($1 ?? 0)) } - 1)
        }
    }

    // MARK: Risque

    /// Variations d'un jour à l'autre depuis une date.
    private func returns(from start: String) -> [QuotePoint] {
        var list: [QuotePoint] = []
        for index in days.indices.dropFirst() where days[index].date > start && days[index - 1].index > 0 {
            list.append(QuotePoint(date: days[index].date, price: days[index].index / days[index - 1].index - 1))
        }
        return list
    }

    static func worstDrawdown(_ points: [QuotePoint]) -> Drawdown? {
        guard let first = points.first else { return nil }
        var peak = first, worst = Drawdown(depth: 0, peak: first.date, trough: first.date, recovery: first.date), level = 0.0
        for point in points {
            if point.price >= peak.price {
                if worst.depth < 0, worst.recovery == nil, point.price >= level { worst.recovery = point.date }
                peak = point
            } else if point.price / peak.price - 1 < worst.depth {
                worst = Drawdown(depth: point.price / peak.price - 1, peak: peak.date, trough: point.date, recovery: nil)
                level = peak.price
            }
        }
        return worst.depth < 0 ? worst : nil
    }

    func risk(_ span: Span) -> RiskReport? {
        guard let from = start(of: span), let last, days.count > 2 else { return nil }
        let moves = returns(from: from)
        let points = days.filter { $0.date >= from }.map { QuotePoint(date: $0.date, price: $0.index) }
        let top = points.map { $0.price }.max() ?? last.index
        var report = RiskReport(worst: PerformanceReport.worstDrawdown(points), current: top > 0 ? min(0, last.index / top - 1) : 0)
        report.bestDay = moves.max { $0.price < $1.price }
        report.worstDay = moves.min { $0.price < $1.price }
        // Moins d'un mois de séances ne dit rien de l'amplitude habituelle.
        if moves.count >= 20 {
            let values = moves.map { $0.price }
            let years = max(1.0 / 365.25, Double(Dates.daysBetween(from, last.date)) / 365.25)
            let perYear = min(366, max(200, Double(values.count) / years))
            report.volatility = Statistics.deviation(values) * perYear.squareRoot()
            if let yearly = annualized(span), let volatility = report.volatility, volatility > 0 { report.efficiency = yearly / volatility }
        }
        if moves.count >= 100 { report.valueAtRisk = min(0, Statistics.quantile(moves.map { $0.price }, 0.05)) }
        return report
    }

    // MARK: Indice de comparaison

    func compare(to quotes: [QuotePoint], span: Span) -> BenchmarkReport? {
        guard let from = start(of: span), let total = timeWeighted(span), let origin = quotes.last(where: { $0.date <= from }) ?? quotes.first,
              origin.price > 0, origin.date <= Dates.addDays(from, 7) else { return nil }
        let shown = days.filter { $0.date >= from }
        var cursor = 0, level = origin.price
        var levels: [Double] = [], line: [QuotePoint] = []
        for day in shown {
            while cursor < quotes.count, quotes[cursor].date <= day.date { if quotes[cursor].date >= origin.date { level = quotes[cursor].price }; cursor += 1 }
            levels.append(level)
            line.append(QuotePoint(date: day.date, price: level / origin.price * 100))
        }
        guard let end = levels.last else { return nil }
        // Les mêmes sommes, aux mêmes dates, placées sur l'indice.
        var units = 0.0
        if span == .all { for (day, price) in zip(shown, levels) where price > 0 { units += day.flow / price } }
        var mine: [Double] = [], its: [Double] = []
        for index in shown.indices.dropFirst() where shown[index - 1].index > 0 && levels[index - 1] > 0 {
            let other = levels[index] / levels[index - 1] - 1
            if other == 0 { continue }
            mine.append(shown[index].index / shown[index - 1].index - 1)
            its.append(other)
        }
        let isEnough = mine.count >= 60
        return BenchmarkReport(index: line, portfolioReturn: total, benchmarkReturn: end / origin.price - 1,
                               sameDeposits: span == .all && units > 0 ? units * end : nil,
                               beta: isEnough ? Statistics.beta(mine, its) : nil, correlation: isEnough ? Statistics.correlation(mine, its) : nil)
    }
}

nonisolated enum Statistics {
    static func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }

    static func deviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let center = mean(values)
        return (values.reduce(0) { $0 + ($1 - center) * ($1 - center) } / Double(values.count - 1)).squareRoot()
    }

    static func covariance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, a.count > 1 else { return 0 }
        let x = mean(a), y = mean(b)
        return zip(a, b).reduce(0) { $0 + ($1.0 - x) * ($1.1 - y) } / Double(a.count - 1)
    }

    static func beta(_ a: [Double], _ market: [Double]) -> Double? {
        let spread = covariance(market, market)
        return spread > 0 ? covariance(a, market) / spread : nil
    }

    static func correlation(_ a: [Double], _ b: [Double]) -> Double? {
        let spread = deviation(a) * deviation(b)
        return spread > 0 ? max(-1, min(1, covariance(a, b) / spread)) : nil
    }

    /// Le niveau sous lequel tombe la part donnée des valeurs.
    static func quantile(_ values: [Double], _ share: Double) -> Double {
        let sorted = values.sorted()
        guard let last = sorted.last else { return 0 }
        let place = max(0, min(1, share)) * Double(sorted.count - 1), low = Int(place)
        return low + 1 < sorted.count ? sorted[low] + (sorted[low + 1] - sorted[low]) * (place - Double(low)) : last
    }
}
