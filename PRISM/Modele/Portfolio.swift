//
//  Portfolio.swift
//  PRISM
//
//  Le portefeuille (PEA, compte-titres, crypto) repris de Balance : lignes,
//  ordres et cours relevés. Les positions sont recalculées au prix de revient
//  moyen, comme dans l'appli d'origine. Les cours sont ceux du dernier relevé
//  exporté : PRISM ne les met pas encore à jour lui-même.
//

import Foundation

nonisolated struct Holding: Identifiable, Hashable, Sendable {
    var id: String
    var accountID: String
    var ticker: String
    var name: String

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text, let account = record["account"]?.text, let ticker = record["ticker"]?.text else { return nil }
        self.id = id
        self.accountID = account
        self.ticker = ticker
        self.name = record["name"]?.text ?? ticker.replacingOccurrences(of: "CURRENCY:", with: "")
    }
}

nonisolated struct Trade: Identifiable, Hashable, Sendable {
    var id: String
    var accountID: String
    var ticker: String
    /// buy, sell, div ou fee.
    var type: String
    var date: String
    var quantity: Double
    var price: Double
    var fees: Double
    /// Montant d'un dividende ou de frais isolés.
    var amount: Double

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text, let account = record["account"]?.text, let ticker = record["ticker"]?.text else { return nil }
        self.id = id
        self.accountID = account
        self.ticker = ticker
        self.type = record["type"]?.text ?? "buy"
        self.date = String((record["date"]?.text ?? "").prefix(10))
        self.quantity = record["qty"]?.number ?? 0
        self.price = record["price"]?.number ?? 0
        self.fees = record["fees"]?.number ?? 0
        self.amount = record["amount"]?.number ?? 0
    }

    init(id: String, accountID: String, ticker: String, type: String, date: String,
         quantity: Double = 0, price: Double = 0, fees: Double = 0, amount: Double = 0) {
        self.id = id
        self.accountID = accountID
        self.ticker = ticker
        self.type = type
        self.date = date
        self.quantity = quantity
        self.price = price
        self.fees = fees
        self.amount = amount
    }
}

/// Ce qui est détenu sur un titre, d'après les ordres.
nonisolated struct Position: Sendable {
    var quantity = 0.0
    /// Prix de revient total (frais d'achat inclus).
    var cost = 0.0
    var realized = 0.0
    var dividends = 0.0

    /// Prix de revient unitaire moyen.
    var averageCost: Double { quantity > 0 ? cost / quantity : 0 }
}

nonisolated enum Portfolio {
    /// Positions par « compte|titre ». Une vente ne change pas le prix de revient moyen.
    static func positions(_ trades: [Trade]) -> [String: Position] {
        let ordered = trades.enumerated().sorted { lhs, rhs in
            lhs.element.date != rhs.element.date ? lhs.element.date < rhs.element.date : lhs.offset < rhs.offset
        }
        var result: [String: Position] = [:]
        for (_, trade) in ordered {
            let key = trade.accountID + "|" + trade.ticker
            var position = result[key] ?? Position()
            switch trade.type {
            case "buy":
                position.cost += trade.quantity * trade.price + trade.fees
                position.quantity += trade.quantity
            case "sell":
                let sold = min(trade.quantity, position.quantity)
                position.realized += sold * (trade.price - position.averageCost) - trade.fees
                position.cost -= position.averageCost * sold
                position.quantity -= sold
                if position.quantity < 1e-9 {
                    position.quantity = 0
                    position.cost = 0
                }
            case "div":
                position.dividends += trade.amount
            default:
                break
            }
            result[key] = position
        }
        return result
    }

    /// Argent sorti des liquidités du compte par les ordres : achats − ventes − dividendes + frais.
    static func netSpent(_ trades: [Trade], accountID: String) -> Double {
        trades.reduce(0) { total, trade in
            guard trade.accountID == accountID else { return total }
            switch trade.type {
            case "buy": return total + trade.quantity * trade.price + trade.fees
            case "sell": return total - (trade.quantity * trade.price - trade.fees)
            case "div": return total - trade.amount
            case "fee": return total + trade.amount
            default: return total
            }
        }
    }
}

/// Une ligne du portefeuille, prête à être affichée.
nonisolated struct PortfolioLine: Identifiable, Sendable {
    var holding: Holding
    var position: Position
    /// Dernier cours relevé, et sa date.
    var price: Double?
    var priceDate: String?
    /// Cours relevés, du plus ancien au plus récent.
    var history: [QuotePoint] = []
    /// Ordres du titre, du plus récent au plus ancien.
    var trades: [Trade] = []

    var id: String { holding.id }
    var value: Double? { price.map { $0 * position.quantity } }
    var latent: Double? { value.map { $0 - position.cost } }
}

