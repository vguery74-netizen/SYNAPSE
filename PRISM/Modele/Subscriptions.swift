//
//  Subscriptions.swift
//  PRISM
//
//  Suivi des abonnements : pour chaque charge fixe, les prélèvements réellement
//  passés, la dernière hausse de tarif et les charges qui ne passent plus.
//  Rapprochement repris de Balance : le libellé fait foi (même compte, montant
//  entre 40 % et 250 % du montant prévu) ; sans libellé exploitable, il faut la
//  même catégorie et un montant à 10 % près.
//

import Foundation

nonisolated enum Labels {
    /// Mots d'un relevé qui ne désignent pas le bénéficiaire.
    static let noise: Set<String> = [
        "carte", "cb", "cheque", "chq", "prlv", "prel", "prelevement", "prelvt",
        "vir", "virement", "vrst", "sepa", "ddse", "ach", "achat", "paiement", "pmt",
        "retrait", "facture", "fact", "ref", "mandat", "echeance", "ech",
        "du", "le", "no", "num", "de", "des", "par", "pour", "sur",
        "janvier", "fevrier", "mars", "avril", "mai", "juin", "juillet",
        "aout", "septembre", "octobre", "novembre", "decembre"
    ]

    /// Minuscules, sans accents, tout ce qui n'est ni lettre ni chiffre devient une espace.
    static func normalized(_ text: String?) -> String {
        let folded = (text ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let cleaned = String(folded.map { character -> Character in
            (character >= "a" && character <= "z") || (character >= "0" && character <= "9") ? character : " "
        })
        return cleaned.split(separator: " ").joined(separator: " ")
    }

    /// Clés déjà calculées, par libellé : les mêmes libellés reviennent d'un mois sur l'autre, et le calcul
    /// (accents, découpage, tri des mots) est demandé pour chaque opération à chaque affichage.
    nonisolated private final class Memo: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [String: String] = [:]

        func key(for text: String, make: (String) -> String) -> String {
            lock.lock()
            if let found = known[text] {
                lock.unlock()
                return found
            }
            lock.unlock()
            let key = make(text)
            lock.lock()
            if known.count >= 20_000 { known.removeAll() }
            known[text] = key
            lock.unlock()
            return key
        }
    }

    private static let memo = Memo()

    /// Clé de regroupement : « PRLV SEPA NETFLIX 202606 » devient « netflix ».
    static func key(_ text: String?) -> String {
        guard let text, !text.isEmpty else { return "" }
        return memo.key(for: text, make: makeKey)
    }

    private static func makeKey(_ text: String) -> String {
        normalized(text).split(separator: " ").map(String.init).filter { token in
            if token.allSatisfy({ $0.isNumber }) { return false }
            if token.count <= 4 && token.contains(where: { $0.isNumber }) { return false }
            return !noise.contains(token)
        }.joined(separator: " ")
    }

    /// Tous les mots de `small` (trois lettres au moins) figurent-ils, entiers, dans `big` ?
    static func wordsIn(_ small: String, _ big: String) -> Bool {
        let words: [String] = small.split(separator: " ").map { String($0) }.filter { $0.count >= 3 }
        guard !words.isEmpty else { return false }
        let known: Set<String> = Set(big.split(separator: " ").map { String($0) })
        return words.allSatisfy { word in known.contains(word) }
    }
}

