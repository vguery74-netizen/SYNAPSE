//
//  Database.swift
//  PRISM
//
//  Les données de PRISM, telles qu'elles sont enregistrées sur le disque.
//  Créée une fois à partir de l'export de Balance, puis modifiée ici.
//  Les feuilles que PRISM n'exploite pas encore (budgets, prêts, paie,
//  portefeuille, contrats…) sont conservées intactes dans `otherSheets`.
//

import Foundation

nonisolated struct Database: Codable, Sendable {
    var schema: Int
    var banks: [Bank]
    var accounts: [Account]
    var categories: [CategoryEntry]
    var flows: [Flow]
    var otherSheets: [String: ExportTable]
    /// Date de l'export Balance d'origine.
    var exportedAt: String?
    /// Date de la reprise dans PRISM.
    var importedAt: String

    static let modeledSheets: Set<String> = ["Banks", "Accounts", "Categories", "Flows"]

    init(export: ExportFile, importedAt: String) {
        self.schema = 1
        self.banks = export.records("Banks").compactMap { Bank(record: $0) }
        self.accounts = export.records("Accounts").compactMap { Account(record: $0) }
        self.categories = export.records("Categories").compactMap { CategoryEntry(record: $0) }
        self.flows = export.records("Flows").compactMap { Flow(record: $0) }
        self.otherSheets = export.sheets.filter { !Database.modeledSheets.contains($0.key) }
        self.exportedAt = export.exportedAt
        self.importedAt = importedAt
    }

    // MARK: Feuilles annexes (écriture)

    /// Ajoute ou remplace la ligne `id` d'une feuille annexe. Les colonnes
    /// absentes de `values` gardent leur valeur ; la feuille est créée au besoin.
    mutating func upsertRow(sheet: String, columns: [String], id: String, values: [String: JSONValue], idColumn: String = "id") {
        var table = otherSheets[sheet] ?? ExportTable(columns: columns, rows: [])
        for column in columns where !table.columns.contains(column) {
            table.columns.append(column)
        }
        guard let idIndex = table.columns.firstIndex(of: idColumn) else { return }
        var row: [JSONValue]
        let position = table.rows.firstIndex { idIndex < $0.count && $0[idIndex].text == id }
        if let position {
            row = table.rows[position]
        } else {
            row = []
        }
        while row.count < table.columns.count { row.append(.null) }
        row[idIndex] = .string(id)
        for (column, value) in values {
            if let index = table.columns.firstIndex(of: column) {
                row[index] = value
            }
        }
        if let position {
            table.rows[position] = row
        } else {
            table.rows.append(row)
        }
        otherSheets[sheet] = table
    }

    mutating func deleteRow(sheet: String, id: String, idColumn: String = "id") {
        guard var table = otherSheets[sheet], let idIndex = table.columns.firstIndex(of: idColumn) else { return }
        table.rows.removeAll { idIndex < $0.count && $0[idIndex].text == id }
        otherSheets[sheet] = table
    }

    /// Écrit une valeur dans la feuille Meta.
    mutating func setMeta(_ key: String, _ value: JSONValue) {
        upsertRow(sheet: "Meta", columns: ["key", "value"], id: key, values: ["value": .string(value.jsonText)], idColumn: "key")
    }

    // MARK: Proposition de catégorie

    /// Compte de dépense : ni épargne ni placement.
    func isSpendingAccount(_ id: String) -> Bool {
        guard let account = accounts.first(where: { $0.id == id }) else { return false }
        return !account.isInvestment && !account.isSavings
    }

    /// Catégorie proposée pour un libellé. Une règle l'emporte ; à défaut, le couple le
    /// plus utilisé dans l'historique pour un libellé proche (identique, puis même début,
    /// puis simple inclusion). nil si rien de probant.
    func suggestion(label: String, kind: OperationKind) -> CategorySuggestion? {
        let wanted = Labels.normalized(label)
        guard wanted.count >= 3 else { return nil }
        let names = categoryNames(isIncome: kind == .income)
        if kind != .transfer, let rule = Rule.matching(label, in: rules), names.contains(rule.category) {
            return CategorySuggestion(category: rule.category, subcategory: rule.subcategory, count: 0, isRule: true)
        }
        struct Tally { var category: String; var subcategory: String?; var count = 0; var score = 0 }
        var tallies: [String: Tally] = [:]
        var best: Tally?
        for flow in flows {
            guard let category = flow.category, category != "Virement" else { continue }
            if kind == .transfer {
                guard flow.transferID != nil, !flow.isIncome else { continue }
            } else {
                guard !flow.isTransfer, flow.isIncome == (kind == .income) else { continue }
            }
            let known = Labels.normalized(flow.label)
            guard !known.isEmpty else { continue }
            let score = known == wanted ? 4 : ((known.hasPrefix(wanted) || wanted.hasPrefix(known)) ? 2 : (known.contains(wanted) ? 1 : 0))
            guard score > 0 else { continue }
            let key = category + "\u{0}" + (flow.subcategory ?? "")
            var tally = tallies[key] ?? Tally(category: category, subcategory: flow.subcategory)
            tally.count += 1
            tally.score += score
            tallies[key] = tally
            if best == nil || tally.score > (best?.score ?? 0) { best = tally }
        }
        guard let best, names.contains(best.category) else { return nil }
        return CategorySuggestion(category: best.category, subcategory: best.subcategory, count: best.count, isRule: false)
    }

    // MARK: Ventilation

    /// Remplace une dépense par plusieurs parts, une par poste. Les parts gardent
    /// la date, le compte et le libellé, et restent liées entre elles.
    mutating func split(flowID: String, parts: [SplitPart], now: String) throws {
        guard let original = flow(id: flowID), !original.isTransfer else {
            throw OperationError.invalid("Opération introuvable.")
        }
        try requireUnlocked([original.date])
        let valid = parts.filter { $0.amount > 0 }
        guard valid.count >= 2 else { throw OperationError.invalid("Une ventilation demande au moins deux parts.") }
        let total = valid.reduce(0) { $0 + $1.amount }
        guard abs(total - original.amount) < 0.005 else {
            throw OperationError.invalid("Les parts totalisent " + Formats.euros(total) + " pour une opération de " + Formats.euros(original.amount) + ".")
        }
        let splitID = original.extra["split"]?.text ?? Identifiers.make("sp")
        flows.removeAll { $0.id == flowID }
        for (index, part) in valid.enumerated() {
            var extra = original.extra
            extra["split"] = .string(splitID)
            if extra["createdAt"] == nil { extra["createdAt"] = .string(now) }
            flows.append(Flow(id: index == 0 ? original.id : Identifiers.make("fl") + String(index), date: original.date,
                              accountID: original.accountID, isIncome: original.isIncome,
                              amount: (part.amount * 100).rounded() / 100, category: part.category, subcategory: part.subcategory,
                              label: part.label ?? original.label, transferID: nil, cleared: original.cleared, note: original.note, extra: extra))
        }
    }

    // MARK: Portefeuille (écriture)

    /// Cours saisis à la main ou repris de Balance, par titre puis par jour.
    private var typedQuotes: [String: [String: Double]] {
        guard let table = otherSheets["InvQuotes"], let dateIndex = table.columns.firstIndex(of: "date"),
              let tickerIndex = table.columns.firstIndex(of: "ticker"), let closeIndex = table.columns.firstIndex(of: "close") else { return [:] }
        let width = max(dateIndex, tickerIndex, closeIndex)
        var series: [String: [String: Double]] = [:]
        for row in table.rows where row.count > width {
            guard let ticker = row[tickerIndex].text, let date = row[dateIndex].text, let price = row[closeIndex].number, price > 0 else { continue }
            series[ticker, default: [:]][String(date.prefix(10))] = price
        }
        return series
    }

    /// Historique long téléchargé, par titre : une cellule par titre, pour que vingt ans de cours ne pèsent pas sur chaque enregistrement.
    private var downloadedQuotes: [String: [QuotePoint]] {
        var series: [String: [QuotePoint]] = [:]
        for record in otherSheets["InvHistory"]?.records ?? [] {
            // Le texte brut, tel quel : le nettoyer à chaque lecture coûterait plus cher que de le déchiffrer.
            guard let ticker = record["id"]?.text, case .string(let data)? = record["data"], !data.isEmpty else { continue }
            series[ticker] = QuoteArchive.decode(data)
        }
        return series
    }

    /// Historique des cours relevés de chaque titre, du plus ancien au plus récent.
    /// Un cours saisi à la main l'emporte sur le cours téléchargé du même jour.
    var quoteSeries: [String: [QuotePoint]] {
        var series = downloadedQuotes
        for (ticker, days) in typedQuotes {
            // L'historique est trié : chaque cours saisi y prend sa place (ou remplace celui du jour) par recherche
            // dichotomique, sans reconstruire vingt ans de cours pour quelques saisies.
            var points = series[ticker] ?? []
            for date in days.keys.sorted() {
                let price = days[date] ?? 0
                var low = 0
                var high = points.count
                while low < high {
                    let middle = (low + high) / 2
                    if points[middle].date < date { low = middle + 1 } else { high = middle }
                }
                if low < points.count, points[low].date == date {
                    points[low].price = price
                } else {
                    points.insert(QuotePoint(date: date, price: price), at: low)
                }
            }
            series[ticker] = points
        }
        return series
    }

    /// Titres dont l'historique long a déjà été téléchargé : seuls les derniers mois sont ensuite redemandés.
    var deepQuoteTickers: Set<String> {
        Set((meta("quotesDeep")?.items ?? []).compactMap { $0.text })
    }

    mutating func markDeepQuotes(_ tickers: [String]) {
        let all = deepQuoteTickers.union(tickers)
        guard all != deepQuoteTickers else { return }
        setMeta("quotesDeep", .array(all.sorted().map { .string($0) }))
    }

    /// Enregistre le cours d'un titre à une date (remplace celui du même jour).
    mutating func setQuote(ticker: String, date: String, price: Double) {
        var table = otherSheets["InvQuotes"] ?? ExportTable(columns: ["date", "ticker", "close"], rows: [])
        guard let dateIndex = table.columns.firstIndex(of: "date"), let tickerIndex = table.columns.firstIndex(of: "ticker"),
              let closeIndex = table.columns.firstIndex(of: "close") else { return }
        table.rows.removeAll { row in
            row.count > max(dateIndex, tickerIndex) && row[tickerIndex].text == ticker && (row[dateIndex].text ?? "").prefix(10) == date
        }
        var row = Array(repeating: JSONValue.null, count: table.columns.count)
        row[dateIndex] = .string(date)
        row[tickerIndex] = .string(ticker)
        row[closeIndex] = .number(price)
        table.rows.append(row)
        otherSheets["InvQuotes"] = table
    }

    /// Ajoute des cours téléchargés. Les cours déjà relevés sont conservés, sauf à partir
    /// du dernier jour connu, qui a pu être relevé en cours de séance. Rend le nombre de cours écrits.
    @discardableResult
    mutating func mergeQuotes(_ fetched: [String: [QuotePoint]]) -> Int {
        guard !fetched.isEmpty else { return 0 }
        var table = otherSheets["InvQuotes"] ?? ExportTable(columns: ["date", "ticker", "close"], rows: [])
        guard let dateIndex = table.columns.firstIndex(of: "date"), let tickerIndex = table.columns.firstIndex(of: "ticker") else { return 0 }
        let existing = quoteSeries
        var archive = downloadedQuotes
        var written = 0
        // Jours dont le cours téléchargé remplace un cours saisi, par titre.
        var replacedByTicker: [String: Set<String>] = [:]
        for (ticker, points) in fetched {
            let known = Set((existing[ticker] ?? []).map { $0.date })
            let last = existing[ticker]?.last?.date ?? ""
            let fresh = points.filter { $0.price > 0 && ($0.date >= last || !known.contains($0.date)) }
            guard !fresh.isEmpty else { continue }
            replacedByTicker[ticker] = Set(fresh.map { $0.date })
            var days: [String: Double] = [:]
            for point in archive[ticker] ?? [] { days[point.date] = point.price }
            for point in fresh { days[point.date] = point.price }
            let merged = days.keys.sorted().map { QuotePoint(date: $0, price: days[$0] ?? 0) }
            archive[ticker] = merged
            upsertRow(sheet: "InvHistory", columns: ["id", "data"], id: ticker, values: ["data": .string(QuoteArchive.encode(merged))])
            written += fresh.count
        }
        if !replacedByTicker.isEmpty {
            table.rows.removeAll { row in
                guard row.count > max(dateIndex, tickerIndex), let ticker = row[tickerIndex].text, let replaced = replacedByTicker[ticker] else { return false }
                return replaced.contains(String((row[dateIndex].text ?? "").prefix(10)))
            }
        }
        otherSheets["InvQuotes"] = table
        return written
    }

    mutating func saveHolding(id: String, accountID: String, ticker: String, name: String) {
        upsertRow(sheet: "InvHoldings", columns: ["id", "account", "ticker", "name", "isin", "note"], id: id,
                  values: ["account": .string(accountID), "ticker": .string(ticker), "name": .string(name)])
    }

    /// Retire une ligne du portefeuille, avec ses ordres.
    mutating func deleteHolding(_ holding: Holding) {
        deleteRow(sheet: "InvHoldings", id: holding.id)
        for trade in trades where trade.accountID == holding.accountID && trade.ticker == holding.ticker {
            deleteRow(sheet: "InvTrades", id: trade.id)
        }
    }

    mutating func saveTrade(_ trade: Trade) {
        upsertRow(sheet: "InvTrades", columns: ["id", "account", "ticker", "type", "date", "qty", "price", "fees", "amount", "init", "note"],
                  id: trade.id, values: ["account": .string(trade.accountID), "ticker": .string(trade.ticker), "type": .string(trade.type),
                                         "date": .string(trade.date), "qty": .number(trade.quantity), "price": .number(trade.price),
                                         "fees": .number(trade.fees), "amount": .number(trade.amount)])
    }

    mutating func setCashAdjustment(accountID: String, amount: Double) {
        upsertRow(sheet: "InvAccounts", columns: ["id", "cashAdj"], id: accountID, values: ["cashAdj": .number(amount)])
    }

    // MARK: Clôture des périodes

    /// Périodes clôturées, désignées par leur premier jour.
    var closedPeriods: Set<String> {
        Set((meta("closed")?.items ?? []).compactMap { $0.text.map { String($0.prefix(10)) } })
    }

    /// Clôture désignée par son seul premier jour (format de Balance). Préférer `setClosed(_ period:)`, qui garde les deux dates.
    mutating func setClosed(_ key: String, _ isClosed: Bool) {
        guard isClosed else {
            reopen(key)
            return
        }
        var keys = closedPeriods
        keys.insert(key)
        setMeta("closed", .array(keys.sorted().map { .string($0) }))
    }

    /// Rend une fonction qui dit si une date tombe dans une période clôturée.
    func lockChecker(today: String) -> @Sendable (String) -> Bool {
        let set = closures
        guard !set.isEmpty else { return { _ in false } }
        let engine = periodEngine(today: today)
        return { date in set.locks(date, period: engine.period(containing: date)) }
    }

    /// Refuse de toucher à une opération d'une période clôturée.
    func requireUnlocked(_ dates: [String], today: String = Formats.todayISO()) throws {
        let isLocked = lockChecker(today: today)
        if dates.contains(where: { isLocked($0) }) {
            throw OperationError.invalid("Période clôturée. Rouvrez-la dans Réglages pour la modifier.")
        }
    }

    // MARK: Règles, catégories, comptes, objectifs

    var rules: [Rule] {
        (otherSheets["Rules"]?.records ?? []).compactMap { Rule(record: $0) }
    }

    mutating func saveRule(_ rule: Rule) {
        upsertRow(sheet: "Rules", columns: ["id", "match", "cat", "sub"], id: rule.id,
                  values: ["match": .string(rule.match), "cat": .string(rule.category),
                           "sub": rule.subcategory.map { .string($0) } ?? .null])
    }

    /// Ajoute une catégorie, ou une sous-catégorie à une catégorie existante.
    mutating func addCategory(name: String, sub: String?, isIncome: Bool) {
        let exists = categories.contains { $0.isIncome == isIncome && $0.name == name && $0.sub == sub }
        guard !exists, let entry = CategoryEntry(record: [
            "direction": .string(isIncome ? "in" : "out"), "cat": .string(name), "sub": sub.map { .string($0) } ?? .null
        ]) else { return }
        categories.append(entry)
    }

    mutating func saveAccount(_ account: Account) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
        } else {
            accounts.append(account)
        }
    }

    mutating func saveGoal(id: String, name: String, target: Double, accountID: String?, saved: Double) {
        upsertRow(sheet: "Goals", columns: ["id", "name", "target", "accountId", "saved", "color"], id: id,
                  values: ["name": .string(name), "target": .number(target),
                           "accountId": accountID.map { .string($0) } ?? .null, "saved": .number(saved)])
    }

    /// Enregistre un prêt. Les paliers de mensualité éventuels ne sont pas touchés.
    mutating func saveLoan(id: String, name: String, capital: Double, rate: Double, months: Int, start: String,
                           insurance: Double, assetValue: Double?) {
        upsertRow(sheet: "Loans", columns: Loan.columns,
                  id: id, values: ["name": .string(name), "capital": .number(capital), "taux": .number(rate),
                                   "duree": .number(Double(months)), "start": .string(start), "assurance": .number(insurance),
                                   "assetValue": assetValue.map { .number($0) } ?? .null])
    }

    /// Enregistre un prêt avec tout ce que PRISM en sait. Les paliers repris de Balance ne sont pas touchés.
    mutating func saveLoan(_ loan: Loan) {
        upsertRow(sheet: "Loans", columns: Loan.columns, id: loan.id, values: loan.values)
    }

    // MARK: Biens

    var properties: [Property] {
        (otherSheets[Property.sheet]?.records ?? []).compactMap { Property(record: $0) }
    }

    /// Enregistre un bien. Un bien implicite (tiré d'un prêt isolé) devient un vrai bien :
    /// son prêt lui est rattaché, et ce que le prêt portait du partage est remis à zéro.
    /// Rend l'identifiant sous lequel le bien est enregistré.
    @discardableResult
    mutating func saveProperty(_ property: Property) -> String {
        var saved = property
        if let loanID = property.implicitLoanID {
            saved.id = Identifiers.make("pr")
            saved.isImplicit = false
            if var loan = loans.first(where: { $0.id == loanID }) {
                loan.details.propertyID = saved.id
                loan.details.isShared = false
                loan.details.countsAdvance = false
                loan.assetValue = nil
                saveLoan(loan)
            }
        }
        upsertRow(sheet: Property.sheet, columns: Property.columns, id: saved.id, values: saved.values)
        return saved.id
    }

    /// Supprime un bien. Ses prêts restent, détachés.
    mutating func deleteProperty(id: String) {
        for var loan in loans where loan.details.propertyID == id {
            loan.details.propertyID = nil
            loan.details.shareOverride = nil
            saveLoan(loan)
        }
        deleteRow(sheet: Property.sheet, id: id)
    }

    /// Reporte les échéances d'un bien partagé dans la répartition du mois : une ligne à montants
    /// fixes, payée depuis le compte commun, créée ou mise à jour dans le bloc « Prêts ».
    mutating func postInstalmentToSharing(lineID: String, label: String, month: String, mine: Double, other: Double,
                                          base: SharingData, now: String) {
        var data = base
        let line = SharingData.Line(id: lineID, label: label, amount: mine + other, first: mine, second: other, account: "joint")
        var isPlaced = false
        for index in data.blocks.indices {
            if let position = data.blocks[index].lines.firstIndex(where: { $0.id == lineID }) {
                if data.blocks[index].mode == "fixed" {
                    data.blocks[index].lines[position] = line
                    isPlaced = true
                } else {
                    data.blocks[index].lines.remove(at: position)
                }
            }
        }
        if !isPlaced {
            if let index = data.blocks.firstIndex(where: { $0.id == "loans" }) {
                data.blocks[index].lines.append(line)
            } else {
                data.blocks.append(SharingData.Block(id: "loans", name: "Prêts", mode: "fixed", usesGrossIncome: false, lines: [line]))
            }
        }
        saveSharing(month: month, data: data, now: now)
    }

    mutating func saveRecurrence(_ recurrence: Recurrence) {
        upsertRow(sheet: "Recurrences", columns: Recurrence.columns, id: recurrence.id, values: recurrence.values)
    }

    /// Enregistre un contrat en conservant les champs que PRISM n'exploite pas (note…).
    mutating func saveContract(_ contract: Contract, now: String) {
        var fields: [String: JSONValue] = [:]
        for record in otherSheets["Contracts"]?.records ?? [] where record["id"]?.text == contract.id {
            if case .object(let current)? = record["data"]?.unwrapped { fields = current }
        }
        for (key, value) in contract.fields { fields[key] = value }
        upsertRow(sheet: "Contracts", columns: ["id", "data", "savedAt"], id: contract.id,
                  values: ["data": .string(JSONValue.object(fields).jsonText), "savedAt": .string(now)])
    }

    mutating func saveReserveConfig(_ config: ReserveConfig, now: String) {
        var fields: [String: JSONValue] = ["months": .number(Double(config.months)), "target": .number(Double(config.target)),
                                           "cash": .bool(config.includesCash)]
        if let ids = config.goalIDs { fields["goals"] = .array(ids.map { .string($0) }) }
        upsertRow(sheet: "Contracts", columns: ["id", "data", "savedAt"], id: "_reserve",
                  values: ["data": .string(JSONValue.object(fields).jsonText), "savedAt": .string(now)])
    }

    /// Ajoute les opérations d'un relevé importé.
    mutating func importRows(_ rows: [CSVImport.Row], now: String) {
        for row in rows {
            flows.append(Flow(id: Identifiers.make("fl"), date: row.date, accountID: row.accountID, isIncome: row.isIncome,
                              amount: row.amount, category: row.category, subcategory: row.subcategory, label: row.label,
                              transferID: nil, cleared: false, note: nil,
                              extra: ["createdAt": .string(now), "source": .string("import")]))
        }
    }

    // MARK: Foyer

    var payslips: [Payslip] {
        (otherSheets["Payslips"]?.records ?? []).compactMap { Payslip(record: $0) }
    }

    mutating func savePayslip(_ payslip: Payslip) {
        upsertRow(sheet: "Payslips", columns: Payslip.columns, id: payslip.id, values: payslip.values)
    }

    // MARK: Fiche de paie → opération et revenu récurrent

    /// Catégorie sous laquelle ranger un salaire : celle qui porte la sous-catégorie « Salaire »,
    /// sinon celle du dernier salaire saisi, sinon « Revenus › Salaire ».
    var salaryCategory: (category: String, subcategory: String?) {
        if let entry = categories.first(where: { $0.isIncome && ($0.sub ?? "").lowercased() == "salaire" }) {
            return (entry.name, entry.sub)
        }
        if let last = flows.filter({ PeriodEngine.isSalary($0) && $0.category != nil }).max(by: { $0.date < $1.date }),
           let category = last.category {
            return (category, last.subcategory)
        }
        return ("Revenus", "Salaire")
    }

    /// Le revenu récurrent qui représente le salaire, s'il existe.
    var salaryRecurrence: Recurrence? {
        recurrences.first { recurrence in
            recurrence.kind == .income && recurrence.isActive
                && ((recurrence.subcategory ?? "").lowercased() == "salaire" || recurrence.label.lowercased().contains("salaire"))
        }
    }

    /// L'opération de salaire créée depuis une fiche de paie.
    func salaryFlow(forPayslip id: String) -> Flow? {
        flows.first { $0.extra["payslip"]?.text == id }
    }

    /// Enregistre la fiche et reporte son net à payer : dans l'opération de salaire
    /// (créée, ou mise à jour si elle existe déjà) et dans le revenu récurrent, d'où
    /// le budget tire son revenu attendu.
    mutating func savePayslip(_ payslip: Payslip, posting: PayslipPosting, now: String) throws {
        let net = (payslip.net * 100).rounded() / 100
        if posting.createsOperation, net > 0 {
            guard accounts.contains(where: { $0.id == posting.accountID }) else {
                throw OperationError.invalid("Choisissez le compte sur lequel le salaire est versé.")
            }
            let existing = salaryFlow(forPayslip: payslip.id)
            try requireUnlocked([posting.date] + (existing.map { [$0.date] } ?? []))
            if let existing, let index = flows.firstIndex(where: { $0.id == existing.id }) {
                flows[index].amount = net
                flows[index].date = posting.date
                flows[index].accountID = posting.accountID
            } else {
                let target = salaryCategory
                var label = payslip.label ?? ("Salaire " + Formats.monthLabel(payslip.month))
                if !label.lowercased().contains("salaire") && (target.subcategory ?? "").lowercased() != "salaire" {
                    label = "Salaire · " + label
                }
                addCategory(name: target.category, sub: target.subcategory, isIncome: true)
                flows.append(Flow(id: Identifiers.make("fl"), date: posting.date, accountID: posting.accountID, isIncome: true,
                                  amount: net, category: target.category, subcategory: target.subcategory, label: label,
                                  transferID: nil, cleared: false, note: nil,
                                  extra: ["payslip": .string(payslip.id), "createdAt": .string(now), "source": .string("prism")]))
            }
        }
        if posting.updatesRecurrence, net > 0, var recurrence = salaryRecurrence, abs(recurrence.amount - net) > 0.004 {
            recurrence.amount = net
            saveRecurrence(recurrence)
        }
        savePayslip(payslip)
    }

    var taxHousehold: TaxHousehold { TaxHousehold(json: meta("foyer")) }

    /// Modifie le foyer fiscal sans toucher aux autres réglages qu'il porte (titulaires des comptes…).
    mutating func saveTaxHousehold(_ household: TaxHousehold) {
        var fields: [String: JSONValue] = [:]
        if case .object(let current)? = meta("foyer") { fields = current }
        fields["statut"] = .string(household.isCouple ? "couple" : "single")
        fields["enfants"] = .number(Double(household.children))
        fields["parts"] = household.manualParts.map { .number($0) } ?? .null
        fields["conjointRevenu"] = .number(household.spouseIncome)
        fields["conjointPrelevement"] = .number(household.spouseWithheld)
        fields["nomDeclarant"] = household.declarantName.map { .string($0) } ?? .null
        fields["nomConjoint"] = household.spouseName.map { .string($0) } ?? .null
        fields["enfants6"] = .number(Double(household.childrenUnderSix))
        fields["plus65"] = .number(Double(household.over65))
        fields["invalidite"] = .bool(household.isDisabled)
        setMeta("foyer", .object(fields))
    }

    /// Revenus déclarés, par année.
    var declaredIncomes: [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for record in otherSheets["Incomes"]?.records ?? [] {
            if let id = record["id"]?.text, let data = record["data"] {
                result[String(id.prefix(4))] = data.unwrapped
            }
        }
        return result
    }

    /// Emploi à domicile : configuration de chaque exercice enregistré.
    var homeHelpVersions: [String: HomeHelpConfig] {
        var result: [String: HomeHelpConfig] = [:]
        for record in otherSheets["SAP"]?.records ?? [] {
            if let id = record["id"]?.text, let data = record["data"] {
                result[String(id.prefix(4))] = HomeHelpConfig(json: data.unwrapped)
            }
        }
        return result
    }

    mutating func saveHomeHelp(year: String, config: HomeHelpConfig, now: String) {
        upsertRow(sheet: "SAP", columns: ["id", "data", "savedAt"], id: year,
                  values: ["data": .string(config.json.jsonText), "savedAt": .string(now)])
    }

    /// Répartition du couple enregistrée, par mois « aaaa-mm ».
    var sharingVersions: [String: SharingData] {
        var result: [String: SharingData] = [:]
        for record in otherSheets["Sharing"]?.records ?? [] {
            if let id = record["id"]?.text, let data = record["data"] {
                result[String(id.prefix(7))] = SharingData(json: data.unwrapped)
            }
        }
        return result
    }

    mutating func saveSharing(month: String, data: SharingData, now: String) {
        upsertRow(sheet: "Sharing", columns: ["id", "data", "savedAt"], id: month,
                  values: ["data": .string(data.json.jsonText), "savedAt": .string(now)])
    }

    // MARK: Budget

    /// Jeu d'enveloppes de chaque période configurée (clé = premier jour de la période).
    var budgetVersions: [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for record in otherSheets["Budgets"]?.records ?? [] {
            if let id = record["id"]?.text, let data = record["data"] {
                result[String(id.prefix(10))] = data.unwrapped
            }
        }
        return result
    }

    /// Enveloppes applicables à une période : les siennes, sinon celles de la
    /// dernière période configurée avant elle.
    func budgetConfig(for key: String) -> BudgetConfig {
        let versions = budgetVersions
        if let own = versions[key] {
            return BudgetConfig(json: own, source: key, isOwn: true)
        }
        if let previous = PayMonths.previousBudgetKey(before: key, among: Array(versions.keys)), let data = versions[previous] {
            return BudgetConfig(json: data, source: previous, isOwn: false)
        }
        // Ancien modèle : un montant mensuel par catégorie.
        var lines: [BudgetLine] = []
        if case .object(let legacy)? = meta("budgets") {
            for (index, name) in legacy.keys.sorted().enumerated() {
                lines.append(BudgetLine(id: "bl_leg\(index)", category: name, subcategory: nil, isWeekly: false,
                                        amount: legacy[name]?.number ?? 0))
            }
        }
        return BudgetConfig(income: nil, lines: lines, source: nil, isOwn: false)
    }

    /// Enregistre le jeu d'enveloppes d'une période.
    mutating func saveBudget(key: String, income: Double?, lines: [BudgetLine], now: String) throws {
        if budgetIsLocked(key) {
            throw OperationError.invalid("Période clôturée : son budget est verrouillé. Rouvrez-la dans Réglages pour le modifier.")
        }
        let data = JSONValue.object([
            "income": income.map { .number($0) } ?? .null,
            "lines": .array(lines.map { $0.json })
        ])
        upsertRow(sheet: "Budgets", columns: ["id", "data", "savedAt"], id: key,
                  values: ["data": .string(data.jsonText), "savedAt": .string(now)])
    }

    // MARK: Réglages et charges fixes

    /// Une valeur de la feuille Meta (clé → JSON), ou nil si elle est absente.
    func meta(_ key: String) -> JSONValue? {
        for record in otherSheets["Meta"]?.records ?? [] where record["key"]?.text == key {
            guard let raw = record["value"] else { return nil }
            if case .string(let json) = raw {
                return (try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))) ?? raw
            }
            return raw
        }
        return nil
    }

    /// Réglage des périodes repris de Balance ; mois civil par défaut.
    var periodConfig: PeriodConfig {
        guard case .object(let fields)? = meta("periodCfg") else { return .standard }
        let mode = PeriodConfig.Mode(rawValue: fields["mode"]?.text ?? "calendar") ?? .calendar
        let day = Int(fields["anchorDay"]?.number ?? 1)
        return PeriodConfig(mode: mode, anchorDay: max(1, min(31, day)))
    }

    var recurrences: [Recurrence] {
        (otherSheets["Recurrences"]?.records ?? []).compactMap { Recurrence(record: $0) }
    }

    // MARK: Patrimoine, portefeuille, contrats

    var loans: [Loan] {
        (otherSheets["Loans"]?.records ?? []).compactMap { Loan(record: $0) }
    }

    /// Relevés hebdomadaires du patrimoine, du plus ancien au plus récent.
    var wealthHistory: [WealthPoint] {
        (otherSheets[WealthPoint.sheet]?.records ?? []).compactMap { WealthPoint(record: $0) }.sorted { $0.week < $1.week }
    }

    /// Faut-il relever le patrimoine ? Oui si la semaine n'a pas de point, ou si son point date d'un autre jour.
    func needsWealthPoint(today: String) -> Bool {
        let week = Dates.monday(of: today)
        guard let existing = wealthHistory.last(where: { $0.week == week }) else { return true }
        return existing.savedOn < today
    }

    mutating func saveWealthPoint(_ point: WealthPoint) {
        upsertRow(sheet: WealthPoint.sheet, columns: WealthPoint.columns, id: point.week, values: point.values)
    }

    var goals: [Goal] {
        (otherSheets["Goals"]?.records ?? []).compactMap { Goal(record: $0) }
    }

    var holdings: [Holding] {
        (otherSheets["InvHoldings"]?.records ?? []).compactMap { Holding(record: $0) }
    }

    var trades: [Trade] {
        (otherSheets["InvTrades"]?.records ?? []).compactMap { Trade(record: $0) }
    }

    /// Dernier cours relevé de chaque titre : (date, cours).
    var lastQuotes: [String: (date: String, price: Double)] {
        var latest: [String: (date: String, price: Double)] = [:]
        for (ticker, points) in quoteSeries {
            if let last = points.last { latest[ticker] = (last.date, last.price) }
        }
        return latest
    }

    /// Ajustement des liquidités saisi pour chaque compte de placement.
    var cashAdjustments: [String: Double] {
        var result: [String: Double] = [:]
        for record in otherSheets["InvAccounts"]?.records ?? [] {
            if let id = record["id"]?.text {
                result[id] = record["cashAdj"]?.number ?? 0
            }
        }
        return result
    }

    var contracts: [Contract] {
        (otherSheets["Contracts"]?.records ?? []).compactMap { record in
            guard let id = record["id"]?.text, id != "_reserve" else { return nil }
            return Contract(id: id, data: record["data"])
        }
    }

    var reserveConfig: ReserveConfig {
        for record in otherSheets["Contracts"]?.records ?? [] where record["id"]?.text == "_reserve" {
            if case .string(let json)? = record["data"] {
                return ReserveConfig(json: try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
            }
            return ReserveConfig(json: record["data"])
        }
        return ReserveConfig()
    }

    /// Comptes « suivis à part » (enfant, proche) : exclus des totaux du foyer.
    /// Même règle que Balance : choix explicite, sinon tout titulaire qui ne
    /// porte pas le prénom du déclarant ou du conjoint.
    var separateAccountIDs: Set<String> {
        guard case .object(let foyer)? = meta("foyer"),
              case .array(let holders)? = foyer["holders"],
              case .object(let owners)? = foyer["accountHolders"] else { return [] }
        let household = [foyer["nomDeclarant"]?.text, foyer["nomConjoint"]?.text]
            .compactMap { $0?.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
        var apart: Set<String> = []
        for holder in holders {
            guard case .object(let fields) = holder, let id = fields["id"]?.text else { continue }
            let scope = fields["scope"]?.text
            let name = (fields["name"]?.text ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            if scope == "apart" || (scope != "foyer" && !household.contains(name)) {
                apart.insert(id)
            }
        }
        return Set(owners.compactMap { entry in
            guard let holder = entry.value.text, apart.contains(holder) else { return nil }
            return entry.key
        })
    }

    // MARK: Catégories

    /// Catégories d'un sens (revenu ou dépense), dans l'ordre de la feuille, sans « Virement ».
    func categoryNames(isIncome: Bool) -> [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for entry in categories where entry.isIncome == isIncome && entry.name != "Virement" {
            if seen.insert(entry.name).inserted {
                names.append(entry.name)
            }
        }
        return names
    }

    func subcategories(of category: String, isIncome: Bool) -> [String] {
        categories.compactMap { entry in
            entry.isIncome == isIncome && entry.name == category ? entry.sub : nil
        }
    }

    // MARK: Opérations

    func flow(id: String) -> Flow? {
        flows.first { $0.id == id }
    }

    /// Les deux écritures d'un virement : la sortie, puis l'arrivée.
    func transferPair(_ transferID: String) -> (out: Flow?, into: Flow?) {
        let pair = flows.filter { $0.transferID == transferID }
        return (pair.first { !$0.isIncome }, pair.first { $0.isIncome })
    }

    /// Supprime une opération. Un virement part avec ses deux écritures.
    /// Ce qui est supprimé reste trente jours dans la corbeille, d'où on peut le remettre.
    mutating func delete(_ flow: Flow, today: String = Formats.todayISO()) {
        let removed: [Flow]
        if let transferID = flow.transferID {
            removed = flows.filter { $0.transferID == transferID }
            revertGoal(ofTransfer: transferID)
            flows.removeAll { $0.transferID == transferID }
        } else {
            removed = flows.filter { $0.id == flow.id }
            flows.removeAll { $0.id == flow.id }
        }
        moveToTrash(removed, today: today)
    }

    /// Supprime plusieurs opérations d'un coup. Tout ou rien : si l'une est dans une période clôturée, aucune n'est
    /// supprimée. Un virement part avec ses deux écritures, même si une seule est désignée. Rend le nombre d'opérations
    /// supprimées, un virement comptant pour une.
    @discardableResult
    mutating func deleteFlows(_ ids: Set<String>) throws -> Int {
        let targets = flows.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return 0 }
        let transfers = Set(targets.compactMap { $0.transferID })
        let dates = flows.filter { flow in ids.contains(flow.id) || (flow.transferID.map { transfers.contains($0) } ?? false) }.map { $0.date }
        try requireUnlocked(dates)
        var removed = 0
        var done: Set<String> = []
        for flow in targets {
            if let transferID = flow.transferID {
                guard done.insert(transferID).inserted else { continue }
            }
            delete(flow)
            removed += 1
        }
        return removed
    }

    /// Bascule l'état « pointée » d'une opération.
    mutating func toggleCleared(flowID: String) {
        guard let index = flows.firstIndex(where: { $0.id == flowID }) else { return }
        flows[index].cleared.toggle()
    }

    /// Enregistre une saisie : création ou modification d'une dépense, d'un
    /// revenu ou d'un virement. `now` est l'horodatage de création.
    mutating func save(_ draft: OperationDraft, now: String) throws {
        if let message = draft.validationError(in: self) {
            throw OperationError.invalid(message)
        }
        // Ni la date d'arrivée ni la date d'origine ne doivent être dans une période clôturée.
        var dates = [draft.date]
        if let flowID = draft.editingFlowID, let original = flow(id: flowID) { dates.append(original.date) }
        if let transferID = draft.editingTransferID {
            let pair = transferPair(transferID)
            dates.append(contentsOf: [pair.out?.date, pair.into?.date].compactMap { $0 })
        }
        try requireUnlocked(dates)
        // Ni la période où l'opération comptait, ni celle où elle comptera.
        if let flowID = draft.editingFlowID, let original = flow(id: flowID) { try requireCountedUnlocked(original) }
        if let shift = draft.periodShift, shift != 0, draft.kind != .transfer {
            let probe = Flow(id: "brouillon", date: draft.date, accountID: draft.accountID, isIncome: draft.kind == .income, amount: draft.amount,
                             category: nil, subcategory: nil, label: nil, transferID: nil, cleared: false, note: nil,
                             extra: ["periodShift": .number(Double(shift))])
            try requireCountedUnlocked(probe)
        }
        let label = draft.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = (draft.amount * 100).rounded() / 100

        // Ce qu'on remplace, et ce qu'on en garde (colonnes non exploitées, identifiants).
        var kept: [String: JSONValue] = [:]
        var reusedID: String?
        var reusedTransferID: String?
        // La charge fixe que l'opération réglait avant d'être modifiée, et le libellé qu'elle portait alors.
        var formerRecurrence: String?
        var formerLabel: String?
        if let transferID = draft.editingTransferID {
            formerRecurrence = transferPair(transferID).out?.extra["rec"]?.text
            formerLabel = transferPair(transferID).out?.label
            reusedTransferID = transferID
            // L'objectif rend ce que l'ancienne version du virement lui avait apporté ; la nouvelle le recrédite plus bas.
            revertGoal(ofTransfer: transferID)
            flows.removeAll { $0.transferID == transferID }
        } else if let flowID = draft.editingFlowID, let old = flow(id: flowID) {
            kept = old.extra
            reusedID = old.id
            formerRecurrence = old.extra["rec"]?.text
            formerLabel = old.label
            flows.removeAll { $0.id == flowID }
        }
        if kept["createdAt"] == nil {
            kept["createdAt"] = .string(now)
            kept["source"] = .string("prism")
        }

        switch draft.kind {
        case .expense, .income:
            // Affecter nil retire la clé : une opération sans étiquette n'en garde aucune trace.
            kept["tax"] = draft.taxCode.map { JSONValue.string($0) }
            // La charge fixe choisie à la saisie ; « aucune » détache l'opération. L'échéance choisie lors d'un
            // rattachement précédent ne vaut que pour la même charge.
            kept["rec"] = draft.recurrenceID.map { JSONValue.string($0) }
            if draft.recurrenceID != formerRecurrence { kept["recMonth"] = nil }
            // La période choisie à la main : 0 ou rien, l'opération compte à sa date.
            if let shift = draft.periodShift, shift != 0 { kept["periodShift"] = .number(Double(shift)) } else { kept["periodShift"] = nil }
            // Le mois financé par un salaire, quand il a été choisi ; une dépense n'en porte jamais.
            if draft.kind == .income {
                if let month = draft.payMonth, PayMonths.isMonth(month) { kept["payMonth"] = .string(month) }
            } else {
                kept["payMonth"] = nil
            }
            if draft.kind == .income, let source = draft.refundOf, flow(id: source) != nil {
                kept["refundOf"] = .string(source)
            } else if draft.kind == .income || kept["refundOf"]?.text == nil {
                kept["refundOf"] = nil
            }
            flows.append(Flow(
                id: reusedID ?? Identifiers.make("fl"), date: draft.date, accountID: draft.accountID,
                isIncome: draft.kind == .income, amount: amount,
                category: draft.category, subcategory: draft.category == nil ? nil : draft.subcategory,
                label: label.isEmpty ? nil : label, transferID: nil, cleared: draft.cleared,
                note: note.isEmpty ? nil : note, extra: kept))
        case .transfer:
            let transferID = reusedTransferID ?? Identifiers.make("tr")
            let created: [String: JSONValue] = ["createdAt": .string(now), "source": .string("prism")]
            var leaving = created
            if let recurrenceID = draft.recurrenceID { leaving["rec"] = .string(recurrenceID) }
            // Le virement retient l'objectif qu'il fait avancer et de combien, pour pouvoir le corriger plus tard.
            let goalID: String? = draft.goalID.flatMap { id in goals.contains { $0.id == id && $0.accountID == draft.destinationID } ? id : nil }
            if let goalID {
                leaving["goal"] = .string(goalID)
                leaving["goalAmount"] = .number(amount)
            }
            let title = label.isEmpty ? "Virement" : label
            // Seule la sortie d'un compte courant peut être rangée dans le budget (épargne programmée…).
            // L'arrivée garde « Virement » : sinon la sortie et l'entrée s'annuleraient.
            let budgetCategory = isSpendingAccount(draft.accountID) ? draft.category : nil
            flows.append(Flow(
                id: Identifiers.make("fl"), date: draft.date, accountID: draft.accountID,
                isIncome: false, amount: amount, category: budgetCategory ?? "Virement",
                subcategory: budgetCategory == nil ? nil : draft.subcategory,
                label: title, transferID: transferID, cleared: draft.cleared,
                note: note.isEmpty ? nil : note, extra: leaving))
            flows.append(Flow(
                id: Identifiers.make("fl"), date: draft.date, accountID: draft.destinationID ?? "",
                isIncome: true, amount: amount, category: "Virement", subcategory: nil,
                label: title, transferID: transferID, cleared: draft.cleared,
                note: note.isEmpty ? nil : note, extra: created))
            if let goalID { advanceGoal(id: goalID, by: amount) }
        }
        noteRecurrenceChoice(former: formerRecurrence, formerLabel: formerLabel, chosen: draft.recurrenceID,
                             label: label.isEmpty ? nil : label, accountID: draft.accountID)
    }

    /// Suite d'un choix de charge fixe à la saisie : le libellé de l'opération est retenu pour la charge choisie, s'il
    /// dit autre chose que le libellé de la charge elle-même (sinon il n'y a rien à apprendre) ; il est oublié pour
    /// la charge quittée, sauf si une autre opération qui lui est rattachée le porte encore.
    private mutating func noteRecurrenceChoice(former: String?, formerLabel: String?, chosen: String?, label: String?, accountID: String) {
        guard former != chosen else { return }
        if let chosen, let recurrence = recurrences.first(where: { $0.id == chosen }) {
            let key = Labels.key(label)
            if LearnedLabel.isUsable(key), key != Labels.key(recurrence.label) {
                var all = learnedLabels
                var list = all[chosen] ?? []
                if !list.contains(where: { $0.key == key && $0.accountID == accountID }) {
                    list.append(LearnedLabel(key: key, label: label ?? key, accountID: accountID))
                    all[chosen] = Array(list.suffix(20))
                    setLearnedLabels(all)
                }
            }
        }
        if let former {
            let key = Labels.key(formerLabel)
            let stillUsed = flows.contains { $0.extra["rec"]?.text == former && $0.accountID == accountID && Labels.key($0.label) == key }
            if !stillUsed { forgetLabel(key: key, accountID: accountID, for: former) }
        }
    }

    /// Retire d'un objectif ce que ce virement lui avait apporté. Sans effet si le virement n'en faisait avancer aucun.
    mutating func revertGoal(ofTransfer transferID: String) {
        guard let leaving = transferPair(transferID).out, let goalID = leaving.extra["goal"]?.text else { return }
        advanceGoal(id: goalID, by: -(leaving.extra["goalAmount"]?.number ?? leaving.amount))
    }
}

nonisolated extension Database {
    /// Rattache une opération à une charge fixe, ou la détache avec nil. `wholeSplit` : toutes les parts
    /// de sa ventilation suivent ; sinon cette seule part, les autres restant libres.
    /// `month` : l'échéance réglée (« aaaa-mm »), quand elle est choisie ; sinon ce sera la plus proche de l'opération.
    /// Le libellé réel de l'opération est retenu pour la charge fixe : la prochaine opération au même libellé, sur le
    /// même compte, lui sera rattachée sans intervention. Détacher l'opération fait oublier ce libellé.
    mutating func linkFlow(_ flowID: String, toRecurrence recurrenceID: String?, wholeSplit: Bool = true, month: String? = nil) {
        guard let source = flow(id: flowID) else { return }
        let split: String? = wholeSplit ? source.extra["split"]?.text : nil
        let previous: String? = source.extra["rec"]?.text
        for index in flows.indices where flows[index].id == flowID || (split != nil && flows[index].extra["split"]?.text == split) {
            flows[index].extra["rec"] = recurrenceID.map { JSONValue.string($0) }
            flows[index].extra["recMonth"] = recurrenceID == nil ? nil : month.map { JSONValue.string($0) }
        }
        if let recurrenceID {
            learnLabel(of: source, for: recurrenceID)
        }
        if let previous, previous != recurrenceID {
            // L'opération quitte une charge fixe (détachée, ou passée à une autre) : son libellé y est oublié, sauf
            // si une autre opération rattachée à la main le porte encore.
            let key = Labels.key(source.label)
            let stillUsed = flows.contains { $0.extra["rec"]?.text == previous && $0.accountID == source.accountID && Labels.key($0.label) == key }
            if !stillUsed { forgetLabel(key: key, accountID: source.accountID, for: previous) }
        }
    }

    /// Les libellés réels appris pour chaque charge fixe, par identifiant de charge.
    var learnedLabels: [String: [LearnedLabel]] {
        guard case .object(let saved)? = meta("recLabels") else { return [:] }
        var result: [String: [LearnedLabel]] = [:]
        for (id, value) in saved {
            let labels: [LearnedLabel] = value.items.compactMap { item in
                guard let key = item["key"]?.text, let account = item["account"]?.text, !key.isEmpty else { return nil }
                return LearnedLabel(key: key, label: item["label"]?.text ?? key, accountID: account)
            }
            if !labels.isEmpty { result[id] = labels }
        }
        return result
    }

    private mutating func setLearnedLabels(_ labels: [String: [LearnedLabel]]) {
        var saved: [String: JSONValue] = [:]
        for (id, list) in labels where !list.isEmpty {
            saved[id] = .array(list.map { .object(["key": .string($0.key), "label": .string($0.label), "account": .string($0.accountID)]) })
        }
        setMeta("recLabels", .object(saved))
    }

    /// Retient le libellé réel d'une opération pour une charge fixe. Sans effet si le libellé ne dit rien d'assez
    /// précis (moins de trois lettres une fois nettoyé), ou s'il est déjà connu. Vingt libellés au plus par charge.
    mutating func learnLabel(of flow: Flow, for recurrenceID: String) {
        let key = Labels.key(flow.label)
        guard LearnedLabel.isUsable(key) else { return }
        var all = learnedLabels
        var list = all[recurrenceID] ?? []
        guard !list.contains(where: { $0.key == key && $0.accountID == flow.accountID }) else { return }
        list.append(LearnedLabel(key: key, label: flow.label ?? key, accountID: flow.accountID))
        all[recurrenceID] = Array(list.suffix(20))
        setLearnedLabels(all)
    }

    /// Oublie un libellé appris.
    mutating func forgetLabel(key: String, accountID: String, for recurrenceID: String) {
        var all = learnedLabels
        guard let list = all[recurrenceID], list.contains(where: { $0.key == key && $0.accountID == accountID }) else { return }
        all[recurrenceID] = list.filter { !($0.key == key && $0.accountID == accountID) }
        setLearnedLabels(all)
    }
}

nonisolated enum OperationError: LocalizedError {
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        }
    }
}

/// Identifiants uniques, de la même forme que ceux de Balance : préfixe, souligné, base 36.
nonisolated enum Identifiers {
    static func make(_ prefix: String) -> String {
        // Sur 64 bits partout : des millisecondes ne tiennent pas dans un entier de 32 bits (app web).
        let stamp = String(Int64(Date().timeIntervalSince1970 * 1000), radix: 36)
        let random = String(Int.random(in: 0..<1_679_616), radix: 36)
        let padded = String(repeating: "0", count: max(0, 4 - random.count)) + random
        return prefix + "_" + stamp + padded
    }
}
