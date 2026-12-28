//
//  CSVImport.swift
//  PRISM
//
//  Import d'un relevé bancaire au format CSV : séparateur deviné, colonnes
//  reconnues à leur en-tête, catégorie proposée par les règles, doublons
//  écartés. Mêmes principes que l'import de Balance.
//

import Foundation

/// Une règle de catégorisation : un texte contenu dans le libellé donne une catégorie.
nonisolated struct Rule: Identifiable, Hashable, Sendable {
    var id: String
    var match: String
    var category: String
    var subcategory: String?

    init(id: String, match: String, category: String, subcategory: String?) {
        self.id = id
        self.match = match
        self.category = category
        self.subcategory = subcategory
    }

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text, let match = record["match"]?.text, let category = record["cat"]?.text else { return nil }
        self.id = id
        self.match = match
        self.category = category
        self.subcategory = record["sub"]?.text
    }

    /// Première règle dont le texte figure dans le libellé, sans tenir compte de la casse.
    static func matching(_ label: String, in rules: [Rule]) -> Rule? {
        let lowered = label.lowercased()
        return rules.first { rule in
            let text = rule.match.lowercased().trimmingCharacters(in: .whitespaces)
            return !text.isEmpty && lowered.contains(text)
        }
    }
}

nonisolated enum CSVImport {
    struct Mapping: Equatable, Sendable, Codable {
        var date: Int?
        var label: Int?
        var amount: Int?
        var debit: Int?
        var credit: Int?
        var category: Int?
        var account: Int?
    }

    struct Row: Identifiable, Sendable {
        var id: Int
        var date: String
        var isIncome: Bool
        var amount: Double
        var label: String
        var category: String?
        var subcategory: String?
        var accountID: String
        /// Une opération identique existe déjà (même date, sens, montant et libellé).
        var isDuplicate: Bool
        /// La date tombe dans une période clôturée.
        var isLocked: Bool
    }

    struct Preview: Sendable {
        var rows: [Row]
        /// Lignes illisibles (montant absent ou non reconnu).
        var unreadable: Int
        var mapping: Mapping

        var fresh: [Row] { rows.filter { !$0.isDuplicate && !$0.isLocked } }
        var duplicates: Int { rows.filter { $0.isDuplicate }.count }
        var locked: Int { rows.filter { $0.isLocked && !$0.isDuplicate }.count }
    }

    /// Le séparateur le plus fréquent de la première ligne.
    static func delimiter(of text: String) -> Character {
        let line = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        var best: Character = ";"
        var bestCount = -1
        for candidate in [";", ",", "\t", "|"] as [Character] {
            let count = line.filter { $0 == candidate }.count
            if count > bestCount {
                bestCount = count
                best = candidate
            }
        }
        return best
    }

    /// Découpe le texte en lignes et en champs, guillemets compris.
    static func parse(_ text: String, delimiter: Character) -> [[String]] {
        let characters = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if quoted {
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 2
                        continue
                    }
                    quoted = false
                } else {
                    field.append(character)
                }
            } else if character == "\"" {
                quoted = true
            } else if character == delimiter {
                row.append(field)
                field = ""
            } else if character == "\n" {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else {
                field.append(character)
            }
            index += 1
        }
        row.append(field)
        rows.append(row)
        return rows.filter { !($0.count == 1 && $0[0].trimmingCharacters(in: .whitespaces).isEmpty) }
    }

    static func guess(headers: [String]) -> Mapping {
        var map = Mapping()
        func has(_ text: String, _ words: [String]) -> Bool { words.contains { text.contains($0) } }
        for (index, header) in headers.enumerated() {
            let text = header.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            if map.date == nil, text.contains("date") { map.date = index }
            // « Date opération » est une date, pas un libellé.
            if map.label == nil, !text.contains("date"),
               has(text, ["libell", "label", "nature", "description", "intitul", "motif", "operation"]) { map.label = index }
            if map.debit == nil, text.contains("debit") { map.debit = index }
            if map.credit == nil, text.contains("credit") { map.credit = index }
            if map.amount == nil, has(text, ["montant", "amount", "valeur", "somme"]) { map.amount = index }
            if map.category == nil, has(text, ["categ", "rubrique"]) { map.category = index }
            if map.account == nil, has(text, ["compte", "account"]) { map.account = index }
        }
        if map.label == nil { map.label = headers.count > 1 ? 1 : 0 }
        return map
    }

    /// « 1 234,56 € », « -12.50 », « (45,00) », « 1,234.56 » ; nil si ce n'est pas un montant.
    static func money(_ raw: String) -> Double? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        var negative = false
        if text.hasPrefix("("), text.hasSuffix(")") {
            negative = true
            text = String(text.dropFirst().dropLast())
        }
        text = text.filter { !$0.isWhitespace && $0 != "€" && $0 != "\u{00A0}" && $0 != "\u{202F}" }
        if text.hasPrefix("-") || text.hasPrefix("−") { negative = true }
        if let first = text.first, "+-−".contains(first) { text.removeFirst() }
        if let comma = text.lastIndex(of: ","), let dot = text.lastIndex(of: ".") {
            if comma > dot {
                text = text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                text = text.replacingOccurrences(of: ",", with: "")
            }
        } else {
            text = text.replacingOccurrences(of: ",", with: ".")
        }
        guard let value = Double(text), value.isFinite else { return nil }
        return negative ? -abs(value) : value
    }

    /// « 2026-11-22 », « 22/11/2026 », « 22.11.26 » ou « 22/11 » (année en cours).
    static func date(_ raw: String, today: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.count == 10, let parts = Dates.parts(text), text.split(separator: "-").count == 3 {
            return Formats.isoString(year: parts.year, month: parts.month, day: parts.day)
        }
        let pieces = text.split(whereSeparator: { $0 == "/" || $0 == "." || $0 == "-" }).map { Int($0) }
        guard pieces.count == 2 || pieces.count == 3, !pieces.contains(nil),
              let day = pieces[0], let month = pieces[1], (1...12).contains(month), (1...31).contains(day) else { return nil }
        var year = Int(today.prefix(4)) ?? 2026
        if pieces.count == 3, let given = pieces[2] {
            year = given < 100 ? given + 2000 : given
        }
        return Formats.isoString(year: year, month: month, day: day)
    }

    static func duplicateKey(date: String, isIncome: Bool, amount: Double, label: String?) -> String {
        date + "|" + (isIncome ? "in" : "out") + "|" + String(Int((amount * 100).rounded())) + "|" + (label ?? "").lowercased()
    }

    /// Lit le relevé et prépare les opérations, sans rien enregistrer.
    /// `mapping` : la correspondance des colonnes à appliquer ; sans elle, les en-têtes sont devinés.
    static func preview(text: String, database: Database, accountID: String, today: String, mapping: Mapping? = nil) -> Preview {
        let rows = parse(text, delimiter: delimiter(of: text))
        guard let headers = rows.first else { return Preview(rows: [], unreadable: 0, mapping: Mapping()) }
        let map = mapping ?? guess(headers: headers.map { $0.trimmingCharacters(in: .whitespaces) })
        var known = Set(database.flows.map { duplicateKey(date: $0.date, isIncome: $0.isIncome, amount: $0.amount, label: $0.label ?? $0.category) })
        let rules = database.rules
        let lock = database.lockChecker(today: today)
        var result: [Row] = []
        var unreadable = 0
        for (index, cells) in rows.dropFirst().enumerated() {
            func cell(_ position: Int?) -> String {
                guard let position, position >= 0, position < cells.count else { return "" }
                return cells[position].trimmingCharacters(in: .whitespaces)
            }
            var isIncome = false
            var amount = 0.0
            if map.amount != nil {
                guard let value = money(cell(map.amount)), value != 0 else { unreadable += 1; continue }
                isIncome = value > 0
                amount = abs(value)
            } else if map.debit != nil || map.credit != nil {
                if let credit = money(cell(map.credit)), credit > 0 {
                    isIncome = true
                    amount = credit
                } else if let debit = money(cell(map.debit)), debit != 0 {
                    amount = abs(debit)
                } else {
                    unreadable += 1
                    continue
                }
            } else {
                unreadable += 1
                continue
            }
            let day = date(cell(map.date), today: today) ?? today
            let label = cell(map.label)
            var category: String? = cell(map.category).isEmpty ? nil : cell(map.category)
            var subcategory: String?
            if category == nil, let rule = Rule.matching(label, in: rules) {
                category = rule.category
                subcategory = rule.subcategory
            }
            if category == nil { category = database.categoryNames(isIncome: isIncome).first }
            var account = accountID
            let accountName = cell(map.account).lowercased()
            if !accountName.isEmpty, let match = database.accounts.first(where: { $0.name.lowercased() == accountName }) {
                account = match.id
            }
            let shownLabel = label.isEmpty ? (category ?? "") : label
            let key = duplicateKey(date: day, isIncome: isIncome, amount: amount, label: shownLabel)
            let isDuplicate = !known.insert(key).inserted
            result.append(Row(id: index, date: day, isIncome: isIncome, amount: (amount * 100).rounded() / 100, label: shownLabel,
                              category: category, subcategory: subcategory, accountID: account,
                              isDuplicate: isDuplicate, isLocked: lock(day)))
        }
        return Preview(rows: result, unreadable: unreadable, mapping: map)
    }
}
