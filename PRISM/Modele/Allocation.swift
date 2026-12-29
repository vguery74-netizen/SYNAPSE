//
//  Allocation.swift
//  PRISM
//
//  De quoi le portefeuille est fait : par titre, compte, nature, devise, place, secteur. Ce que
//  chaque ligne a rapporté, à quel point tout dépend de quelques titres, et comment répartir
//  un versement pour se rapprocher de la répartition voulue.
//

import Foundation

/// La nature d'un placement.
nonisolated enum AssetClass: String, CaseIterable, Sendable {
    case stock, fund, crypto, other

    var title: String {
        switch self {
        case .stock: return "Actions"
        case .fund: return "ETF et fonds"
        case .crypto: return "Cryptomonnaies"
        case .other: return "Autres"
        }
    }

    /// « CURRENCY:BTCEUR » dans Balance, « BTC-EUR » chez la source des cours.
    static func isCrypto(_ ticker: String) -> Bool {
        let code = ticker.uppercased()
        return code.hasPrefix("CURRENCY:") || code.hasSuffix("-EUR") || code.hasSuffix("-USD")
    }
}

/// L'enveloppe d'un compte : elle décide de l'impôt.
nonisolated enum Envelope: String, CaseIterable, Sendable {
    case pea, securities, insurance, crypto, other

    init(_ account: Account) {
        let text = ((account.assetType ?? "") + " " + account.name).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let words = Set(text.split(whereSeparator: { !$0.isLetter }).map(String.init))
        if words.contains("pea") { self = .pea }
        else if text.contains("crypto") || words.contains("bitcoin") { self = .crypto }
        else if text.contains("assurance") || words.contains("per") || text.contains("retraite") { self = .insurance }
        else if text.contains("titres") || words.contains("cto") { self = .securities }
        else { self = .other }
    }

    var title: String {
        switch self {
        case .pea: return "PEA"
        case .securities: return "Compte-titres"
        case .insurance: return "Assurance-vie et PER"
        case .crypto: return "Cryptomonnaies"
        case .other: return "Autre placement"
        }
    }
}

/// Ce que l'on sait d'un titre : une part vient de la source des cours, le secteur et la zone sont saisis.
nonisolated struct AssetInfo: Equatable, Sendable {
    var ticker: String
    /// EQUITY, ETF, MUTUALFUND, CRYPTOCURRENCY… tel qu'annoncé par la source.
    var kind: String?
    var currency: String?
    var exchange: String?
    var sector: String = ""
    var zone: String = ""

    var assetClass: AssetClass {
        if AssetClass.isCrypto(ticker) { return .crypto }
        switch (kind ?? "").uppercased() {
        case "EQUITY": return .stock
        case "ETF", "MUTUALFUND": return .fund
        case "CRYPTOCURRENCY": return .crypto
        default: return .other
        }
    }
}

nonisolated extension Database {
    var assetInfos: [String: AssetInfo] {
        var list: [String: AssetInfo] = [:]
        for record in otherSheets["InvInfo"]?.records ?? [] {
            guard let ticker = record["id"]?.text else { continue }
            list[ticker] = AssetInfo(ticker: ticker, kind: record["kind"]?.text, currency: record["currency"]?.text, exchange: record["exchange"]?.text,
                                     sector: record["sector"]?.text ?? "", zone: record["zone"]?.text ?? "")
        }
        return list
    }

    private static let infoColumns = ["id", "kind", "currency", "exchange", "sector", "zone"]

    /// Ce que dit la source des cours. Le secteur et la zone, saisis, ne sont pas touchés.
    mutating func learnInfo(ticker: String, kind: String?, currency: String?, exchange: String?) {
        let known = assetInfos[ticker]
        guard known?.kind != kind || known?.currency != currency || known?.exchange != exchange else { return }
        upsertRow(sheet: "InvInfo", columns: Database.infoColumns, id: ticker,
                  values: ["kind": kind.map { .string($0) } ?? .null, "currency": currency.map { .string($0) } ?? .null, "exchange": exchange.map { .string($0) } ?? .null])
    }

    mutating func setLabels(ticker: String, sector: String, zone: String) {
        upsertRow(sheet: "InvInfo", columns: Database.infoColumns, id: ticker,
                  values: ["sector": .string(sector.trimmingCharacters(in: .whitespaces)), "zone": .string(zone.trimmingCharacters(in: .whitespaces))])
    }

    /// Poids voulus, par titre, en proportion.
    var targetWeights: [String: Double] {
        var list: [String: Double] = [:]
        for record in otherSheets["InvTargets"]?.records ?? [] {
            if let ticker = record["id"]?.text, let weight = record["weight"]?.number, weight > 0 { list[ticker] = weight }
        }
        return list
    }

    mutating func setTarget(ticker: String, weight: Double) {
        if weight > 0 { upsertRow(sheet: "InvTargets", columns: ["id", "weight"], id: ticker, values: ["weight": .number(weight)]) } else { deleteRow(sheet: "InvTargets", id: ticker) }
    }
}

