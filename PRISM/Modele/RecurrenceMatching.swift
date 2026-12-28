//
//  RecurrenceMatching.swift
//  PRISM
//
//  Le rapprochement unique entre les opérations et les charges fixes, repris de
//  Balance. Il sert à la prévision (une échéance déjà réglée n'est plus
//  attendue) et au budget (un paiement de charge fixe sort des enveloppes).
//
//  Une opération paie une charge fixe si : même compte, échéance due ce
//  mois-là, montant à 10 % près, libellé compatible, et même catégorie quand
//  les deux en ont une. Une échéance ne prend qu'un paiement par mois ; un
//  paiement ne va qu'à une charge fixe, la plus ressemblante.
//
//  Un prélèvement passe parfois du mauvais côté de la fin du mois (échéance du
//  1er débitée le 31) : à sept jours au plus de l'échéance du mois voisin, il
//  peut la régler. Une opération rattachée à la main à une charge fixe la règle
//  toujours, quels que soient son montant, son libellé ou son compte.
//
//  Une opération ventilée règle une échéance par son total, ou par une seule de
//  ses parts quand c'est elle qui a le bon montant.
//

import Foundation

/// Le libellé réel d'une opération déjà rattachée à une charge fixe : « PRLV SEPA EDF CLIENTS 0042 » pour la charge
/// « Électricité ». La clé est le libellé débarrassé des mentions bancaires et des numéros.
nonisolated struct LearnedLabel: Equatable, Sendable, Identifiable {
    var key: String
    /// Le libellé tel qu'il figurait sur l'opération, pour l'afficher.
    var label: String
    /// Le compte sur lequel ce libellé a été vu : il ne vaut que pour lui.
    var accountID: String
    var id: String { accountID + "|" + key }

    /// Une clé d'au moins trois lettres : en dessous, elle désignerait n'importe quoi.
    static func isUsable(_ key: String) -> Bool {
        key.filter { $0.isLetter }.count >= 3
    }
}

