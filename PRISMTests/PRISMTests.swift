//
//  PRISMTests.swift
//  PRISMTests
//
//  Vérifie la reprise d'un export, les calculs de solde et la saisie, sur un
//  petit jeu de données dont les résultats sont connus.
//

import Foundation
import Testing
@testable import PRISM

struct PRISMTests {

    private let sample = """
    {
      "format": "balance-export", "version": 1, "exportedAt": "2026-11-22T20:00:00.000Z", "today": "2026-11-22",
      "sheets": {
        "Banks": { "columns": ["id", "name", "color"], "rows": [["bk1", "Ma banque", "#1E5E43"]] },
        "Accounts": {
          "columns": ["id", "bank", "name", "type", "class", "assetType", "start", "real", "value"],
          "rows": [
            ["ac_c", "bk1", "Courant", "Courant", null, null, 1000, null, null],
            ["ac_l", "bk1", "Livret", "Épargne", null, null, 5000, null, null],
            ["ac_p", null, "PEA", "Placement", "invest", "PEA", 3000, null, 3450.5]
          ]
        },
        "Categories": {
          "columns": ["direction", "cat", "sub"],
          "rows": [
            ["out", "Alimentation", "Courses"], ["out", "Alimentation", "Restaurant"], ["out", "Logement", "Loyer"],
            ["out", "Virement", null], ["in", "Revenus", "Salaire"], ["in", "Virement", null]
          ]
        },
        "Flows": {
          "columns": ["id", "date", "account", "type", "amount", "cat", "sub", "label", "transfer", "cleared", "tags", "createdAt"],
          "rows": [
            ["f1", "2026-11-02", "ac_c", "in", 2500, "Revenus", "Salaire", "Salaire", null, true, null, null],
            ["f2", "2026-11-05", "ac_c", "out", "62,40", "Alimentation", null, "Lidl", null, "TRUE", "[\\"Courses\\"]", "2026-11-05T10:00:00Z"],
            ["f3", "2026-11-10", "ac_c", "out", 300, "Virement", null, "Épargne", "tr1", false, null, null],
            ["f4", "2026-11-10", "ac_l", "in", 300, "Virement", null, "Épargne", "tr1", false, null, null],
            ["f5", "2026-12-01", "ac_c", "out", 780, "Logement", "Loyer", "Loyer", null, false, null, null],
            ["", "2026-11-11", "ac_c", "out", 5, null, null, "Ligne sans identifiant", null, false, null, null]
          ]
        },
        "Contracts": { "columns": ["id", "data", "savedAt"], "rows": [["c1", "{}", "2026-11-01"]] }
      }
    }
    """

    private func makeDatabase() throws -> Database {
        let export = try JSONDecoder().decode(ExportFile.self, from: Data(sample.utf8))
        return Database(export: export, importedAt: "2026-11-22")
    }

    private func makeLedger(_ database: Database) -> Ledger {
        Ledger(database: database, today: "2026-11-22")
    }