/// Une part de la répartition.
nonisolated struct AllocationSlice: Identifiable, Equatable, Sendable {
    var name: String
    var value: Double
    var share: Double
    var id: String { name }
}

/// Un titre, tous comptes confondus.
nonisolated struct TickerLine: Identifiable, Equatable, Sendable {
    var ticker: String
    var name: String
    var quantity: Double
    var cost: Double
    var value: Double
    var realized: Double
    var dividends: Double
    var price: Double?
    var id: String { ticker }
    /// Tout ce que le titre a rapporté : plus-value latente, ventes, dividendes.
    var gain: Double { (quantity > 0 ? value - cost : 0) + realized + dividends }
}

nonisolated enum AllocationView: String, CaseIterable, Identifiable, Sendable {
    case line, account, kind, currency, place, sector, zone
    var id: String { rawValue }
    var title: String {
        switch self {
        case .line: return "Titre"
        case .account: return "Compte"
        case .kind: return "Nature"
        case .currency: return "Devise"
        case .place: return "Place de cotation"
        case .sector: return "Secteur"
        case .zone: return "Zone"
        }
    }
}

nonisolated struct Allocation: Sendable {
    var lines: [TickerLine]
    var portfolios: [PortfolioAccount]
    var infos: [String: AssetInfo]
    var cash: Double

    init(portfolios: [PortfolioAccount], infos: [String: AssetInfo]) {
        self.portfolios = portfolios
        self.infos = infos
        cash = portfolios.reduce(0) { $0 + max(0, $1.cash) }
        var found: [String: TickerLine] = [:]
        for line in portfolios.flatMap({ $0.lines }) {
            var entry = found[line.holding.ticker] ?? TickerLine(ticker: line.holding.ticker, name: line.holding.name, quantity: 0, cost: 0, value: 0, realized: 0, dividends: 0, price: line.price)
            entry.quantity += line.position.quantity
            entry.cost += line.position.cost
            // Sans cours relevé, le titre compte pour son prix de revient : il ne disparaît pas de la répartition.
            entry.value += line.position.quantity > 0 ? (line.value ?? line.position.cost) : 0
            entry.realized += line.position.realized
            entry.dividends += line.position.dividends
            found[line.holding.ticker] = entry
        }
        lines = found.values.sorted { $0.value != $1.value ? $0.value > $1.value : $0.ticker < $1.ticker }
    }

    var held: [TickerLine] { lines.filter { $0.quantity > 0 } }
    var invested: Double { held.reduce(0) { $0 + $1.value } }
    var total: Double { invested + cash }

    func slices(_ view: AllocationView) -> [AllocationSlice] {
        var sums: [String: Double] = [:]
        if view == .account {
            for portfolio in portfolios { sums[portfolio.account.name, default: 0] += max(0, portfolio.value) }
        } else {
            for line in held {
                let info = infos[line.ticker] ?? AssetInfo(ticker: line.ticker)
                let name: String
                switch view {
                case .line: name = line.name
                case .kind: name = info.assetClass.title
                case .currency: name = info.currency ?? (AssetClass.isCrypto(line.ticker) ? "Crypto" : "Non connue")
                case .place: name = info.exchange ?? "Non connue"
                case .sector: name = info.sector.isEmpty ? "Non renseigné" : info.sector
                case .zone: name = info.zone.isEmpty ? "Non renseignée" : info.zone
                case .account: name = ""
                }
                sums[name, default: 0] += line.value
            }
            if cash > 0.004 { sums["Liquidités", default: 0] += cash }
        }
        let whole = sums.values.reduce(0, +)
        return sums.map { AllocationSlice(name: $0.key, value: $0.value, share: whole > 0 ? $0.value / whole : 0) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.name < $1.name }
    }

    /// Nombre de lignes égales qui donneraient la même concentration : 3 pour dix lignes veut dire que trois dominent.
    var effectiveCount: Double {
        guard invested > 0 else { return 0 }
        let squares = held.reduce(0) { $0 + ($1.value / invested) * ($1.value / invested) }
        return squares > 0 ? 1 / squares : 0
    }

    func topShare(_ count: Int) -> Double { invested > 0 ? held.prefix(count).reduce(0) { $0 + $1.value } / invested : 0 }

    /// Corrélation des variations quotidiennes entre les plus grosses lignes, sur un an de séances communes.
    static func correlations(_ tickers: [String], quotes: [String: [QuotePoint]], sessions: Int = 252) -> [[Double?]] {
        let series = tickers.map { ticker in Dictionary((quotes[ticker] ?? []).suffix(sessions * 2).map { ($0.date, $0.price) }, uniquingKeysWith: { _, new in new }) }
        return tickers.indices.map { a in
            tickers.indices.map { b -> Double? in
                if a == b { return 1 }
                let days = series[a].keys.filter { series[b][$0] != nil }.sorted().suffix(sessions + 1)
                guard days.count >= 60 else { return nil }
                var x: [Double] = [], y: [Double] = [], previous: String?
                for day in days {
                    if let previous, let a0 = series[a][previous], let a1 = series[a][day], let b0 = series[b][previous], let b1 = series[b][day], a0 > 0, b0 > 0 {
                        x.append(a1 / a0 - 1)
                        y.append(b1 / b0 - 1)
                    }
                    previous = day
                }
                return Statistics.correlation(x, y)
            }
        }
    }
}

