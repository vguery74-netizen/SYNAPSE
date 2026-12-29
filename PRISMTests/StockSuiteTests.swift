//
//  StockSuiteTests.swift
//  PRISMTests
//
//  L'outil de bourse : performance, risque, répartition, gains, dividendes, import, plans.
//

import Foundation
import Testing
@testable import PRISM

struct StockSuiteTests {

    private func account(_ id: String, _ kind: String, start: Double = 0) throws -> Account {
        try #require(Account(record: ["id": .string(id), "name": .string(kind), "class": .string("invest"), "assetType": .string(kind), "start": .number(start)]))
    }
    private func flow(_ id: String, _ date: String, _ account: String, _ amount: Double) throws -> Flow {
        try #require(Flow(record: ["id": .string(id), "date": .string(date), "account": .string(account), "type": .string(amount >= 0 ? "in" : "out"), "amount": .number(abs(amount))]))
    }
    private func trade(_ id: String, _ type: String, _ date: String, _ quantity: Double, _ price: Double, fees: Double = 0, amount: Double = 0, ticker: String = "AI.PA", account: String = "a") -> Trade {
        Trade(id: id, accountID: account, ticker: ticker, type: type, date: date, quantity: quantity, price: price, fees: fees, amount: amount)
    }
    private func near(_ a: Double?, _ b: Double, _ gap: Double = 1e-6) -> Bool { a.map { abs($0 - b) < gap } ?? false }
    private func database(_ json: String) throws -> Database { Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x") }

    // MARK: Performance

    @Test func depositsAreNotPerformance() throws {
        // 1 000 placés, +10 %, puis 1 000 de plus, puis −10 % : le marché a fait −1 %, l'argent versé a perdu 90 €.
        let report = PerformanceReport(accounts: [try account("a", "PEA")], flows: [try flow("1", "2025-01-02", "a", 1000), try flow("2", "2025-06-02", "a", 1000)],
                                       trades: [trade("t1", "buy", "2025-01-02", 10, 100), trade("t2", "buy", "2025-06-02", 1000 / 110, 110)],
                                       quotes: ["AI.PA": [QuotePoint(date: "2025-01-02", price: 100), QuotePoint(date: "2025-06-02", price: 110), QuotePoint(date: "2026-01-05", price: 99)]], adjustments: [:], today: "2026-01-05")
        #expect(near(report.timeWeighted(.all), -0.01))
        #expect(near(report.last?.value, 1890, 1e-6))
        #expect(near(report.gain, -110, 1e-6))
        #expect(report.impliedDeposits < 1e-6)
        #expect((report.moneyWeighted ?? 0) < -0.05)          // l'argent est entré avant la baisse
        #expect(near(report.annualized(.all), pow(0.99, 365.25 / 368) - 1))
        #expect(report.timeWeighted(.threeYears) == nil)
    }

    @Test func purchasesWithoutDepositCountAsDeposits() throws {
        let quotes = ["AI.PA": [QuotePoint(date: "2026-01-02", price: 100), QuotePoint(date: "2026-02-02", price: 120)]]
        let bare = PerformanceReport(accounts: [try account("a", "PEA")], flows: [], trades: [trade("t", "buy", "2026-01-02", 10, 100)], quotes: quotes, adjustments: [:], today: "2026-02-02")
        #expect(near(bare.impliedDeposits, 1000)); #expect(near(bare.timeWeighted(.all), 0.2)); #expect(near(bare.gain, 200))
        // Le versement enregistré trois jours après l'achat n'est pas compté deux fois.
        let late = PerformanceReport(accounts: [try account("a", "PEA")], flows: [try flow("1", "2026-01-05", "a", 1500)], trades: [trade("t", "buy", "2026-01-02", 10, 100)], quotes: quotes, adjustments: [:], today: "2026-02-02")
        #expect(near(late.impliedDeposits, 0)); #expect(near(late.last?.invested, 1500)); #expect(near(late.last?.value, 1700))
    }

    @Test func feesDividendsWithdrawalsAndOpenings() throws {
        // Les frais coûtent, le dividende rapporte, le retrait ne change pas la performance.
        let quotes = ["AI.PA": [QuotePoint(date: "2026-01-02", price: 100), QuotePoint(date: "2026-03-02", price: 100), QuotePoint(date: "2026-04-01", price: 100)]]
        let report = PerformanceReport(accounts: [try account("a", "PEA", start: 1010)], flows: [try flow("1", "2026-04-01", "a", -20)],
                                       trades: [trade("t", "buy", "2026-01-02", 10, 100, fees: 10), trade("d", "div", "2026-03-02", 0, 0, amount: 30)], quotes: quotes, adjustments: ["a": 0, "x": 99], today: "2026-04-01")
        #expect(near(report.timeWeighted(.all), 1000 / 1010 * 1.03 - 1)); #expect(near(report.last?.value, 1010)); #expect(near(report.gain, 20)); #expect(report.adjustments == 0)
        let empty = PerformanceReport(accounts: [], flows: [], trades: [], quotes: [:], adjustments: [:], today: "2026-01-01")
        #expect(empty.days.isEmpty); #expect(empty.timeWeighted(.all) == nil); #expect(empty.risk(.all) == nil); #expect(empty.monthly.isEmpty)
    }

    @Test func rateOfMoney() {
        #expect(near(PerformanceReport.internalRate([("2024-01-01", -100), ("2025-01-01", 110)]), pow(1.1, 365.25 / 366) - 1, 1e-6))
        #expect(PerformanceReport.internalRate([("2024-01-01", -100)]) == nil)
        #expect(PerformanceReport.internalRate([]) == nil)
    }

    @Test func drawdownsAndRisk() throws {
        let points = [100.0, 120, 90, 100, 121, 115].enumerated().map { QuotePoint(date: Dates.addDays("2026-01-05", $0.offset), price: $0.element) }
        let worst = try #require(PerformanceReport.worstDrawdown(points))
        #expect(near(worst.depth, -0.25)); #expect(worst.peak == "2026-01-06"); #expect(worst.trough == "2026-01-07"); #expect(worst.recovery == "2026-01-09")
        #expect(PerformanceReport.worstDrawdown([QuotePoint(date: "2026-01-01", price: 1)]) == nil)
        #expect(near(Statistics.quantile([1, 2, 3, 4, 5], 0.5), 3)); #expect(near(Statistics.correlation([1, 2, 3], [2, 4, 6]), 1)); #expect(Statistics.correlation([1, 1], [1, 2]) == nil)
        #expect(near(Statistics.beta([0.02, -0.04, 0.06], [0.01, -0.02, 0.03]), 2))
    }

    @Test func comparisonWithAnIndex() throws {
        // Le titre bouge exactement deux fois plus que l'indice.
        var index: [QuotePoint] = [], stock: [QuotePoint] = [], a = 100.0, b = 100.0
        for step in 0..<200 {
            let move = [0.01, -0.008, 0.004, -0.003][step % 4]
            if step > 0 { a *= 1 + move; b *= 1 + 2 * move }
            let date = Dates.addDays("2025-01-01", step * 2)
            index.append(QuotePoint(date: date, price: a)); stock.append(QuotePoint(date: date, price: b))
        }
        let last = try #require(stock.last)
        let report = PerformanceReport(accounts: [try account("a", "PEA")], flows: [try flow("1", "2025-01-01", "a", 1000)], trades: [trade("t", "buy", "2025-01-01", 10, 100)], quotes: ["AI.PA": stock], adjustments: [:], today: last.date)
        let comparison = try #require(report.compare(to: index, span: .all))
        #expect(near(comparison.beta, 2, 0.01)); #expect(near(comparison.correlation, 1, 0.001))
        #expect(near(comparison.benchmarkReturn, a / 100 - 1, 1e-9)); #expect(near(comparison.sameDeposits, 1000 * a / 100, 1e-6)); #expect(near(comparison.portfolioReturn, b / 100 - 1, 1e-9))
        #expect(comparison.index.count == report.days.count)
        let risk = try #require(report.risk(.all)); #expect((risk.volatility ?? 0) > 0); #expect((risk.valueAtRisk ?? 0) < 0); #expect(risk.efficiency != nil)
        // Un indice relevé trop tard ne se compare pas.
        #expect(report.compare(to: Array(index.suffix(20)), span: .all) == nil)
        let total = report.monthly.flatMap { $0.months }.reduce(1.0) { $0 * (1 + ($1 ?? 0)) } - 1
        #expect(near(total, b / 100 - 1, 1e-9))
    }

    @Test func weekendsOfCryptoDoNotDiluteStocks() throws {
        let days = (0..<14).map { Dates.addDays("2026-01-05", $0) }        // du lundi au dimanche suivant
        let coin = days.map { QuotePoint(date: $0, price: 100) }, stock = days.map { QuotePoint(date: $0, price: 10) }
        let both = PerformanceReport(accounts: [try account("a", "Titres")], flows: [], trades: [trade("1", "buy", "2026-01-05", 1, 10), trade("2", "buy", "2026-01-05", 1, 100, ticker: "BTC-EUR")],
                                     quotes: ["BTC-EUR": coin, "AI.PA": stock.filter { Dates.daysBetween("2026-01-05", $0.date) % 7 < 5 }], adjustments: [:], today: "2026-01-16")
        #expect(both.days.count == 10)
        let only = PerformanceReport(accounts: [try account("a", "Crypto")], flows: [], trades: [trade("2", "buy", "2026-01-05", 1, 100, ticker: "BTC-EUR")], quotes: ["BTC-EUR": coin], adjustments: [:], today: "2026-01-18")
        #expect(only.days.count == 14)
    }

    // MARK: Répartition

    @Test func rebalancingBuysWhatIsMissing() {
        func line(_ ticker: String, _ value: Double, _ price: Double?) -> TickerLine { TickerLine(ticker: ticker, name: ticker, quantity: 1, cost: 0, value: value, realized: 0, dividends: 0, price: price) }
        let plan = Rebalance(lines: [line("A", 600, 50), line("B", 400, 30), line("C", 900, 10)], targets: ["A": 0.5, "B": 0.5, "Z": 0.3], amount: 400)
        #expect(plan.rows.map { $0.ticker }.sorted() == ["A", "B"])
        let a = plan.rows.first { $0.ticker == "A" }, b = plan.rows.first { $0.ticker == "B" }
        #expect((b?.amount ?? 0) > (a?.amount ?? 0)); #expect((b?.quantity ?? 0).truncatingRemainder(dividingBy: 1) == 0)
        #expect(near((a?.amount ?? 0) + (b?.amount ?? 0) + plan.left, 400)); #expect(plan.left < 30)
        #expect(Rebalance(lines: [line("A", 1, 1)], targets: [:], amount: 100).left == 100)
        #expect(Rebalance(lines: [line("A", 1, nil)], targets: ["A": 1], amount: 100).left == 100)
        let coin = Rebalance(lines: [line("BTC-EUR", 0, 90000)], targets: ["BTC-EUR": 1], amount: 90)
        #expect(near(coin.rows.first?.quantity, 0.001))
    }

    @Test func envelopesAndClasses() throws {
        for (kind, want) in [("PEA", Envelope.pea), ("PEA-PME", .pea), ("Compte-titres", .securities), ("CTO", .securities), ("Assurance-vie", .insurance), ("PER", .insurance), ("Crypto", .crypto), ("Superbe", .other)] {
            #expect(Envelope(try account("a", kind)) == want)
        }
        #expect(AssetInfo(ticker: "CW8.PA", kind: "ETF").assetClass == .fund); #expect(AssetInfo(ticker: "CURRENCY:BTCEUR").assetClass == .crypto); #expect(AssetInfo(ticker: "AI.PA").assetClass == .other)
    }

    @Test func correlationsNeedCommonSessions() {
        let days = (0..<80).map { Dates.addDays("2026-01-01", $0) }
        let a = days.enumerated().map { QuotePoint(date: $0.element, price: 100 + Double($0.offset % 5)) }, b = a.map { QuotePoint(date: $0.date, price: $0.price * 2) }
        let grid = Allocation.correlations(["A", "B", "C"], quotes: ["A": a, "B": b, "C": Array(a.prefix(10))])
        #expect(near(grid[0][1], 1)); #expect(grid[0][2] == nil); #expect(grid[2][2] == 1)
    }

    // MARK: Gains et dividendes

    @Test func salesUseAverageCost() throws {
        let trades = [trade("1", "buy", "2025-01-10", 10, 100, fees: 10), trade("2", "buy", "2025-02-10", 10, 120), trade("3", "sell", "2025-03-10", 5, 150, fees: 5), trade("4", "sell", "2026-03-10", 15, 90)]
        let sales = SaleRecord.all(trades)
        #expect(near(sales[0].cost, 552.5)); #expect(near(sales[0].gain, 745 - 552.5)); #expect(near(sales[1].gain, 1350 - 1657.5))
        #expect(near(sales.reduce(0) { $0 + $1.gain }, Portfolio.positions(trades)["a|AI.PA"]?.realized ?? 0))   // même chiffre que dans le portefeuille
    }

    @Test func officialCryptoExample() {
        // L'exemple de la notice 2086 : 1 000 € d'acquisition, 450 € vendus quand tout vaut 1 200 €, puis le reste à 1 300 €.
        let trades = [trade("1", "buy", "2026-01-10", 10, 100, ticker: "BTC-EUR"), trade("2", "sell", "2026-03-10", 3.75, 120, ticker: "BTC-EUR"), trade("3", "sell", "2026-08-10", 6.25, 208, ticker: "BTC-EUR")]
        let sales = CryptoSale.all(trades, quotes: [:])
        #expect(near(sales[0].portfolio, 1200)); #expect(near(sales[0].gain, 75)); #expect(near(sales[1].acquisition, 625)); #expect(near(sales[1].gain, 1300 - 625))
    }

    @Test func yearsAndTaxEstimate() throws {
        let accounts = [try account("a", "Compte-titres"), try account("p", "PEA"), try account("c", "Crypto"), try account("v", "Assurance-vie")]
        let trades = [trade("1", "buy", "2024-01-10", 10, 100), trade("2", "sell", "2024-06-10", 5, 60), trade("3", "sell", "2026-06-10", 5, 160), trade("4", "div", "2026-05-10", 0, 0, amount: 100),
                      trade("5", "buy", "2025-01-10", 1, 100, account: "p"), trade("6", "sell", "2026-01-10", 1, 300, account: "p"),
                      trade("7", "buy", "2025-01-10", 1, 100, ticker: "BTC-EUR", account: "c"), trade("8", "sell", "2026-01-10", 1, 300, ticker: "BTC-EUR", account: "c"),
                      trade("9", "div", "2026-02-10", 0, 0, amount: 10, account: "v")]
        let years = GainsReport.years(trades: trades, accounts: accounts, quotes: [:])
        let cto = try #require(years.first { $0.year == 2026 && $0.envelope == .securities })
        #expect(near(cto.net, 300)); #expect(near(cto.carried, 200)); #expect(near(cto.estimate, (100 + 100) * 0.314))
        #expect(near(years.first { $0.year == 2026 && $0.envelope == .pea }?.estimate, 0))
        #expect(near(years.first { $0.year == 2026 && $0.envelope == .crypto }?.estimate, 0))      // 300 € de ventes : sous le seuil de 305 €
        #expect(years.first { $0.envelope == .insurance }?.estimate == nil); #expect(years.first?.year == 2026)
        #expect(near(FlatTax(year: 2025).total, 0.30)); #expect(near(FlatTax(year: 2026).total, 0.314))
        let csv = GainsReport.csv(year: 2026, trades: trades, accounts: accounts, names: ["AI.PA": "=Air;Liquide"])
        #expect(csv.split(separator: "\n").count == 6); #expect(csv.contains("\"'=Air;Liquide\"")); #expect(csv.contains(";800,00;500,00;300,00"))
    }

    @Test func missingDividends() throws {
        var data = try database("""
        {"format":"balance-export","version":1,"sheets":{"Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["a",null,"PEA",null,"invest","PEA",5000,null,null]]}}}
        """)
        data.saveHolding(id: "h", accountID: "a", ticker: "AI.PA", name: "Air")
        for t in [trade("1", "buy", "2025-01-10", 10, 100), trade("2", "buy", "2025-05-20", 5, 100), trade("3", "div", "2025-05-22", 0, 0, amount: 33)] { data.saveTrade(t) }
        data.mergeDividends(["AI.PA": [QuotePoint(date: "2024-05-20", price: 3), QuotePoint(date: "2025-05-20", price: 3.3), QuotePoint(date: "2026-05-19", price: 3.5)]])
        let portfolios = Ledger(database: data, today: "2026-12-01").portfolios
        let dues = DividendReport.dues(portfolios: portfolios, announced: data.announcedDividends)
        #expect(dues.map { $0.date } == ["2026-05-19", "2025-05-20"])
        #expect(dues[0].tradeID == nil); #expect(near(dues[0].amount, 52.5)); #expect(dues[1].tradeID == "3"); #expect(near(dues[1].amount, 33))   // acheté le jour du détachement : ne compte pas
        data.ignoreDividend(dues[0].id)
        #expect(DividendReport.dues(portfolios: portfolios, announced: data.announcedDividends, ignored: data.ignoredDividends).count == 1)
        let next = DividendReport.forecast(lines: Allocation(portfolios: portfolios, infos: [:]).held, announced: data.announcedDividends, today: "2026-12-01")
        #expect(next == [QuotePoint(date: "2027-05", price: 52.5)])
    }

    // MARK: Import

    private let holdings = """
    {"format":"balance-export","version":1,"sheets":{"Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["a",null,"PEA",null,"invest","PEA",5000,null,null]]},
      "InvHoldings":{"columns":["id","account","ticker","name","isin","note"],"rows":[["h","a","EPA:AI","Air Liquide","FR0000120073",null]]},
      "InvTrades":{"columns":["id","account","ticker","type","date","qty","price","fees","amount","init","note"],"rows":[["t","a","EPA:AI","buy","2026-01-12",10,150,1,0,null,null]]}}}
    """

    @Test func readsAFrenchStatement() throws {
        let text = """
        Relevé fictif;;;
        Compte;PEA;;

        Date opération;Sens;Valeur;Code ISIN;Quantité;Cours;Frais;Montant net;Devise
        12/01/2026;Achat;AIR LIQUIDE;FR0000120073;10;150,00;1,00;1 501,00;EUR
        03/02/2026;Vente;AIR LIQUIDE;FR0000120073;4;1 160,50;2,00;4 640,00;EUR
        20/05/2026;Dividende;AIR LIQUIDE;FR0000120073;;;;19,80;EUR
        21/05/2026;Achat;TITRE NOUVEAU;FR0000131104;2;60;;120;EUR
        22/05/2026;Achat;ACTION USA;US0378331005;1;200;;200;USD
        23/05/2026;Virement reçu;;;;;;500;EUR
        24/05/2026;Achat;AIR LIQUIDE;FR0000120073;abc;;;;EUR
        """
        var data = try database(holdings)
        let preview = BrokerImport.preview(text: text, database: data, accountID: "a", today: "2026-12-01")
        #expect(preview.isUsable); #expect(preview.rows.map { $0.type } == ["buy", "sell", "div", "buy", "buy"])
        #expect(preview.rows.map { $0.status } == [.duplicate, .ready, .ready, .unknownTitle, .foreign("USD")])
        #expect(preview.skipped == 1); #expect(preview.unreadable.count == 1); #expect(near(preview.rows[1].price, 1160.5)); #expect(near(preview.rows[2].amount, 19.8))
        let linked = BrokerImport.preview(text: text, database: data, accountID: "a", today: "2026-12-01", links: ["FR0000131104": "BNP.PA"])
        #expect(linked.ready.count == 3); #expect(data.importTrades(linked.rows, accountID: "a") == 3)
        #expect(data.trades.count == 4); #expect(data.holdings.contains { $0.ticker == "BNP.PA" && $0.name == "TITRE NOUVEAU" })
        // Le même fichier une deuxième fois : plus rien à reprendre, et le nouveau titre est reconnu à son ISIN.
        let again = BrokerImport.preview(text: text, database: data, accountID: "a", today: "2026-12-01")
        #expect(again.ready.isEmpty); #expect(again.rows.filter { $0.status == .duplicate }.count == 4)
    }

    @Test func readsAnEnglishStatementAndDerivesPrices() throws {
        let text = "Date,Side,Product,ISIN,Quantity,Total,Fee\n2026-02-03,BUY,\"Fund, World\",IE00B4L5Y983,3,301.50,1.50\n2026-02-04,SELL,\"Fund, World\",IE00B4L5Y983,1,99.00,1.00\n"
        let preview = BrokerImport.preview(text: text, database: try database(holdings), accountID: "a", today: "2026-12-01", links: ["IE00B4L5Y983": "IWDA.AS"])
        #expect(preview.rows.map { $0.price } == [100, 100]); #expect(preview.rows.map { $0.name } == ["Fund, World", "Fund, World"]); #expect(preview.ready.count == 2)
        for bad in ["", "bonjour", "a;b;c\n1;2;3"] { #expect(BrokerImport.preview(text: bad, database: try database(holdings), accountID: "a", today: "2026-12-01").rows.isEmpty) }
        #expect(BrokerImport.isISIN("FR0000120073")); #expect(!BrokerImport.isISIN("FR0000120074")); #expect(!BrokerImport.isISIN("AI.PA"))
        #expect(BrokerImport.text(from: Data([0x51, 0x74, 0xE9])) == "Qté")
    }

    // MARK: Plans et alertes

    @Test func sizeFollowsRisk() throws {
        let size = try #require(PositionSize(capital: 10000, cash: 5000, riskShare: 0.01, maxWeight: 0.5, entry: 50, stop: 45, target: 65))
        #expect(size.quantity == 20); #expect(near(size.risk, 100)); #expect(near(size.ratio, 3)); #expect(near(size.breakEven, 0.25)); #expect(size.limit == .risk)
        #expect(PositionSize(capital: 10000, cash: 500, riskShare: 0.01, maxWeight: 0.5, entry: 50, stop: 45, target: nil)?.quantity == 10)
        #expect(PositionSize(capital: 10000, cash: 5000, riskShare: 0.05, maxWeight: 0.1, entry: 50, stop: 45, target: nil)?.limit == .weight)
        #expect(PositionSize(capital: 10000, cash: 5000, riskShare: 0.01, maxWeight: 0.5, entry: 50, stop: 55, target: nil) == nil)
        #expect(PositionSize(capital: 10000, cash: 5000, riskShare: 0.01, maxWeight: 0.5, entry: 50, stop: 45, target: 40) == nil)
        #expect(near(PositionSize(capital: 1000, cash: 1000, riskShare: 0.01, maxWeight: 1, entry: 90000, stop: 80000, target: nil, isFractional: true)?.quantity, 0.001))
    }

    @Test func alertsFireOnceAndFollowPlans() throws {
        var data = try database(holdings)
        data.mergeQuotes(["EPA:AI": [QuotePoint(date: "2026-06-01", price: 150), QuotePoint(date: "2026-06-02", price: 160), QuotePoint(date: "2026-06-03", price: 140)]])
        try data.saveAlert(PriceAlert(id: "x", ticker: "EPA:AI", name: "Air", kind: .above, level: 160, since: "2026-06-01"))
        try data.saveAlert(PriceAlert(id: "y", ticker: "EPA:AI", name: "Air", kind: .above, level: 160, since: "2026-06-02"))
        #expect(data.checkAlerts().map { $0.id } == ["x"]); #expect(data.checkAlerts().isEmpty); #expect(data.priceAlerts.first { $0.id == "x" }?.fired == "2026-06-02")
        #expect(throws: (any Error).self) { try data.saveAlert(PriceAlert(id: "z", ticker: "A", name: "", kind: .above, level: 0, since: "")) }
        var plan = TradePlan(id: "p", ticker: "EPA:AI", name: "Air", created: "2026-06-02", entry: 150, stop: 141, target: 168, quantity: 5, reason: "Essai")
        try data.savePlan(plan, today: "2026-06-02"); #expect(data.priceAlerts.count == 2)
        plan.state = .open; try data.savePlan(plan, today: "2026-06-02"); #expect(data.priceAlerts.count == 4)
        #expect(data.checkAlerts().map { $0.kind } == [.stop])
        plan.target = nil; try data.savePlan(plan, today: "2026-06-03"); #expect(data.priceAlerts.count == 3)
        plan.state = .closed; #expect(throws: (any Error).self) { try data.savePlan(plan, today: "2026-06-04") }
        plan.exit = 168; try data.savePlan(plan, today: "2026-06-04"); #expect(data.priceAlerts.count == 2)
        let saved = try #require(data.tradePlans.first); #expect(near(saved.outcome, 2)); #expect(PlanStats([saved])?.winRate == 1); #expect(PlanStats([]) == nil)
        plan.stop = 200; #expect(throws: (any Error).self) { try data.savePlan(plan, today: "2026-06-04") }
        data.deletePlan("p"); #expect(data.tradePlans.isEmpty)
    }

    // MARK: Comptes de l'app Bourse

    @Test func ownAccountsSurviveARefreshFromPrism() throws {
        let prism = try database(holdings)
        var data = prism.stocksOnly
        let life = try data.saveStockAccount(name: "Vie", kind: "Assurance-vie", start: 1000, value: 1200), coins = try data.saveStockAccount(name: "Pièces", kind: "Crypto", start: 0, value: nil)
        data.saveHolding(id: "k", accountID: coins, ticker: "BTC-EUR", name: "Bitcoin"); data.saveTrade(trade("kt", "buy", "2026-02-02", 1, 100, ticker: "BTC-EUR", account: coins))
        try data.saveDeposit(accountID: coins, date: "2026-02-01", amount: 100); try data.saveDeposit(accountID: "a", date: "2026-03-01", amount: 200); try data.saveDeposit(accountID: "a", date: "2026-04-01", amount: 300)
        try data.saveAlert(PriceAlert(id: "x", ticker: "EPA:AI", name: "Air", kind: .above, level: 160, since: "2026-06-01"))
        #expect(throws: (any Error).self) { try data.saveDeposit(accountID: "a", date: "2026-03-01", amount: 0) }
        #expect(throws: (any Error).self) { try data.saveStockAccount(name: " ", kind: "PEA", start: 0, value: nil) }
        // PRISM apporte à son tour l'un des deux versements : il n'est compté qu'une fois.
        var newer = prism; newer.flows.append(try flow("p", "2026-03-03", "a", 200))
        var refreshed = data; refreshed.refreshDeposits(from: newer)
        #expect(refreshed.accounts.count == 3); #expect(refreshed.flows.filter { $0.accountID == "a" }.reduce(0) { $0 + $1.amount } == 500); #expect(refreshed.flows.count == 3)
        var replaced = data; replaced.replaceStocks(with: newer)
        #expect(replaced.accounts.count == 3); #expect(replaced.holdings.count == 2); #expect(replaced.trades.count == 2); #expect(replaced.priceAlerts.count == 1); #expect(replaced.flows.count == 2)
        let ledger = Ledger(database: refreshed, today: "2026-12-01"), all = StockAnalysis(ledger: ledger, database: refreshed, accountID: nil)
        #expect(all.portfolios.count == 2); #expect(all.globals.map { $0.value } == [1200]); #expect(near(all.report.last?.value, all.value, 0.01) || all.issues.contains { $0.kind == .noQuote })
        #expect(StockAnalysis(ledger: ledger, database: refreshed, accountID: coins).portfolios.count == 1)
        refreshed.deleteStockAccount(coins); refreshed.deleteStockAccount(life); refreshed.deleteStockAccount("a")
        #expect(refreshed.accounts.map { $0.id } == ["a"]); #expect(refreshed.holdings.count == 1)
    }

    @Test func findsAndNormalizesCodes() {
        #expect(SymbolSearch.normalized(" ai ") == "EPA:AI"); #expect(SymbolSearch.normalized("ai.pa") == "AI.PA"); #expect(SymbolSearch.normalized("CURRENCY:BTCEUR") == "CURRENCY:BTCEUR"); #expect(SymbolSearch.normalized("btc-eur") == "BTC-EUR")
        let found = SymbolSearch.parse(Data("{\"quotes\":[{\"symbol\":\"AI.PA\",\"longname\":\"Air\",\"exchDisp\":\"Paris\"},{\"x\":1},{\"symbol\":\"AI.PA\"}]}".utf8))
        #expect(found == [SymbolMatch(symbol: "AI.PA", name: "Air", exchange: "Paris")]); #expect(SymbolSearch.parse(Data()).isEmpty)
        #expect(SymbolSearch.address("FR 1&x=2")?.absoluteString.contains("q=FR%201%26x%3D2&quotesCount") == true)
    }

    // MARK: Source des cours

    @Test func eventsAndCurrencies() {
        let json = """
        {"chart":{"result":[{"meta":{"currency":"USD","instrumentType":"EQUITY","fullExchangeName":"NasdaqGS","gmtoffset":0},"timestamp":[1767225600],"indicators":{"quote":[{"close":[10]}]},
          "events":{"dividends":{"1767225600":{"amount":0.25,"date":1767225600}},"splits":{"1767312000":{"date":1767312000,"numerator":4,"denominator":1}}}}],"error":null}}
        """
        let extras = QuoteFetcher.extras(Data(json.utf8))
        #expect(extras.dividends == [QuotePoint(date: "2026-01-01", price: 0.25)]); #expect(extras.splits == [QuotePoint(date: "2026-01-02", price: 4)]); #expect(extras.kind == "EQUITY")
        #expect(QuoteFetcher.extras(Data("{}".utf8)) == QuoteFetcher.Extras())
        #expect(Conversion.rateTicker("EUR") == nil); #expect(Conversion.rateTicker("USD") == "EURUSD=X"); #expect(Conversion.rateTicker("GBp") == "EURGBP=X")
        let rates = [QuotePoint(date: "2026-01-02", price: 1.25), QuotePoint(date: "2026-01-06", price: 1)]
        let points = ["2026-01-01", "2026-01-02", "2026-01-05", "2026-01-06"].map { QuotePoint(date: $0, price: 100) }
        #expect(Conversion.euros(points, rates: rates, currency: "USD").map { $0.price } == [80, 80, 100])
        #expect(near(Conversion.euros([points[3]], rates: rates, currency: "GBp").first?.price, 1))
    }

    @Test func splitsAndChecks() throws {
        var data = try database(holdings)
        data.mergeSplits(["EPA:AI": [QuotePoint(date: "2026-06-10", price: 2), QuotePoint(date: "2025-06-10", price: 3)]])
        func issues() -> [DataIssue] { data.dataIssues(portfolios: Ledger(database: data, today: "2026-12-01").portfolios, today: "2026-12-01") }
        #expect(issues().map { $0.kind } == [.noQuote, .split(date: "2026-06-10", ratio: 2)])
        data.applySplit(ticker: "EPA:AI", date: "2026-06-10", ratio: 2)
        #expect(data.trades.first?.quantity == 20); #expect(data.trades.first?.price == 75); #expect(issues().map { $0.kind } == [.noQuote])
        data.setQuote(ticker: "EPA:AI", date: "2026-10-01", price: 80); data.saveTrade(Trade(id: "s", accountID: "a", ticker: "EPA:AI", type: "sell", date: "2026-10-02", quantity: 30, price: 80))
        #expect(issues().map { $0.kind } == [.oversold])
        // Le passage de PRISM à Bourse garde les nouvelles feuilles.
        #expect(data.stocksOnly.announcedSplits == data.announcedSplits)
    }
}
