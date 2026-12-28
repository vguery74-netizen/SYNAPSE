//
//  Alerts.swift
//  PRISM
//
//  Ce qui mérite une notification du Mac : une enveloppe dépassée, une charge
//  fixe qui attend depuis cinq jours, la date limite d'un contrat qui approche.
//  Chaque alerte porte une clé stable : elle n'est envoyée qu'une fois.
//

import Foundation

nonisolated struct AlertItem: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case envelope, fixed, contract
    }

    /// Clé stable : la même situation donne la même clé d'un jour à l'autre.
    var id: String
    var kind: Kind
    var title: String
    /// Le détail, montants compris.
    var body: String
    /// Le détail sans aucun montant, quand les montants sont masqués.
    var discreet: String
    /// Rubrique à ouvrir (valeur brute).
    var section: String
}

nonisolated enum AlertPlan {
    /// Jours d'attente à partir desquels une charge fixe est signalée.
    static let waitingDays = 5

    /// Les alertes du jour, dans l'ordre : enveloppes, charges fixes, contrats.
    static func items(ledger: Ledger, kinds: Set<AlertItem.Kind>) -> [AlertItem] {
        var list: [AlertItem] = []
        let today = ledger.today
        if kinds.contains(.envelope) {
            let period = ledger.periods.current
            for row in ledger.budgetReport(of: period).rows where row.isActive && row.envelope > 0.004 && row.spent > row.envelope + 0.004 {
                let name = row.line.subcategory.map { row.line.category + " › " + $0 } ?? row.line.category
                list.append(AlertItem(
                    id: "env|" + period.start + "|" + row.line.id, kind: .envelope, title: "Enveloppe dépassée : " + name,
                    body: Formats.euros(row.spent) + " dépensés pour " + Formats.euros(row.envelope) + " prévus, soit "
                        + Formats.euros(row.spent - row.envelope) + " de trop.",
                    discreet: "Les dépenses de la période dépassent le montant prévu.", section: "budget"))
            }
        }
        if kinds.contains(.fixed) {
            let month = Dates.month(of: today)
            // Le mois précédent aussi : une échéance de fin de mois n'atteint ses cinq jours que le mois suivant.
            for shown in [Dates.addMonths(month, -1), month] {
                let schedule = FixedSchedule(month: shown, recurrences: ledger.recurrences, matching: ledger.matching, today: today)
                for entry in schedule.entries(.waiting) {
                    let days = Dates.daysBetween(entry.date, today)
                    guard days >= waitingDays, days <= 40 else { continue }
                    let label = entry.recurrence.label
                    list.append(AlertItem(
                        id: "rec|" + entry.recurrence.id + "|" + entry.date, kind: .fixed, title: "Charge fixe en attente : " + label,
                        body: Formats.euros(entry.recurrence.amount) + " attendus le " + Formats.day(entry.date)
                            + " : aucune opération reconnue depuis \(days) jours.",
                        discreet: "Attendue le " + Formats.day(entry.date) + " : aucune opération reconnue depuis \(days) jours.",
                        section: "recurring"))
                }
            }
        }
        if kinds.contains(.contract) {
            for contract in ledger.contracts {
                let state = contract.state(today: today)
                guard state.status == .soon || state.status == .urgent else { continue }
                let limit = state.deadline ?? state.end
                let left = state.days <= 0 ? "aujourd'hui" : (state.days == 1 ? "demain" : "dans \(state.days) jours")
                let what = contract.isWarranty ? "La garantie prend fin " : "Date limite pour résilier : "
                let text = what + left + " (" + Formats.day(limit) + ")."
                // Deux rappels par échéance : à l'approche, puis la dernière semaine.
                let step = state.status == .urgent ? "urgent" : "soon"
                list.append(AlertItem(id: "ct|" + contract.id + "|" + limit + "|" + step, kind: .contract,
                                      title: (contract.isWarranty ? "Garantie : " : "Contrat : ") + contract.name,
                                      body: text, discreet: text, section: "contracts"))
            }
        }
        return list
    }

    /// Celles qui n'ont pas encore été envoyées.
    static func fresh(_ items: [AlertItem], sent: [String]) -> [AlertItem] {
        let known = Set(sent)
        return items.filter { !known.contains($0.id) }
    }

    /// Le registre des clés envoyées, borné : les plus anciennes sortent.
    static func remember(_ items: [AlertItem], in sent: [String], limit: Int = 400) -> [String] {
        var list = sent
        for item in items where !list.contains(item.id) { list.append(item.id) }
        return Array(list.suffix(limit))
    }
}
