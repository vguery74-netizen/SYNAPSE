//
//  Gains.swift
//  PRISM
//
//  Ce qui est encaissé : ventes et dividendes, année par année et enveloppe par enveloppe, avec
//  une estimation de l'impôt. Les documents du courtier (IFU) font foi : ces chiffres servent à
//  les vérifier et à prévoir, pas à les remplacer.
//

import Foundation

/// Une vente, avec le prix de revient moyen de ce qui a été vendu.
nonisolated struct SaleRecord: Identifiable, Equatable, Sendable {
    var id: String
    var date: String
    var accountID: String
    var ticker: String
    var quantity: Double
    /// Encaissé, frais déduits.
    var proceeds: Double
    var cost: Double
    var gain: Double { proceeds - cost }

    /// Les ventes, dans l'ordre. Même règle que les positions : prix de revient moyen, frais d'achat compris.
    static func all(_ trades: [Trade]) -> [SaleRecord] {
        let ordered = trades.enumerated().sorted { $0.element.date != $1.element.date ? $0.element.date < $1.element.date : $0.offset < $1.offset }.map { $0.element }
        var held: [String: (quantity: Double, cost: Double)] = [:]
        var sales: [SaleRecord] = []
        for trade in ordered where trade.type == "buy" || trade.type == "sell" {
            let key = trade.accountID + "|" + trade.ticker
            var line = held[key] ?? (0, 0)
            if trade.type == "buy" {
                line.quantity += trade.quantity
                line.cost += trade.quantity * trade.price + trade.fees
            } else {
                let sold = min(trade.quantity, line.quantity)
                let cost = line.quantity > 0 ? line.cost / line.quantity * sold : 0
                sales.append(SaleRecord(id: trade.id, date: trade.date, accountID: trade.accountID, ticker: trade.ticker, quantity: sold, proceeds: sold * trade.price - trade.fees, cost: cost))
                line.quantity -= sold
                line.cost -= cost
                if line.quantity < 1e-9 { line = (0, 0) }
            }
            held[key] = line
        }
        return sales
    }
}

/// Une vente de cryptomonnaie, au sens de l'article 150 VH bis du code général des impôts.
nonisolated struct CryptoSale: Identifiable, Equatable, Sendable {
    var id: String
    var date: String
    /// Prix de cession, frais non déduits.
    var price: Double
    var fees: Double
    /// Valeur de toutes les cryptomonnaies juste avant la vente.
    var portfolio: Double
    /// Prix total d'acquisition, net des fractions déjà utilisées.
    var acquisition: Double
    var used: Double { portfolio > 0 ? acquisition * min(1, price / portfolio) : acquisition }
    var gain: Double { price - fees - used }

    /// La plus-value se calcule sur l'ensemble du portefeuille, pas crypto par crypto.
    static func all(_ trades: [Trade], quotes: [String: [QuotePoint]]) -> [CryptoSale] {
        let ordered = trades.enumerated().filter { $0.element.type == "buy" || $0.element.type == "sell" }
            .sorted { $0.element.date != $1.element.date ? $0.element.date < $1.element.date : $0.offset < $1.offset }.map { $0.element }
        var held: [String: Double] = [:], last: [String: Double] = [:], acquisition = 0.0
        var sales: [CryptoSale] = []
        for trade in ordered {
            last[trade.ticker] = trade.price
            if trade.type == "buy" {
                held[trade.ticker, default: 0] += trade.quantity
                acquisition += trade.quantity * trade.price + trade.fees
                continue
            }
            var value = 0.0
            for (ticker, quantity) in held where quantity > 0 {
                let price = ticker == trade.ticker ? trade.price : (quotes[ticker]?.last { $0.date <= trade.date }?.price ?? last[ticker] ?? 0)
                value += quantity * price
            }
            let sold = min(trade.quantity, held[trade.ticker] ?? 0)
            guard sold > 0 else { continue }
            let sale = CryptoSale(id: trade.id, date: trade.date, price: sold * trade.price, fees: trade.fees, portfolio: value, acquisition: acquisition)
            sales.append(sale)
            acquisition = max(0, acquisition - sale.used)
            held[trade.ticker, default: 0] -= sold
        }
        return sales
    }
}

/// Taux du prélèvement forfaitaire unique : impôt et prélèvements sociaux.
nonisolated struct FlatTax: Equatable, Sendable {
    var income = 0.128
    var social: Double
    var total: Double { income + social }

    /// 17,2 % de prélèvements sociaux jusqu'aux revenus de 2025, 18,6 % depuis ceux de 2026. Un taux futur n'est pas connu.
    init(year: Int) { social = year >= 2026 ? 0.186 : 0.172 }
    /// Dernière année dont le taux a été vérifié.
    static let checked = 2026
    /// En dessous de ce total de ventes dans l'année, les cryptomonnaies ne sont pas imposées.
    static let cryptoThreshold = 305.0
}

