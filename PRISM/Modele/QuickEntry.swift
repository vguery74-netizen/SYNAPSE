//
//  QuickEntry.swift
//  PRISM
//
//  Ce qui accélère la saisie : dupliquer une opération, en modifier plusieurs
//  d'un coup, tirer une règle ou une charge fixe d'une opération, garder des
//  opérations favorites, et calculer dans le champ du montant.
//

import Foundation

nonisolated extension Formats {
    /// Lit un calcul simple : « 12,50+8 », « 3x4,5 », « 100-12,5 », « 90/2 ». Multiplications et divisions d'abord.
    /// Nil si ce n'est pas un calcul valide (ou seulement un nombre : `amount(from:)` s'en charge).
    static func computed(_ text: String) -> Double? {
        var cleaned = text
        for (old, new) in [("\u{00A0}", ""), ("\u{202F}", ""), (" ", ""), ("€", ""), (",", "."), ("×", "*"), ("x", "*"), ("X", "*"),
                           ("÷", "/"), (":", "/"), ("−", "-"), ("–", "-")] {
            cleaned = cleaned.replacingOccurrences(of: old, with: new)
        }
        guard !cleaned.isEmpty else { return nil }
        // Découpage : des nombres séparés par des opérateurs ; un moins en tête ou après un opérateur appartient au nombre.
        var numbers: [Double] = []
        var operators: [Character] = []
        var current = ""
        func closeNumber() -> Bool {
            guard let value = Double(current), value.isFinite else { return false }
            numbers.append(value)
            current = ""
            return true
        }
        for character in cleaned {
            if character.isNumber || character == "." {
                current.append(character)
            } else if "+-*/".contains(character) {
                if current.isEmpty {
                    guard character == "-" else { return nil }
                    current = "-"
                } else {
                    guard closeNumber() else { return nil }
                    operators.append(character)
                }
            } else {
                return nil
            }
        }
        guard closeNumber(), !operators.isEmpty, numbers.count == operators.count + 1 else { return nil }
        // Multiplications et divisions d'abord, puis additions et soustractions.
        var terms: [Double] = [numbers[0]]
        var signs: [Character] = []
        for (index, sign) in operators.enumerated() {
            let next = numbers[index + 1]
            if sign == "*" {
                terms[terms.count - 1] *= next
            } else if sign == "/" {
                guard next != 0 else { return nil }
                terms[terms.count - 1] /= next
            } else {
                signs.append(sign)
                terms.append(next)
            }
        }
        var total = terms[0]
        for (index, sign) in signs.enumerated() { total += sign == "+" ? terms[index + 1] : -terms[index + 1] }
        guard total.isFinite else { return nil }
        return (total * 100).rounded() / 100
    }
}

nonisolated extension OperationDraft {
    /// Une copie à enregistrer comme une nouvelle opération : même contenu, autre date, ni pointée ni rattachée.
    func duplicated(on date: String) -> OperationDraft {
        var copy = self
        copy.date = date
        copy.cleared = false
        copy.editingFlowID = nil
        copy.editingTransferID = nil
        copy.refundOf = nil
        copy.recurrenceID = nil
        copy.payMonth = nil
        copy.periodShift = nil
        copy.goalID = nil
        return copy
    }
}

/// Une opération favorite : un modèle à saisir en un clic.
nonisolated struct OperationTemplate: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var kind: OperationKind
    var amount: Double
    var label: String
    var category: String?
    var subcategory: String?
    var accountID: String
    var destinationID: String?

    /// Le favori tiré d'une saisie.
    init(id: String, draft: OperationDraft) {
        self.id = id
        let title = draft.label.trimmingCharacters(in: .whitespaces)
        name = title.isEmpty ? (draft.category ?? draft.kind.title) : title
        kind = draft.kind
        amount = draft.amount
        label = draft.label
        category = draft.kind == .transfer ? nil : draft.category
        subcategory = draft.kind == .transfer ? nil : draft.subcategory
        accountID = draft.accountID
        destinationID = draft.kind == .transfer ? draft.destinationID : nil
    }

    init?(json: JSONValue) {
        guard let id = json["id"]?.text, let kind = OperationKind(rawValue: json["kind"]?.text ?? ""), let account = json["account"]?.text else { return nil }
        self.id = id
        self.kind = kind
        name = json["name"]?.text ?? ""
        amount = json["amount"]?.number ?? 0
        label = json["label"]?.text ?? ""
        category = json["cat"]?.text
        subcategory = json["sub"]?.text
        accountID = account
        destinationID = json["dest"]?.text
    }

    var json: JSONValue {
        var fields: [String: JSONValue] = ["id": .string(id), "name": .string(name), "kind": .string(kind.rawValue), "amount": .number(amount),
                                           "label": .string(label), "account": .string(accountID)]
        if let category { fields["cat"] = .string(category) }
        if let subcategory { fields["sub"] = .string(subcategory) }
        if let destinationID { fields["dest"] = .string(destinationID) }
        return .object(fields)
    }

    /// La saisie préremplie, à la date voulue.
    func draft(date: String) -> OperationDraft {
        var draft = OperationDraft(kind: kind, date: date, accountID: accountID)
        draft.amount = amount
        draft.label = label
        draft.category = category
        draft.subcategory = subcategory
        draft.destinationID = destinationID
        return draft
    }
}

