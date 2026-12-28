//
//  GlanceTests.swift
//  PRISMTests
//
//  Le coup d'œil de SYNAPSE donne les chiffres de l'Accueil, et aucune donnée de plus.
//

import Foundation
import Testing
@testable import PRISM

struct GlanceTests {
    private func ledger(today: String, spent: Double = 80, upcoming: Bool = true) throws -> Ledger {
        let later = upcoming ? #",["f3","2026-12-29","cc","out",100,"Maison",null,"Facture fictive",null,null,null]"# : ""
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Banks":{"columns":["id","name"],"rows":[["b1","Banque fictive"]]},
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc","b1","Compte discret","Courant",null,null,1000,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Courses",null],["out","Maison",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-12-01","cc","out",\(spent),"Courses",null,"Magasin discret",null,null,"Note discrète"]\(later)]}
        }}
        """
        return Ledger(database: Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: today), today: today)
    }

    @Test func amountIsTheOneOfTheHomeScreen() throws {
        let ledger = try ledger(today: "2026-12-27")
        let curve = ledger.balanceCurve(of: ledger.periods.current)
        let glance = BudgetGlance(ledger: ledger)
        #expect(glance.amount == Formats.euros(curve.headValue))
        #expect(glance.amount == Formats.euros(820.0))
        #expect(!glance.isNegative)
    }

    @Test func perDayAndNextCharge() throws {
        let glance = BudgetGlance(ledger: try ledger(today: "2026-12-27"))
        // 820 € du 27 au 31 décembre : quatre jours.
        #expect(glance.perDay == Formats.euros(205.0) + " par jour pendant 4 jours")
        #expect(glance.next?.hasPrefix("Facture fictive") == true)
        #expect(glance.next?.hasSuffix(Formats.euros(100.0)) == true)
    }

    @Test func nothingToSpreadWhenNegative() throws {
        let glance = BudgetGlance(ledger: try ledger(today: "2026-12-27", spent: 2000, upcoming: false))
        #expect(glance.isNegative)
        #expect(glance.perDay == nil)
        #expect(glance.next == nil)
    }

    @Test func nothingElseIsGiven() throws {
        let text = String(decoding: try JSONEncoder().encode(BudgetGlance(ledger: try ledger(today: "2026-12-27"))), as: UTF8.self)
        #expect(!text.contains("discret"))
        #expect(!text.contains("discrète"))
        #expect(!text.contains("Banque"))
    }

    private func stocks(quotes: String) throws -> Ledger {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Banks":{"columns":["id","name"],"rows":[["b1","Banque fictive"]]},
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["pea","b1","PEA",null,"invest","PEA",2000,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Courses",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[]},
          "InvHoldings":{"columns":["id","account","ticker","name"],"rows":[["h1","pea","AI.PA","Titre fictif"]]},
          "InvTrades":{"columns":["id","account","ticker","type","date","qty","price","fees","amount"],"rows":[
            ["o1","pea","AI.PA","buy","2026-12-03",10,150,0,0]]},
          "InvQuotes":{"columns":["date","ticker","close"],"rows":[\(quotes)]}
        }}
        """
        return Ledger(database: Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "2026-12-27"), today: "2026-12-27")
    }

    @Test func stocksAreValuedLikeThePortfolio() throws {
        let ledger = try stocks(quotes: #"["2026-12-23","AI.PA",160],["2026-12-24","AI.PA",152]"#)
        let glance = try #require(StockGlance(ledger: ledger, source: "PRISM"))
        // 2 000 € versés, 1 500 € investis, dix titres à 152 € : 2 020 €.
        #expect(glance.value == Formats.euros(2020.0))
        #expect(glance.value == Formats.euros(ledger.portfolios.reduce(0) { $0 + $1.value }))
        #expect(glance.gain == Formats.signedEuros(20.0) + " (+1,0 %)")
        #expect(glance.change == Formats.signedEuros(-80.0))
        #expect(glance.isChangeDown && !glance.isGainDown && !glance.isPartial)
        #expect(glance.moves == [StockGlance.Move(name: "Titre fictif", change: "−5,0 %", isDown: true)])
    }

    @Test func missingQuotesAreSaid() throws {
        let glance = try #require(StockGlance(ledger: try stocks(quotes: ""), source: "PRISM"))
        #expect(glance.isPartial)
        #expect(glance.gain == nil && glance.change == nil && glance.date == nil && glance.moves.isEmpty)
        #expect(StockGlance(ledger: try ledger(today: "2026-12-27"), source: "PRISM") == nil)
    }
}