/// Une année dans une enveloppe.
nonisolated struct YearGains: Identifiable, Equatable, Sendable {
    var year: Int
    var envelope: Envelope
    var sales = 0.0
    var gains = 0.0
    var losses = 0.0
    var dividends = 0.0
    var fees = 0.0
    /// Moins-values des dix années précédentes utilisées cette année (compte-titres seulement).
    var carried = 0.0
    var id: String { "\(year)|" + envelope.rawValue }
    var net: Double { gains - losses }

    /// L'impôt estimé, ou nil quand il ne se calcule pas ici (assurance-vie, PER, compte non reconnu).
    var estimate: Double? {
        let tax = FlatTax(year: year)
        switch envelope {
        case .pea: return 0
        case .securities: return max(0, net - carried) * tax.total + max(0, dividends) * tax.total
        case .crypto: return sales <= FlatTax.cryptoThreshold ? 0 : max(0, net) * tax.total
        case .insurance, .other: return nil
        }
    }
}

nonisolated enum GainsReport {
    /// Toutes les années, la plus récente d'abord.
    static func years(trades: [Trade], accounts: [Account], quotes: [String: [QuotePoint]]) -> [YearGains] {
        let envelopes = Dictionary(accounts.map { ($0.id, Envelope($0)) }, uniquingKeysWith: { first, _ in first })
        var table: [String: YearGains] = [:]
        func change(_ date: String, _ envelope: Envelope, _ work: (inout YearGains) -> Void) {
            guard let year = Int(date.prefix(4)) else { return }
            var entry = table["\(year)|" + envelope.rawValue] ?? YearGains(year: year, envelope: envelope)
            work(&entry)
            table[entry.id] = entry
        }
        for sale in SaleRecord.all(trades) {
            guard let envelope = envelopes[sale.accountID], envelope != .crypto else { continue }
            change(sale.date, envelope) { $0.sales += sale.proceeds; if sale.gain >= 0 { $0.gains += sale.gain } else { $0.losses -= sale.gain } }
        }
        for sale in CryptoSale.all(trades.filter { envelopes[$0.accountID] == .crypto }, quotes: quotes) {
            change(sale.date, .crypto) { $0.sales += sale.price; if sale.gain >= 0 { $0.gains += sale.gain } else { $0.losses -= sale.gain } }
        }
        for trade in trades {
            guard let envelope = envelopes[trade.accountID] else { continue }
            switch trade.type {
            case "div": change(trade.date, envelope) { $0.dividends += trade.amount }
            case "fee": change(trade.date, envelope) { $0.fees += trade.amount }
            default: if trade.fees > 0 { change(trade.date, envelope) { $0.fees += trade.fees } }
            }
        }
        // Les moins-values d'un compte-titres s'imputent sur les gains de même nature des dix années suivantes, les plus anciennes d'abord.
        var stock: [(year: Int, left: Double)] = []
        for year in table.values.filter({ $0.envelope == .securities }).map({ $0.year }).sorted() {
            let key = "\(year)|" + Envelope.securities.rawValue
            guard var entry = table[key] else { continue }
            stock.removeAll { year - $0.year > 10 || $0.left < 0.005 }
            if entry.net < 0 {
                stock.append((year, -entry.net))
            } else {
                var room = entry.net
                for index in stock.indices where room > 0 {
                    let used = min(room, stock[index].left)
                    stock[index].left -= used
                    room -= used
                    entry.carried += used
                }
            }
            table[key] = entry
        }
        return table.values.sorted { $0.year != $1.year ? $0.year > $1.year : $0.envelope.rawValue < $1.envelope.rawValue }
    }

    /// Le tableau des ventes et dividendes d'une année, à ouvrir dans un tableur.
    static func csv(year: Int, trades: [Trade], accounts: [Account], names: [String: String]) -> String {
        func cell(_ text: String) -> String {
            // Un texte qui commence par « = », « + », « - » ou « @ » serait pris pour une formule par le tableur.
            let safe = text.first.map { "=+-@".contains($0) } == true ? "'" + text : text
            return safe.contains(where: { ";\"\n".contains($0) }) ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
        }
        func number(_ value: Double) -> String { String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",") }
        let accountNames = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var rows: [(String, String)] = []
        let prefix = String(year)
        for sale in SaleRecord.all(trades) where sale.date.hasPrefix(prefix) {
            rows.append((sale.date, [sale.date, cell(accountNames[sale.accountID] ?? ""), "Vente", cell(names[sale.ticker] ?? sale.ticker), cell(sale.ticker),
                                     String(sale.quantity).replacingOccurrences(of: ".", with: ","), number(sale.proceeds), number(sale.cost), number(sale.gain)].joined(separator: ";")))
        }
        for trade in trades where trade.type == "div" && trade.date.hasPrefix(prefix) {
            rows.append((trade.date, [trade.date, cell(accountNames[trade.accountID] ?? ""), "Dividende", cell(names[trade.ticker] ?? trade.ticker), cell(trade.ticker), "", number(trade.amount), "", ""].joined(separator: ";")))
        }
        let sorted = rows.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }.map { $0.1 }
        return (["Date;Compte;Nature;Titre;Code;Quantité;Encaissé;Prix de revient;Plus-value"] + sorted).joined(separator: "\n") + "\n"
    }
}