nonisolated struct Subscription: Identifiable, Sendable {
    struct Change: Sendable {
        var from: Double
        var to: Double
        var since: String
        /// Effet sur un an.
        var yearly: Double
        var difference: Double { to - from }
    }

    var recurrence: Recurrence
    /// Prélèvements reconnus, du plus ancien au plus récent.
    var payments: [Flow]
    /// Dernier changement de tarif, s'il date de moins de 400 jours.
    var change: Change?
    /// Plus rien n'est passé depuis nettement plus longtemps que le rythme prévu.
    var isStale: Bool

    var id: String { recurrence.id }
    var annual: Double { recurrence.monthlyAmount * 12 }
    var last: Flow? { payments.last }

    /// `learned` : les libellés réels appris pour chaque charge fixe ; une opération qui en porte un lui revient.
    static func list(recurrences: [Recurrence], flows: [Flow], today: String, learned: [String: [LearnedLabel]] = [:]) -> [Subscription] {
        let candidates = recurrences.filter { $0.kind == .expense && $0.isActive }
        var byLearned: [String: [Int]] = [:]
        for (index, recurrence) in candidates.enumerated() {
            for known in learned[recurrence.id] ?? [] where !known.key.isEmpty {
                byLearned[known.accountID + "|" + known.key, default: []].append(index)
            }
        }
        let keys = candidates.map { Labels.key($0.label) }
        let amounts = candidates.map { $0.amount }
        let accountIDs = candidates.map { $0.accountID }
        let starts = candidates.map { $0.start }
        // Les charges fixes de chaque compte, dans leur ordre : une opération n'est comparée qu'à celles de son compte.
        var byAccount: [String: [Int]] = [:]
        for (index, accountID) in accountIDs.enumerated() {
            if let accountID { byAccount[accountID, default: []].append(index) }
        }
        var paid: [String: [Flow]] = [:]
        for flow in flows where !flow.isIncome && flow.date <= today && !flow.isTransfer
            && flow.category != "Remboursement" && flow.extra["refundOf"]?.text == nil {
            let flowKey = Labels.key(flow.label)
            let flowMonth = Dates.month(of: flow.date)
            var best: Recurrence?
            var bestScore = 0.0
            let taught: [Int] = byLearned.isEmpty || flowKey.isEmpty ? [] : (byLearned[flow.accountID + "|" + flowKey] ?? [])
            var positions: [Int] = byAccount[flow.accountID] ?? []
            for index in taught where !positions.contains(index) { positions.append(index) }
            for index in positions {
                // Les contrôles les plus fréquents se font sur des tableaux simples : lire la charge fixe entière
                // à chaque tour, pour chaque opération, coûtait l'essentiel du temps.
                let amount = amounts[index]
                let isTaught: Bool = taught.contains(index)
                guard isTaught || accountIDs[index] == flow.accountID, amount > 0 else { continue }
                if let start = starts[index], flowMonth < start { continue }
                let recurrence = candidates[index]
                let ratio = flow.amount / amount
                let key = keys[index]
                var score: Double
                if isTaught {
                    // Libellé appris : il désigne la charge fixe, quel que soit le libellé de celle-ci.
                    guard ratio >= 0.4, ratio <= 2.5 else { continue }
                    score = 250
                } else if !flowKey.isEmpty && !key.isEmpty {
                    // Le rapport des montants d'abord : c'est le contrôle le moins coûteux.
                    guard ratio >= 0.4, ratio <= 2.5,
                          flowKey == key || Labels.wordsIn(key, flowKey) || Labels.wordsIn(flowKey, key) else { continue }
                    score = flowKey == key ? 200 : 150
                } else {
                    guard let category = recurrence.category, flow.category == category,
                          (recurrence.subcategory ?? "") == (flow.subcategory ?? ""), abs(ratio - 1) <= 0.1 else { continue }
                    score = 100
                }
                score -= min(40, abs(ratio - 1) * 100)
                if score > bestScore {
                    bestScore = score
                    best = recurrence
                }
            }
            if let best {
                paid[best.id, default: []].append(flow)
            }
        }
        let yearAgo = Dates.addDays(today, -400)
        return candidates.map { recurrence in
            let payments = (paid[recurrence.id] ?? []).sorted { $0.date < $1.date }
            var change: Change?
            var isStale = false
            if let last = payments.last {
                // Dernier changement de tarif : on remonte tant que le montant est le même.
                var index = payments.count - 1
                let tolerance = max(0.5, last.amount * 0.01)
                while index > 0 && abs(payments[index - 1].amount - last.amount) < tolerance { index -= 1 }
                if index > 0 && payments[index].date >= yearAgo {
                    let before = payments[index - 1].amount
                    change = Change(from: before, to: last.amount, since: payments[index].date,
                                    yearly: (last.amount - before) * 12 / Double(recurrence.step))
                }
                isStale = Double(Dates.daysBetween(last.date, today)) > Double(recurrence.step) * 31 * 1.6 + 10
            }
            return Subscription(recurrence: recurrence, payments: payments, change: change, isStale: isStale)
        }.sorted { $0.annual != $1.annual ? $0.annual > $1.annual : $0.recurrence.label < $1.recurrence.label }
    }
}
