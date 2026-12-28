//
//  JointPayment.swift
//  PRISM
//
//  Le versement au compte commun : ce que la répartition du couple demande de
//  verser, transformé en une opération de dépense ventilée : une sous-ligne par
//  charge de la répartition, à son libellé et dans sa catégorie de budget. Le compte commun n'étant pas suivi, c'est bien une dépense : chaque
//  part compte dans son enveloppe.
//

import Foundation

nonisolated struct JointPayment: Equatable, Sendable {
    /// Une part de la ventilation : une charge de la répartition, sa catégorie de budget, ce qu'on en verse.
    struct Part: Identifiable, Equatable, Sendable {
        /// Ligne de la répartition dont vient cette part.
        var id: String
        /// Libellé de la charge, tel qu'il figure dans la répartition.
        var label: String
        var category: String?
        var subcategory: String?
        var amount: Double

        /// Le libellé de la sous-ligne créée : celui de la charge, suivi de sa destination.
        var flowLabel: String { JointPayment.flowLabel(label) }
    }

    static let label = "Versement au compte commun"

    /// « Loyer · compte commun » ; sans libellé de charge, le libellé général du versement.
    static func flowLabel(_ lineLabel: String) -> String {
        let trimmed = lineLabel.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? label : trimmed + " · compte commun"
    }

    var month: String
    /// Ce qui est à verser, au centime.
    var total: Double
    /// Une part par charge de la répartition, la plus grosse d'abord ; leur somme vaut exactement `total`.
    var parts: [Part]

    /// Vrai si une part au moins n'a pas de catégorie.
    var hasUncategorized: Bool { parts.contains { $0.category == nil } }

    /// `resolve` : la catégorie (et sous-catégorie) de budget d'une ligne de la répartition.
    init(result: SharingResult, month: String, resolve: (SharingData.Line) -> (String?, String?)) {
        self.month = month
        var list: [Part] = []
        var exact = 0.0
        for block in result.blocks {
            for share in block.lines where share.line.account == "joint" && share.first > 0.004 {
                let found = resolve(share.line)
                list.append(Part(id: block.block.id + "|" + share.line.id, label: share.line.label.trimmingCharacters(in: .whitespaces),
                                 category: found.0, subcategory: found.0 == nil ? nil : found.1,
                                 amount: (share.first * 100).rounded() / 100))
                exact += share.first
            }
        }
        total = (exact * 100).rounded() / 100
        list = list.filter { $0.amount > 0 }.sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.id < $1.id }
        // Les arrondis de chaque part ne doivent pas faire dériver le total : l'écart va à la plus grosse.
        let gap = ((total - list.reduce(0) { $0 + $1.amount }) * 100).rounded() / 100
        if !list.isEmpty, gap != 0 { list[0].amount = ((list[0].amount + gap) * 100).rounded() / 100 }
        parts = list
    }
}

nonisolated extension Database {
    /// La catégorie de budget d'une ligne de la répartition : celle qu'on lui a donnée, sinon la catégorie
    /// qui porte le même nom que son libellé, sinon celle que PRISM proposerait pour ce libellé.
    func jointCategory(for line: SharingData.Line) -> (String?, String?) {
        let names = categoryNames(isIncome: false)
        func known(_ name: String) -> String? {
            names.first { $0.compare(name.trimmingCharacters(in: .whitespaces), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        }
        if let chosen = line.category, let category = known(chosen) {
            let sub = line.subcategory.flatMap { wanted in subcategories(of: category, isIncome: false).first { $0 == wanted } }
            return (category, sub)
        }
        if let same = known(line.label) { return (same, nil) }
        if let proposal = suggestion(label: line.label, kind: .expense), let category = known(proposal.category) {
            return (category, proposal.subcategory)
        }
        return (nil, nil)
    }

    /// Le versement au compte commun d'un mois, d'après sa répartition.
    func jointPayment(month: String, data: SharingData) -> JointPayment {
        JointPayment(result: SharingResult(data), month: month) { jointCategory(for: $0) }
    }

    /// Les opérations déjà créées pour le versement de ce mois (toutes les parts de sa ventilation).
    func jointPaymentFlows(month: String) -> [Flow] {
        flows.filter { $0.extra["sharing"]?.text == month }
    }

    /// Crée l'opération du versement, ventilée par catégorie. Celle déjà créée pour ce mois est remplacée.
    /// Rend le nombre de parts écrites.
    @discardableResult
    mutating func createJointPayment(_ payment: JointPayment, accountID: String, date: String, now: String) throws -> Int {
        guard payment.total > 0, !payment.parts.isEmpty else { throw OperationError.invalid("Rien à verser au compte commun ce mois-là.") }
        guard accounts.contains(where: { $0.id == accountID }) else { throw OperationError.invalid("Choisissez le compte d'où part le versement.") }
        let previous = jointPaymentFlows(month: payment.month)
        if !previous.isEmpty {
            try requireUnlocked(previous.map { $0.date })
            let ids = Set(previous.map { $0.id })
            flows.removeAll { ids.contains($0.id) }
        }
        let before = Set(flows.map { $0.id })
        var draft = OperationDraft(kind: .expense, date: date, accountID: accountID)
        draft.amount = payment.total
        // Une seule charge : l'opération porte son libellé. Plusieurs : chaque sous-ligne porte le sien.
        draft.label = payment.parts.count == 1 ? payment.parts[0].flowLabel : JointPayment.label
        draft.category = payment.parts[0].category
        draft.subcategory = payment.parts[0].subcategory
        try save(draft, now: now)
        guard let index = flows.firstIndex(where: { !before.contains($0.id) }) else {
            throw OperationError.invalid("L'opération n'a pas pu être créée.")
        }
        flows[index].extra["sharing"] = .string(payment.month)
        guard payment.parts.count >= 2 else { return 1 }
        let parts = payment.parts.enumerated().map { entry in
            SplitPart(id: entry.offset, category: entry.element.category, subcategory: entry.element.subcategory,
                      amount: entry.element.amount, label: entry.element.flowLabel)
        }
        try split(flowID: flows[index].id, parts: parts, now: now)
        return parts.count
    }
}
