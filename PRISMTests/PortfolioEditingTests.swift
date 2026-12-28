//
//  PortfolioEditingTests.swift
//  PRISMTests
//
//  Ordres, cours et tendance du portefeuille ; ventilation, étiquette fiscale et remboursement lié.
//

import Foundation
import Testing
@testable import PRISM

struct PortfolioEditingTests {

    private func database(_ json: String) throws -> Database {
        Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    private func series(_ prices: [Double]) -> [QuotePoint] {
        prices.enumerated().map { QuotePoint(date: Dates.addDays("2026-01-01", $0.offset), price: $0.element) }
    }

    @Test func movingAverageAndTrend() {
        #expect(QuoteStats.movingAverage([1, 2, 3, 4], 2) == [nil, 1.5, 2.5, 3.5])
        #expect(QuoteStats(series([10, 11])).trend == .tooEarly)
        let rising = (0..<60).map { 100 + Double($0) }
        #expect(QuoteStats(series(rising)).trend == .up)
        #expect(QuoteStats(series(rising.reversed())).trend == .down)
        #expect(QuoteStats(series(Array(repeating: 50, count: 60))).trend == .flat)
        // Entre 20 et 50 relevés : tendance de court terme.
        #expect(QuoteStats(series((0..<30).map { 100 + Double($0) })).trend == .up)
    }

    @Test func statsMeasurePerformanceAndDrawdown() {
        var prices = Array(repeating: 100.0, count: 100)
        prices[60] = 125
        prices[99] = 110
        let stats = QuoteStats(series(prices))
        #expect(abs((stats.oneMonth ?? 0) - 0.10) < 1e-9)          // 110 contre 100 trente jours avant
        #expect(stats.oneYear == nil)                               // moins d'un an d'historique
        #expect(stats.high == 125)
        #expect(stats.highDate == Dates.addDays("2026-01-01", 60))
        #expect(abs((stats.drawdown ?? 0) - (110.0 / 125 - 1)) < 1e-9)
        #expect((stats.volatility ?? 0) > 0)
        #expect(QuoteStats([]).count == 0)
    }

    @Test func ordersQuotesAndCashAdjustment() throws {
        var data = try database("""
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["pea",null,"PEA",null,"invest","PEA",5000,null,null]]},
          "InvQuotes":{"columns":["date","ticker","close"],"rows":[["2026-11-18","EPA:AI",160]]}
        }}
        """)
        data.saveHolding(id: "h1", accountID: "pea", ticker: "EPA:AI", name: "Air Liquide")
        data.saveTrade(Trade(id: "t1", accountID: "pea", ticker: "EPA:AI", type: "buy", date: "2026-02-01", quantity: 10, price: 150, fees: 5))
        data.saveTrade(Trade(id: "t2", accountID: "pea", ticker: "EPA:AI", type: "div", date: "2026-05-20", amount: 30))
        data.setQuote(ticker: "EPA:AI", date: "2026-11-20", price: 170)
        data.setQuote(ticker: "EPA:AI", date: "2026-11-20", price: 171)            // même jour : remplacé
        #expect(data.quoteSeries["EPA:AI"] == [QuotePoint(date: "2026-11-18", price: 160), QuotePoint(date: "2026-11-20", price: 171)])
        var portfolio = try #require(Ledger(database: data, today: "2026-11-22").portfolios.first)
        let line = try #require(portfolio.lines.first)
        #expect(line.price == 171)
        #expect(line.history.count == 2)
        #expect(line.trades.map { $0.id } == ["t2", "t1"])
        #expect(abs(portfolio.cash - (5000 - 1505 + 30)) < 1e-9)
        // Le courtier affiche 3 520 € : l'écart devient l'ajustement.
        data.setCashAdjustment(accountID: "pea", amount: 3520 - portfolio.cash)
        portfolio = try #require(Ledger(database: data, today: "2026-11-22").portfolios.first)
        #expect(abs(portfolio.cash - 3520) < 1e-9)
        #expect(abs(portfolio.cashAdjustment - (-5)) < 1e-9)
        // Modifier un ordre ne le duplique pas ; retirer la ligne retire ses ordres, pas les cours.
        data.saveTrade(Trade(id: "t1", accountID: "pea", ticker: "EPA:AI", type: "buy", date: "2026-02-01", quantity: 12, price: 150, fees: 5))
        #expect(data.trades.count == 2)
        #expect(data.trades.first { $0.id == "t1" }?.quantity == 12)
        data.deleteHolding(try #require(data.holdings.first))
        #expect(data.holdings.isEmpty)
        #expect(data.trades.isEmpty)
        #expect(data.quoteSeries["EPA:AI"]?.count == 2)
    }

    @Test func splitTaxCodeAndRefundLink() throws {
        var data = try database("""
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["cc",null,"Courant","Courant",null,null,0,null,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","x"],"rows":[
            ["f1","2026-11-05","cc","out",100,"Alimentation",null,"Hypermarché",null,"gardé"],
            ["f2","2026-11-08","cc","in",40,"Revenus",null,"Remboursement mutuelle",null,null],
            ["f3","2026-11-02","cc","out",60,"Santé",null,"Dentiste",null,null]]}
        }}
        """)
        // Ventilation : le total doit tomber juste.
        #expect(throws: (any Error).self) {
            try data.split(flowID: "f1", parts: [SplitPart(id: 0, category: "Alimentation", subcategory: nil, amount: 70),
                                                SplitPart(id: 1, category: "Maison", subcategory: nil, amount: 20)], now: "now")
        }
        try data.split(flowID: "f1", parts: [SplitPart(id: 0, category: "Alimentation", subcategory: nil, amount: 70),
                                             SplitPart(id: 1, category: "Maison", subcategory: nil, amount: 30),
                                             SplitPart(id: 2, category: nil, subcategory: nil, amount: 0)], now: "now")
        let parts = data.flows.filter { $0.extra["split"]?.text != nil }
        #expect(parts.count == 2)
        #expect(Set(parts.map { $0.extra["split"]?.text }).count == 1)
        #expect(parts.map { $0.amount }.sorted() == [30, 70])
        #expect(parts.allSatisfy { $0.label == "Hypermarché" && $0.date == "2026-11-05" && $0.extra["x"]?.text == "gardé" })
        #expect(data.flow(id: "f1")?.amount == 70)                          // la première part garde l'identifiant
        let ledger = Ledger(database: data, today: "2026-11-22")
        #expect(abs(ledger.summary(of: ledger.periods.current).expenses - 160) < 1e-9)

        // Étiquette fiscale et remboursement lié.
        var refund = OperationDraft(flow: try #require(data.flow(id: "f2")), in: data)
        #expect(refund.refundOf == nil)
        refund.refundOf = "f3"
        refund.taxCode = "7GA"
        try data.save(refund, now: "now")
        #expect(data.flow(id: "f2")?.extra["refundOf"]?.text == "f3")
        #expect(data.flow(id: "f2")?.extra["tax"]?.text == "7GA")
        let after = Ledger(database: data, today: "2026-11-22")
        let summary = after.summary(of: after.periods.current)
        #expect(abs(summary.expenses - 120) < 1e-9)                         // le dentiste ne coûte plus que 20 €
        #expect(abs(summary.income) < 1e-9)
        // Retirer le lien et l'étiquette ne laisse aucune trace.
        var cleared = OperationDraft(flow: try #require(data.flow(id: "f2")), in: data)
        #expect(cleared.refundOf == "f3")
        cleared.refundOf = nil
        cleared.taxCode = nil
        try data.save(cleared, now: "now")
        #expect(data.flow(id: "f2")?.extra["refundOf"] == nil)
        #expect(data.flow(id: "f2")?.extra["tax"] == nil)
    }
}
