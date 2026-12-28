//
//  WatchlistTests.swift
//  PRISMTests
//
//  Les titres suivis sans être détenus.
//

import Foundation
import Testing
@testable import PRISM

struct WatchlistTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["pea",null,"PEA","Investissement",null,null,5000,null,null]]},
          "InvHoldings":{"columns":["id","account","ticker","name"],"rows":[["h1","pea","MC.PA","LVMH"]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func aStockCanBeFollowedWithoutBeingHeld() throws {
        var data = try database()
        #expect(data.watchlist.isEmpty && data.quotedTickers == ["MC.PA"])
        try data.watch(ticker: " ai.pa ", name: "Air Liquide")
        try data.watch(ticker: "SAN.PA", name: "")
        #expect(data.watchlist == [WatchedStock(ticker: "AI.PA", name: "Air Liquide"), WatchedStock(ticker: "SAN.PA", name: "SAN.PA")])
        // Leurs cours sont relevés avec ceux du portefeuille.
        #expect(data.quotedTickers == ["AI.PA", "MC.PA", "SAN.PA"])
        // Ni doublon, ni titre déjà détenu, ni indice, ni code vide.
        #expect(throws: (any Error).self) { try data.watch(ticker: "AI.PA", name: "Encore") }
        #expect(throws: (any Error).self) { try data.watch(ticker: "mc.pa", name: "LVMH") }
        #expect(throws: (any Error).self) { try data.watch(ticker: "INDEX:^FCHI", name: "CAC") }
        #expect(throws: (any Error).self) { try data.watch(ticker: "  ", name: "Rien") }
        #expect(data.watchlist.count == 2)
        // Le suivi survit à un enregistrement, et un titre retiré garde ses cours.
        data.setQuote(ticker: "AI.PA", date: "2026-11-27", price: 172.4)
        let reloaded = try JSONDecoder().decode(Database.self, from: JSONEncoder().encode(data))
        #expect(reloaded.watchlist.map { $0.ticker } == ["AI.PA", "SAN.PA"])
        data.unwatch("AI.PA")
        #expect(data.watchlist.map { $0.ticker } == ["SAN.PA"] && data.quoteSeries["AI.PA"]?.last?.price == 172.4)
    }
}
