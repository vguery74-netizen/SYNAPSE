//
//  InboxTests.swift
//  PRISMTests
//
//  La boîte de dépôt de l'iPhone : lecture des fichiers et préparation des opérations.
//

import Foundation
import Testing
@testable import PRISM

struct InboxTests {

    @Test func readsLinesAndJSON() throws {
        let lines = "Type : Dépense\nMontant : 12,50 €\nLibellé : Boulangerie : pain\nCompte : Compte courant\nNote: midi\nInconnu : x\n"
        let item = try #require(InboxParser.parse(text: lines, fileName: "a.txt", fallbackDate: "2026-11-25"))
        #expect(item == InboxItem(id: "a.txt", kind: .expense, amount: 12.5, date: "2026-11-25", label: "Boulangerie : pain",
                                  account: "Compte courant", destination: "", category: "", note: "midi"))
        let json = "{\"type\":\"virement\",\"montant\":300,\"date\":\"2026-11-20T08:15:00+01:00\",\"compte\":\"Courant\",\"vers\":\"Livret A\",\"libelle\":\"Épargne\"}"
        let transfer = try #require(InboxParser.parse(text: json, fileName: "b.json", fallbackDate: "2026-11-25"))
        #expect(transfer.kind == .transfer && transfer.amount == 300 && transfer.date == "2026-11-20")
        #expect(transfer.account == "Courant" && transfer.destination == "Livret A" && transfer.label == "Épargne")
        // Montant seul : une dépense, à la date de repli. Un montant négatif est pris en valeur absolue.
        let bare = try #require(InboxParser.parse(text: "montant=-7.2", fileName: "c.txt", fallbackDate: "2026-11-25"))
        #expect(bare.kind == .expense && bare.amount == 7.2 && bare.date == "2026-11-25" && bare.label.isEmpty)
        #expect(InboxParser.parse(text: "libellé : sans montant", fileName: "d.txt", fallbackDate: "x") == nil)
        #expect(InboxParser.parse(text: "montant : zéro", fileName: "e.txt", fallbackDate: "x") == nil)
        #expect(InboxParser.parse(text: "montant : 0", fileName: "f.txt", fallbackDate: "x") == nil)
        #expect(InboxParser.parse(text: "", fileName: "g.txt", fallbackDate: "x") == nil)
    }

    @Test func readsKindsAndDates() {
        #expect(InboxParser.kind("Revenu") == .income && InboxParser.kind("REVENUS") == .income && InboxParser.kind("income") == .income)
        #expect(InboxParser.kind("virement") == .transfer && InboxParser.kind("Dépense") == .expense && InboxParser.kind(nil) == .expense)
        #expect(InboxParser.date("2026-11-25") == "2026-11-25")
        #expect(InboxParser.date("25/11/2026") == "2026-11-25")
        #expect(InboxParser.date("5/1/2026") == nil || InboxParser.date("5/1/2026") == "2026-01-05")
        #expect(InboxParser.date("31/02/2026") == nil && InboxParser.date("demain") == nil && InboxParser.date(nil) == nil)
    }

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["la",null,"Livret A","Épargne",null,null,500,null,null],["cc",null,"Compte courant","Courant",null,null,1000,null,null],
            ["cj",null,"Compte joint","Courant",null,null,0,null,null],["pea",null,"PEA","Placement","invest","PEA",0,null,0]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Courses",null],["out","Loisirs",null],["in","Salaire",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-10-10","cc","out",4,"Courses",null,"Boulangerie",null,false,null],
            ["f2","2026-10-17","cc","out",5,"Courses",null,"Boulangerie",null,false,null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func findsAccountsByName() throws {
        let accounts = try database().accounts
        #expect(InboxParser.accountID(named: "compte COURANT", in: accounts) == "cc")
        #expect(InboxParser.accountID(named: " livret a ", in: accounts) == "la")
        #expect(InboxParser.accountID(named: "joint", in: accounts) == "cj")
        // « Compte » désigne deux comptes : on ne devine pas.
        #expect(InboxParser.accountID(named: "Compte", in: accounts) == nil)
        #expect(InboxParser.accountID(named: "", in: accounts) == nil && InboxParser.accountID(named: "Inconnu", in: accounts) == nil)
    }

    @Test func preparesTheOperation() throws {
        var data = try database()
        func item(_ kind: OperationKind, label: String = "", account: String = "", destination: String = "", category: String = "") -> InboxItem {
            InboxItem(id: "x.txt", kind: kind, amount: 6, date: "2026-11-25", label: label, account: account, destination: destination,
                      category: category, note: "n")
        }
        // Compte absent ou inconnu : laissé vide, il sera demandé sur le Mac. Catégorie absente : celle de l'historique.
        var guessed = data.draft(for: item(.expense, label: "Boulangerie"))
        #expect(guessed.accountID.isEmpty && guessed.category == "Courses" && guessed.amount == 6 && guessed.note == "n")
        #expect(data.draft(for: item(.expense, label: "Boulangerie", account: "Inconnu")).accountID.isEmpty)
        // Sans compte, l'enregistrement est refusé.
        #expect(throws: (any Error).self) { try data.save(guessed, now: "n") }
        guessed.accountID = "cc"
        // Catégorie déposée et connue : elle l'emporte, à la casse près.
        #expect(data.draft(for: item(.expense, label: "Boulangerie", account: "joint", category: "loisirs")).category == "Loisirs")
        #expect(data.draft(for: item(.expense, label: "Boulangerie", account: "joint", category: "loisirs")).accountID == "cj")
        // Catégorie inconnue et libellé jamais vu : sans catégorie.
        #expect(data.draft(for: item(.expense, label: "Zzz", category: "Inventée")).category == nil)
        let transfer = data.draft(for: item(.transfer, account: "Compte courant", destination: "Livret A"))
        #expect(transfer.kind == .transfer && transfer.accountID == "cc" && transfer.destinationID == "la" && transfer.category == nil)
        #expect(data.draft(for: item(.transfer, account: "Compte courant", destination: "?")).destinationID == nil)
        // L'opération préparée s'enregistre, et le fichier n'est plus reproposé.
        try data.save(guessed, now: "n")
        data.markInboxSeen("x.txt")
        data.markInboxSeen("x.txt")
        #expect(data.flows.count == 3 && data.inboxSeen == ["x.txt"])
    }

    @Test func referenceListsNamesOnly() throws {
        let text = try database().inboxReference
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: [String]])
        #expect(object["comptes"] == ["Livret A", "Compte courant", "Compte joint"])
        #expect(object["depenses"] == ["Courses", "Loisirs"] && object["revenus"] == ["Salaire"])
        #expect(!text.contains("1000") && !text.contains("500"))
    }
}

