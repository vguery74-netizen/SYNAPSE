//
//  Monthly.swift
//  PRISM
//
//  Les gestes du mois : le rappel du versement au compte commun, la saisie
//  groupée des charges fixes en attente, et le contrôle avant de clôturer.
//

import Foundation

nonisolated extension Database {
    /// Ce qui reste à verser au compte commun pour un mois : le montant, ou nil si rien n'est dû ou si
    /// l'opération existe déjà.
    func jointPaymentDue(month: String, data: SharingData) -> Double? {
        guard jointPaymentFlows(month: month).isEmpty else { return nil }
        let total = jointPayment(month: month, data: data).total
        return total > 0.004 ? total : nil
    }

    /// Saisit d'un coup l'opération de plusieurs échéances : chacune à la date de son échéance (au plus tard
    /// aujourd'hui), au montant de la charge fixe, et rattachée à elle. Tout ou rien. Rend le nombre d'opérations créées.
    @discardableResult
    mutating func book(_ entries: [FixedSchedule.Entry], today: String, now: String) throws -> Int {
        var created = 0
        for entry in entries {
            let recurrence = entry.recurrence
            guard let account = recurrence.accountID, accounts.contains(where: { $0.id == account }) else {
                throw OperationError.invalid("« " + recurrence.label + " » n'a pas de compte : complétez la charge fixe d'abord.")
            }
            let kind: OperationKind = recurrence.kind == .transfer ? .transfer : (recurrence.kind == .income ? .income : .expense)
            var draft = OperationDraft(kind: kind, date: min(entry.date, today), accountID: account)
            draft.amount = recurrence.amount
            draft.label = recurrence.label
            draft.recurrenceID = recurrence.id
            if kind == .transfer {
                draft.destinationID = recurrence.destinationID
            } else {
                draft.category = recurrence.category
                draft.subcategory = recurrence.subcategory
            }
            try save(draft, now: now)
            created += 1
        }
        return created
    }
}

/// Ce qu'il vaut mieux avoir réglé avant de clôturer une période.
nonisolated struct ClosingCheck: Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        var id: String
        var title: String
        /// Ce qui reste à faire ; 0 : c'est bon.
        var count: Int
        var advice: String
        var isDone: Bool { count == 0 }
    }

    var items: [Item]

    /// Vrai si rien ne reste à faire.
    var isReady: Bool { items.allSatisfy { $0.isDone } }

    /// `flows` : les opérations du foyer. `inbox` : opérations reçues de l'iPhone en attente de validation.
    /// `plan` : la période de chaque échéance ; sans lui, une échéance appartient à la période où tombe sa date.
    init(period: Period, flows: [Flow], recurrences: [Recurrence], matching: RecurrenceMatching, today: String, inbox: Int = 0,
         plan: DuePlan? = nil) {
        let inside = flows.filter { $0.countedDate >= period.start && $0.countedDate <= period.end }
        let uncleared = inside.filter { !$0.cleared && !($0.isTransfer && $0.isIncome) }.count
        let uncategorized = inside.filter { !$0.isTransfer && $0.category == nil }.count
        // Les échéances de la période qui n'ont pas été reconnues comme payées.
        var waiting = 0
        if let plan {
            // Une échéance de la période compte dès que sa date est passée, ou que la période est finie.
            for recurrence in recurrences {
                for slot in plan.slots(of: recurrence, in: period) where !matching.isPaid(recurrence, month: slot) {
                    if (recurrence.dueDate(in: slot) ?? slot) < today || period.end < today { waiting += 1 }
                }
            }
        }
        var month = plan == nil ? Dates.month(of: period.start) : "9999-12"
        let lastMonth = Dates.month(of: period.end)
        var guardCount = 0
        while month <= lastMonth && guardCount < 14 {
            let schedule = FixedSchedule(month: month, recurrences: recurrences, matching: matching, today: today)
            waiting += schedule.entries(.waiting).filter { $0.date >= period.start && $0.date <= period.end }.count
            month = Dates.addMonths(month, 1)
            guardCount += 1
        }
        let unfinished = period.end >= today
        items = [
            Item(id: "end", title: "La période est terminée", count: unfinished ? 1 : 0,
                 advice: "Elle court jusqu'au " + Formats.day(period.end) + " : des opérations peuvent encore arriver."),
            Item(id: "cleared", title: "Toutes les opérations sont pointées", count: uncleared,
                 advice: "Opérations, filtre « À pointer », face à votre relevé."),
            Item(id: "categorized", title: "Toutes les opérations ont une catégorie", count: uncategorized,
                 advice: "Opérations, filtre « Sans catégorie »."),
            Item(id: "fixed", title: "Toutes les charges fixes sont passées", count: waiting,
                 advice: "Charges fixes : saisissez-les, ou rattachez l'opération qui les a réglées."),
            Item(id: "inbox", title: "Aucune opération de l'iPhone en attente", count: inbox,
                 advice: "Bouton « iPhone » de la barre d'outils.")
        ]
    }
}
