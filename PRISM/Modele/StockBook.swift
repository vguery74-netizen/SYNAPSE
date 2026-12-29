//
//  StockBook.swift
//  PRISM
//
//  Ce que l'app Bourse ajoute autour du portefeuille : ses propres comptes et versements, la
//  recherche d'un titre par son nom ou son ISIN, et la lecture d'ensemble que montrent ses écrans.
//

import Foundation

/// Un titre proposé par la source des cours.
nonisolated struct SymbolMatch: Identifiable, Equatable, Sendable {
    var symbol: String
    var name: String
    var exchange: String
    var id: String { symbol }
}

nonisolated enum SymbolSearch {
    static func address(_ text: String) -> URL? {
        var parts = URLComponents(string: "https://query1.finance.yahoo.com/v1/finance/search")
        parts?.queryItems = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "quotesCount", value: "8"), URLQueryItem(name: "newsCount", value: "0")]
        return parts?.url
    }

    static func parse(_ data: Data) -> [SymbolMatch] {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [] }
        var seen: Set<String> = []
        return (root["quotes"]?.items ?? []).compactMap { item in
            guard let symbol = item["symbol"]?.text, seen.insert(symbol).inserted else { return nil }
            return SymbolMatch(symbol: symbol, name: item["longname"]?.text ?? item["shortname"]?.text ?? symbol, exchange: item["exchDisp"]?.text ?? item["exchange"]?.text ?? "")
        }
    }

    static func find(_ text: String) async throws -> [SymbolMatch] {
        guard let url = address(text) else { return [] }
        let (data, response) = try await URLSession.shared.data(for: QuoteFetcher.request(url, timeout: 20))
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw QuoteFetcher.Failure.http(status) }
        return parse(data)
    }

    /// Un code saisi sans place de cotation est celui de Paris, comme dans Balance ; « AI.PA » ou « BTC-EUR » sont déjà complets.
    static func normalized(_ code: String) -> String {
        let text = code.trimmingCharacters(in: .whitespaces).uppercased()
        return text.isEmpty || text.contains(where: { ":.-=^".contains($0) }) ? text : "EPA:" + text
    }
}

nonisolated extension Database {
    /// Les comptes et versements créés dans l'app Bourse portent cette marque : une reprise de PRISM ne les efface pas.
    static let bookPrefix = "bourse"
    static func isBookOwned(_ id: String) -> Bool { id.hasPrefix(bookPrefix + "_") }

    /// Crée ou modifie un compte de l'app Bourse. `value` : la valeur globale, pour un compte que l'on ne suit pas titre par titre.
    @discardableResult
    mutating func saveStockAccount(id: String? = nil, name: String, kind: String, start: Double, value: Double?) throws -> String {
        let title = name.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { throw OperationError.invalid("Donnez un nom au compte.") }
        let key = id ?? Identifiers.make(Database.bookPrefix)
        guard let account = Account(record: ["id": .string(key), "name": .string(title), "type": .string("Placement"), "class": .string("invest"), "assetType": .string(kind),
                                             "start": .number(start), "value": value.map { .number($0) } ?? .null]) else { throw OperationError.invalid("Compte non reconnu.") }
        saveAccount(account)
        return key
    }

    /// Retire un compte créé ici, avec ses titres, ses ordres et ses versements.
    mutating func deleteStockAccount(_ id: String) {
        guard Database.isBookOwned(id) else { return }
        for holding in holdings where holding.accountID == id { deleteHolding(holding) }
        for trade in trades where trade.accountID == id { deleteRow(sheet: "InvTrades", id: trade.id) }
        deleteRow(sheet: "InvAccounts", id: id)
        flows.removeAll { $0.accountID == id }
        accounts.removeAll { $0.id == id }
    }

    /// Un versement (positif) ou un retrait (négatif) sur un compte de placement.
    mutating func saveDeposit(accountID: String, date: String, amount: Double) throws {
        guard amount.isFinite, abs(amount) > 0.004 else { throw OperationError.invalid("Indiquez un montant.") }
        flows.append(Flow(id: Identifiers.make(Database.bookPrefix), date: date, accountID: accountID, isIncome: amount > 0, amount: abs(amount), category: nil, subcategory: nil,
                          label: amount > 0 ? "Versement" : "Retrait", transferID: nil, cleared: false, note: nil))
    }

    mutating func deleteDeposit(_ id: String) { if Database.isBookOwned(id) { flows.removeAll { $0.id == id } } }

    /// Remplace les titres et les ordres par ceux de PRISM. Ce qui n'existe qu'ici est gardé : comptes créés ici, étiquettes, poids voulus, alertes, plans.
    mutating func replaceStocks(with other: Database) {
        var copy = other.stocksOnly
        let known = Set(copy.accounts.map { $0.id }), own = accounts.filter { Database.isBookOwned($0.id) && !known.contains($0.id) }
        let ownIDs = Set(own.map { $0.id })
        copy.accounts += own
        copy.flows += flows.filter { ownIDs.contains($0.accountID) }
        for name in ["InvInfo", "InvTargets", "InvDividends", "InvSplits", "InvAlerts", "InvPlans"] where copy.otherSheets[name] == nil { copy.otherSheets[name] = otherSheets[name] }
        for record in otherSheets["InvHoldings"]?.records ?? [] {
            guard let id = record["id"]?.text, let account = record["account"]?.text, ownIDs.contains(account), let ticker = record["ticker"]?.text else { continue }
            copy.saveHolding(id: id, accountID: account, ticker: ticker, name: record["name"]?.text ?? ticker)
            if let isin = record["isin"]?.text { copy.upsertRow(sheet: "InvHoldings", columns: ["id", "isin"], id: id, values: ["isin": .string(isin)]) }
        }
        for trade in trades where ownIDs.contains(trade.accountID) { copy.saveTrade(trade) }
        for (account, amount) in cashAdjustments where ownIDs.contains(account) { copy.setCashAdjustment(accountID: account, amount: amount) }
        // Les cours déjà relevés ici complètent ceux du fichier.
        copy.mergeQuotes(quoteSeries.filter { copy.quoteSeries[$0.key] == nil })
        for key in ["dividendsIgnored"] { if let value = meta(key) { copy.setMeta(key, value) } }
        self = copy
    }
}