/// Où placer un versement pour se rapprocher de la répartition voulue, sans rien vendre.
nonisolated struct Rebalance: Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        var ticker: String
        var name: String
        var current: Double
        var target: Double
        /// Titres entiers à acheter, sauf pour une crypto.
        var quantity: Double
        var amount: Double
        var after: Double
        var id: String { ticker }
    }

    var rows: [Row]
    var left: Double

    /// `targets` : poids voulus, ramenés à 100 % entre eux. `amount` : la somme à placer.
    init(lines: [TickerLine], targets: [String: Double], amount: Double) {
        let known = Dictionary(uniqueKeysWithValues: lines.map { ($0.ticker, $0) })
        let wanted = targets.filter { $0.value > 0 && known[$0.key] != nil }
        let sum = wanted.values.reduce(0, +)
        let value = wanted.keys.reduce(0.0) { $0 + (known[$1]?.value ?? 0) }
        let budget = max(0, amount), goal = value + budget
        guard sum > 0, goal > 0 else { rows = []; left = budget; return }
        var gaps: [String: Double] = [:]
        for (ticker, weight) in wanted { gaps[ticker] = max(0, weight / sum * goal - (known[ticker]?.value ?? 0)) }
        let need = gaps.values.reduce(0, +)
        var spent: [String: Double] = [:], bought: [String: Double] = [:], remaining = budget
        let order = wanted.keys.sorted { (gaps[$0] ?? 0) != (gaps[$1] ?? 0) ? (gaps[$0] ?? 0) > (gaps[$1] ?? 0) : $0 < $1 }
        for ticker in order {
            guard let price = known[ticker]?.price, price > 0, need > 0 else { continue }
            let part = min(remaining, (gaps[ticker] ?? 0) * min(1, budget / need))
            let count = AssetClass.isCrypto(ticker) ? part / price : (part / price + 1e-9).rounded(.down)
            bought[ticker] = count
            spent[ticker] = count * price
            remaining -= count * price
        }
        // Ce qui reste des arrondis : un titre de plus là où l'écart est le plus grand, tant que la somme suffit.
        for _ in 0..<500 {
            var next: String?, widest = 0.0
            for ticker in order where !AssetClass.isCrypto(ticker) {
                guard let price = known[ticker]?.price, price > 0, price <= remaining + 1e-9 else { continue }
                let gap: Double = (gaps[ticker] ?? 0) - (spent[ticker] ?? 0)
                if gap > price / 2, gap > widest { next = ticker; widest = gap }
            }
            guard let next, let price = known[next]?.price else { break }
            bought[next, default: 0] += 1
            spent[next, default: 0] += price
            remaining -= price
        }
        let after = value + budget - remaining
        rows = order.map { ticker in
            let line = known[ticker], held = line?.value ?? 0
            return Row(ticker: ticker, name: line?.name ?? ticker, current: value > 0 ? held / value : 0, target: (wanted[ticker] ?? 0) / sum,
                       quantity: bought[ticker] ?? 0, amount: spent[ticker] ?? 0, after: after > 0 ? (held + (spent[ticker] ?? 0)) / after : 0)
        }
        left = max(0, remaining)
    }
}
