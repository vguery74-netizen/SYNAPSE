//
//  QuickEntryTests.swift
//  PRISMTests
//
//  Saisie rapide : calcul dans le montant, duplication, favoris, règle et charge fixe tirées d'une opération,
//  modification groupée.
//

import Foundation
import Testing
@testable import PRISM

struct QuickEntryTests {

    @Test func amountsReadAsBeforeAndNowCompute() {
        // Ce qui se lisait déjà se lit pareil.
        #expect(Formats.amount(from: "12,50") == 12.5 && Formats.amount(from: "1 234.5") == 1234.5 && Formats.amount(from: "42 €") == 42)
        #expect(Formats.amount(from: "-7.2") == -7.2 && Formats.amount(from: "0") == 0)
        #expect(Formats.amount(from: "") == nil && Formats.amount(from: "abc") == nil && Formats.amount(from: "zéro") == nil)
        #expect(Formats.amount(from: "1e3") == 1000)
        // Les calculs.
        #expect(Formats.amount(from: "12,50+8") == 20.5)
        #expect(Formats.amount(from: "100 - 12,5") == 87.5)
        #expect(Formats.amount(from: "3x4,5") == 13.5 && Formats.amount(from: "3 × 4,5") == 13.5 && Formats.amount(from: "3*4,5") == 13.5)
        #expect(Formats.amount(from: "90/2") == 45 && Formats.amount(from: "90:4") == 22.5)
        // Multiplications et divisions d'abord.
        #expect(Formats.amount(from: "10+2x3") == 16 && Formats.amount(from: "10-6/3+1") == 9)
        #expect(Formats.amount(from: "-5+8") == 3 && Formats.amount(from: "10*-2") == -20)
        #expect(Formats.amount(from: "10/3") == 3.33 && Formats.amount(from: "19,99+0,01 €") == 20)
        // Ce qui n'est pas un calcul valide.
        #expect(Formats.amount(from: "10/0") == nil && Formats.amount(from: "12+") == nil && Formats.amount(from: "+12") == 12)
        #expect(Formats.amount(from: "12++3") == nil && Formats.amount(from: "(1+2)") == nil && Formats.amount(from: "1,2,3+1") == nil)
        #expect(Formats.computed("12,50") == nil)
    }

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,1000,null,null],["cj",null,"Joint","Courant",null,null,0,null,null],
            ["la",null,"Livret","Épargne",null,null,500,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Courses",null],["out","Énergie",null],["out","Énergie","Électricité"],["in","Salaire",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note","refundOf","tax","rec"],"rows":[
            ["f1","2026-11-05","cc","out",62.4,"Énergie","Électricité","PRLV SEPA EDF 4455667 FACT",null,true,"note",null,"7DB","r9"],
            ["f2","2026-11-06","cc","out",15,null,null,"Marché",null,false,null,null,null,null],
            ["f3","2026-11-07","cc","in",2000,"Salaire",null,"Salaire",null,false,null,null,null,null],
            ["f4","2026-10-08","cc","out",9,null,null,"Vieux",null,false,null,null,null,null],
            ["t1","2026-11-09","cc","out",100,"Virement",null,"Épargne","tr1",false,null,null,null,null],
            ["t2","2026-11-09","la","in",100,"Virement",null,"Épargne","tr1",false,null,null,null,null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func duplicateIsANewUnlinkedOperation() throws {
        var data = try database()
        let source = try #require(data.flow(id: "f1"))
        let copy = OperationDraft(flow: source, in: data).duplicated(on: "2026-11-29")
        #expect(!copy.isEditing && copy.date == "2026-11-29" && !copy.cleared && copy.recurrenceID == nil)
        #expect(copy.amount == 62.4 && copy.category == "Énergie" && copy.subcategory == "Électricité" && copy.label == "PRLV SEPA EDF 4455667 FACT")
        try data.save(copy, now: "n")
        // L'original n'a pas bougé ; la copie est une opération de plus, non rattachée à la charge fixe.
        #expect(data.flows.count == 7 && data.flow(id: "f1") == source)
        let added = try #require(data.flows.first { $0.date == "2026-11-29" })
        #expect(added.amount == 62.4 && added.extra["rec"] == nil && !added.cleared)
        // Un virement se duplique en virement.
        let transfer = OperationDraft(flow: try #require(data.flow(id: "t1")), in: data).duplicated(on: "2026-11-29")
        #expect(transfer.kind == .transfer && transfer.destinationID == "la" && transfer.editingTransferID == nil)
        try data.save(transfer, now: "n")
        #expect(data.flows.filter { $0.isTransfer }.count == 4)
    }

    @Test func favouritesAreKeptAndPrefillAnEntry() throws {
        var data = try database()
        #expect(data.templates.isEmpty)
        let bread = OperationTemplate(id: "t-1", draft: OperationDraft(flow: try #require(data.flow(id: "f2")), in: data))
        #expect(bread.name == "Marché" && bread.kind == .expense && bread.amount == 15)
        data.saveTemplate(bread)
        let saving = OperationTemplate(id: "t-2", draft: OperationDraft(flow: try #require(data.flow(id: "t1")), in: data))
        data.saveTemplate(saving)
        #expect(data.templates == [bread, saving])
        var renamed = bread
        renamed.name = "Boulangerie"
        data.saveTemplate(renamed)
        #expect(data.templates.count == 2 && data.templates.contains(renamed))
        let draft = saving.draft(date: "2026-12-01")
        #expect(draft.kind == .transfer && draft.accountID == "cc" && draft.destinationID == "la" && draft.amount == 100 && draft.date == "2026-12-01")
        #expect(!draft.isEditing && draft.category == nil)
        try data.save(draft, now: "n")
        data.deleteTemplate(id: "t-1")
        #expect(data.templates == [saving])
    }

    @Test func ruleAndFixedChargeComeFromAnOperation() throws {
        let data = try database()
        let bill = try #require(data.flow(id: "f1"))
        // Le début du libellé, avant la référence chiffrée.
        let rule = try #require(data.ruleProposal(for: bill, id: "r1"))
        #expect(rule.match == "prlv sepa edf" && rule.category == "Énergie" && rule.subcategory == "Électricité")
        #expect(Rule.matching("PRLV SEPA EDF 9988776 FACT", in: [rule]) == rule)
        #expect(data.ruleProposal(for: try #require(data.flow(id: "f2")), id: "r") == nil)   // sans catégorie
        #expect(data.ruleProposal(for: try #require(data.flow(id: "t1")), id: "r") == nil)   // virement
        let charge = Recurrence(id: "rc1", from: bill, destinationID: nil)
        #expect(charge.kind == .expense && charge.amount == 62.4 && charge.day == 5 && charge.start == "2026-11" && charge.frequency == "monthly")
        #expect(charge.category == "Énergie" && charge.accountID == "cc" && charge.isActive && charge.isDue(in: "2026-12"))
        let saving = Recurrence(id: "rc2", from: try #require(data.flow(id: "t1")), destinationID: "la")
        #expect(saving.kind == .transfer && saving.destinationID == "la" && saving.category == nil)
        #expect(Recurrence(id: "rc3", from: try #require(data.flow(id: "f3")), destinationID: nil).kind == .income)
    }

    @Test func severalOperationsChangeTogether() throws {
        var data = try database()
        // Catégorie : les dépenses seulement ; ni le revenu, ni le virement.
        let all: Set<String> = ["f1", "f2", "f3", "t1"]
        #expect(try data.updateFlows(all, change: Database.BulkChange(category: "Courses")) == 2)
        #expect(data.flow(id: "f1")?.category == "Courses" && data.flow(id: "f1")?.subcategory == nil && data.flow(id: "f2")?.category == "Courses")
        #expect(data.flow(id: "f3")?.category == "Salaire" && data.flow(id: "t1")?.category == "Virement")
        // Le reste de l'opération est intact.
        #expect(data.flow(id: "f1")?.note == "note" && data.flow(id: "f1")?.extra["rec"]?.text == "r9" && data.flow(id: "f1")?.amount == 62.4)
        // Pointer : tout, virement compris ; seules celles qui changent sont comptées.
        #expect(try data.updateFlows(all, change: Database.BulkChange(cleared: true)) == 3)
        #expect(data.flows.filter { all.contains($0.id) }.allSatisfy { $0.cleared })
        #expect(try data.updateFlows(all, change: Database.BulkChange(cleared: true)) == 0)
        // Compte : jamais les virements.
        #expect(try data.updateFlows(all, change: Database.BulkChange(accountID: "cj")) == 3)
        #expect(data.flow(id: "f2")?.accountID == "cj" && data.flow(id: "t1")?.accountID == "cc")
        #expect(throws: (any Error).self) { try data.updateFlows(all, change: Database.BulkChange(accountID: "inconnu")) }
        #expect(try data.updateFlows(["inconnu"], change: Database.BulkChange(cleared: false)) == 0)
        // Tout ou rien : une période clôturée bloque l'ensemble.
        data.setClosed(Period(start: "2026-10-01", end: "2026-10-31", mode: .calendar), true)
        let before = data.flows
        #expect(throws: (any Error).self) { try data.updateFlows(["f2", "f4"], change: Database.BulkChange(cleared: false)) }
        #expect(data.flows == before)
    }
}
