//
//  Exchange.swift
//  PRISM
//
//  Ce qui entre et sort de PRISM sous forme de fichier : le format de relevé
//  retenu pour chaque banque, l'export CSV d'une liste d'opérations, et le
//  bilan d'une année à imprimer.
//

import Foundation

// MARK: Format de relevé retenu

/// La correspondance des colonnes retenue pour un relevé : retrouvée à ses en-têtes.
nonisolated struct CSVFormat: Identifiable, Equatable, Sendable, Codable {
    /// Signature des en-têtes.
    var id: String
    var headers: [String]
    var mapping: CSVImport.Mapping
    /// Compte habituel de ce relevé.
    var accountID: String?
    var savedAt: String

    /// Pour l'afficher : ses premières colonnes.
    var name: String { headers.prefix(4).joined(separator: ", ") + (headers.count > 4 ? "…" : "") }
}

nonisolated extension CSVImport {
    /// Les en-têtes d'un relevé, nettoyés.
    static func headers(of text: String) -> [String] {
        let first = parse(text, delimiter: delimiter(of: text)).first ?? []
        return first.map { $0.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespaces) }
    }

    /// Deux relevés de la même banque ont la même signature, aux accents et à la casse près.
    static func signature(_ headers: [String]) -> String {
        headers.map { $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() }.joined(separator: "|")
    }
}

nonisolated extension Database {
    /// Les formats de relevé retenus, du plus récent au plus ancien.
    var csvFormats: [CSVFormat] {
        guard let text = meta("csvFormats")?.text,
              let list = try? JSONDecoder().decode([CSVFormat].self, from: Data(text.utf8)) else { return [] }
        return list.sorted { $0.savedAt > $1.savedAt }
    }

    func csvFormat(for headers: [String]) -> CSVFormat? {
        let signature = CSVImport.signature(headers)
        return csvFormats.first { $0.id == signature }
    }

    private mutating func writeCSVFormats(_ list: [CSVFormat]) {
        guard let data = try? JSONEncoder().encode(list), let text = String(data: data, encoding: .utf8) else { return }
        setMeta("csvFormats", .string(text))
    }

    /// Retient (ou remplace) le format d'un relevé. Les vingt plus récents sont gardés.
    mutating func saveCSVFormat(headers: [String], mapping: CSVImport.Mapping, accountID: String?, now: String) {
        guard !headers.isEmpty else { return }
        let signature = CSVImport.signature(headers)
        var list = csvFormats.filter { $0.id != signature }
        list.insert(CSVFormat(id: signature, headers: headers, mapping: mapping, accountID: accountID, savedAt: now), at: 0)
        writeCSVFormats(Array(list.prefix(20)))
    }

    mutating func deleteCSVFormat(id: String) {
        writeCSVFormats(csvFormats.filter { $0.id != id })
    }
}

// MARK: Export CSV

