//
//  BrokerImport.swift
//  PRISM
//
//  L'import d'un relevé d'ordres au format CSV, quel que soit le courtier : l'en-tête est
//  cherché, les colonnes sont reconnues à leur nom, chaque ligne est montrée avant d'être
//  enregistrée. Un ordre déjà présent n'est pas repris deux fois.
//

import Foundation

nonisolated enum BrokerImport {
    enum Column: String, CaseIterable, Identifiable, Sendable {
        case date, kind, name, isin, ticker, quantity, price, fees, amount, currency
        var id: String { rawValue }
        var title: String {
            switch self {
            case .date: return "Date"
            case .kind: return "Nature de l'opération"
            case .name: return "Titre"
            case .isin: return "Code ISIN"
            case .ticker: return "Code du titre"
            case .quantity: return "Quantité"
            case .price: return "Cours"
            case .fees: return "Frais"
            case .amount: return "Montant"
            case .currency: return "Devise"
            }
        }
        /// Les mots d'en-tête, du plus précis au plus vague.
        var words: [String] {
            switch self {
            case .date: return ["date operation", "date d'operation", "date execution", "date d'execution", "trade date", "date"]
            case .kind: return ["sens", "type d'operation", "type operation", "nature", "side", "transaction type", "type", "operation"]
            case .isin: return ["isin"]
            case .ticker: return ["ticker", "symbol", "symbole", "mnemo", "code"]
            case .name: return ["valeur", "titre", "produit", "product", "designation", "instrument", "libelle", "name", "nom"]
            case .quantity: return ["quantite", "qte", "quantity", "nombre", "shares", "qty"]
            case .price: return ["cours", "prix unitaire", "prix", "price"]
            case .fees: return ["frais", "commission", "courtage", "fee"]
            case .amount: return ["montant net", "net", "montant", "total", "amount", "value"]
            case .currency: return ["devise", "currency"]
            }
        }
    }
    typealias Mapping = [Column: Int]

    enum Status: Equatable, Sendable {
        case ready, duplicate
        /// Le titre n'est pas encore relié à un code.
        case unknownTitle
        /// Devise autre que l'euro : le montant en euros doit être saisi à la main.
        case foreign(String)
    }

    struct Row: Identifiable, Equatable, Sendable {
        var id: Int
        var type: String
        var date: String
        var name: String
        var isin: String
        var ticker: String?
        var quantity: Double
        var price: Double
        var fees: Double
        var amount: Double
        var status: Status
        /// Ce qui relie toutes les lignes d'un même titre : son ISIN, sinon son nom.
        var titleKey: String { isin.isEmpty ? BrokerImport.plain(name) : isin }
    }

    struct Preview: Equatable, Sendable {
        var headers: [String]
        var mapping: Mapping
        var rows: [Row]
        /// Versements, retraits et lignes sans rapport avec un titre : laissés de côté.
        var skipped: Int
        /// Lignes qui ressemblent à un ordre mais que l'on n'a pas su lire, avec leur numéro.
        var unreadable: [Int]
        var ready: [Row] { rows.filter { $0.status == .ready } }
        var unknown: [Row] { var seen: Set<String> = []; return rows.filter { $0.status == .unknownTitle && seen.insert($0.titleKey).inserted } }
        var isUsable: Bool { mapping[.date] != nil && (mapping[.name] != nil || mapping[.isin] != nil || mapping[.ticker] != nil) && (mapping[.quantity] != nil || mapping[.amount] != nil) }
    }

    static func plain(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "\u{FEFF}", with: "")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Le texte d'un fichier : UTF-8, sinon l'ancien codage de Windows, encore courant dans les relevés.
    static func text(from data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    static func guess(_ headers: [String]) -> Mapping {
        let names = headers.map(plain)
        var map: Mapping = [:], taken: Set<Int> = []
        // Chaque colonne prend le meilleur en-tête encore libre ; les mots précis passent avant les vagues.
        for column in [Column.isin, .currency, .date, .quantity, .fees, .price, .kind, .ticker, .name, .amount] {
            search: for word in column.words {
                for exact in [true, false] {
                    if let index = names.indices.first(where: { !taken.contains($0) && (exact ? names[$0] == word : contains(names[$0], word)) }) {
                        map[column] = index
                        taken.insert(index)
                        break search
                    }
                }
            }
        }
        return map
    }
    private static func contains(_ text: String, _ word: String) -> Bool {
        guard let range = text.range(of: word) else { return false }
        return range.lowerBound == text.startIndex || !text[text.index(before: range.lowerBound)].isLetter
    }

    /// La nature d'une opération d'après son libellé ; nil si elle ne concerne pas un titre.
    static func kind(_ text: String) -> String? {
        let t = plain(text)
        func has(_ words: [String]) -> Bool { words.contains { contains(t, $0) } }
        if has(["dividende", "dividend", "coupon", "distribution", "div."]) { return "div" }
        if has(["achat", "buy", "souscription", "acquisition", "bought"]) || t == "a" { return "buy" }
        if has(["vente", "sell", "cession", "rachat", "sold"]) || t == "v" { return "sell" }
        if has(["frais", "droits de garde", "commission", "fee", "taxe"]) { return "fee" }
        return nil
    }

    static func isISIN(_ text: String) -> Bool {
        let code = Array(text.uppercased().utf8)
        guard code.count == 12, code[0] >= 65, code[0] <= 90, code[1] >= 65, code[1] <= 90, code[11] >= 48, code[11] <= 57 else { return false }
        var digits: [Int] = []
        for byte in code {
            if byte >= 48 && byte <= 57 { digits.append(Int(byte) - 48) } else if byte >= 65 && byte <= 90 { digits += [(Int(byte) - 55) / 10, (Int(byte) - 55) % 10] } else { return false }
        }
        var sum = 0
        for (index, digit) in digits.reversed().enumerated() { let value = index % 2 == 1 ? digit * 2 : digit; sum += value / 10 + value % 10 }
        return sum % 10 == 0
    }

    private static func key(_ type: String, _ date: String, _ ticker: String, _ quantity: Double, _ amount: Double) -> String {
        type + "|" + date + "|" + QuoteFetcher.symbol(for: ticker) + "|" + String(Int((quantity * 1e6).rounded())) + "|" + String(Int((amount * 100).rounded()))
    }

    /// Lit le relevé sans rien enregistrer. `links` : le code choisi pour un titre inconnu, par `titleKey`.
    static func preview(text: String, database: Database, accountID: String, today: String, mapping: Mapping? = nil, links: [String: String] = [:]) -> Preview {
        let table = CSVImport.parse(text, delimiter: delimiter(text))
        // Certains relevés commencent par quelques lignes de présentation : l'en-tête est la ligne qui ressemble le plus à un en-tête.
        let candidates = table.prefix(25).enumerated().map { ($0.offset, guess($0.element).count) }
        guard let best = candidates.max(by: { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 > $1.0 }), best.1 >= 3 else {
            return Preview(headers: table.first ?? [], mapping: mapping ?? [:], rows: [], skipped: 0, unreadable: [])
        }
        let headers = table[best.0].map { $0.trimmingCharacters(in: .whitespaces) }, map = mapping ?? guess(headers)
        var known: Set<String> = [], byISIN: [String: String] = [:], byName: [String: String] = [:], bySymbol: [String: String] = [:]
        for trade in database.trades where trade.accountID == accountID {
            known.insert(key(trade.type, trade.date, trade.ticker, trade.quantity, trade.type == "buy" || trade.type == "sell" ? trade.quantity * trade.price : trade.amount))
        }
        for record in database.otherSheets["InvHoldings"]?.records ?? [] {
            guard let ticker = record["ticker"]?.text else { continue }
            if let isin = record["isin"]?.text { byISIN[isin.uppercased()] = ticker }
            if let name = record["name"]?.text { byName[plain(name)] = ticker }
            bySymbol[QuoteFetcher.symbol(for: ticker)] = ticker
        }
        var preview = Preview(headers: headers, mapping: map, rows: [], skipped: 0, unreadable: [])
        guard preview.isUsable else { return preview }

        for (offset, cells) in table.enumerated() where offset > best.0 {
            func cell(_ column: Column) -> String {
                guard let index = map[column], index < cells.count else { return "" }
                return cells[index].trimmingCharacters(in: .whitespaces)
            }
            func number(_ column: Column) -> Double? { let raw = cell(column).filter { !$0.isLetter && $0 != "$" && $0 != "£" }; return CSVImport.money(raw) }
            if cells.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            let quantity = number(.quantity) ?? 0
            var amount = abs(number(.amount) ?? 0), price = abs(number(.price) ?? 0)
            var isin = cell(.isin).uppercased(), name = cell(.name)
            if isin.isEmpty, isISIN(cell(.ticker)) { isin = cell(.ticker).uppercased() }
            // Sans colonne « nature », le libellé, puis le signe de la quantité décident.
            var type = map[.kind] != nil ? kind(cell(.kind)) : nil
            if type == nil { type = kind(name) ?? (map[.kind] == nil && quantity != 0 ? (quantity > 0 ? "buy" : "sell") : nil) }
            guard let type else { preview.skipped += 1; continue }
            let fees = abs(number(.fees) ?? 0), count = abs(quantity), isOrder = type == "buy" || type == "sell"
            guard let date = CSVImport.date(String(cell(.date).split(separator: " ").first ?? ""), today: today), date <= today else { preview.unreadable.append(offset + 1); continue }
            if isOrder {
                if price == 0, count > 0, amount > 0 { price = max(0, type == "buy" ? amount - fees : amount + fees) / count }
                guard count > 0, price > 0 else { preview.unreadable.append(offset + 1); continue }
                amount = 0
            } else {
                if amount == 0, count > 0, price > 0 { amount = count * price }
                guard amount > 0 else { preview.unreadable.append(offset + 1); continue }
                price = 0
            }
            if name.isEmpty { name = isin.isEmpty ? cell(.ticker) : isin }
            guard !name.isEmpty else { preview.skipped += 1; continue }
            var row = Row(id: offset + 1, type: type, date: date, name: name, isin: isISIN(isin) ? isin : "", ticker: nil, quantity: isOrder ? count : 0, price: price, fees: isOrder ? fees : 0, amount: amount, status: .ready)
            let symbol = QuoteFetcher.symbol(for: cell(.ticker))
            row.ticker = links[row.titleKey] ?? byISIN[row.isin] ?? (symbol.isEmpty ? nil : bySymbol[symbol]) ?? byName[plain(name)]
            let currency = cell(.currency).uppercased()
            if !currency.isEmpty, currency != "EUR", currency != "€", currency != "EURO" { row.status = .foreign(currency) }
            else if let ticker = row.ticker {
                let mark = key(type, date, ticker, row.quantity, isOrder ? count * price : amount)
                row.status = known.contains(mark) ? .duplicate : .ready
            } else { row.status = .unknownTitle }
            preview.rows.append(row)
        }
        return preview
    }

    /// Le séparateur de la ligne qui en compte le plus, parmi les premières : la toute première est parfois un titre.
    static func delimiter(_ text: String) -> Character {
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }).prefix(25)
        var best: (Character, Int) = (";", 0)
        for candidate in [";", "\t", ",", "|"] as [Character] {
            let count = lines.map { line in line.filter { $0 == candidate }.count }.max() ?? 0
            if count > best.1 { best = (candidate, count) }
        }
        return best.0
    }
}

nonisolated extension Database {
    /// Enregistre les ordres prêts, et crée les lignes des titres nouveaux. Rend le nombre d'ordres ajoutés.
    @discardableResult
    mutating func importTrades(_ rows: [BrokerImport.Row], accountID: String) -> Int {
        var added = 0
        for row in rows where row.status == .ready {
            guard let ticker = row.ticker else { continue }
            if let holding = holdings.first(where: { $0.accountID == accountID && $0.ticker == ticker }) {
                if !row.isin.isEmpty { upsertRow(sheet: "InvHoldings", columns: ["id", "isin"], id: holding.id, values: ["isin": .string(row.isin)]) }
            } else {
                let id = Identifiers.make("ih")
                saveHolding(id: id, accountID: accountID, ticker: ticker, name: row.name)
                if !row.isin.isEmpty { upsertRow(sheet: "InvHoldings", columns: ["id", "isin"], id: id, values: ["isin": .string(row.isin)]) }
            }
            saveTrade(Trade(id: Identifiers.make("tr"), accountID: accountID, ticker: ticker, type: row.type, date: row.date, quantity: row.quantity, price: row.price, fees: row.fees, amount: row.amount))
            added += 1
        }
        return added
    }
}
