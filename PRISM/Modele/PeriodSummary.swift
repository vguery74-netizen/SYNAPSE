//
//  PeriodSummary.swift
//  PRISM
//
//  Le bilan d'une période : revenus, dépenses, et dépenses par catégorie.
//  Les virements entre comptes sont neutres. Un remboursement n'est pas un
//  revenu : il vient en déduction des dépenses, dans la catégorie de la
//  dépense remboursée quand elle est connue.
//

import Foundation

nonisolated struct CategoryTotal: Identifiable, Hashable, Sendable {
    var name: String
    var amount: Double
    var id: String { name }
}

nonisolated struct PeriodSummary: Sendable {
    var period: Period
    var income: Double
    var expenses: Double
    /// De la plus grosse à la plus petite.
    var byCategory: [CategoryTotal]
    /// Opérations de la période, de la plus récente à la plus ancienne.
    var flows: [Flow]
    /// Dépenses et revenus sans catégorie.
    var uncategorizedCount: Int

    static let uncategorized = "Sans catégorie"

    /// Revenus moins dépenses.
    var net: Double { income - expenses }

    init(period: Period, flows allFlows: [Flow]) {
        self.period = period
        let inside = allFlows.filter { period.contains($0.countedDate) }
        // L'index par identifiant ne sert qu'aux remboursements rattachés à une dépense : il n'est construit
        // que si la période en contient un.
        var byID: [String: Flow]?

        var income = 0.0
        var totals: [String: Double] = [:]
        var uncategorized = 0
        for flow in inside where !flow.isTransfer {
            if !flow.isIncome {
                totals[flow.category ?? PeriodSummary.uncategorized, default: 0] += flow.amount
                if flow.category == nil { uncategorized += 1 }
            } else if PeriodSummary.isRefund(flow) {
                var refunded: Flow?
                if let origin = flow.extra["refundOf"]?.text {
                    if byID == nil {
                        var index: [String: Flow] = [:]
                        for other in allFlows { index[other.id] = other }
                        byID = index
                    }
                    refunded = byID?[origin]
                }
                let category = refunded?.category ?? flow.category ?? PeriodSummary.uncategorized
                totals[category, default: 0] -= flow.amount
            } else {
                income += flow.amount
                if flow.category == nil { uncategorized += 1 }
            }
        }
        self.income = income
        self.expenses = totals.values.reduce(0, +)
        self.byCategory = totals
            .map { CategoryTotal(name: $0.key, amount: $0.value) }
            .filter { abs($0.amount) > 0.004 }
            .sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.name < $1.name }
        self.flows = inside
        self.uncategorizedCount = uncategorized
    }

    /// Une entrée d'argent qui rembourse une dépense.
    static func isRefund(_ flow: Flow) -> Bool {
        flow.isIncome && (flow.extra["refundOf"]?.text != nil || flow.category == "Remboursement")
    }
}