/// Un compte de placement suivi ligne par ligne.
nonisolated struct PortfolioAccount: Identifiable, Sendable {
    var account: Account
    var lines: [PortfolioLine]
    /// Liquidités : versements − achats + ventes + dividendes + ajustement saisi.
    var cash: Double
    /// Total versé sur le compte.
    var paid: Double
    /// Ajustement des liquidités saisi à la main.
    var cashAdjustment = 0.0

    var id: String { account.id }
    var stock: Double { lines.reduce(0) { $0 + ($1.position.quantity > 0 ? ($1.value ?? 0) : 0) } }
    var cost: Double { lines.reduce(0) { $0 + $1.position.cost } }
    var value: Double { stock + cash }
    var dividends: Double { lines.reduce(0) { $0 + $1.position.dividends } }
    var realized: Double { lines.reduce(0) { $0 + $1.position.realized } }
    /// Faux si un titre détenu n'a aucun cours relevé.
    var isFullyPriced: Bool { !lines.contains { $0.position.quantity > 0 && $0.price == nil } }
}

/// Une part d'une opération ventilée.
nonisolated struct SplitPart: Identifiable, Equatable, Sendable {
    var id: Int
    var category: String?
    var subcategory: String?
    var amount: Double
    /// Libellé propre à cette part ; nil : celui de l'opération ventilée.
    var label: String? = nil
}

nonisolated struct QuotePoint: Identifiable, Equatable, Sendable {
    var date: String
    var price: Double
    var id: String { date }
}

/// L'historique long d'un titre, rangé dans une seule cellule : « 2006-11-27:45.32;2006-11-28:45.6 ».
nonisolated enum QuoteArchive {
    static func encode(_ points: [QuotePoint]) -> String {
        var pieces: [String] = []
        pieces.reserveCapacity(points.count)
        for point in points where point.price > 0 {
            pieces.append(point.date + ":" + String((point.price * 10000).rounded() / 10000))
        }
        return pieces.joined(separator: ";")
    }

    /// Historiques déjà lus, par texte d'origine. Les écrans redemandent les mêmes historiques à chaque affichage :
    /// vingt ans de cours ne sont ainsi déchiffrés qu'une fois. Un texte modifié est un autre texte, donc relu.
    nonisolated private final class Memo: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [String: [QuotePoint]] = [:]

        func points(for text: String, read: (String) -> [QuotePoint]) -> [QuotePoint] {
            lock.lock()
            if let found = known[text] {
                lock.unlock()
                return found
            }
            lock.unlock()
            let points = read(text)
            lock.lock()
            if known.count >= 600 { known.removeAll() }
            known[text] = points
            lock.unlock()
            return points
        }
    }

    private static let memo = Memo()

    /// Rend les cours dans l'ordre des dates ; les entrées illisibles sont ignorées.
    static func decode(_ text: String) -> [QuotePoint] {
        memo.points(for: text, read: read)
    }

    private static let powersOfTen: [Double] = [1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15]

    /// Lit « 123.4567 » sans passer par la conversion générale : chiffres, un point au plus, quinze chiffres au plus.
    /// Le résultat est alors exactement celui de `Double(_:)` (un entier et une puissance de dix exacts, une seule
    /// division). Tout autre texte rend nil et repasse par la conversion générale.
    private static func plainNumber(_ bytes: ArraySlice<UInt8>) -> Double? {
        var mantissa: UInt64 = 0
        var digits = 0
        var decimals = 0
        var seenPoint = false
        var before = 0
        for byte in bytes {
            if byte >= 48 && byte <= 57 {
                mantissa = mantissa * 10 + UInt64(byte - 48)
                digits += 1
                if seenPoint { decimals += 1 } else { before += 1 }
                if digits > 15 { return nil }
            } else if byte == 46 && !seenPoint {
                seenPoint = true
            } else {
                return nil
            }
        }
        guard before > 0, !seenPoint || decimals > 0 else { return nil }
        return Double(mantissa) / powersOfTen[decimals]
    }

    private static func read(_ text: String) -> [QuotePoint] {
        let bytes = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        var points: [QuotePoint] = []
        points.reserveCapacity(bytes.count / 16)
        var isSorted = true
        var start = 0
        while start < bytes.count {
            var end = start
            while end < bytes.count && bytes[end] != 59 { end += 1 }   // « ; »
            let piece = bytes[start..<end]
            start = end + 1
            guard let cut = piece.firstIndex(of: 58) else { continue }   // « : »
            let number = piece[(cut + 1)...]
            guard let price = plainNumber(number) ?? Double(String(decoding: number, as: UTF8.self)), price > 0 else { continue }
            let date = String(decoding: piece[..<cut], as: UTF8.self)
            guard date.count == 10 else { continue }
            if let previous = points.last, previous.date >= date { isSorted = false }
            points.append(QuotePoint(date: date, price: price))
        }
        if isSorted { return points }
        var days: [String: Double] = [:]
        for point in points { days[point.date] = point.price }
        return days.keys.sorted().map { QuotePoint(date: $0, price: days[$0] ?? 0) }
    }

    /// La lecture d'origine, par la conversion générale : gardée pour vérifier que la lecture rapide rend la même chose.
    static func referenceRead(_ text: String) -> [QuotePoint] {
        var points: [QuotePoint] = []
        var isSorted = true
        for piece in text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ";") {
            guard let cut = piece.firstIndex(of: ":"), let price = Double(piece[piece.index(after: cut)...]), price > 0 else { continue }
            let date = String(piece[..<cut])
            guard date.count == 10 else { continue }
            if let previous = points.last, previous.date >= date { isSorted = false }
            points.append(QuotePoint(date: date, price: price))
        }
        if isSorted { return points }
        var days: [String: Double] = [:]
        for point in points { days[point.date] = point.price }
        return days.keys.sorted().map { QuotePoint(date: $0, price: days[$0] ?? 0) }
    }
}