/// Tout ce que les écrans de Bourse montrent pour un compte, ou pour tous.
nonisolated struct StockAnalysis: Sendable {
    var today: String
    var portfolios: [PortfolioAccount]
    var allocation: Allocation
    var report: PerformanceReport
    var years: [YearGains]
    var sales: [SaleRecord]
    var cryptoSales: [CryptoSale]
    var trades: [Trade]
    var announced: [String: [QuotePoint]]
    var dues: [DividendDue]
    var received: [QuotePoint]
    var forecast: [QuotePoint]
    var issues: [DataIssue]
    /// Comptes suivis par leur seule valeur globale : hors performance et répartition.
    var globals: [(account: Account, value: Double)]
    var names: [String: String]

    /// `accountID` : un compte, ou nil pour tous.
    init(ledger: Ledger, database: Database, accountID: String?) {
        today = ledger.today
        let chosen = ledger.portfolios.filter { accountID == nil || $0.id == accountID }
        let accounts = chosen.map { $0.account }, ids = Set(chosen.map { $0.id }), quotes = database.quoteSeries
        portfolios = chosen
        allocation = Allocation(portfolios: chosen, infos: database.assetInfos)
        trades = database.trades.filter { ids.contains($0.accountID) }
        report = PerformanceReport(accounts: accounts, flows: database.flows, trades: trades, quotes: quotes, adjustments: database.cashAdjustments, today: ledger.today)
        years = GainsReport.years(trades: trades, accounts: accounts, quotes: quotes)
        let coins = Set(accounts.filter { Envelope($0) == .crypto }.map { $0.id })
        sales = SaleRecord.all(trades.filter { !coins.contains($0.accountID) })
        cryptoSales = CryptoSale.all(trades.filter { coins.contains($0.accountID) }, quotes: quotes)
        announced = database.announcedDividends
        dues = DividendReport.dues(portfolios: chosen, announced: announced, ignored: database.ignoredDividends)
        received = DividendReport.received(trades)
        forecast = DividendReport.forecast(lines: allocation.held, announced: announced, today: ledger.today)
        issues = database.dataIssues(portfolios: chosen, today: ledger.today)
        let detailed = Set(ledger.portfolios.map { $0.id })
        globals = accountID == nil ? ledger.investmentAccounts.filter { !detailed.contains($0.id) }.map { ($0, ledger.worth(of: $0)) } : []
        names = Dictionary(database.holdings.map { ($0.ticker, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    var value: Double { portfolios.reduce(0) { $0 + $1.value } }
    var cash: Double { portfolios.reduce(0) { $0 + $1.cash } }
    var missingDividends: [DividendDue] { dues.filter { $0.tradeID == nil } }
    func dividends(from start: String, to end: String) -> Double { trades.reduce(0) { $1.type == "div" && $1.date >= start && $1.date <= end ? $0 + $1.amount : $0 } }
}
