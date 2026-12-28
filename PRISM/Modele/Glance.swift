//
//  Glance.swift
//  PRISM
//
//  Le coup d'œil : ce que SYNAPSE montre au survol de Budget. Les mêmes chiffres
//  que l'Accueil, tirés du même calcul, et rien d'autre : ni opération, ni compte.
//

import Foundation

nonisolated struct BudgetGlance: Codable, Equatable, Sendable {
    /// Ce que dit le montant : « Il restera la veille du salaire, le… ».
    var lead: String
    var amount: String
    var isNegative: Bool
    /// « 12,34 € par jour pendant 9 jours », absent quand il n'y a rien à répartir.
    var perDay: String?
    /// La prochaine dépense prévue d'ici la fin de la période.
    var next: String?
    /// Les alertes du jour, dans l'ordre de PRISM.
    var alerts: [String]

    init(ledger: Ledger) {
        let period = ledger.periods.current
        let curve = ledger.balanceCurve(of: period)
        if let cut = curve.cut {
            lead = cut.hasArrived ? "Avant le salaire du " + Formats.day(cut.date) + ", il restait"
                                  : "Il restera la veille du salaire, le " + Formats.day(cut.eve)
        } else if curve.isSalaryLate {
            lead = "Salaire pas encore arrivé, il reste aujourd'hui"
        } else {
            lead = "Il restera le " + Formats.day(period.end)
        }
        amount = Formats.euros(curve.headValue)
        isNegative = curve.headValue < 0

        let isCounting = !curve.isSalaryLate && curve.cut?.hasArrived != true
        let days = isCounting ? max(0, Dates.daysBetween(ledger.today, curve.cut?.date ?? period.end)) : 0
        if days > 0, curve.headValue > 0 {
            perDay = Formats.euros(curve.headValue / Double(days)) + " par jour pendant " + String(days) + (days > 1 ? " jours" : " jour")
        }
        let coming = ledger.today < period.end ? ledger.forecast(until: period).items : []
        let charges = coming.filter { !$0.isIncome && !$0.isTransfer && $0.date >= ledger.today }
        if let first = charges.min(by: { $0.date < $1.date }) {
            next = first.label + ", " + Formats.day(first.date) + ", " + Formats.euros(first.amount)
        }
        alerts = AlertPlan.items(ledger: ledger, kinds: Set(AlertItem.Kind.allCases)).map { $0.title }
    }
}

/// Le coup d'œil sur la bourse : valeur, gain depuis l'origine et derniers mouvements, d'après les cours déjà relevés.
/// Aucun cours n'est téléchargé ici, et aucun conseil n'est donné.
nonisolated struct StockGlance: Codable, Equatable, Sendable {
    struct Move: Codable, Equatable, Sendable {
        var name: String
        var change: String
        var isDown: Bool
    }

    var value: String
    /// Valeur moins versements : « +120,00 € (+4,0 %) ».
    var gain: String?
    var isGainDown: Bool
    /// Variation entre les deux derniers cours relevés.
    var change: String?
    var isChangeDown: Bool
    /// Date du cours le plus récent.
    var date: String?
    /// Vrai si un titre détenu n'a encore aucun cours : la valeur est alors incomplète.
    var isPartial: Bool
    var moves: [Move]
    /// L'app d'où viennent les données.
    var source: String

    /// Rien à montrer sans compte suivi titre par titre.
    init?(ledger: Ledger, source: String) {
        let portfolios = ledger.portfolios
        guard !portfolios.isEmpty else { return nil }
        self.source = source
        let total = portfolios.reduce(0.0) { $0 + $1.value }, paid = portfolios.reduce(0.0) { $0 + $1.paid }
        value = Formats.euros(total)
        isPartial = portfolios.contains { !$0.isFullyPriced }
        let won = total - paid
        isGainDown = won < 0
        if paid > 0, !isPartial { gain = Formats.signedEuros(won) + " (" + Self.percent(won / paid) + ")" }

        let lines = portfolios.flatMap { $0.lines }.filter { $0.position.quantity > 0 }
        let last = lines.compactMap { $0.priceDate }.max()
        date = last.map { Formats.day($0) }
        var sum = 0.0
        var found: [(name: String, ratio: Double)] = []
        for line in lines where line.priceDate == last {
            let points = line.history.suffix(2)
            guard points.count == 2, let before = points.first?.price, let after = points.last?.price, before > 0 else { continue }
            sum += (after - before) * line.position.quantity
            if !found.contains(where: { $0.name == line.holding.name }) { found.append((line.holding.name, after / before - 1)) }
        }
        isChangeDown = sum < 0
        if !found.isEmpty { change = Formats.signedEuros(sum) }
        moves = found.sorted { abs($0.ratio) > abs($1.ratio) }.prefix(6).map {
            Move(name: $0.name, change: Self.percent($0.ratio), isDown: $0.ratio < 0)
        }
    }

    private static func percent(_ ratio: Double) -> String {
        let text = abs(ratio * 100).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_FR")))
        return (ratio < 0 ? "−" : "+") + text + " %"
    }
}
