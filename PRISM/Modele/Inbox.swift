//
//  Inbox.swift
//  PRISM
//
//  La boîte de dépôt : des opérations saisies sur l'iPhone, avec un raccourci,
//  arrivent sous forme de petits fichiers dans un dossier iCloud Drive. PRISM
//  les lit, les propose, puis efface chaque fichier une fois l'opération
//  enregistrée ou écartée. Un fichier par opération : les deux appareils ne
//  touchent jamais au même.
//

import Foundation

/// Une opération déposée, telle qu'elle a été saisie.
nonisolated struct InboxItem: Identifiable, Equatable, Sendable {
    /// Nom du fichier : il identifie l'opération.
    var id: String
    var kind: OperationKind
    var amount: Double
    var date: String
    var label: String
    /// Compte, tel qu'il a été tapé ou choisi.
    var account: String
    /// Compte d'arrivée d'un virement.
    var destination: String
    var category: String
    var note: String
    /// Jeton donné par l'app de l'iPhone : il lui permet d'annuler l'envoi, et de savoir quand le Mac l'a traité.
    var token = ""
}

nonisolated enum InboxParser {
    /// Nom du fichier où PRISM dépose la liste des comptes et des catégories.
    static let referenceName = "PRISM-listes.json"
    /// Nom du fichier où PRISM dépose une copie de ses données pour l'app de l'iPhone.
    static let snapshotName = "PRISM-donnees.json"
    /// Les fichiers que PRISM dépose lui-même : ce ne sont pas des opérations à lire.
    static func isOwnFile(_ name: String) -> Bool { name == referenceName || name == snapshotName }

    private static let aliases: [String: String] = [
        "type": "type", "nature": "type", "kind": "type",
        "montant": "amount", "amount": "amount", "somme": "amount",
        "date": "date", "jour": "date",
        "libelle": "label", "label": "label", "description": "label", "quoi": "label",
        "compte": "account", "account": "account", "depuis": "account",
        "vers": "destination", "destination": "destination", "comptearrivee": "destination",
        "categorie": "category", "category": "category",
        "note": "note", "commentaire": "note",
        "id": "token", "jeton": "token", "ref": "token",
        "annule": "cancel", "annulation": "cancel", "cancel": "cancel"
    ]

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }

    /// Les champs d'un fichier : un objet JSON, ou des lignes « clé : valeur ».
    static func fields(_ text: String) -> [String: String] {
        var raw: [String: String] = [:]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), let object = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any] {
            for (key, value) in object {
                if let string = value as? String { raw[key] = string } else if let number = value as? NSNumber { raw[key] = number.stringValue }
            }
        } else {
            for line in trimmed.split(whereSeparator: { $0.isNewline }) {
                guard let cut = line.firstIndex(where: { $0 == ":" || $0 == "=" }) else { continue }
                raw[String(line[..<cut])] = String(line[line.index(after: cut)...])
            }
        }
        var result: [String: String] = [:]
        for (key, value) in raw {
            let name = fold(key).filter { $0.isLetter }
            guard let field = aliases[name] else { continue }
            result[field] = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    static func kind(_ text: String?) -> OperationKind {
        let value = fold(text ?? "")
        if value.hasPrefix("rev") || value.hasPrefix("inc") || value.hasPrefix("ent") { return .income }
        if value.hasPrefix("vir") || value.hasPrefix("tra") { return .transfer }
        return .expense
    }

    /// Lit « 2026-11-25 », « 2026-11-25T14:30… » ou « 25/11/2026 ».
    static func date(_ text: String?) -> String? {
        let value = (text ?? "").trimmingCharacters(in: .whitespaces)
        let numbers = value.prefix(10).split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        let isISO = numbers[0] > 31
        let year = isISO ? numbers[0] : numbers[2], month = numbers[1], day = isISO ? numbers[2] : numbers[0]
        guard year >= 2000, year <= 2100, (1...12).contains(month), day >= 1, day <= Dates.daysInMonth(year: year, month: month) else { return nil }
        return Dates.make(year: year, month: month, day: day)
    }

    /// Le jeton de l'opération qu'un fichier demande d'annuler, ou nil si ce n'est pas une annulation.
    static func cancellation(_ text: String) -> String? {
        let token = fields(text)["cancel"] ?? ""
        return token.isEmpty ? nil : token
    }

    /// Lit un fichier déposé. nil si le montant manque ou n'est pas un nombre positif.
    static func parse(text: String, fileName: String, fallbackDate: String) -> InboxItem? {
        let found = fields(text)
        guard let amount = found["amount"].flatMap({ Formats.amount(from: $0) }).map({ abs(($0 * 100).rounded() / 100) }), amount > 0 else { return nil }
        return InboxItem(id: fileName, kind: kind(found["type"]), amount: amount, date: date(found["date"]) ?? fallbackDate,
                         label: found["label"] ?? "", account: found["account"] ?? "", destination: found["destination"] ?? "",
                         category: found["category"] ?? "", note: found["note"] ?? "", token: found["token"] ?? "")
    }

    /// Retrouve un compte par son nom : égal sans tenir compte de la casse ni des accents, sinon le seul qui le contient.
    static func accountID(named name: String, in accounts: [Account]) -> String? {
        let wanted = fold(name.trimmingCharacters(in: .whitespaces))
        guard !wanted.isEmpty else { return nil }
        if let exact = accounts.first(where: { fold($0.name) == wanted }) { return exact.id }
        let partial = accounts.filter { fold($0.name).contains(wanted) }
        return partial.count == 1 ? partial[0].id : nil
    }
}

