//
//  Models.swift
//  PRISM
//
//  Banques, comptes, catégories et opérations. Les dates restent au format
//  « aaaa-mm-jj » : il se trie et se compare tel quel, comme dans l'appli
//  d'origine.
//

import Foundation

nonisolated struct Bank: Identifiable, Hashable, Sendable, Codable {
    var id: String
    var name: String
    var colorHex: String?

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text else { return nil }
        self.id = id
        self.name = record["name"]?.text ?? "Banque"
        self.colorHex = record["color"]?.text
    }
}

nonisolated struct Account: Identifiable, Hashable, Sendable, Codable {
    var id: String
    var bankID: String?
    var name: String
    /// Courant, Épargne, Espèces ou Placement.
    var type: String
    var isInvestment: Bool
    /// PEA, Assurance-vie, Compte-titres, Crypto… pour un placement.
    var assetType: String?
    /// Solde initial, ou montant investi pour un placement.
    var start: Double
    /// Solde réel saisi lors d'un rapprochement.
    var real: Double?
    /// Valorisation actuelle d'un placement.
    var value: Double?

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text else { return nil }
        self.id = id
        self.bankID = record["bank"]?.text
        self.name = record["name"]?.text ?? "Compte"
        self.type = record["type"]?.text ?? "Courant"
        self.isInvestment = record["class"]?.text == "invest"
        self.assetType = record["assetType"]?.text
        self.start = record["start"]?.number ?? 0
        self.real = record["real"]?.number
        self.value = record["value"]?.number
    }

    var isSavings: Bool { !isInvestment && type == "Épargne" }
}

/// Une ligne de la feuille Categories : une catégorie, ou l'une de ses sous-catégories.
nonisolated struct CategoryEntry: Hashable, Sendable, Codable {
    var isIncome: Bool
    var name: String
    var sub: String?

    init?(record: [String: JSONValue]) {
        guard let name = record["cat"]?.text else { return nil }
        self.isIncome = record["direction"]?.text == "in"
        self.name = name
        self.sub = record["sub"]?.text
    }
}

nonisolated struct Flow: Identifiable, Hashable, Sendable, Codable {
    var id: String
    /// « aaaa-mm-jj »
    var date: String
    var accountID: String
    /// Vrai pour une entrée d'argent, faux pour une sortie.
    var isIncome: Bool
    /// Toujours positif : le sens est porté par `isIncome`.
    var amount: Double
    var category: String?
    var subcategory: String?
    var label: String?
    /// Identifiant commun aux deux écritures d'un virement interne.
    var transferID: String?
    var cleared: Bool
    var note: String?
    /// Colonnes de la feuille d'origine que PRISM n'exploite pas encore
    /// (ventilation, remboursement, étiquettes, justificatif, traçabilité…) :
    /// conservées telles quelles pour ne rien perdre.
    var extra: [String: JSONValue]
    /// Le jour sous lequel l'opération est comptée dans les synthèses par période, quand ce n'est pas sa date
    /// (elle règle une charge fixe d'une autre période, ou a été déplacée à la main). Calculé, jamais enregistré.
    var periodDate: String? = nil

    /// Le jour qui range l'opération dans une période.
    var countedDate: String { periodDate ?? date }

    private enum CodingKeys: String, CodingKey {
        case id, date, accountID, isIncome, amount, category, subcategory, label, transferID, cleared, note, extra
    }

    private static let knownColumns: Set<String> = [
        "id", "date", "account", "type", "amount", "cat", "sub", "label", "transfer", "cleared", "note"
    ]

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text,
              let date = record["date"]?.text,
              let account = record["account"]?.text else { return nil }
        self.id = id
        self.date = String(date.prefix(10))
        self.accountID = account
        self.isIncome = record["type"]?.text == "in"
        self.amount = abs(record["amount"]?.number ?? 0)
        self.category = record["cat"]?.text
        self.subcategory = record["sub"]?.text
        self.label = record["label"]?.text
        self.transferID = record["transfer"]?.text
        self.cleared = record["cleared"]?.flag ?? false
        self.note = record["note"]?.text
        var rest: [String: JSONValue] = [:]
        for (key, value) in record where !Flow.knownColumns.contains(key) && value != .null {
            rest[key] = value
        }
        self.extra = rest
    }

    init(id: String, date: String, accountID: String, isIncome: Bool, amount: Double,
         category: String?, subcategory: String?, label: String?, transferID: String?,
         cleared: Bool, note: String?, extra: [String: JSONValue] = [:]) {
        self.id = id
        self.date = date
        self.accountID = accountID
        self.isIncome = isIncome
        self.amount = amount
        self.category = category
        self.subcategory = subcategory
        self.label = label
        self.transferID = transferID
        self.cleared = cleared
        self.note = note
        self.extra = extra
    }

    /// Virement entre deux comptes : neutre pour les revenus et les dépenses.
    var isTransfer: Bool { transferID != nil || category == "Virement" }

    /// Montant avec son signe : positif pour une entrée, négatif pour une sortie.
    var signedAmount: Double { isIncome ? amount : -amount }

    /// Ce qu'on affiche comme intitulé de la ligne.
    var title: String { label ?? category ?? "Opération" }
}
