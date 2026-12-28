//
//  ComfortTests.swift
//  PRISMTests
//
//  Notes, pièces jointes, choix des colonnes.
//

import Foundation
import Testing
@testable import PRISM

struct ComfortTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,3000,null,null]]},
          "Contracts":{"columns":["id","data","savedAt"],"rows":[
            ["c1","{\\"name\\":\\"Box\\",\\"end\\":\\"2027-03-31\\",\\"note\\":\\"à renégocier\\",\\"tacit\\":true}",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note","tags"],"rows":[
            ["f1","2026-11-05","cc","out",980,"Logement",null,"Loyer",null,true,null,"maison"]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func notesAreKeptPerObject() throws {
        var data = try database()
        let account = Database.noteKey("account", "cc")
        #expect(data.note(account).isEmpty)
        data.setNote(account, "  Conseillère : Mme Martin\n", now: "n")
        data.setNote(Database.noteKey("property", "p1"), "Taxe foncière en octobre", now: "n")
        #expect(data.note(account) == "Conseillère : Mme Martin" && data.note("property:p1") == "Taxe foncière en octobre")
        // Une note vidée disparaît, sans toucher aux autres.
        data.setNote(account, " ", now: "n")
        #expect(data.note(account).isEmpty && data.note("property:p1") == "Taxe foncière en octobre")
        // Celle d'un contrat est celle que Balance rangeait déjà dans sa fiche ; la modifier garde le reste de la fiche.
        #expect(data.note("contract:c1") == "à renégocier")
        data.setNote("contract:c1", "Renégocié en novembre", now: "n")
        let contract = try #require(data.contracts.first)
        #expect(data.note("contract:c1") == "Renégocié en novembre" && contract.name == "Box" && contract.renews && contract.end == "2027-03-31")
        // Enregistrer le contrat ensuite ne perd pas la note.
        data.saveContract(contract, now: "n")
        #expect(data.note("contract:c1") == "Renégocié en novembre")
        data.setNote("contract:inconnu", "x", now: "n")
        #expect(data.contracts.count == 1)
    }

    @Test func filesAreAttachedToAnOperation() throws {
        var data = try database()
        #expect(data.flows[0].attachments.isEmpty)
        // Une fonction qui modifie les données ne s'appelle pas à l'intérieur d'une vérification : son résultat d'abord.
        let first = data.attach("facture.pdf", to: "f1"), second = data.attach("photo.jpg", to: "f1"), again = data.attach("facture.pdf", to: "f1")
        #expect(first && second && again)
        #expect(data.flows[0].attachments == ["facture.pdf", "photo.jpg"])
        let unknown = data.attach("x.pdf", to: "absent")
        #expect(!unknown)
        // Le reste de l'opération n'a pas bougé.
        #expect(data.flows[0].extra["tags"]?.text == "maison" && data.flows[0].amount == 980)
        // Les pièces jointes survivent à un enregistrement et une relecture.
        let saved = try JSONEncoder().encode(data)
        let reloaded = try JSONDecoder().decode(Database.self, from: saved)
        #expect(reloaded.flows[0].attachments == ["facture.pdf", "photo.jpg"])
        data.detach("facture.pdf", from: "f1")
        #expect(data.flows[0].attachments == ["photo.jpg"])
        data.detach("photo.jpg", from: "f1")
        #expect(data.flows[0].attachments.isEmpty && data.flows[0].extra["files"] == nil)
    }

    @Test func storedNamesAreSafeAndUnique() {
        #expect(Attachments.storedName("facture.pdf", existing: []) == "facture.pdf")
        #expect(Attachments.storedName("facture.pdf", existing: ["facture.pdf"]) == "facture 2.pdf")
        #expect(Attachments.storedName("facture.pdf", existing: ["facture.pdf", "facture 2.pdf"]) == "facture 3.pdf")
        #expect(Attachments.storedName("a/b:c.png", existing: []) == "a-b-c.png")
        #expect(Attachments.storedName("..caché", existing: []) == "caché" && Attachments.storedName("  ", existing: []) == "fichier")
        #expect(Attachments.storedName("reçu", existing: ["reçu"]) == "reçu 2")
    }

    @Test func columnsCanBeHidden() {
        var columns = ColumnSet("")
        #expect(columns.shows("weight") && columns.text.isEmpty)
        columns = columns.toggled("weight").toggled("trend")
        #expect(!columns.shows("weight") && !columns.shows("trend") && columns.shows("gain") && columns.text == "weight,trend")
        #expect(ColumnSet(columns.text) == columns)
        columns = columns.toggled("weight")
        #expect(columns.shows("weight") && columns.text == "trend")
    }
}
