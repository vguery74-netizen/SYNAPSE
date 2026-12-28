//
//  HelpTests.swift
//  PRISMTests
//
//  L'aide intégrée, le circuit découverte et le premier démarrage.
//

import Foundation
import Testing
@testable import PRISM

struct HelpTests {

    @Test func everyTopicPointsToARealScreen() {
        var seen: Set<String> = []
        for topic in HelpLibrary.topics {
            #expect(seen.insert(topic.id).inserted, "identifiant en double : \(topic.id)")
            if let screen = topic.screen { #expect(AppSection(rawValue: screen) != nil, "écran inconnu : \(screen)") }
            if let link = topic.link { #expect(AppSection(rawValue: link) != nil, "lien inconnu : \(link)") }
            #expect(topic.question.count > 8 && topic.answer.count > 40)
        }
        #expect(HelpLibrary.popular.count == HelpLibrary.popularIDs.count)
        // Chaque rubrique que l'on peut ouvrir a au moins une réponse.
        for section in AppSection.allCases {
            #expect(!HelpLibrary.topics(for: section.rawValue).isEmpty, "aucune aide pour \(section.title)")
        }
    }

    @Test func searchFindsTheRightAnswer() {
        #expect(HelpLibrary.search("pourquoi mon reste a baissé").first?.id == "home-reste")
        #expect(HelpLibrary.search("regrouper deux prêts pour la maison").first?.id == "loans-bien")
        #expect(HelpLibrary.search("où sont mes données").first?.id == "data-ou")
        #expect(HelpLibrary.search("charge fixe en attente").first?.id == "rec-attente")
        #expect(HelpLibrary.search("ENVELOPPES").contains { $0.id == "budget-enveloppe" })
        #expect(HelpLibrary.search("clôturer").first?.id == "set-cloture")
        // Accents, pluriels et mots vides ne gênent pas ; une question vide ne rend rien.
        #expect(HelpLibrary.search("Comment pointer mes operations ?").first?.id == "ops-pointer")
        #expect(HelpLibrary.search("   ").isEmpty && HelpLibrary.search("de la").isEmpty)
        #expect(HelpLibrary.search("xyzzy").isEmpty)
        // L'écran ouvert départage deux réponses de même poids.
        #expect(HelpLibrary.search("valeur", screen: "wealth").count >= 1)
    }

    @Test func tourVisitsRealScreensInOrder() {
        #expect(Tour.steps.count == 8)
        for (index, step) in Tour.steps.enumerated() {
            #expect(step.id == index)
            #expect(AppSection(rawValue: step.screen) != nil)
            #expect(!step.title.isEmpty && step.text.count > 40)
        }
    }

    @Test func startingFromScratchCreatesOneAccount() {
        var database = Database.empty(today: "2026-11-23")
        database.addFirstAccount(name: "Compte courant", bank: "Banque Aubier", balance: 1250.5)
        database.setPeriodConfig(PeriodConfig(mode: .fixed, anchorDay: 25))
        let summary = ImportSummary(database: database)
        #expect(summary.accounts == 1 && summary.banks == 1 && summary.flows == 0 && summary.firstDate == nil)
        #expect(database.periodConfig == PeriodConfig(mode: .fixed, anchorDay: 25))
        let ledger = Ledger(database: database, today: "2026-11-23")
        #expect(ledger.cashAccounts.count == 1)
        #expect(ledger.netWorth.cash == 1250.5)
        #expect(ledger.bank(of: ledger.cashAccounts[0])?.name == "Banque Aubier")
        // Sans banque nommée : le compte seul.
        var plain = Database.empty(today: "2026-11-23")
        plain.addFirstAccount(name: "Espèces", bank: "  ", balance: 0)
        #expect(plain.banks.isEmpty && plain.accounts.first?.bankID == nil)
    }

    @Test func importSummaryCountsWhatWasFound() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Banks":{"columns":["id","name"],"rows":[["b1","Aubier"]]},
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["cc","b1","Courant","Courant",null,null,100,null,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-01-05","cc","out",12,"Courses",null,"Marché",null,false,null],
            ["f2","2026-11-20","cc","out",30,null,null,"Inconnu",null,false,null]]},
          "Loans":{"columns":["id","name","bank","capital","taux","duree","start","assurance","assetValue","steps"],"rows":[["l1","Maison",null,100000,2,240,"2024-01",0,null,null]]}
        }}
        """
        let database = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        let summary = ImportSummary(database: database)
        #expect(summary.accounts == 1 && summary.banks == 1 && summary.flows == 2 && summary.loans == 1)
        #expect(summary.firstDate == "2026-01-05" && summary.lastDate == "2026-11-20")
        #expect(summary.uncategorized == 1 && summary.recurrences == 0)
    }
}