nonisolated struct RecurrenceMatching: Sendable {
    /// Identifiant d'opération → identifiant de charge fixe.
    private(set) var byFlow: [String: String] = [:]
    /// Identifiant d'opération → mois (« aaaa-mm ») de l'échéance qu'elle règle.
    private(set) var slotByFlow: [String: String] = [:]
    /// Échéances réglées, « idChargeFixe|aaaa-mm ».
    private var slots: Set<String> = []

    init() { }

    /// L'échéance de ce mois est-elle déjà réglée ?
    func isPaid(_ recurrence: Recurrence, month: String) -> Bool {
        slots.contains(recurrence.id + "|" + month)
    }

    func recurrenceID(for flow: Flow) -> String? { byFlow[flow.id] }

    /// Deux libellés ramenés à leur clé désignent-ils le même bénéficiaire ? Un libellé vide ne s'oppose à rien.
    static func compatible(_ first: String, _ second: String) -> Bool {
        if first.isEmpty || second.isEmpty || first == second { return true }
        return Labels.wordsIn(first, second) || Labels.wordsIn(second, first)
    }

    /// Une échéance tombe ce mois-là, que la charge soit encore active ou non aujourd'hui.
    static func covers(_ recurrence: Recurrence, month: String) -> Bool {
        guard let start = recurrence.start, start <= month else { return false }
        if let end = recurrence.end, end < month { return false }
        return Dates.monthsBetween(start, month) % recurrence.step == 0
    }

    /// Écart toléré, en jours, pour régler l'échéance du mois voisin.
    static let neighbourDays = 7

    /// Les échéances qu'une opération de cette date peut régler : celle de son mois, et celle d'un mois
    /// voisin si elle en est assez proche. Rend le mois de l'échéance et l'écart en jours.
    static func reachable(_ recurrence: Recurrence, date: String) -> [(month: String, distance: Int)] {
        let own = Dates.month(of: date)
        var result: [(month: String, distance: Int)] = []
        for offset in [0, -1, 1] {
            let month = offset == 0 ? own : Dates.addMonths(own, offset)
            guard covers(recurrence, month: month), let due = recurrence.dueDate(in: month) else { continue }
            let distance = abs(Dates.daysBetween(date, due))
            if offset == 0 || distance <= neighbourDays { result.append((month, distance)) }
        }
        return result
    }

    /// Ce qui peut être rattaché à une échéance : une opération simple, une opération ventilée
    /// prise en entier, ou une seule de ses parts.
    struct Candidate: Identifiable, Sendable {
        enum Shape: Sendable, Equatable { case simple, whole(parts: Int), part }
        /// L'opération, ou la première part pour une opération ventilée prise en entier.
        var flow: Flow
        /// Montant de l'opération, de la part, ou total de la ventilation.
        var amount: Double
        var shape: Shape
        /// La charge fixe qui tient déjà cette opération (pour une ventilation prise en entier : celle d'une de ses parts).
        var takenBy: String? = nil
        var id: String {
            if case .whole = shape { return "tout:" + flow.id }
            return flow.id
        }
    }

    /// Toutes les opérations entre deux dates qui peuvent régler une échéance : les sorties d'argent pour une dépense
    /// ou un virement (virements compris), les entrées pour un revenu. Celles qu'une charge fixe tient déjà sont
    /// proposées aussi, avec le nom de cette charge : les choisir les lui retire. Une opération ventilée est proposée
    /// en entier, puis part par part. Les montants les plus proches d'abord.
    func choices(for recurrence: Recurrence, due: String, flows: [Flow], from start: String, to end: String) -> [Candidate] {
        let wantsIncome: Bool = recurrence.kind == .income
        let listed: [Flow] = flows.filter { $0.isIncome == wantsIncome && $0.date >= start && $0.date <= end }
        var groups: [String: [Flow]] = [:]
        for flow in listed { if let split = flow.extra["split"]?.text { groups[split, default: []].append(flow) } }
        var found: [Candidate] = []
        var doneSplits: Set<String> = []
        for flow in listed {
            guard let split = flow.extra["split"]?.text, let parts = groups[split], parts.count > 1 else {
                found.append(Candidate(flow: flow, amount: flow.amount, shape: .simple, takenBy: byFlow[flow.id]))
                continue
            }
            if doneSplits.insert(split).inserted {
                let total = (parts.reduce(0) { $0 + $1.amount } * 100).rounded() / 100
                found.append(Candidate(flow: parts[0], amount: total, shape: .whole(parts: parts.count),
                                       takenBy: parts.compactMap { byFlow[$0.id] }.first))
            }
            found.append(Candidate(flow: flow, amount: flow.amount, shape: .part, takenBy: byFlow[flow.id]))
        }
        func rank(_ candidate: Candidate) -> (Double, Int, String) {
            (abs(candidate.amount - recurrence.amount), abs(Dates.daysBetween(candidate.flow.date, due)), candidate.id)
        }
        found.sort { rank($0) < rank($1) }
        return found
    }

    /// Opérations qui pourraient régler une échéance restée en attente : même sens, à quinze jours au plus,
    /// pas déjà prises par une charge fixe. Une opération ventilée est proposée en entier, puis part par part.
    /// Les montants les plus proches d'abord.
    /// `period` : avec la période ouverte, toutes ses opérations libres sont proposées elles aussi, quelle que soit
    /// leur distance à l'échéance.
    func candidates(for recurrence: Recurrence, due: String, flows: [Flow], limit: Int = 12, period: Period? = nil) -> [Candidate] {
        var free: [Flow] = []
        for flow in flows where byFlow[flow.id] == nil {
            switch recurrence.kind {
            case .transfer: guard flow.isTransfer, !flow.isIncome else { continue }
            case .income: guard !flow.isTransfer, flow.isIncome else { continue }
            case .expense: guard !flow.isTransfer, !flow.isIncome else { continue }
            }
            let isInPeriod: Bool = period.map { flow.date >= $0.start && flow.date <= $0.end } ?? false
            guard isInPeriod || abs(Dates.daysBetween(flow.date, due)) <= 15 else { continue }
            free.append(flow)
        }
        var groups: [String: [Flow]] = [:]
        for flow in free { if let split = flow.extra["split"]?.text { groups[split, default: []].append(flow) } }
        var found: [Candidate] = []
        var doneSplits: Set<String> = []
        for flow in free {
            guard let split = flow.extra["split"]?.text, let parts = groups[split], parts.count > 1 else {
                found.append(Candidate(flow: flow, amount: flow.amount, shape: .simple))
                continue
            }
            if doneSplits.insert(split).inserted {
                let total = (parts.reduce(0) { $0 + $1.amount } * 100).rounded() / 100
                found.append(Candidate(flow: parts[0], amount: total, shape: .whole(parts: parts.count)))
            }
            found.append(Candidate(flow: flow, amount: flow.amount, shape: .part))
        }
        func rank(_ candidate: Candidate) -> (Double, Int, String) {
            (abs(candidate.amount - recurrence.amount), abs(Dates.daysBetween(candidate.flow.date, due)), candidate.id)
        }
        found.sort { rank($0) < rank($1) }
        return Array(found.prefix(limit))
    }

    private static func same(_ first: String, _ second: String) -> Bool {
        // Le plus souvent les deux textes sont identiques : la comparaison tolérante n'est faite que sinon.
        first == second || first.compare(second, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    private struct Pair {
        var index: Int
        var recurrenceID: String
        var slot: String
        var score: Double
        var flowID: String
        /// Proposée grâce à un libellé appris, et non par les règles habituelles.
        var isTaught = false
    }

    /// Écart de montant toléré pour une opération dont le libellé a été appris (au lieu de 10 %) : une facture
    /// reconnue à son libellé réel peut varier d'un mois à l'autre.
    static let learnedTolerance = 0.5

    /// `learned` : les libellés réels appris pour chaque charge fixe (voir `Database.learnedLabels`).
    init(flows: [Flow], recurrences: [Recurrence], learned: [String: [LearnedLabel]] = [:]) {
        let candidates = recurrences.filter { $0.amount > 0 && $0.start != nil }
        guard !candidates.isEmpty else { return }
        let keys: [String] = candidates.map { Labels.key($0.label) }
        let ids: [String] = candidates.map { $0.id }
        let kinds: [Recurrence.Kind] = candidates.map { $0.kind }
        let accountIDs: [String?] = candidates.map { $0.accountID }
        let amounts: [Double] = candidates.map { $0.amount }
        var byAccount: [String: [Int]] = [:]
        for (position, accountID) in accountIDs.enumerated() {
            if let accountID { byAccount[accountID, default: []].append(position) }
        }
        // Libellés appris : « compte|clé du libellé » mène aux charges fixes qui l'ont déjà reçu.
        var byLearned: [String: [Int]] = [:]
        for (position, id) in ids.enumerated() {
            for known in learned[id] ?? [] where !known.key.isEmpty {
                byLearned[known.accountID + "|" + known.key, default: []].append(position)
            }
        }

        // Une opération ventilée peut régler une échéance en entier (c'est son total qui compte) ou par
        // une seule de ses parts. On essaie les deux ; une part rattachée à la main ne se recolle qu'avec
        // les parts rattachées à la même charge fixe.
        struct Unit {
            var flow: Flow
            var ids: [String]
            var categories: [String]
            var isWhole: Bool
        }
        var units: [Unit] = []
        var groups: [String: Int] = [:]
        for flow in flows {
            units.append(Unit(flow: flow, ids: [flow.id], categories: flow.category.map { [$0] } ?? [], isWhole: false))
            guard let split = flow.extra["split"]?.text else { continue }
            let group = split + "|" + (flow.extra["rec"]?.text ?? "")
            if let index = groups[group] {
                units[index].flow.amount += flow.amount
                units[index].ids.append(flow.id)
                if let category = flow.category { units[index].categories.append(category) }
            } else {
                groups[group] = units.count
                units.append(Unit(flow: flow, ids: [flow.id], categories: flow.category.map { [$0] } ?? [], isWhole: true))
            }
        }
        // Un « tout » d'une seule part ferait doublon avec la part elle-même.
        units.removeAll { $0.isWhole && $0.ids.count < 2 }

        var pairs: [Pair] = []
        for (index, unit) in units.enumerated() {
            let flow = unit.flow
            let isTransfer = flow.isTransfer
            if isTransfer && flow.isIncome { continue }
            if !isTransfer && PeriodSummary.isRefund(flow) { continue }
            let month = Dates.month(of: flow.date)
            // À ressemblance égale, le tout passe avant ses parts.
            let bonus: Double = unit.isWhole ? 5 : 0
            // Un rattachement vers une charge fixe supprimée ne vaut plus rien.
            let linked: String? = flow.extra["rec"]?.text.flatMap { id in candidates.contains { $0.id == id } ? id : nil }
            var flowKey: String?
            // Seules comptent la charge fixe rattachée à la main, sinon celles du même compte : inutile de passer
            // toutes les charges en revue pour chaque opération. L'ordre des charges est conservé.
            var positions: [Int] = linked != nil ? ids.indices.filter { ids[$0] == linked } : (byAccount[flow.accountID] ?? [])
            // Les charges fixes qui ont appris ce libellé sur ce compte s'ajoutent à celles du compte.
            var taught: [Int] = []
            if linked == nil && !byLearned.isEmpty {
                let key: String = Labels.key(flow.label)
                flowKey = key
                taught = key.isEmpty ? [] : (byLearned[flow.accountID + "|" + key] ?? [])
                for position in taught where !positions.contains(position) { positions.append(position) }
            }
            for position in positions {
                if let linked, linked == ids[position] {
                    // Rattachée à la main : elle règle l'échéance choisie, sinon la plus proche, sans autre condition.
                    let recurrence = candidates[position]
                    let chosen: String? = flow.extra["recMonth"]?.text.flatMap { RecurrenceMatching.covers(recurrence, month: $0) ? $0 : nil }
                    let nearest = RecurrenceMatching.reachable(recurrence, date: flow.date).min { $0.distance < $1.distance }
                    let slot = recurrence.id + "|" + (chosen ?? nearest?.month ?? month)
                    pairs.append(Pair(index: index, recurrenceID: recurrence.id, slot: slot, score: 1000 + bonus, flowID: flow.id))
                    continue
                }
                if linked != nil { continue }
                // Nature, compte et montant se contrôlent sur des tableaux simples : la charge fixe entière n'est lue
                // que pour les rares opérations qui passent ces trois filtres.
                if isTransfer {
                    guard kinds[position] == .transfer else { continue }
                } else {
                    guard kinds[position] == (flow.isIncome ? Recurrence.Kind.income : Recurrence.Kind.expense) else { continue }
                }
                // Libellé appris : c'est lui qui désigne la charge fixe. Le compte de la charge, sa catégorie et son
                // libellé ne sont plus exigés, et le montant peut s'écarter davantage.
                let isTaught: Bool = taught.contains(position)
                if isTaught {
                    guard abs(flow.amount - amounts[position]) / amounts[position] <= RecurrenceMatching.learnedTolerance else { continue }
                } else {
                    guard accountIDs[position] == flow.accountID,
                          abs(flow.amount - amounts[position]) / amounts[position] <= 0.10 else { continue }
                }
                let recurrence = candidates[position]
                let key: String = flowKey ?? Labels.key(flow.label)
                flowKey = key
                if !isTaught {
                    guard RecurrenceMatching.compatible(key, keys[position]) else { continue }
                    if recurrence.kind == .expense, let wanted = recurrence.category, !unit.categories.isEmpty,
                       !unit.categories.contains(where: { RecurrenceMatching.same(wanted, $0) }) { continue }
                }
                var base = 100.0 + bonus
                if isTaught { base += 60 }
                else if !key.isEmpty && !keys[position].isEmpty { base += key == keys[position] ? 50 : 25 }
                base += 20 - min(20, abs(flow.amount - recurrence.amount) / max(1, recurrence.amount) * 200)
                for reach in RecurrenceMatching.reachable(recurrence, date: flow.date) {
                    let score = base + 10 - min(10, Double(reach.distance) / 3)
                    pairs.append(Pair(index: index, recurrenceID: recurrence.id, slot: recurrence.id + "|" + reach.month, score: score, flowID: flow.id,
                                      isTaught: isTaught))
                }
            }
        }
        pairs.sort { $0.score != $1.score ? $0.score > $1.score : $0.flowID < $1.flowID }
        // Une opération ne paie qu'une fois : le tout pris, ses parts ne sont plus libres, et inversement.
        var used: Set<String> = []
        // « ventilation|charge fixe » déjà servie : les parts d'un même prélèvement portent toutes son libellé, mais
        // un libellé appris n'en donne qu'une à la charge. Les autres restent libres pour d'autres charges fixes.
        var served: Set<String> = []
        for pair in pairs where !slots.contains(pair.slot) {
            let ids = units[pair.index].ids
            if ids.contains(where: { used.contains($0) }) { continue }
            let split: String? = units[pair.index].flow.extra["split"]?.text
            if pair.isTaught, let split, served.contains(split + "|" + pair.recurrenceID) { continue }
            if let split { served.insert(split + "|" + pair.recurrenceID) }
            slots.insert(pair.slot)
            for id in ids {
                used.insert(id)
                byFlow[id] = pair.recurrenceID
                slotByFlow[id] = String(pair.slot.suffix(7))
            }
        }
    }
}