struct InboxOwnFilesTests {
    @Test func filesWrittenByPRISMAreNotOperations() {
        #expect(InboxParser.isOwnFile("PRISM-listes.json") && InboxParser.isOwnFile("PRISM-donnees.json"))
        #expect(!InboxParser.isOwnFile("2026-11-29 20.15.json") && !InboxParser.isOwnFile("prism-donnees.json.txt"))
    }
}

struct InboxCancellationTests {
    @Test func aDepositCarriesItsTokenAndCanBeCancelled() {
        let item = InboxParser.parse(text: "{\"type\":\"depense\",\"montant\":45,\"libelle\":\"Essence\",\"id\":\"k7f3\"}", fileName: "a.json", fallbackDate: "2026-11-29")
        #expect(item?.token == "k7f3" && item?.amount == 45)
        #expect(InboxParser.parse(text: "montant : 12", fileName: "b.txt", fallbackDate: "2026-11-29")?.token == "")
        #expect(InboxParser.cancellation("{\"type\":\"annulation\",\"annule\":\"k7f3\"}") == "k7f3")
        #expect(InboxParser.cancellation("{\"type\":\"depense\",\"montant\":45}") == nil)
        // Une annulation n'est pas une opération : elle n'a pas de montant.
        #expect(InboxParser.parse(text: "{\"type\":\"annulation\",\"annule\":\"k7f3\"}", fileName: "c.json", fallbackDate: "2026-11-29") == nil)
    }

    @Test func processedTokensAreRemembered() {
        var data = Database.empty(today: "2026-11-29")
        data.markInboxSeen("a.json", token: "k7f3")
        data.markInboxSeen("a.json", token: "k7f3")
        data.markInboxSeen("b.txt")
        #expect(data.inboxTokens == ["k7f3"] && data.inboxSeen == ["a.json", "b.txt"])
    }
}