nonisolated extension Database {
    /// Fichiers déjà importés ou écartés : un fichier qui réapparaît n'est pas repris.
    var inboxSeen: Set<String> {
        Set((meta("inboxSeen")?.items ?? []).compactMap { $0.text })
    }

    /// Jetons des dépôts déjà traités (enregistrés, écartés ou annulés) : l'app de l'iPhone cesse de les montrer en attente.
    var inboxTokens: Set<String> {
        Set((meta("inboxTokens")?.items ?? []).compactMap { $0.text })
    }

    mutating func markInboxSeen(_ id: String, token: String = "") {
        var list: [String] = (meta("inboxSeen")?.items ?? []).compactMap { $0.text }
        if !list.contains(id) {
            list.append(id)
            setMeta("inboxSeen", .array(list.suffix(400).map { .string($0) }))
        }
        guard !token.isEmpty else { return }
        var tokens: [String] = (meta("inboxTokens")?.items ?? []).compactMap { $0.text }
        guard !tokens.contains(token) else { return }
        tokens.append(token)
        setMeta("inboxTokens", .array(tokens.suffix(400).map { .string($0) }))
    }

    /// Prépare l'opération d'un dépôt : compte retrouvé par son nom s'il a été saisi, sinon laissé vide
    /// pour être demandé à la validation ; catégorie déposée si elle existe, sinon celle que PRISM
    /// proposerait pour ce libellé.
    func draft(for item: InboxItem) -> OperationDraft {
        let usable: [Account] = accounts
        var draft = OperationDraft(kind: item.kind, date: item.date, accountID: InboxParser.accountID(named: item.account, in: usable) ?? "")
        draft.amount = item.amount
        draft.label = item.label
        draft.note = item.note
        if item.kind == .transfer {
            draft.destinationID = InboxParser.accountID(named: item.destination, in: usable)
            return draft
        }
        let names = categoryNames(isIncome: item.kind == .income)
        let wanted = item.category.trimmingCharacters(in: .whitespaces)
        if let known = names.first(where: { $0.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            draft.category = known
        } else if let proposal = suggestion(label: item.label, kind: item.kind) {
            draft.category = proposal.category
            draft.subcategory = proposal.subcategory
        }
        return draft
    }

    /// La liste des comptes et des catégories, pour que le raccourci les propose. Aucun montant.
    var inboxReference: String {
        let separate = separateAccountIDs
        let names: [String] = accounts.filter { !separate.contains($0.id) && !$0.isInvestment }.map { $0.name }
        let object: [String: Any] = ["comptes": names, "depenses": categoryNames(isIncome: false), "revenus": categoryNames(isIncome: true)]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