nonisolated extension Recurrence {
    /// La charge fixe que cette opération laisse supposer : même montant, même libellé, même jour, chaque mois.
    /// `destinationID` : compte d'arrivée, pour un virement.
    init(id: String, from flow: Flow, destinationID: String?) {
        let kind: Recurrence.Kind = flow.isTransfer ? .transfer : (flow.isIncome ? .income : .expense)
        self.init(id: id, kind: kind, amount: flow.amount, label: flow.label ?? "", category: flow.isTransfer ? nil : flow.category,
                  subcategory: flow.isTransfer ? nil : flow.subcategory, accountID: flow.accountID,
                  destinationID: flow.isTransfer ? destinationID : nil, frequency: "monthly",
                  day: Dates.parts(flow.date)?.day ?? 1, start: Dates.month(of: flow.date), end: nil, isActive: true)
    }
}

nonisolated extension Database {
    // MARK: Favoris

    var templates: [OperationTemplate] {
        (meta("templates")?.items ?? []).compactMap { OperationTemplate(json: $0) }
    }

    mutating func saveTemplate(_ template: OperationTemplate) {
        var list = templates.filter { $0.id != template.id }
        list.append(template)
        setMeta("templates", .array(list.map { $0.json }))
    }

    mutating func deleteTemplate(id: String) {
        setMeta("templates", .array(templates.filter { $0.id != id }.map { $0.json }))
    }

    // MARK: Règle tirée d'une opération

    /// La règle « toujours classer ce libellé ainsi » : le début du libellé, jusqu'au premier mot qui porte un
    /// chiffre (date, référence), donne la catégorie de l'opération. Nil pour un virement ou sans catégorie.
    func ruleProposal(for flow: Flow, id: String) -> Rule? {
        guard !flow.isTransfer, let category = flow.category else { return nil }
        let words = (flow.label ?? "").lowercased().split(separator: " ").map { String($0) }
        var kept: [String] = []
        for word in words {
            if word.contains(where: { $0.isNumber }) { break }
            kept.append(word)
        }
        var match = kept.joined(separator: " ")
        if match.count < 3 { match = (flow.label ?? "").lowercased().trimmingCharacters(in: .whitespaces) }
        guard match.count >= 3 else { return nil }
        return Rule(id: id, match: match, category: category, subcategory: flow.subcategory)
    }

    // MARK: Modification groupée

    /// Ce que l'on change sur plusieurs opérations à la fois ; nil : on n'y touche pas.
    struct BulkChange: Equatable, Sendable {
        /// Nouvelle catégorie ; la sous-catégorie est alors remplacée par `subcategory`.
        var category: String?
        var subcategory: String?
        var accountID: String?
        var cleared: Bool?
    }

    /// Applique un changement à plusieurs opérations. Tout ou rien : une période clôturée bloque l'ensemble.
    /// La catégorie ne s'applique qu'aux opérations du sens indiqué, jamais aux virements ; le compte, jamais
    /// aux virements. Rend le nombre d'opérations réellement modifiées.
    @discardableResult
    mutating func updateFlows(_ ids: Set<String>, change: BulkChange, isIncome: Bool = false) throws -> Int {
        let indices = flows.indices.filter { ids.contains(flows[$0].id) }
        guard !indices.isEmpty else { return 0 }
        try requireUnlocked(indices.map { flows[$0].date })
        if let accountID = change.accountID, !accounts.contains(where: { $0.id == accountID }) {
            throw OperationError.invalid("Compte introuvable.")
        }
        var changed = 0
        for index in indices {
            let before = flows[index]
            if let category = change.category, !before.isTransfer, before.isIncome == isIncome {
                flows[index].category = category
                flows[index].subcategory = change.subcategory
            }
            if let accountID = change.accountID, !before.isTransfer { flows[index].accountID = accountID }
            if let cleared = change.cleared { flows[index].cleared = cleared }
            if flows[index] != before { changed += 1 }
        }
        return changed
    }
}
