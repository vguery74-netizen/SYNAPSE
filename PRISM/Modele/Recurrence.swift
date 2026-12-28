//
//  Recurrence.swift
//  PRISM
//
//  Les charges fixes de Balance : une dépense, un revenu ou un virement qui
//  revient chaque mois, chaque trimestre ou chaque année. Lues depuis la
//  feuille Recurrences ; leur modification viendra dans un prochain lot.
//

import Foundation

nonisolated struct Recurrence: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case income = "in"
        case expense = "out"
        case transfer = "tr"
    }

    var id: String
    var kind: Kind
    var amount: Double
    var label: String
    var category: String?
    var subcategory: String?
    var accountID: String?
    /// Compte d'arrivée d'un virement programmé.
    var destinationID: String?
    /// monthly, quarterly ou yearly.
    var frequency: String
    var day: Int
    /// Premier et dernier mois, « aaaa-mm ».
    var start: String?
    var end: String?
    var isActive: Bool

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text else { return nil }
        self.id = id
        self.kind = Kind(rawValue: record["type"]?.text ?? "out") ?? .expense
        self.amount = abs(record["amount"]?.number ?? 0)
        self.label = record["label"]?.text ?? record["cat"]?.text ?? "Charge fixe"
        self.category = record["cat"]?.text
        self.subcategory = record["sub"]?.text
        self.accountID = record["account"]?.text
        self.destinationID = record["dest"]?.text
        self.frequency = record["freq"]?.text ?? "monthly"
        self.day = max(1, min(31, Int(record["day"]?.number ?? 1)))
        self.start = record["start"]?.text.map { String($0.prefix(7)) }
        self.end = record["end"]?.text.map { String($0.prefix(7)) }
        self.isActive = record["active"]?.flag ?? false
    }

    init(id: String, kind: Kind, amount: Double, label: String, category: String?, subcategory: String?,
         accountID: String?, destinationID: String?, frequency: String, day: Int, start: String?, end: String?, isActive: Bool) {
        self.id = id
        self.kind = kind
        self.amount = amount
        self.label = label
        self.category = category
        self.subcategory = subcategory
        self.accountID = accountID
        self.destinationID = destinationID
        self.frequency = frequency
        self.day = day
        self.start = start
        self.end = end
        self.isActive = isActive
    }

    static let columns = ["id", "type", "amount", "label", "cat", "sub", "account", "dest", "freq", "day", "start", "end", "active", "lastGen"]

    /// Valeurs à écrire dans la feuille (la colonne lastGen n'est pas touchée).
    var values: [String: JSONValue] {
        func text(_ value: String?) -> JSONValue { value.map { .string($0) } ?? .null }
        return ["type": .string(kind.rawValue), "amount": .number(amount), "label": .string(label),
                "cat": text(category), "sub": text(subcategory), "account": text(accountID), "dest": text(destinationID),
                "freq": .string(frequency), "day": .number(Double(day)), "start": text(start), "end": text(end),
                "active": .bool(isActive)]
    }

    /// Nombre de mois entre deux échéances.
    var step: Int {
        switch frequency {
        case "yearly": return 12
        case "quarterly": return 3
        default: return 1
        }
    }

    var frequencyLabel: String {
        switch frequency {
        case "yearly": return "Annuel"
        case "quarterly": return "Trimestriel"
        default: return "Mensuel"
        }
    }

    /// Montant ramené au mois (une charge trimestrielle compte pour un tiers).
    var monthlyAmount: Double { amount / Double(step) }

    /// En vigueur ce mois-là (« aaaa-mm ») ?
    func isActive(in month: String) -> Bool {
        guard isActive, let start, start <= month else { return false }
        if let end, end < month { return false }
        return true
    }

    /// Une échéance tombe-t-elle ce mois-là ?
    func isDue(in month: String) -> Bool {
        guard isActive(in: month), let start else { return false }
        let gap = Dates.monthsBetween(start, month)
        return gap >= 0 && gap % step == 0
    }

    /// Date de l'échéance d'un mois donné, le jour étant ramené à la longueur du mois.
    func dueDate(in month: String) -> String? {
        let pieces = month.split(separator: "-").compactMap { Int($0) }
        guard pieces.count >= 2 else { return nil }
        let last = Dates.daysInMonth(year: pieces[0], month: pieces[1])
        return Dates.make(year: pieces[0], month: pieces[1], day: min(day, last))
    }

    /// Prochaine échéance à partir d'une date (incluse), ou nil s'il n'y en a plus.
    func nextDueDate(from date: String) -> String? {
        guard isActive, let start else { return nil }
        var month = start
        var guardCount = 0
        while guardCount < 1200 {
            if let end, month > end { return nil }
            if let due = dueDate(in: month), due >= date { return due }
            month = Dates.addMonths(month, step)
            guardCount += 1
        }
        return nil
    }
}
