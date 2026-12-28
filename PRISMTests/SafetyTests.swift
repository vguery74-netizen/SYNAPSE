//
//  SafetyTests.swift
//  PRISMTests
//
//  La corbeille des opérations supprimées et le plan des sauvegardes.
//

import Foundation
import Testing
@testable import PRISM

struct SafetyTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,1000,null,null],["la",null,"Livret","Épargne",null,null,500,null,null]]},
          "Goals":{"columns":["id","name","target","accountId","saved","color"],"rows":[["g1","Vacances",2000,"la",100,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-11-05","cc","out",40,"Courses","Marché","Marché",null,true,"note"],
            ["f2","2026-10-06","cc","out",15,"Divers",null,"Clé",null,false,null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func deletedOperationsGoToTheTrashAndComeBack() throws {
        var data = try database()
        let original = try #require(data.flow(id: "f1"))
        data.delete(original, today: "2026-11-20")
        #expect(data.flow(id: "f1") == nil && data.flows.count == 1)
        let entry = try #require(data.trash.first)
        #expect(data.trash.count == 1 && entry.deletedOn == "2026-11-20" && entry.flows == [original] && entry.main == original)
        // Remise à sa place, identique : catégorie, pointage, note.
        #expect(try data.restoreFromTrash(entry.id) == 1)
        #expect(data.flow(id: "f1") == original && data.trash.isEmpty && data.flows.count == 2)
        #expect(try data.restoreFromTrash("inconnu") == 0)
    }

    @Test func aTransferIsTrashedAndRestoredWhole() throws {
        var data = try database()
        var draft = OperationDraft(kind: .transfer, date: "2026-11-10", accountID: "cc")
        draft.destinationID = "la"
        draft.amount = 150
        draft.goalID = "g1"
        try data.save(draft, now: "n")
        #expect(data.goals.first?.saved == 250)
        let arriving = try #require(data.flows.first { $0.isTransfer && $0.isIncome })
        data.delete(arriving, today: "2026-11-20")
        #expect(data.flows.filter { $0.isTransfer }.isEmpty && data.goals.first?.saved == 100)
        let entry = try #require(data.trash.first)
        #expect(entry.flows.count == 2 && entry.main?.isIncome == false)
        // Les deux écritures reviennent, et l'objectif avance de nouveau.
        #expect(try data.restoreFromTrash(entry.id) == 2)
        #expect(data.flows.filter { $0.isTransfer }.count == 2 && data.goals.first?.saved == 250)
        #expect(Ledger(database: data, today: "2026-11-20").account(id: "la").map { Ledger(database: data, today: "2026-11-20").balance(of: $0) } == 650)
    }

    @Test func trashForgetsAfterThirtyDaysAndRespectsClosedPeriods() throws {
        var data = try database()
        data.delete(try #require(data.flow(id: "f2")), today: "2026-10-10")
        data.delete(try #require(data.flow(id: "f1")), today: "2026-11-20")
        // La suppression du 10 octobre a plus de trente jours le 20 novembre : elle est partie.
        #expect(data.trash.count == 1 && data.trash.first?.main?.id == "f1")
        data.purgeTrash(today: "2026-12-20")
        #expect(data.trash.count == 1)
        data.purgeTrash(today: "2026-12-21")
        #expect(data.trash.isEmpty)
        // Une opération d'une période clôturée ne se remet pas en place.
        var locked = try database()
        locked.delete(try #require(locked.flow(id: "f1")), today: "2026-11-20")
        locked.setClosed(Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar), true)
        let id = try #require(locked.trash.first?.id)
        #expect(throws: (any Error).self) { try locked.restoreFromTrash(id) }
        #expect(locked.trash.count == 1 && locked.flow(id: "f1") == nil)
        locked.emptyTrash()
        #expect(locked.trash.isEmpty)
    }

    @Test func groupedDeletionFillsTheTrashToo() throws {
        var data = try database()
        #expect(try data.deleteFlows(["f1", "f2"]) == 2)
        #expect(data.flows.isEmpty && data.trash.count == 2)
        for entry in data.trash { try data.restoreFromTrash(entry.id) }
        #expect(data.flows.count == 2 && data.trash.isEmpty)
        // Remettre deux fois la même opération ne la double pas.
        let kept = try #require(data.flow(id: "f1"))
        data.delete(kept, today: "2026-11-20")
        data.flows.append(kept)
        let id = try #require(data.trash.first?.id)
        #expect(try data.restoreFromTrash(id) == 0 && data.flows.filter { $0.id == "f1" }.count == 1)
    }

    @Test func backupPlanKeepsTheLastTen() {
        #expect(BackupPlan.name(for: "2026-11-29") == "prism-2026-11-29.json")
        #expect(BackupPlan.day(of: "prism-2026-11-29.json") == "2026-11-29")
        #expect(BackupPlan.day(of: "prism.json") == nil && BackupPlan.day(of: "prism-hier.json") == nil && BackupPlan.day(of: "notes.txt") == nil)
        #expect(BackupPlan.isDue(existing: ["prism-2026-11-28.json"], today: "2026-11-29"))
        #expect(!BackupPlan.isDue(existing: ["prism-2026-11-29.json"], today: "2026-11-29"))
        var names: [String] = ["prism.json", "notes.txt"]
        for day in 1...13 { names.append(BackupPlan.name(for: Dates.make(year: 2026, month: 11, day: day))) }
        // Treize copies : les trois plus anciennes partent ; les autres fichiers ne sont jamais touchés.
        #expect(BackupPlan.toDelete(existing: names.shuffled()) == ["prism-2026-11-01.json", "prism-2026-11-02.json", "prism-2026-11-03.json"])
        #expect(BackupPlan.toDelete(existing: Array(names.prefix(8))).isEmpty)
        #expect(BackupPlan.toDelete(existing: names, keep: 13).isEmpty)
    }
}