    private func balance(_ database: Database, _ id: String) throws -> Double {
        let ledger = makeLedger(database)
        return ledger.balance(of: try #require(ledger.account(id: id)))
    }

    // MARK: Reprise

    @Test func readsEveryValidRow() throws {
        let database = try makeDatabase()
        let ledger = makeLedger(database)
        #expect(ledger.banks.count == 1)
        #expect(ledger.accounts.count == 3)
        // La ligne sans identifiant est écartée.
        #expect(ledger.flows.count == 5)
        // Les feuilles non exploitées sont conservées intactes.
        #expect(database.otherSheets["Contracts"]?.rows.count == 1)
        #expect(ledger.tables.count == 5)
    }

    @Test func balancesStopAtToday() throws {
        let database = try makeDatabase()
        // 1000 + 2500 − 62,40 − 300 ; le loyer du 1er décembre n'est pas encore passé.
        #expect(abs(try balance(database, "ac_c") - 3137.60) < 0.001)
        #expect(abs(try balance(database, "ac_l") - 5300) < 0.001)
    }

    @Test func investmentUsesItsValuation() throws {
        let ledger = makeLedger(try makeDatabase())
        let pea = try #require(ledger.account(id: "ac_p"))
        #expect(abs(ledger.worth(of: pea) - 3450.5) < 0.001)
        #expect(abs(ledger.financialWorth - (3137.60 + 5300 + 3450.5)) < 0.001)
    }

    @Test func readsMixedCellsAndKeepsUnknownColumns() throws {
        let database = try makeDatabase()
        let lidl = try #require(database.flow(id: "f2"))
        // Montant écrit « 62,40 » et case cochée écrite « TRUE ».
        #expect(abs(lidl.amount - 62.40) < 0.001)
        #expect(lidl.cleared)
        // Colonnes non exploitées : gardées telles quelles.
        #expect(lidl.extra["tags"] == .string("[\"Courses\"]"))
        #expect(lidl.extra["createdAt"] == .string("2026-11-05T10:00:00Z"))
        #expect(makeLedger(database).flows.first?.id == "f5")
    }

    @Test func categoriesFollowTheDirection() throws {
        let database = try makeDatabase()
        #expect(database.categoryNames(isIncome: false) == ["Alimentation", "Logement"])
        #expect(database.categoryNames(isIncome: true) == ["Revenus"])
        #expect(database.subcategories(of: "Alimentation", isIncome: false) == ["Courses", "Restaurant"])
    }

    // MARK: Saisie

    @Test func addsAnExpense() throws {
        var database = try makeDatabase()
        var draft = OperationDraft(date: "2026-11-20", accountID: "ac_c")
        draft.amount = 42.5
        draft.category = "Alimentation"
        draft.subcategory = "Courses"
        draft.label = "  Marché  "
        try database.save(draft, now: "2026-11-20T09:00:00Z")
        #expect(database.flows.count == 6)
        #expect(abs(try balance(database, "ac_c") - (3137.60 - 42.5)) < 0.001)
        let added = try #require(database.flows.first { $0.label == "Marché" })
        #expect(added.extra["source"] == .string("prism"))
        #expect(added.subcategory == "Courses")
    }

    @Test func editingKeepsIdentityAndUnknownColumns() throws {
        var database = try makeDatabase()
        var draft = OperationDraft(flow: try #require(database.flow(id: "f2")), in: database)
        #expect(draft.kind == .expense)
        draft.amount = 70
        draft.date = "2026-11-06"
        try database.save(draft, now: "2026-11-22T09:00:00Z")
        #expect(database.flows.count == 5)
        let edited = try #require(database.flow(id: "f2"))
        #expect(edited.amount == 70)
        #expect(edited.date == "2026-11-06")
        // La date de création d'origine n'est pas réécrite.
        #expect(edited.extra["createdAt"] == .string("2026-11-05T10:00:00Z"))
        #expect(edited.extra["tags"] == .string("[\"Courses\"]"))
        #expect(abs(try balance(database, "ac_c") - (3137.60 + 62.40 - 70)) < 0.001)
    }

    @Test func transferWritesTwoEntries() throws {
        var database = try makeDatabase()
        var draft = OperationDraft(kind: .transfer, date: "2026-11-15", accountID: "ac_c")
        draft.amount = 200
        draft.destinationID = "ac_l"
        try database.save(draft, now: "2026-11-15T09:00:00Z")
        #expect(database.flows.count == 7)
        #expect(abs(try balance(database, "ac_c") - (3137.60 - 200)) < 0.001)
        #expect(abs(try balance(database, "ac_l") - 5500) < 0.001)
        // Le total des comptes ne bouge pas : un virement est neutre.
        #expect(abs(makeLedger(database).financialWorth - (3137.60 + 5300 + 3450.5)) < 0.001)
    }

    @Test func editingATransferUpdatesBothEntries() throws {
        var database = try makeDatabase()
        // On ouvre la fiche depuis l'écriture d'ARRIVÉE : le départ doit être retrouvé.
        var draft = OperationDraft(flow: try #require(database.flow(id: "f4")), in: database)
        #expect(draft.kind == .transfer)
        #expect(draft.accountID == "ac_c")
        #expect(draft.destinationID == "ac_l")
        draft.amount = 350
        try database.save(draft, now: "2026-11-22T09:00:00Z")
        let pair = database.transferPair("tr1")
        #expect(database.flows.count == 5)
        #expect(pair.out?.amount == 350)
        #expect(pair.into?.amount == 350)
        #expect(pair.out?.accountID == "ac_c")
        #expect(pair.into?.accountID == "ac_l")
    }

    @Test func deletingATransferRemovesBothEntries() throws {
        var database = try makeDatabase()
        database.delete(try #require(database.flow(id: "f3")))
        #expect(database.flows.count == 3)
        #expect(abs(try balance(database, "ac_c") - 3437.60) < 0.001)
        #expect(abs(try balance(database, "ac_l") - 5000) < 0.001)
    }

    @Test func refusesIncompleteEntries() throws {
        var database = try makeDatabase()
        var draft = OperationDraft(date: "2026-11-20", accountID: "ac_c")
        #expect(draft.validationError(in: database) != nil)          // montant nul
        draft.amount = 10
        #expect(draft.validationError(in: database) == nil)
        draft.kind = .transfer
        #expect(draft.validationError(in: database) != nil)          // pas de compte d'arrivée
        draft.destinationID = "ac_c"
        #expect(draft.validationError(in: database) != nil)          // même compte
        draft.accountID = "inconnu"
        #expect(throws: OperationError.self) { try database.save(draft, now: "x") }
        #expect(database.flows.count == 5)
    }

    @Test func survivesASaveAndReload() throws {
        var database = try makeDatabase()
        var draft = OperationDraft(date: "2026-11-20", accountID: "ac_c")
        draft.amount = 12.34
        try database.save(draft, now: "2026-11-20T09:00:00Z")
        let data = try JSONEncoder().encode(database)
        let reloaded = try JSONDecoder().decode(Database.self, from: data)
        #expect(reloaded.flows.count == 6)
        #expect(reloaded.otherSheets["Contracts"]?.rows.count == 1)
        #expect(abs(try balance(reloaded, "ac_c") - (3137.60 - 12.34)) < 0.001)
    }

    @Test func readsTypedAmounts() {
        #expect(Formats.amount(from: "12,50") == 12.5)
        #expect(Formats.amount(from: "1 234.5 €") == 1234.5)
        #expect(Formats.amount(from: "abc") == nil)
        #expect(Formats.editable(12.5) == "12,5")
        #expect(Formats.editable(40) == "40")
        #expect(Formats.iso(from: Formats.date(fromISO: "2026-02-28") ?? Date()) == "2026-02-28")
    }
}
