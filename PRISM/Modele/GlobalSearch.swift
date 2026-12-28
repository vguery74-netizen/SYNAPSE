//
//  GlobalSearch.swift
//  PRISM
//
//  La recherche globale : un seul champ pour retrouver un écran, une opération,
//  un compte, une charge fixe, un contrat, un objectif ou une réponse de l'aide.
//

import Foundation

/// Un résultat de la recherche, et où il mène.
nonisolated struct SearchHit: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case screen, operation, account, recurrence, contract, goal, help

        var title: String {
            switch self {
            case .screen: return "Écrans"
            case .operation: return "Opérations"
            case .account: return "Comptes"
            case .recurrence: return "Charges fixes"
            case .contract: return "Contrats"
            case .goal: return "Objectifs"
            case .help: return "Aide"
            }
        }
    }

    var kind: Kind
    /// Identifiant de ce que l'on a trouvé (opération, compte, réponse d'aide…).
    var key: String
    var title: String
    var detail: String
    /// Rubrique à ouvrir, par sa valeur brute.
    var section: String
    var id: String { kind.rawValue + "|" + key }
}

nonisolated enum GlobalSearch {
    /// Les écrans, avec les mots par lesquels on les cherche.
    static let screens: [(section: String, title: String, keywords: String)] = [
        ("overview", "Accueil", "tableau de bord resume reste"),
        ("operations", "Opérations", "depenses revenus virements saisie pointer mouvements"),
        ("budget", "Budget", "enveloppes plafond"),
        ("calendar", "Calendrier", "echeances mois jours"),
        ("analysis", "Analyse", "tendances graphique taux epargne"),
        ("recurring", "Charges fixes", "abonnements recurrentes loyer prelevements"),
        ("accounts", "Comptes", "banque solde livret"),
        ("wealth", "Patrimoine", "net reserve objectifs"),
        ("loans", "Prêts", "biens immobilier credit emprunt"),
        ("portfolio", "Portefeuille", "bourse titres actions marches signaux"),
        ("contracts", "Contrats", "assurance resiliation garantie"),
        ("tax", "Paie et impôt", "fiche de paie salaire impots"),
        ("sharing", "Répartition du couple", "compte commun prorata"),
        ("homeHelp", "Emploi à domicile", "nounou garde menage cesu"),
        ("settings", "Réglages", "periodes cloture categories regles import iphone apparence"),
        ("data", "Données", "sauvegarde corbeille export fichier")
    ]

    private static func fold(_ text: String) -> String { HelpLibrary.fold(text).lowercased() }

    /// Tous les mots de la question figurent-ils dans le texte ?
    private static func matches(_ words: [String], _ text: String) -> Bool {
        let folded = fold(text)
        return words.allSatisfy { folded.contains($0) }
    }

    /// Cherche partout. Une question de moins de deux caractères ne rend rien.
    static func search(_ query: String, ledger: Ledger, perKind: Int = 6) -> [SearchHit] {
        let words: [String] = fold(query).split(whereSeparator: { $0 == " " }).map { String($0) }.filter { !$0.isEmpty }
        guard words.joined().count >= 2 else { return [] }
        var hits: [SearchHit] = []

        for screen in screens where matches(words, screen.title + " " + screen.keywords) {
            hits.append(SearchHit(kind: .screen, key: screen.section, title: screen.title, detail: "Ouvrir l'écran", section: screen.section))
        }

        // Un nombre cherche aussi les opérations de ce montant.
        let amount: Double? = words.count == 1 ? Formats.plainAmount(from: words[0]) : nil
        var found = 0
        for flow in ledger.flows.sorted(by: { $0.date != $1.date ? $0.date > $1.date : $0.id > $1.id }) {
            if flow.isTransfer && flow.isIncome { continue }
            let text = (flow.label ?? "") + " " + (flow.category ?? "") + " " + (flow.subcategory ?? "") + " " + (flow.note ?? "")
            let sameAmount = amount.map { abs($0 - flow.amount) < 0.005 } ?? false
            guard sameAmount || matches(words, text) else { continue }
            let title = flow.label ?? flow.category ?? "Opération"
            let detail = Formats.day(flow.date) + (flow.category.map { " · " + $0 } ?? "") + " · " + Formats.signedEuros(flow.signedAmount)
            hits.append(SearchHit(kind: .operation, key: flow.id, title: title, detail: detail, section: "operations"))
            found += 1
            if found >= perKind { break }
        }

        for account in ledger.accounts where matches(words, account.name + " " + account.type) {
            hits.append(SearchHit(kind: .account, key: account.id, title: account.name, detail: account.type, section: "accounts"))
        }
        for recurrence in ledger.recurrences where matches(words, recurrence.label + " " + (recurrence.category ?? "")) {
            hits.append(SearchHit(kind: .recurrence, key: recurrence.id, title: recurrence.label.isEmpty ? "Sans libellé" : recurrence.label,
                                  detail: Formats.euros(recurrence.amount) + " · " + recurrence.frequencyLabel.lowercased(), section: "recurring"))
        }
        for contract in ledger.contracts where matches(words, contract.name + " " + (contract.provider ?? "") + " " + contract.kind) {
            hits.append(SearchHit(kind: .contract, key: contract.id, title: contract.name,
                                  detail: (contract.provider.map { $0 + " · " } ?? "") + contract.kind, section: "contracts"))
        }
        for goal in ledger.goals where matches(words, goal.name) {
            hits.append(SearchHit(kind: .goal, key: goal.id, title: goal.name, detail: "Objectif d'épargne", section: "wealth"))
        }
        for topic in HelpLibrary.search(query, limit: 3) {
            hits.append(SearchHit(kind: .help, key: topic.id, title: topic.question, detail: "Réponse de l'aide", section: topic.screen ?? "overview"))
        }

        // Par nature, dans l'ordre des natures ; au plus `perKind` de chaque.
        var result: [SearchHit] = []
        for kind in SearchHit.Kind.allCases {
            result.append(contentsOf: hits.filter { $0.kind == kind }.prefix(perKind))
        }
        return result
    }
}
