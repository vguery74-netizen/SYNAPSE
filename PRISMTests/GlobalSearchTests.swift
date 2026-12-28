//
//  GlobalSearchTests.swift
//  PRISMTests
//
//  La recherche globale.
//

import Foundation
import Testing
@testable import PRISM

struct GlobalSearchTests {

    private func ledger() throws -> Ledger {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Compte courant","Courant",null,null,1000,null,null],["la",null,"Livret A","Épargne",null,null,500,null,null]]},
          "Goals":{"columns":["id","name","target","accountId","saved","color"],"rows":[["g1","Vacances d'été",2000,"la",100,null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["rc1","expense",980,"Loyer","Logement",null,"cc",null,"monthly",5,"2026-01",null,true,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-11-05","cc","out",62.4,"Énergie",null,"Électricité EDF",null,true,"facture d'hiver"],
            ["f2","2026-11-06","cc","out",15,"Courses",null,"Marché",null,false,null],
            ["f3","2026-10-06","cc","out",15,"Courses",null,"Boulangerie",null,false,null],
            ["t1","2026-11-09","cc","out",100,"Virement",null,"Épargne mensuelle","tr1",false,null],
            ["t2","2026-11-09","la","in",100,"Virement",null,"Épargne mensuelle","tr1",false,null]]}
        }}
        """
        let database = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        return Ledger(database: database, today: "2026-11-29")
    }

    @Test func findsScreensWithoutAccents() throws {
        let ledger = try ledger()
        #expect(GlobalSearch.search("operat", ledger: ledger).first?.key == "operations")
        #expect(GlobalSearch.search("PRETS", ledger: ledger).contains { $0.kind == .screen && $0.section == "loans" })
        #expect(GlobalSearch.search("corbeille", ledger: ledger).contains { $0.kind == .screen && $0.section == "data" })
        #expect(GlobalSearch.search("a", ledger: ledger).isEmpty && GlobalSearch.search("  ", ledger: ledger).isEmpty)
        #expect(Set(GlobalSearch.screens.map { $0.section }).count == GlobalSearch.screens.count)
    }

    @Test func findsOperationsByWordsNoteAndAmount() throws {
        let ledger = try ledger()
        let power = GlobalSearch.search("electricite", ledger: ledger).filter { $0.kind == .operation }
        #expect(power.map { $0.key } == ["f1"] && power[0].section == "operations")
        #expect(GlobalSearch.search("hiver", ledger: ledger).contains { $0.key == "f1" })
        // Tous les mots doivent y être, dans n'importe quel ordre.
        #expect(GlobalSearch.search("edf électricité", ledger: ledger).contains { $0.key == "f1" })
        #expect(!GlobalSearch.search("edf marché", ledger: ledger).contains { $0.kind == .operation })
        // Un montant retrouve les opérations de ce montant, la plus récente d'abord.
        #expect(GlobalSearch.search("15", ledger: ledger).filter { $0.kind == .operation }.map { $0.key } == ["f2", "f3"])
        #expect(GlobalSearch.search("62,40", ledger: ledger).filter { $0.kind == .operation }.map { $0.key } == ["f1"])
        // Un virement n'apparaît qu'une fois, par sa sortie.
        #expect(GlobalSearch.search("mensuelle", ledger: ledger).filter { $0.kind == .operation }.map { $0.key } == ["t1"])
        #expect(GlobalSearch.search("courses", ledger: ledger, perKind: 1).filter { $0.kind == .operation }.count == 1)
    }

    @Test func findsTheRestAndGroupsByKind() throws {
        let ledger = try ledger()
        #expect(GlobalSearch.search("livret", ledger: ledger).contains { $0.kind == .account && $0.key == "la" && $0.section == "accounts" })
        #expect(GlobalSearch.search("loyer", ledger: ledger).contains { $0.kind == .recurrence && $0.key == "rc1" && $0.section == "recurring" })
        #expect(GlobalSearch.search("vacances", ledger: ledger).contains { $0.kind == .goal && $0.section == "wealth" })
        #expect(GlobalSearch.search("corbeille supprimé", ledger: ledger).contains { $0.kind == .help })
        // Les résultats sont rangés par nature, écrans en tête ; aucun identifiant en double.
        let hits = GlobalSearch.search("epargne", ledger: ledger)
        let order = hits.map { SearchHit.Kind.allCases.firstIndex(of: $0.kind) ?? 0 }
        #expect(order == order.sorted() && Set(hits.map { $0.id }).count == hits.count)
        #expect(hits.contains { $0.kind == .operation && $0.key == "t1" })
    }
}