// MARK: Dividendes

/// Un détachement annoncé par la source des cours, rapproché de ce qui a été enregistré.
nonisolated struct DividendDue: Identifiable, Equatable, Sendable {
    var accountID: String
    var ticker: String
    var name: String
    /// Jour du détachement.
    var date: String
    var quantity: Double
    var perShare: Double
    /// L'ordre « dividende » qui lui correspond ; nil s'il manque.
    var tradeID: String?
    var amount: Double { (quantity * perShare * 100).rounded() / 100 }
    var id: String { accountID + "|" + ticker + "|" + date }
}

nonisolated extension Database {
    /// Dividendes par titre et par action, en euros, tels qu'annoncés par la source des cours.
    var announcedDividends: [String: [QuotePoint]] {
        var list: [String: [QuotePoint]] = [:]
        for record in otherSheets["InvDividends"]?.records ?? [] {
            guard let ticker = record["id"]?.text, case .string(let data)? = record["data"] else { continue }
            list[ticker] = QuoteArchive.decode(data)
        }
        return list
    }

    mutating func mergeDividends(_ fetched: [String: [QuotePoint]]) {
        let known = announcedDividends
        for (ticker, points) in fetched where !points.isEmpty {
            var days = Dictionary((known[ticker] ?? []).map { ($0.date, $0.price) }, uniquingKeysWith: { _, new in new })
            for point in points { days[point.date] = point.price }
            let merged = days.keys.sorted().map { QuotePoint(date: $0, price: days[$0] ?? 0) }
            if merged != known[ticker] { upsertRow(sheet: "InvDividends", columns: ["id", "data"], id: ticker, values: ["data": .string(QuoteArchive.encode(merged))]) }
        }
    }

    /// Détachements que l'on ne veut plus voir signalés comme manquants.
    var ignoredDividends: Set<String> { Set((meta("dividendsIgnored")?.items ?? []).compactMap { $0.text }) }

    mutating func ignoreDividend(_ id: String) { setMeta("dividendsIgnored", .array(ignoredDividends.union([id]).sorted().map { .string($0) })) }
}

nonisolated enum DividendReport {
    /// Quantité détenue à l'ouverture d'un jour.
    static func quantity(_ trades: [Trade], before date: String) -> Double {
        max(0, trades.reduce(0) { total, trade in
            guard trade.date < date else { return total }
            return trade.type == "buy" ? total + trade.quantity : (trade.type == "sell" ? total - trade.quantity : total)
        })
    }

    /// Les détachements qui concernaient des titres détenus, du plus récent au plus ancien.
    static func dues(portfolios: [PortfolioAccount], announced: [String: [QuotePoint]], ignored: Set<String> = []) -> [DividendDue] {
        var list: [DividendDue] = []
        for portfolio in portfolios {
            for line in portfolio.lines {
                let events = announced[line.holding.ticker] ?? []
                guard !events.isEmpty, let first = line.trades.map({ $0.date }).min() else { continue }
                var received = line.trades.filter { $0.type == "div" }.sorted { $0.date < $1.date }
                for event in events where event.date > first {
                    let held = quantity(line.trades, before: event.date)
                    guard held > 0 else { continue }
                    var due = DividendDue(accountID: portfolio.id, ticker: line.holding.ticker, name: line.holding.name, date: event.date, quantity: held, perShare: event.price)
                    // Le paiement suit le détachement de quelques jours à quelques semaines.
                    if let index = received.firstIndex(where: { $0.date >= Dates.addDays(event.date, -5) && $0.date <= Dates.addDays(event.date, 60) }) { due.tradeID = received.remove(at: index).id }
                    if due.tradeID == nil, ignored.contains(due.id) { continue }
                    list.append(due)
                }
            }
        }
        return list.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
    }

    /// Ce que verseraient les titres détenus dans les douze mois, si chacun reversait la même chose que dans les douze derniers.
    static func forecast(lines: [TickerLine], announced: [String: [QuotePoint]], today: String) -> [QuotePoint] {
        var months: [String: Double] = [:]
        let since = Dates.addDays(today, -365)
        for line in lines where line.quantity > 0 {
            for event in announced[line.ticker] ?? [] where event.date > since && event.date <= today {
                months[Dates.addMonths(Dates.month(of: event.date), 12), default: 0] += event.price * line.quantity
            }
        }
        return months.keys.sorted().map { QuotePoint(date: $0, price: months[$0] ?? 0) }
    }

    /// Dividendes reçus par mois : « 2026-05 » et son total.
    static func received(_ trades: [Trade]) -> [QuotePoint] {
        var months: [String: Double] = [:]
        for trade in trades where trade.type == "div" { months[Dates.month(of: trade.date), default: 0] += trade.amount }
        return months.keys.sorted().map { QuotePoint(date: $0, price: months[$0] ?? 0) }
    }
}
