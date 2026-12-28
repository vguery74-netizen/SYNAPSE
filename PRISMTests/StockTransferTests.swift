//
//  StockTransferTests.swift
//  PRISMTests
//
//  Le passage de la bourse vers son app : mêmes valeurs au centime, et aucune autre donnée.
//

import Foundation
import Testing
@testable import PRISM

struct StockTransferTests {
    private let day = "2026-12-27"

    /// Un foyer fictif : un compte courant, un PEA suivi titre par titre, une assurance-vie à valeur saisie.
    private func sample() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Banks":{"columns":["id","name"],"rows":[["b1","Banque fictive"]]},
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc","b1","Courant","Courant",null,null,1000,null,null],
            ["pea","b1","PEA",null,"invest","PEA",1000,null,null],
            ["av","b1","Assurance-vie",null,"invest","Assurance-vie",500,null,650]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Courses",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-12-01","cc","out",80,"Courses",null,"SECRET-MAGASIN",null,null,"SECRET-NOTE"],
            ["f2","2026-12-02","cc","out",2000,"Virement",null,"SECRET-VIREMENT","t1",null,null],
            ["f3","2026-12-02","pea","in",2000,"Virement",null,"SECRET-VIREMENT","t1",null,"SECRET-NOTE"]]},
          "InvHoldings":{"columns":["id","account","ticker","name"],"rows":[["h1","pea","AI.PA","Titre fictif"]]},
          "InvTrades":{"columns":["id","account","ticker","type","date","qty","price","fees","amount"],"rows":[
            ["o1","pea","AI.PA","buy","2026-12-03",10,150,5,0],["o2","pea","AI.PA","div","2026-12-10",0,0,0,12.34]]},
          "InvQuotes":{"columns":["date","ticker","close"],"rows":[["2026-12-24","AI.PA",161.37]]},
          "InvAccounts":{"columns":["id","cashAdj"],"rows":[["pea",-3.21]]},
          "Payslips":{"columns":["id","data"],"rows":[["p1","SECRET-PAIE"]]}
        }}
        """
        var data = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: day)
        data.setMeta("foyer", .string("SECRET-FOYER"))
        data.setMeta("watchlist", .array([.object(["ticker": .string("MC.PA"), "name": .string("Suivi fictif")])]))
        return data
    }

    @Test func valuesAreIdenticalAfterTheRoundTrip() throws {
        let file = try StockTransfer.read(JSONEncoder().encode(StockTransfer(database: sample(), day: day)))
        let rows = file.comparisons
        #expect(rows.count == 1)
        #expect(rows.first?.isExact == true)
        // 1000 + 2000 versés, 1505 investis, 12,34 de dividende, 3,21 d'ajustement ; dix titres à 161,37.
        let found = try #require(rows.first?.found)
        #expect(abs(found - 3117.83) < 0.005)
        #expect(file.database.watchlist.map { $0.ticker } == ["MC.PA"])
    }

    @Test func nothingElseLeaves() throws {
        let data = try JSONEncoder().encode(StockTransfer(database: sample(), day: day))
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("SECRET"))
        #expect(!text.contains("\"cc\""))
        #expect(!text.contains("Banque fictive"))
        let kept = try StockTransfer.read(data).database
        #expect(Set(kept.accounts.map { $0.id }) == ["pea", "av"])
        #expect(kept.flows.map { $0.id } == ["f3"])
        #expect(kept.banks.isEmpty)
        #expect(kept.categories.isEmpty)
    }

    @Test func aDifferenceIsSeen() throws {
        var file = StockTransfer(database: try sample(), day: day)
        file.checks[0].cash += 0.01
        #expect(file.comparisons.first?.isExact == false)
        file.checks = []
        #expect(file.comparisons.first?.isExact == false)
    }

    @Test func refreshingDepositsKeepsLocalOrders() throws {
        var local = StockTransfer(database: try sample(), day: day).database
        local.saveTrade(Trade(id: "o3", accountID: "pea", ticker: "AI.PA", type: "buy", date: "2026-12-20", quantity: 1, price: 160, fees: 0))
        var source = try sample()
        let deposit = try #require(source.flows.first { $0.id == "f3" })
        var more = deposit
        more.id = "f4"
        more.amount = 100
        source.flows.append(more)
        local.refreshDeposits(from: source)
        #expect(local.trades.count == 3)
        let portfolio = try #require(Ledger(database: local, today: day).portfolios.first)
        #expect(abs(portfolio.paid - 3100) < 0.005)
    }

    @Test func anotherFileIsRefused() {
        #expect(throws: (any Error).self) { try StockTransfer.read(Data("{\"format\":\"balance-export\"}".utf8)) }
    }
}
