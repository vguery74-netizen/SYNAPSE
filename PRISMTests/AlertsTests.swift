//
//  AlertsTests.swift
//  PRISMTests
//
//  Les alertes : enveloppe dépassée, charge fixe en attente, date limite de contrat.
//

import Foundation
import Testing
@testable import PRISM

struct AlertsTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,3000,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Loisirs",null],["out","Courses",null],["out","Logement",null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["loyer","out",980,"Loyer","Logement",null,"cc",null,"monthly",5,"2026-01",null,true,null],
            ["box","out",40,"Box","Logement",null,"cc",null,"monthly",28,"2026-01",null,true,null]]},
          "Budgets":{"columns":["id","data","savedAt"],"rows":[
            ["2026-09-01","[{\\"id\\":\\"l1\\",\\"cat\\":\\"Loisirs\\",\\"sub\\":\\"\\",\\"cad\\":\\"month\\",\\"amount\\":80},{\\"id\\":\\"l2\\",\\"cat\\":\\"Courses\\",\\"sub\\":\\"\\",\\"cad\\":\\"month\\",\\"amount\\":400}]",null]]},
          "Contracts":{"columns":["id","data","savedAt"],"rows":[
            ["c1","{\\"name\\":\\"Assurance auto\\",\\"end\\":\\"2027-01-31\\",\\"notice\\":2,\\"period\\":12,\\"tacit\\":true}",null],
            ["c2","{\\"name\\":\\"Mobile\\",\\"end\\":\\"2027-09-30\\",\\"notice\\":1,\\"period\\":12,\\"tacit\\":true}",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-11-03","cc","out",95,"Loisirs",null,"Concert",null,true,null],
            ["f2","2026-11-04","cc","out",120,"Courses",null,"Marché",null,true,null],
            ["f3","2026-10-28","cc","out",40,"Logement",null,"Box",null,true,null],
            ["f4","2026-10-05","cc","out",980,"Logement",null,"Loyer",null,true,null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func eachSituationGivesOneAlert() throws {
        let data = try database()
        let all = Set(AlertItem.Kind.allCases)
        // Le 8 : le loyer n'attend que depuis trois jours ; la date limite de l'assurance (30 novembre) approche déjà.
        var items = AlertPlan.items(ledger: Ledger(database: data, today: "2026-11-08"), kinds: all)
        #expect(items.map { $0.id } == ["env|2026-11-01|l1", "ct|c1|2026-11-30|soon"])
        #expect(items.first?.section == "budget" && items.first?.title == "Enveloppe dépassée : Loisirs")
        #expect(items.first?.discreet.contains("€") == false)
        // Le 12 : le loyer attend depuis sept jours.
        items = AlertPlan.items(ledger: Ledger(database: data, today: "2026-11-12"), kinds: all)
        #expect(items.map { $0.id } == ["env|2026-11-01|l1", "rec|loyer|2026-11-05", "ct|c1|2026-11-30|soon"])
        // La dernière semaine, le contrat donne un second rappel.
        items = AlertPlan.items(ledger: Ledger(database: data, today: "2026-11-25"), kinds: [.contract])
        #expect(items.map { $0.id } == ["ct|c1|2026-11-30|urgent"])
        // Une échéance de fin de mois se signale le mois suivant.
        items = AlertPlan.items(ledger: Ledger(database: data, today: "2026-12-04"), kinds: [.fixed])
        #expect(items.map { $0.id } == ["rec|loyer|2026-11-05", "rec|box|2026-11-28"])
        // Seules les familles choisies sortent.
        #expect(AlertPlan.items(ledger: Ledger(database: data, today: "2026-11-12"), kinds: []).isEmpty)
        #expect(AlertPlan.items(ledger: Ledger(database: data, today: "2026-11-12"), kinds: [.fixed]).count == 1)
    }

    @Test func anAlertIsSentOnlyOnce() throws {
        let data = try database()
        let items = AlertPlan.items(ledger: Ledger(database: data, today: "2026-11-12"), kinds: Set(AlertItem.Kind.allCases))
        var sent: [String] = []
        #expect(AlertPlan.fresh(items, sent: sent).count == 3)
        sent = AlertPlan.remember(items, in: sent)
        #expect(AlertPlan.fresh(items, sent: sent).isEmpty && sent.count == 3)
        // Le registre reste borné, et ne double rien.
        #expect(AlertPlan.remember(items, in: sent).count == 3)
        #expect(AlertPlan.remember(items, in: ["a", "b"], limit: 4) == ["b", "env|2026-11-01|l1", "rec|loyer|2026-11-05", "ct|c1|2026-11-30|soon"])
    }

    @Test func aPaidChargeOrHandledContractIsSilent() throws {
        var data = try database()
        var draft = OperationDraft(kind: .expense, date: "2026-11-06", accountID: "cc")
        draft.amount = 980
        draft.label = "Loyer"
        draft.category = "Logement"
        try data.save(draft, now: "n")
        var contract = try #require(data.contracts.first { $0.id == "c1" })
        contract.doneFor = "2027-01-31"
        data.saveContract(contract, now: "n")
        let items = AlertPlan.items(ledger: Ledger(database: data, today: "2026-11-12"), kinds: [.fixed, .contract])
        #expect(items.isEmpty)
    }
}