/// Indicateurs d'un titre : performances, plus haut, repli, volatilité, tendance.
/// La tendance constate, elle ne conseille pas.
nonisolated struct QuoteStats: Sendable {
    enum Trend: Sendable { case tooEarly, up, down, flat }

    var count: Int
    var oneMonth: Double?
    var threeMonths: Double?
    var oneYear: Double?
    /// Plus haut sur un an, et repli depuis ce plus haut.
    var high: Double
    var highDate: String?
    var drawdown: Double?
    /// Volatilité annualisée, sur 60 relevés.
    var volatility: Double?
    var trend: Trend
    var trendNote: String

    var trendLabel: String {
        switch trend {
        case .tooEarly: return "Trop tôt"
        case .up: return "↗ Haussière"
        case .down: return "↘ Baissière"
        case .flat: return "→ Neutre"
        }
    }

    /// Moyenne mobile simple ; nil tant qu'il n'y a pas assez de relevés.
    static func movingAverage(_ values: [Double], _ window: Int) -> [Double?] {
        var result: [Double?] = []
        var sum = 0.0
        for (index, value) in values.enumerated() {
            sum += value
            if index >= window { sum -= values[index - window] }
            result.append(index >= window - 1 ? sum / Double(window) : nil)
        }
        return result
    }

    private static func average(_ values: [Double], _ from: Int, _ to: Int) -> Double {
        values[from..<to].reduce(0, +) / Double(to - from)
    }

    static func trend(_ values: [Double]) -> (Trend, String) {
        let count = values.count
        guard count >= 20, let last = values.last else {
            return (.tooEarly, "\(count) relevé\(count > 1 ? "s" : "") : il en faut 20 pour une tendance")
        }
        let short = average(values, count - 20, count)
        if count >= 50 {
            let long = average(values, count - 50, count)
            let note = "Cours " + (last >= short ? "au-dessus de" : "sous") + " sa moyenne 20 jours, elle-même "
                + (short >= long ? "au-dessus de" : "sous") + " la moyenne 50 jours"
            if last > short && short > long { return (.up, note) }
            if last < short && short < long { return (.down, note) }
            return (.flat, note)
        }
        let previous = count >= 25 ? average(values, count - 25, count - 5) : short
        let note = "Court terme (\(count) relevés) : cours " + (last >= short ? "au-dessus de" : "sous") + " sa moyenne 20 jours"
        if last > short && short >= previous { return (.up, note) }
        if last < short && short <= previous { return (.down, note) }
        return (.flat, note)
    }

    init(_ points: [QuotePoint]) {
        count = points.count
        let values = points.map { $0.price }
        let result = QuoteStats.trend(values)
        trend = result.0
        trendNote = result.1
        guard let last = points.last else {
            high = 0
            return
        }
        func performance(_ days: Int) -> Double? {
            let limit = Dates.addDays(last.date, -days)
            guard let base = points.last(where: { $0.date <= limit })?.price, base > 0 else { return nil }
            return last.price / base - 1
        }
        oneMonth = performance(30)
        threeMonths = performance(91)
        oneYear = performance(365)
        let limit = Dates.addDays(last.date, -365)
        var top = 0.0
        for point in points where point.date >= limit && point.price > top {
            top = point.price
            highDate = point.date
        }
        high = top
        drawdown = top > 0 ? last.price / top - 1 : nil
        var returns: [Double] = []
        for index in max(1, values.count - 60)..<max(1, values.count) where values[index - 1] > 0 && values[index] > 0 {
            returns.append(log(values[index] / values[index - 1]))
        }
        if returns.count >= 15 {
            let mean = returns.reduce(0, +) / Double(returns.count)
            let variance = returns.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(returns.count - 1)
            volatility = variance.squareRoot() * 252.0.squareRoot()
        }
    }
}
