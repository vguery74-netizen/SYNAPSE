//
//  OperationDraft.swift
//  PRISM
//
//  Une saisie en cours : ce que contient la fiche d'opération avant d'être
//  enregistrée. Sert pour une création comme pour une modification.
//

import Foundation

nonisolated enum OperationKind: String, CaseIterable, Identifiable, Sendable {
    case expense
    case income
    case transfer

    var id: OperationKind { self }

    var title: String {
        switch self {
        case .expense: return "Dépense"
        case .income: return "Revenu"
        case .transfer: return "Virement"
        }
    }
}

nonisolated struct OperationDraft: Sendable, Equatable {
    var kind: OperationKind
    /// « aaaa-mm-jj »
    var date: String
    var amount: Double
    /// Compte de l'opération ; compte de départ pour un virement.
    var accountID: String
    /// Compte d'arrivée d'un virement.
    var destinationID: String?
    var category: String?
    var subcategory: String?
    var label: String
    var note: String
    var cleared: Bool
    /// Case de la déclaration de revenus (7DB, 7GA, 7UD…), ou nil.
    var taxCode: String? = nil
    /// Pour un revenu : la dépense qu'il rembourse.
    var refundOf: String? = nil
    /// Charge fixe que cette opération règle, quand elle est saisie depuis son échéance.
    var recurrenceID: String? = nil
    /// Mois que finance un salaire (« aaaa-mm »), en salaire calendaire. Nil : laissé à la proposition de l'app.
    var payMonth: String? = nil
    /// Période où compter l'opération, par rapport à celle de sa date : −1 la précédente, +1 la suivante,
    /// nil ou 0 celle de sa date. Dépenses et revenus seulement.
    var periodShift: Int? = nil
    /// Objectif d'épargne qu'un virement fait avancer.
    var goalID: String? = nil
    /// Opération modifiée (dépense ou revenu), nil pour une création.
    var editingFlowID: String?
    /// Virement modifié, nil sinon.
    var editingTransferID: String?

    var isEditing: Bool { editingFlowID != nil || editingTransferID != nil }

    /// Nouvelle saisie, datée du jour, sur le compte indiqué.
    init(kind: OperationKind = .expense, date: String, accountID: String) {
        self.kind = kind
        self.date = date
        self.amount = 0
        self.accountID = accountID
        self.destinationID = nil
        self.category = nil
        self.subcategory = nil
        self.label = ""
        self.note = ""
        self.cleared = false
        self.editingFlowID = nil
        self.editingTransferID = nil
    }

    /// Reprend une opération existante. Pour un virement, retrouve ses deux écritures.
    init(flow: Flow, in database: Database) {
        if let transferID = flow.transferID {
            let pair = database.transferPair(transferID)
            let source = pair.out ?? flow
            self.kind = .transfer
            self.date = source.date
            self.amount = source.amount
            self.accountID = source.accountID
            self.destinationID = pair.into?.accountID
            // La sortie d'un virement peut porter une catégorie de budget.
            let hasCategory = source.category != nil && source.category != "Virement"
            self.category = hasCategory ? source.category : nil
            self.subcategory = hasCategory ? source.subcategory : nil
            self.label = source.label ?? ""
            self.note = source.note ?? ""
            self.cleared = source.cleared
            self.recurrenceID = source.extra["rec"]?.text
            self.goalID = source.extra["goal"]?.text
            self.editingFlowID = nil
            self.editingTransferID = transferID
        } else {
            self.kind = flow.isIncome ? .income : .expense
            self.date = flow.date
            self.amount = flow.amount
            self.accountID = flow.accountID
            self.destinationID = nil
            self.category = flow.category == "Virement" ? nil : flow.category
            self.subcategory = flow.subcategory
            self.label = flow.label ?? ""
            self.note = flow.note ?? ""
            self.cleared = flow.cleared
            self.taxCode = flow.extra["tax"]?.text
            self.refundOf = flow.isIncome ? flow.extra["refundOf"]?.text : nil
            self.recurrenceID = flow.extra["rec"]?.text
            self.payMonth = flow.isIncome ? flow.extra["payMonth"]?.text : nil
            self.periodShift = DuePlan.manualShift(flow).flatMap { $0 == 0 ? nil : $0 }
            self.editingFlowID = flow.id
            self.editingTransferID = nil
        }
    }

    /// Ce qui empêche l'enregistrement, ou nil si la saisie est complète.
    func validationError(in database: Database) -> String? {
        if !(amount > 0) {
            return "Indiquez un montant supérieur à zéro."
        }
        if Formats.date(fromISO: date) == nil {
            return "Date invalide."
        }
        if !database.accounts.contains(where: { $0.id == accountID }) {
            return "Choisissez un compte."
        }
        if kind == .transfer {
            guard let destinationID, database.accounts.contains(where: { $0.id == destinationID }) else {
                return "Choisissez le compte d'arrivée."
            }
            if destinationID == accountID {
                return "Le compte d'arrivée doit être différent du compte de départ."
            }
        }
        return nil
    }
}

/// Catégorie proposée à la saisie, d'après une règle ou l'historique.
nonisolated struct CategorySuggestion: Equatable, Sendable {
    var category: String
    var subcategory: String?
    /// Nombre d'opérations semblables dans l'historique (0 pour une règle).
    var count: Int
    var isRule: Bool

    var title: String { subcategory.map { category + " › " + $0 } ?? category }
}
