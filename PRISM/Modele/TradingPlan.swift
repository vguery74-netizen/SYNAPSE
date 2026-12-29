//
//  TradingPlan.swift
//  PRISM
//
//  Avant et pendant une position : la taille qui respecte le risque accepté, le plan écrit
//  (entrée, stop, objectif, raison), et les alertes de cours. Rien ici ne passe d'ordre : ce sont
//  des calculs et des rappels, vérifiés sur les cours de clôture relevés.
//

import Foundation

/// La taille d'une position d'après ce que l'on accepte de perdre.
nonisolated struct PositionSize: Equatable, Sendable {
    var quantity: Double
    var amount: Double
    /// Perte si le stop est touché, frais compris.
    var risk: Double
    var reward: Double?
    /// Gain espéré pour un euro risqué.
    var ratio: Double?
    /// Part des positions à réussir pour ne pas perdre avec ce rapport.
    var breakEven: Double?
    /// Ce qui a limité la taille.
    var limit: Limit
    enum Limit: String, Sendable { case risk, weight, cash }

    /// `riskShare` : part du capital que l'on accepte de perdre. `maxWeight` : poids maximal de la position. Nil si le plan est incohérent.
    init?(capital: Double, cash: Double, riskShare: Double, maxWeight: Double, entry: Double, stop: Double, target: Double?, fees: Double = 0, isFractional: Bool = false) {
        guard capital > 0, entry > 0, stop > 0, stop < entry, riskShare > 0, riskShare <= 1, maxWeight > 0, fees >= 0 else { return nil }
        if let target, target <= entry { return nil }
        let budget = max(0, capital * riskShare - 2 * fees)
        let choices: [(Limit, Double)] = [(.risk, budget / (entry - stop)), (.weight, capital * maxWeight / entry), (.cash, max(0, cash - fees) / entry)]
        let smallest = choices.min { $0.1 < $1.1 } ?? (.risk, 0)
        limit = smallest.0
        quantity = isFractional ? smallest.1 : (smallest.1 + 1e-9).rounded(.down)
        amount = quantity * entry
        risk = quantity > 0 ? quantity * (entry - stop) + 2 * fees : 0
        if let target, quantity > 0 {
            let gain = quantity * (target - entry) - 2 * fees
            reward = gain
            ratio = risk > 0 ? gain / risk : nil
            breakEven = gain > 0 ? risk / (risk + gain) : nil
        }
    }
}

/// Une alerte sur un cours de clôture.
nonisolated struct PriceAlert: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case above, below, stop, target
        var title: String {
            switch self {
            case .above: return "Au-dessus de"
            case .below: return "En dessous de"
            case .stop: return "Stop"
            case .target: return "Objectif"
            }
        }
        var isUpward: Bool { self == .above || self == .target }
    }
    var id: String
    var ticker: String
    var name: String
    var kind: Kind
    var level: Double
    /// Seuls les cours postérieurs à ce jour comptent.
    var since: String
    /// Le jour où le niveau a été atteint ; nil tant qu'il ne l'est pas.
    var fired: String?
    var planID: String?

    /// Le premier jour où la clôture a atteint le niveau.
    func reached(in points: [QuotePoint]) -> QuotePoint? {
        points.first { $0.date > since && (kind.isUpward ? $0.price >= level : $0.price <= level) }
    }
    /// Chemin à parcourir depuis le dernier cours, en proportion.
    func distance(from price: Double?) -> Double? { price.flatMap { $0 > 0 ? level / $0 - 1 : nil } }
}

/// Un plan de position écrit avant d'acheter, puis relu à la sortie.
nonisolated struct TradePlan: Identifiable, Equatable, Sendable {
    enum State: String, CaseIterable, Sendable {
        case planned, open, closed
        var title: String {
            switch self {
            case .planned: return "Prévu"
            case .open: return "En cours"
            case .closed: return "Terminé"
            }
        }
    }
    var id: String
    var ticker: String
    var name: String
    var created: String
    var state: State = .planned
    var entry: Double
    var stop: Double
    var target: Double?
    var quantity: Double
    /// Pourquoi cette position ; puis ce que l'on en retient.
    var reason: String = ""
    var lesson: String = ""
    var exit: Double?
    var exitDate: String?

    /// Résultat en multiple du risque pris : +2 veut dire deux fois ce que l'on risquait.
    var outcome: Double? {
        guard state == .closed, let exit, entry > stop else { return nil }
        return (exit - entry) / (entry - stop)
    }
}

nonisolated struct PlanStats: Equatable, Sendable {
    var count: Int
    var wins: Int
    var average: Double
    init?(_ plans: [TradePlan]) {
        let results = plans.compactMap { $0.outcome }
        guard !results.isEmpty else { return nil }
        count = results.count
        wins = results.filter { $0 > 0 }.count
        average = results.reduce(0, +) / Double(results.count)
    }
    var winRate: Double { Double(wins) / Double(count) }
}

