//
//  ProfileTests.swift
//  PRISMTests
//
//  Les profils : code à douze chiffres, rôles, et ce que chacun voit.
//

import Foundation
import Testing
@testable import PRISM

struct ProfileTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["commun",null,"Compte commun","Courant",null,null,1000,null,null],
            ["moi",null,"Mon compte","Courant",null,null,500,null,null],
            ["autre",null,"Compte de Camille","Courant",null,null,700,null,null],
            ["livret",null,"Livret de Léa","Épargne",null,null,150,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["in","Revenus",null],["out","Courses",null],["out","Logement",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-12-01","commun","out",90,"Courses",null,"Marché",null,false,null],
            ["f2","2026-12-02","moi","out",20,"Courses",null,"Boulangerie",null,false,null],
            ["f3","2026-12-02","autre","out",45,"Courses",null,"Librairie",null,false,null],
            ["f4","2026-12-03","livret","in",10,"Revenus",null,"Argent de poche",null,false,null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["loyer","out",900,"Loyer","Logement",null,"commun",null,"monthly",5,"2026-01",null,true,null],
            ["salle","out",30,"Salle de sport","Logement",null,"autre",null,"monthly",10,"2026-01",null,true,null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    private func household() throws -> Database {
        var data = try database()
        try data.saveProfile(Profile(id: "p1", name: "Marie", role: .admin, accountIDs: ["moi"]), code: "111111111111")
        try data.saveProfile(Profile(id: "p2", name: "Camille", role: .adult, accountIDs: ["autre"]), code: "222222222222")
        try data.saveProfile(Profile(id: "p3", name: "Léa", role: .child, accountIDs: ["livret"]), code: "333333333333")
        return data
    }

    // MARK: Empreinte du code

    @Test func sha256MatchesTheReferenceValues() {
        #expect(CodeHash.hex(CodeHash.sha256([])) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(CodeHash.hex(CodeHash.sha256(Array("abc".utf8))) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let long = Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)
        #expect(CodeHash.hex(CodeHash.sha256(long)) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    @Test func aCodeIsTwelveDigitsAndNeverStored() throws {
        #expect(CodeHash.isValid("123456789012"))
        #expect(!CodeHash.isValid("12345678901"))
        #expect(!CodeHash.isValid("12345678901a"))
        let data = try household()
        let text = String(data: try JSONEncoder().encode(data), encoding: .utf8) ?? ""
        #expect(!text.contains("111111111111"))
        #expect(!text.contains("333333333333"))
        // Deux profils au même code auraient des empreintes différentes : le sel est propre à chacun.
        #expect(data.profiles[0].salt != data.profiles[1].salt)
        #expect(data.profiles[0].hash.count == 64)
    }

    @Test func aCodeDesignatesItsProfile() throws {
        let data = try household()
        #expect(data.profile(forCode: "111111111111")?.name == "Marie")
        #expect(data.profile(forCode: "333333333333")?.role == .child)
        #expect(data.profile(forCode: "444444444444") == nil)
        #expect(data.profile(forCode: "1111") == nil)
    }

    // MARK: Règles

    @Test func theFirstProfileIsAnAdministratorAndOneAlwaysRemains() throws {
        var data = try database()
        #expect(data.profiles.isEmpty)
        #expect(throws: (any Error).self) { try data.saveProfile(Profile(id: "p", name: "Léa", role: .child), code: "333333333333") }
        data = try household()
        // Le seul administrateur ne peut ni changer de rôle, ni partir avant les autres.
        var admin = data.profiles[0]
        admin.role = .adult
        #expect(throws: (any Error).self) { try data.saveProfile(admin, code: nil) }
        #expect(throws: (any Error).self) { try data.deleteProfile(id: "p1") }
        try data.deleteProfile(id: "p2")
        try data.deleteProfile(id: "p3")
        try data.deleteProfile(id: "p1")
        #expect(data.profiles.isEmpty)
    }

    @Test func codesAndNamesAreUniqueAndACodeIsRequired() throws {
        var data = try household()
        #expect(throws: (any Error).self) { try data.saveProfile(Profile(id: "p4", name: "Tom", role: .child), code: "111111111111") }
        #expect(throws: (any Error).self) { try data.saveProfile(Profile(id: "p4", name: "camille", role: .child), code: "444444444444") }
        #expect(throws: (any Error).self) { try data.saveProfile(Profile(id: "p4", name: "Tom", role: .child), code: nil) }
        #expect(throws: (any Error).self) { try data.saveProfile(Profile(id: "p4", name: "Tom", role: .child), code: "12ab") }
        // Modifier un profil sans toucher à son code le garde.
        var lea = data.profiles[2]
        lea.color = "pink"
        try data.saveProfile(lea, code: nil)
        #expect(data.profile(forCode: "333333333333")?.color == "pink")
        // Changer le code : l'ancien ne vaut plus.
        try data.saveProfile(lea, code: "555555555555")
        #expect(data.profile(forCode: "333333333333") == nil)
        #expect(data.profile(forCode: "555555555555")?.name == "Léa")
    }

    @Test func anAccountHasOneOwner() throws {
        var data = try household()
        var lea = data.profiles[2]
        lea.accountIDs = ["livret", "autre", "inconnu"]
        try data.saveProfile(lea, code: nil)
        #expect(data.profiles[2].accountIDs == ["livret", "autre"])
        #expect(data.profiles[1].accountIDs.isEmpty)
        #expect(data.accountOwners["autre"]?.name == "Léa")
        #expect(data.accountOwners["commun"] == nil)
    }

    // MARK: Ce que chacun voit

    @Test func anAdministratorSeesEverything() throws {
        let data = try household()
        let view = data.scoped(to: data.profiles[0])
        #expect(view.accounts.count == 4)
        #expect(view.flows.count == 4)
        #expect(view.recurrences.count == 2)
    }

    @Test func anAdultSeesTheirAccountsAndTheCommonOnes() throws {
        let data = try household()
        let view = data.scoped(to: data.profiles[1])
        #expect(view.accounts.map { $0.id } == ["commun", "autre"])
        #expect(view.flows.map { $0.id }.sorted() == ["f1", "f3"])
        #expect(view.recurrences.map { $0.id } == ["loyer", "salle"])
        // Les profils et les réglages ne sont pas touchés ; les données complètes non plus.
        #expect(view.profiles.count == 3)
        #expect(data.flows.count == 4)
        let ledger = Ledger(database: view, today: "2026-12-07")
        #expect(ledger.accounts.count == 2)
    }

    @Test func aChildSeesOnlyTheirOwnAccounts() throws {
        let data = try household()
        let view = data.scoped(to: data.profiles[2])
        #expect(view.accounts.map { $0.id } == ["livret"])
        #expect(view.flows.map { $0.id } == ["f4"])
        #expect(view.recurrences.isEmpty)
        let ledger = Ledger(database: view, today: "2026-12-07")
        #expect(ledger.flows.map { $0.label } == ["Argent de poche"])
    }
}