nonisolated enum CSVExport {
    static let columns = ["Date", "Libellé", "Catégorie", "Sous-catégorie", "Compte", "Montant", "Pointée", "Note"]

    /// Une cellule, entre guillemets si elle contient le séparateur, un guillemet ou un retour à la ligne.
    static func cell(_ text: String) -> String {
        guard text.contains(";") || text.contains("\"") || text.contains("\n") || text.contains("\r") else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// « -1234,56 » : signe, virgule décimale, sans séparateur de milliers ni symbole, pour qu'un tableur le lise comme un nombre.
    static func amount(_ value: Double) -> String {
        let cents = Int((abs(value) * 100).rounded())
        let digits = String(cents % 100)
        return (value < -0.004 ? "-" : "") + String(cents / 100) + "," + (digits.count < 2 ? "0" + digits : digits)
    }

    /// « jj/mm/aaaa ».
    static func day(_ iso: String) -> String {
        guard let parts = Dates.parts(iso) else { return iso }
        func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return two(parts.day) + "/" + two(parts.month) + "/" + String(parts.year)
    }

    /// Les opérations, dans l'ordre reçu : séparateur point-virgule, une ligne d'en-têtes. Relisible par l'import de PRISM et par un tableur.
    static func operations(_ flows: [Flow], accountName: (String) -> String?) -> String {
        var lines: [String] = [columns.joined(separator: ";")]
        for flow in flows {
            let fields: [String] = [
                day(flow.date), flow.label ?? "", flow.category ?? (flow.isTransfer ? "Virement" : ""), flow.subcategory ?? "",
                accountName(flow.accountID) ?? "", amount(flow.isIncome ? flow.amount : -flow.amount),
                flow.cleared ? "oui" : "non", flow.note ?? ""
            ]
            lines.append(fields.map { cell($0) }.joined(separator: ";"))
        }
        // La marque d'ordre des octets fait reconnaître les accents aux tableurs.
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Nom de fichier proposé.
    static func fileName(title: String, today: String) -> String {
        let safe = title.map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let text = String(safe).split(separator: "-").joined(separator: "-")
        return "PRISM-" + (text.isEmpty ? "operations" : text) + "-" + today
    }
}

// MARK: Bilan annuel

/// Le bilan d'une année civile : revenus, dépenses, épargne, par mois et par catégorie.
nonisolated struct YearReport: Sendable {
    var year: String
    /// Les douze mois, ou jusqu'au mois en cours pour l'année en cours.
    var months: [MonthTotals]
    /// Dépenses par catégorie, de la plus grosse à la plus petite.
    var categories: [CategoryTotal]
    /// Revenus par catégorie.
    var incomes: [CategoryTotal]
    /// Les dix plus grosses dépenses.
    var largest: [Flow]
    /// Patrimoine net au premier et au dernier relevé de l'année.
    var worthStart: Double?
    var worthEnd: Double?
    var isPartial: Bool

    var income: Double { months.reduce(0) { $0 + $1.income } }
    var expenses: Double { months.reduce(0) { $0 + $1.expenses } }
    var saved: Double { income - expenses }
    var savingsRate: Double? { income > 0.004 ? saved / income : nil }
    var averageExpenses: Double { months.isEmpty ? 0 : expenses / Double(months.count) }

    /// Années où il y a des opérations, de la plus récente à la plus ancienne.
    /// `currentMonth` : le mois de la période en cours, quand le bilan suit le découpage choisi (la période de
    /// janvier peut s'ouvrir fin décembre).
    static func years(flows: [Flow], today: String, currentMonth: String? = nil) -> [String] {
        let last = String((currentMonth ?? today).prefix(4))
        var found = Set(flows.map { String($0.date.prefix(4)) }.filter { $0 <= last })
        if currentMonth != nil, !flows.isEmpty { found.insert(last) }
        return found.sorted(by: >)
    }

    /// `engine` : le découpage choisi. Hors mois civil, chaque « mois » du bilan est la période qui porte ce mois,
    /// et l'année va de la première à la dernière de ces périodes. `flows` : les opérations avec le jour sous
    /// lequel elles comptent. Le patrimoine, lui, reste relevé en dates réelles.
    init(year: String, flows: [Flow], history: [WealthPoint] = [], today: String, engine: PeriodEngine? = nil) {
        self.year = year
        let number = Int(year) ?? 2000
        let byPeriod = engine != nil && engine?.config.mode != .calendar
        let currentMonth = engine.map { BudgetReport.labelMonth(of: $0.current) } ?? Dates.month(of: today)
        var totals: [MonthTotals] = []
        var byCategory: [String: Double] = [:]
        var spans: [Period] = []
        for index in 1...12 {
            let month = year + "-" + (index < 10 ? "0\(index)" : "\(index)")
            if month > currentMonth { break }
            var period = Period(start: Dates.make(year: number, month: index, day: 1), end: Dates.make(year: number, month: index + 1, day: 0), mode: .calendar)
            if byPeriod, let engine {
                period = engine.period(forMonth: month)
                // Un mois sans période à son nom (découpage irrégulier) ne compte pas deux fois la même.
                if spans.contains(where: { $0.start == period.start }) { continue }
            }
            spans.append(period)
            let summary = PeriodSummary(period: period, flows: flows)
            totals.append(MonthTotals(month: month, income: summary.income, expenses: summary.expenses))
            for entry in summary.byCategory { byCategory[entry.name, default: 0] += entry.amount }
        }
        months = totals
        isPartial = totals.count < 12 || year == String(currentMonth.prefix(4))
        categories = byCategory.map { CategoryTotal(name: $0.key, amount: $0.value) }
            .filter { abs($0.amount) > 0.004 }
            .sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.name < $1.name }
        let inside = byPeriod
            ? flows.filter { flow in flow.date <= today && !flow.isTransfer && spans.contains { $0.contains(flow.countedDate) } }
            : flows.filter { $0.date.hasPrefix(year + "-") && $0.date <= today && !$0.isTransfer }
        var earned: [String: Double] = [:]
        for flow in inside where flow.isIncome && !PeriodSummary.isRefund(flow) {
            earned[flow.category ?? PeriodSummary.uncategorized, default: 0] += flow.amount
        }
        incomes = earned.map { CategoryTotal(name: $0.key, amount: $0.value) }
            .sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.name < $1.name }
        largest = Array(inside.filter { !$0.isIncome }
            .sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.date < $1.date }.prefix(10))
        let points = history.filter { $0.savedOn.hasPrefix(year + "-") }.sorted { $0.savedOn < $1.savedOn }
        func total(_ point: WealthPoint) -> Double { point.cash + point.savings + point.investments + point.assets - point.debts }
        worthStart = points.first.map { total($0) }
        worthEnd = points.count > 1 ? points.last.map { total($0) } : nil
    }

    // MARK: Page à imprimer

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Le bilan en une page HTML autonome, sans image ni appel extérieur, prête à imprimer.
    func html(monthLabel: (String) -> String, dayLabel: (String) -> String, euros: (Double) -> String) -> String {
        let e = YearReport.escape
        func figure(_ title: String, _ value: String) -> String {
            "<div class=\"fig\"><div class=\"t\">" + e(title) + "</div><div class=\"v\">" + e(value) + "</div></div>"
        }
        func bar(_ ratio: Double, _ kind: String) -> String {
            let width = Int((max(0, min(1, ratio)) * 100).rounded())
            return "<div class=\"bar " + kind + "\" style=\"width:\(width)%\"></div>"
        }
        var out = "<!DOCTYPE html><html lang=\"fr\"><head><meta charset=\"utf-8\"><title>Bilan " + e(year) + "</title><style>"
        out += "body{font:13px -apple-system,Helvetica,Arial,sans-serif;color:#1d1d1f;margin:32px;max-width:820px}"
        out += "h1{font-size:24px;margin:0 0 2px}h2{font-size:15px;margin:26px 0 8px;border-bottom:1px solid #ccc;padding-bottom:4px}"
        out += ".sub{color:#666;margin-bottom:18px}.figs{display:flex;gap:12px;flex-wrap:wrap}"
        out += ".fig{border:1px solid #ddd;border-radius:8px;padding:10px 14px;min-width:150px}.fig .t{color:#666;font-size:11px}.fig .v{font-size:18px;font-weight:600}"
        out += "table{border-collapse:collapse;width:100%}td,th{padding:5px 6px;border-bottom:1px solid #eee;text-align:left;vertical-align:middle}"
        out += "th{font-size:11px;color:#666;font-weight:500}.n{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}"
        out += ".bar{height:6px;border-radius:3px;margin:2px 0}.in{background:#34a853}.out{background:#4a7dff}.w{width:38%}"
        out += "@media print{body{margin:0}h2{break-after:avoid}tr{break-inside:avoid}}"
        out += "</style></head><body>"
        out += "<h1>Bilan " + e(year) + "</h1><div class=\"sub\">" + (isPartial ? "Année en cours : \(months.count) mois. " : "") + "Établi par PRISM.</div>"
        out += "<div class=\"figs\">" + figure("Revenus", euros(income)) + figure("Dépenses", euros(expenses)) + figure("Mis de côté", euros(saved))
        if let rate = savingsRate { out += figure("Taux d'épargne", "\(Int((rate * 100).rounded())) %") }
        out += figure("Dépenses par mois", euros(averageExpenses))
        if let start = worthStart, let end = worthEnd { out += figure("Patrimoine net", euros(start) + " → " + euros(end)) }
        out += "</div>"

        let scale = max(months.map { max($0.income, $0.expenses) }.max() ?? 0, 0.01)
        out += "<h2>Mois par mois</h2><table><tr><th>Mois</th><th class=\"w\"></th><th class=\"n\">Revenus</th><th class=\"n\">Dépenses</th><th class=\"n\">Solde</th></tr>"
        for month in months {
            out += "<tr><td>" + e(monthLabel(month.month)) + "</td><td>" + bar(month.income / scale, "in") + bar(month.expenses / scale, "out") + "</td>"
            out += "<td class=\"n\">" + e(euros(month.income)) + "</td><td class=\"n\">" + e(euros(month.expenses)) + "</td><td class=\"n\">" + e(euros(month.net)) + "</td></tr>"
        }
        out += "</table>"

        let top = max(categories.first?.amount ?? 0, 0.01)
        out += "<h2>Dépenses par catégorie</h2><table><tr><th>Catégorie</th><th class=\"w\"></th><th class=\"n\">Année</th><th class=\"n\">Par mois</th><th class=\"n\">Part</th></tr>"
        for entry in categories {
            let share = expenses > 0.004 ? Int((entry.amount / expenses * 100).rounded()) : 0
            out += "<tr><td>" + e(entry.name) + "</td><td>" + bar(entry.amount / top, "out") + "</td><td class=\"n\">" + e(euros(entry.amount)) + "</td>"
            out += "<td class=\"n\">" + e(euros(entry.amount / Double(max(1, months.count)))) + "</td><td class=\"n\">\(share) %</td></tr>"
        }
        out += "</table>"

        if !incomes.isEmpty {
            out += "<h2>Revenus par catégorie</h2><table><tr><th>Catégorie</th><th class=\"n\">Année</th></tr>"
            for entry in incomes { out += "<tr><td>" + e(entry.name) + "</td><td class=\"n\">" + e(euros(entry.amount)) + "</td></tr>" }
            out += "</table>"
        }
        if !largest.isEmpty {
            out += "<h2>Les plus grosses dépenses</h2><table><tr><th>Date</th><th>Libellé</th><th>Catégorie</th><th class=\"n\">Montant</th></tr>"
            for flow in largest {
                out += "<tr><td>" + e(dayLabel(flow.date)) + "</td><td>" + e(flow.label ?? "") + "</td><td>" + e(flow.category ?? PeriodSummary.uncategorized) + "</td>"
                out += "<td class=\"n\">" + e(euros(flow.amount)) + "</td></tr>"
            }
            out += "</table>"
        }
        out += "</body></html>"
        return out
    }
}