nonisolated extension Database {
    private static let alertColumns = ["id", "ticker", "name", "kind", "level", "since", "fired", "plan"]
    private static let planColumns = ["id", "ticker", "name", "created", "state", "entry", "stop", "target", "qty", "reason", "lesson", "exit", "exitDate"]

    var priceAlerts: [PriceAlert] {
        (otherSheets["InvAlerts"]?.records ?? []).compactMap { record in
            guard let id = record["id"]?.text, let ticker = record["ticker"]?.text, let kind = PriceAlert.Kind(rawValue: record["kind"]?.text ?? ""), let level = record["level"]?.number, level > 0 else { return nil }
            return PriceAlert(id: id, ticker: ticker, name: record["name"]?.text ?? ticker, kind: kind, level: level, since: record["since"]?.text ?? "", fired: record["fired"]?.text, planID: record["plan"]?.text)
        }
    }

    mutating func saveAlert(_ alert: PriceAlert) throws {
        guard alert.level > 0, alert.level.isFinite, !alert.ticker.isEmpty else { throw OperationError.invalid("Indiquez un titre et un cours.") }
        upsertRow(sheet: "InvAlerts", columns: Database.alertColumns, id: alert.id,
                  values: ["ticker": .string(alert.ticker), "name": .string(alert.name), "kind": .string(alert.kind.rawValue), "level": .number(alert.level), "since": .string(alert.since),
                           "fired": alert.fired.map { .string($0) } ?? .null, "plan": alert.planID.map { .string($0) } ?? .null])
    }

    mutating func deleteAlert(_ id: String) { deleteRow(sheet: "InvAlerts", id: id) }

    /// Compare les alertes aux cours relevés et marque celles qui viennent d'être atteintes.
    mutating func checkAlerts() -> [PriceAlert] {
        let waiting = priceAlerts.filter { $0.fired == nil }
        guard !waiting.isEmpty else { return [] }
        let quotes = quoteSeries
        var fresh: [PriceAlert] = []
        for var alert in waiting {
            guard let point = alert.reached(in: quotes[alert.ticker] ?? []) else { continue }
            alert.fired = point.date
            try? saveAlert(alert)
            fresh.append(alert)
        }
        return fresh
    }

    var tradePlans: [TradePlan] {
        (otherSheets["InvPlans"]?.records ?? []).compactMap { record -> TradePlan? in
            guard let id = record["id"]?.text, let ticker = record["ticker"]?.text, let entry = record["entry"]?.number, let stop = record["stop"]?.number else { return nil }
            return TradePlan(id: id, ticker: ticker, name: record["name"]?.text ?? ticker, created: record["created"]?.text ?? "", state: TradePlan.State(rawValue: record["state"]?.text ?? "") ?? .planned,
                             entry: entry, stop: stop, target: record["target"]?.number, quantity: record["qty"]?.number ?? 0, reason: record["reason"]?.text ?? "", lesson: record["lesson"]?.text ?? "",
                             exit: record["exit"]?.number, exitDate: record["exitDate"]?.text)
        }.sorted { $0.created != $1.created ? $0.created > $1.created : $0.id > $1.id }
    }

    /// Enregistre un plan. Ses alertes suivent : stop et objectif tant qu'il est en cours, aucune quand il est terminé.
    mutating func savePlan(_ plan: TradePlan, today: String) throws {
        guard plan.entry > 0, plan.stop > 0, plan.stop < plan.entry else { throw OperationError.invalid("Le stop doit être sous le cours d'entrée.") }
        if let target = plan.target, target <= plan.entry { throw OperationError.invalid("L'objectif doit être au-dessus du cours d'entrée.") }
        if plan.state == .closed, (plan.exit ?? 0) <= 0 { throw OperationError.invalid("Indiquez le cours de sortie.") }
        upsertRow(sheet: "InvPlans", columns: Database.planColumns, id: plan.id,
                  values: ["ticker": .string(plan.ticker), "name": .string(plan.name), "created": .string(plan.created), "state": .string(plan.state.rawValue), "entry": .number(plan.entry), "stop": .number(plan.stop),
                           "target": plan.target.map { .number($0) } ?? .null, "qty": .number(plan.quantity), "reason": .string(plan.reason), "lesson": .string(plan.lesson),
                           "exit": plan.exit.map { .number($0) } ?? .null, "exitDate": plan.exitDate.map { .string($0) } ?? .null])
        let own = priceAlerts.filter { $0.planID == plan.id }
        guard plan.state == .open else { for alert in own { deleteAlert(alert.id) }; return }
        let wanted: [(PriceAlert.Kind, Double?)] = [(.stop, plan.stop), (.target, plan.target)]
        for (kind, level) in wanted {
            let existing = own.first { $0.kind == kind }
            guard let level else { if let existing { deleteAlert(existing.id) }; continue }
            // Un niveau inchangé garde son histoire ; un niveau déplacé repart d'aujourd'hui.
            if let existing, existing.level == level { continue }
            try saveAlert(PriceAlert(id: existing?.id ?? Identifiers.make("al"), ticker: plan.ticker, name: plan.name, kind: kind, level: level, since: today, fired: nil, planID: plan.id))
        }
    }

    mutating func deletePlan(_ id: String) {
        for alert in priceAlerts where alert.planID == id { deleteAlert(alert.id) }
        deleteRow(sheet: "InvPlans", id: id)
    }
}

