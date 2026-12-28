//
//  OperationFilter.swift
//  PRISM
//
//  Ce que l'écran Opérations montre : le tri par nature, compte, dates,
//  pointage et recherche, puis les totaux de ce qui reste affiché.
//

import Foundation

/// Ce qu'un autre écran demande à Opérations de montrer : les opérations d'une enveloppe ou d'une charge fixe.
nonisolated struct OperationFocus: Equatable, Sendable {
    /// Ce que le bandeau affiche : « Enveloppe : Courses », « Charge fixe : Loyer ».
    var title: String
    var flowIDs: Set<String>
    /// Vrai si la période affichée reste en vigueur ; faux pour parcourir tout l'historique.
    var keepsPeriod: Bool

    /// Les opérations d'une enveloppe sur sa période : ses dépenses libres et les paiements de ses charges fixes.
    static func envelope(title: String, flows: [Flow], fixed: [Flow]) -> OperationFocus {
        OperationFocus(title: "Enveloppe : " + title, flowIDs: Set(flows.map { $0.id }).union(fixed.map { $0.id }), keepsPeriod: true)
    }

    /// Toutes les opérations reconnues comme paiements d'une charge fixe, sur tout l'historique.
    static func recurrence(_ recurrence: Recurrence, matching: RecurrenceMatching) -> OperationFocus {
        let ids = matching.byFlow.filter { $0.value == recurrence.id }.map { $0.key }
        return OperationFocus(title: "Charge fixe : " + (recurrence.label.isEmpty ? "sans libellé" : recurrence.label),
                              flowIDs: Set(ids), keepsPeriod: false)
    }
}

nonisolated struct OperationFilter: Equatable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case all, expense, income, transfer

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Toutes"
            case .expense: return "Dépenses"
            case .income: return "Revenus"
            case .transfer: return "Virements"
            }
        }
    }

    var kind: Kind = .all
    var accountID: String?
    /// Premier et dernier jour retenus (« aaaa-mm-jj »), ou rien pour tout l'historique.
    var start: String?
    var end: String?
    var onlyUncleared = false
    var onlyUncategorized = false
    var query = ""
    /// Ne garder que ces opérations (celles d'une enveloppe, d'une charge fixe). nil : pas de restriction.
    var flowIDs: Set<String>?

    /// Vrai si autre chose que les dates restreint la liste.
    var isNarrowed: Bool {
        kind != .all || accountID != nil || onlyUncleared || onlyUncategorized || !words.isEmpty || flowIDs != nil
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    /// Les mots de la recherche, sans accents ni majuscules.
    var words: [String] {
        OperationFilter.fold(query).split(separator: " ").map { String($0) }
    }

    private func matchesKind(_ flow: Flow) -> Bool {
        switch kind {
        case .all: return true
        case .transfer: return flow.isTransfer
        case .income: return !flow.isTransfer && flow.isIncome
        case .expense: return !flow.isTransfer && !flow.isIncome
        }
    }

    func matches(_ flow: Flow, words: [String], accountName: String?) -> Bool {
        if let flowIDs, !flowIDs.contains(flow.id) { return false }
        if let accountID, flow.accountID != accountID { return false }
        if let start, flow.date < start { return false }
        if let end, flow.date > end { return false }
        if onlyUncleared, flow.cleared { return false }
        if onlyUncategorized, flow.isTransfer || flow.category != nil { return false }
        if !matchesKind(flow) { return false }
        if words.isEmpty { return true }
        let parts: [String] = [
            flow.label ?? "", flow.category ?? "", flow.subcategory ?? "", flow.note ?? "",
            accountName ?? "", Formats.editable(flow.amount)
        ]
        let haystack = OperationFilter.fold(parts.joined(separator: " "))
        return words.allSatisfy { haystack.contains($0) }
    }

    /// Les opérations retenues, dans l'ordre reçu.
    func apply(to flows: [Flow], accountName: (String) -> String?) -> [Flow] {
        let words = self.words
        return flows.filter { matches($0, words: words, accountName: accountName($0.accountID)) }
    }
}

/// Totaux d'une liste d'opérations. Les virements sont neutres ; un remboursement
/// vient en déduction des sorties, comme dans le bilan d'une période.
nonisolated struct OperationTotals: Equatable, Sendable {
    var count = 0
    var income = 0.0
    var spent = 0.0
    var unclearedCount = 0
    var unclearedAmount = 0.0

    var net: Double { income - spent }

    init(_ flows: [Flow]) {
        count = flows.count
        for flow in flows {
            if !flow.cleared {
                unclearedCount += 1
                unclearedAmount += flow.signedAmount
            }
            if flow.isTransfer { continue }
            if !flow.isIncome {
                spent += flow.amount
            } else if PeriodSummary.isRefund(flow) {
                spent -= flow.amount
            } else {
                income += flow.amount
            }
        }
    }
}