// MARK: Contrôle des données

/// Ce qui fausserait les calculs, et comment le corriger.
nonisolated struct DataIssue: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case noQuote, oldQuote, oversold, negativeCash
        /// Une division d'actions a eu lieu après des achats enregistrés : `ratio` titres nouveaux pour un ancien.
        case split(date: String, ratio: Double)
    }
    var kind: Kind
    var ticker: String
    var title: String
    var detail: String
    var id: String { ticker + "|" + title + "|" + detail }
}

nonisolated extension Database {
    /// Divisions annoncées par la source des cours : date et nombre de titres nouveaux pour un ancien.
    var announcedSplits: [String: [QuotePoint]] {
        var list: [String: [QuotePoint]] = [:]
        for record in otherSheets["InvSplits"]?.records ?? [] {
            guard let ticker = record["id"]?.text, case .string(let data)? = record["data"] else { continue }
            list[ticker] = QuoteArchive.decode(data)
        }
        return list
    }

    mutating func mergeSplits(_ fetched: [String: [QuotePoint]]) {
        let known = announcedSplits
        for (ticker, points) in fetched where !points.isEmpty {
            var days = Dictionary((known[ticker] ?? []).map { ($0.date, $0.price) }, uniquingKeysWith: { _, new in new })
            for point in points { days[point.date] = point.price }
            let merged = days.keys.sorted().map { QuotePoint(date: $0, price: days[$0] ?? 0) }
            if merged != known[ticker] { upsertRow(sheet: "InvSplits", columns: ["id", "data"], id: ticker, values: ["data": .string(QuoteArchive.encode(merged))]) }
        }
    }

    private var settledSplits: Set<String> { Set((meta("splitsSettled")?.items ?? []).compactMap { $0.text }) }

    /// Convertit les ordres d'avant la division : plus de titres, à un prix d'autant plus bas. Le montant de chaque ordre ne change pas.
    mutating func applySplit(ticker: String, date: String, ratio: Double) {
        guard ratio > 0, ratio != 1 else { return }
        for var trade in trades where trade.ticker == ticker && trade.date < date && (trade.type == "buy" || trade.type == "sell") {
            trade.quantity *= ratio
            trade.price /= ratio
            saveTrade(trade)
        }
        settleSplit(ticker: ticker, date: date)
    }

    /// Les ordres étaient déjà exprimés en titres nouveaux : la division n'est plus signalée.
    mutating func settleSplit(ticker: String, date: String) { setMeta("splitsSettled", .array(settledSplits.union([ticker + "|" + date]).sorted().map { .string($0) })) }

    func dataIssues(portfolios: [PortfolioAccount], today: String) -> [DataIssue] {
        var issues: [DataIssue] = [], seen: Set<String> = []
        let splits = announcedSplits, settled = settledSplits
        for portfolio in portfolios {
            if portfolio.cash < -0.5 {
                issues.append(DataIssue(kind: .negativeCash, ticker: "", title: portfolio.account.name + " : liquidités négatives",
                                        detail: "Il manque sans doute un versement ou une vente : " + Formats.euros(portfolio.cash) + "."))
            }
            for line in portfolio.lines {
                let bought = line.trades.filter { $0.type == "buy" }.reduce(0) { $0 + $1.quantity }, sold = line.trades.filter { $0.type == "sell" }.reduce(0) { $0 + $1.quantity }
                if sold > bought + 1e-6 {
                    issues.append(DataIssue(kind: .oversold, ticker: line.holding.ticker, title: line.holding.name + " : plus de ventes que d'achats", detail: portfolio.account.name + ", un achat manque sans doute."))
                }
                guard seen.insert(line.holding.ticker).inserted else { continue }
                if line.position.quantity > 0 {
                    if let date = line.priceDate {
                        if date < Dates.addDays(today, -10) { issues.append(DataIssue(kind: .oldQuote, ticker: line.holding.ticker, title: line.holding.name + " : cours ancien", detail: "Dernier cours relevé le " + Formats.day(date) + ".")) }
                    } else {
                        issues.append(DataIssue(kind: .noQuote, ticker: line.holding.ticker, title: line.holding.name + " : aucun cours", detail: "Le titre compte pour son prix de revient. Vérifiez son code ou saisissez un cours."))
                    }
                }
                let orders = trades.filter { $0.ticker == line.holding.ticker && ($0.type == "buy" || $0.type == "sell") }
                for split in splits[line.holding.ticker] ?? [] where split.price != 1 && !settled.contains(line.holding.ticker + "|" + split.date) && orders.contains(where: { $0.date < split.date }) {
                    issues.append(DataIssue(kind: .split(date: split.date, ratio: split.price), ticker: line.holding.ticker, title: line.holding.name + " : actions nouvelles le " + Formats.day(split.date),
                                            detail: Formats.quantity(split.price) + " titres après l'opération pour un avant (division ou attribution gratuite). La source a déjà ajusté les cours d'avant, vos ordres peut-être pas. Si la conversion laisse une fraction de titre, corrigez l'ordre d'après votre relevé."))
                }
            }
        }
        return issues
    }
}
