//
//  JointPaymentTests.swift
//  PRISMTests
//
//  Le versement au compte commun, créé depuis la répartition du couple.
//

import Foundation
import Testing
@testable import PRISM

struct JointPaymentTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Compte courant","Courant",null,null,3000,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[
            ["out","Logement",null],["out","Logement","Loyer"],["out","Courses",null],["out","Énergie",null],["out","Loisirs",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-10-10","cc","out",60,"Énergie",null,"Électricité EDF",null,false,null],
            ["f2","2026-10-12","cc","out",61,"Énergie",null,"Électricité EDF",null,false,null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    /// Deux revenus égaux : chacun porte la moitié des charges au prorata.
    private func sharing() -> SharingData {
        var data = SharingData()
        data.first.income = 2000
        data.second.income = 2000
        data.blocks = [
            SharingData.Block(id: "b1", name: "Charges", mode: "prorata", usesGrossIncome: false, lines: [
                SharingData.Line(id: "l1", label: "Loyer", amount: 1000.01, first: 0, second: 0, account: "joint", category: "Logement", subcategory: "Loyer"),
                SharingData.Line(id: "l2", label: "Charges de copropriété", amount: 200, first: 0, second: 0, account: "joint", category: "logement"),
                SharingData.Line(id: "l3", label: "courses", amount: 600.01, first: 0, second: 0, account: "joint"),
                SharingData.Line(id: "l4", label: "Électricité EDF", amount: 80.01, first: 0, second: 0, account: "joint"),
                SharingData.Line(id: "l5", label: "Divers inconnus", amount: 40, first: 0, second: 0, account: "joint"),
                SharingData.Line(id: "l6", label: "Assurance auto", amount: 90, first: 0, second: 0, account: "p1", category: "Loisirs")
            ])
        ]
        return data
    }

    @Test func lineCategoryIsChosenThenGuessed() throws {
        let data = try database()
        let lines = sharing().blocks[0].lines
        #expect(data.jointCategory(for: lines[0]).0 == "Logement" && data.jointCategory(for: lines[0]).1 == "Loyer")
        // Catégorie donnée à la casse près, sous-catégorie absente.
        #expect(data.jointCategory(for: lines[1]).0 == "Logement" && data.jointCategory(for: lines[1]).1 == nil)
        // Aucune catégorie donnée : celle qui porte le nom du libellé, puis celle de l'historique.
        #expect(data.jointCategory(for: lines[2]).0 == "Courses")
        #expect(data.jointCategory(for: lines[3]).0 == "Énergie")
        #expect(data.jointCategory(for: lines[4]).0 == nil)
        // Une catégorie donnée qui n'existe plus retombe sur le libellé.
        var gone = lines[2]
        gone.category = "Supprimée"
        #expect(data.jointCategory(for: gone).0 == "Courses")
    }

    @Test func paymentGroupsJointLinesByCategory() throws {
        let data = try database()
        let payment = data.jointPayment(month: "2026-11", data: sharing())
        // Seules les lignes payées par le compte commun comptent : (1000,01 + 200 + 600,01 + 80,01 + 40) / 2.
        #expect(payment.total == 960.02 && payment.month == "2026-11")
        #expect(payment.parts.map { $0.category } == ["Logement", "Courses", "Logement", "Énergie", nil])
        #expect(payment.parts.map { $0.subcategory } == ["Loyer", nil, nil, nil, nil])
        // 500,005 s'arrondit à 500,01 ou 500,00 selon la machine ; la somme, elle, tombe toujours juste.
        let sum = (payment.parts.reduce(0) { $0 + $1.amount } * 100).rounded() / 100
        #expect(sum == payment.total)
        #expect(payment.parts.allSatisfy { ($0.amount * 100).rounded() / 100 == $0.amount })
        // Une part par charge, à son libellé.
        #expect(payment.parts.map { $0.label } == ["Loyer", "courses", "Charges de copropriété", "Électricité EDF", "Divers inconnus"])
        #expect(payment.parts[0].flowLabel == "Loyer · compte commun")
        #expect(Set(payment.parts.map { $0.id }).count == 5)
        #expect(payment.hasUncategorized)
        // Deux charges de même catégorie restent deux sous-lignes : chacune garde son libellé.
        var same = sharing()
        same.blocks[0].lines[1].category = "Logement"
        same.blocks[0].lines[1].subcategory = "Loyer"
        let kept = data.jointPayment(month: "2026-11", data: same)
        #expect(kept.parts.count == 5 && kept.parts.filter { $0.category == "Logement" && $0.subcategory == "Loyer" }.count == 2)
        #expect(kept.total == 960.02)
        // Une charge sans libellé prend le libellé général du versement.
        #expect(JointPayment.flowLabel("  ") == "Versement au compte commun" && JointPayment.flowLabel(" Eau ") == "Eau · compte commun")
        // Rien à verser sans ligne payée par le compte commun.
        #expect(data.jointPayment(month: "2026-11", data: SharingData()).total == 0)
    }

    @Test func createsOneSplitOperation() throws {
        var data = try database()
        let payment = data.jointPayment(month: "2026-11", data: sharing())
        let before = data.flows.count
        #expect(try data.createJointPayment(payment, accountID: "cc", date: "2026-11-28", now: "n") == 5)
        let created = data.jointPaymentFlows(month: "2026-11")
        #expect(created.count == 5 && data.flows.count == before + 5)
        #expect(Set(created.compactMap { $0.extra["split"]?.text }).count == 1)
        #expect(created.allSatisfy { $0.date == "2026-11-28" && $0.accountID == "cc" && !$0.isIncome && !$0.isTransfer })
        // Chaque sous-ligne porte le libellé de sa charge dans la répartition.
        #expect(Set(created.compactMap { $0.label }) == ["Loyer · compte commun", "courses · compte commun", "Charges de copropriété · compte commun",
                                                         "Électricité EDF · compte commun", "Divers inconnus · compte commun"])
        #expect(created.first { $0.label == "Loyer · compte commun" }?.category == "Logement")
        #expect(created.first { $0.label == "Électricité EDF · compte commun" }?.category == "Énergie")
        #expect(((created.reduce(0) { $0 + $1.amount }) * 100).rounded() / 100 == 960.02)
        #expect(Set(created.compactMap { $0.category }) == ["Logement", "Courses", "Énergie"])
        #expect(created.filter { $0.category == nil }.count == 1)
        // Le solde du compte baisse du montant versé.
        let ledger = Ledger(database: data, today: "2026-11-28")
        let balance: Double = ledger.account(id: "cc").map { ledger.balance(of: $0) } ?? 0
        #expect(abs(balance - (3000 - 121 - 960.02)) < 0.001)
        // Relancer remplace l'opération du mois au lieu d'en ajouter une.
        var changed = sharing()
        changed.blocks[0].lines[0].amount = 1200.01
        let second = data.jointPayment(month: "2026-11", data: changed)
        try data.createJointPayment(second, accountID: "cc", date: "2026-11-29", now: "n")
        let replaced = data.jointPaymentFlows(month: "2026-11")
        #expect(replaced.count == 5 && data.flows.count == before + 5)
        #expect(((replaced.reduce(0) { $0 + $1.amount }) * 100).rounded() / 100 == 1060.02)
        #expect(replaced.allSatisfy { $0.date == "2026-11-29" })
        // Un autre mois a sa propre opération.
        try data.createJointPayment(data.jointPayment(month: "2026-12", data: sharing()), accountID: "cc", date: "2026-12-01", now: "n")
        #expect(data.jointPaymentFlows(month: "2026-12").count == 5 && data.jointPaymentFlows(month: "2026-11").count == 5)
    }

    @Test func singleCategoryGivesAPlainOperation() throws {
        var data = try database()
        var one = SharingData()
        one.first.income = 1000
        one.second.income = 1000
        one.blocks = [SharingData.Block(id: "b", name: "Loyer", mode: "split", usesGrossIncome: false, lines: [
            SharingData.Line(id: "l", label: "Loyer", amount: 900, first: 0, second: 0, account: "joint", category: "Logement")])]
        let payment = data.jointPayment(month: "2026-11", data: one)
        #expect(payment.parts.count == 1 && !payment.hasUncategorized)
        #expect(try data.createJointPayment(payment, accountID: "cc", date: "2026-11-28", now: "n") == 1)
        let created = data.jointPaymentFlows(month: "2026-11")
        #expect(created.count == 1 && created[0].extra["split"] == nil && created[0].category == "Logement")
        #expect(created[0].label == "Loyer · compte commun")
        #expect(created[0].amount == payment.total)
    }

    @Test func refusesWhatCannotBeCreated() throws {
        var data = try database()
        let payment = data.jointPayment(month: "2026-11", data: sharing())
        let before = data.flows
        #expect(throws: (any Error).self) { try data.createJointPayment(payment, accountID: "inconnu", date: "2026-11-28", now: "n") }
        #expect(throws: (any Error).self) { try data.createJointPayment(data.jointPayment(month: "2026-11", data: SharingData()), accountID: "cc", date: "2026-11-28", now: "n") }
        // Période clôturée : ni création, ni remplacement.
        data.setClosed(Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar), true)
        #expect(throws: (any Error).self) { try data.createJointPayment(payment, accountID: "cc", date: "2026-11-28", now: "n") }
        #expect(data.flows == before)
    }

    @Test func lineCategorySurvivesSaving() {
        let data = sharing()
        let restored = SharingData(json: data.json)
        #expect(restored.blocks[0].lines[0].category == "Logement" && restored.blocks[0].lines[0].subcategory == "Loyer")
        #expect(restored.blocks[0].lines[2].category == nil && restored.blocks[0].lines[2].subcategory == nil)
        #expect(restored == data)
    }

    @Test func splitPartsKeepTheirOwnLabelOnlyWhenGiven() throws {
        var data = try database()
        // Une ventilation ordinaire, sans libellé par part : toutes gardent celui de l'opération, comme avant.
        try data.split(flowID: "f1", parts: [SplitPart(id: 0, category: "Énergie", subcategory: nil, amount: 40),
                                             SplitPart(id: 1, category: "Loisirs", subcategory: nil, amount: 20)], now: "n")
        let plain = data.flows.filter { $0.extra["split"] != nil }
        #expect(plain.count == 2 && plain.allSatisfy { $0.label == "Électricité EDF" })
        try data.split(flowID: "f2", parts: [SplitPart(id: 0, category: "Énergie", subcategory: nil, amount: 41, label: "Gaz"),
                                             SplitPart(id: 1, category: "Loisirs", subcategory: nil, amount: 20)], now: "n")
        #expect(Set(data.flows.filter { $0.date == "2026-10-12" }.compactMap { $0.label }) == ["Gaz", "Électricité EDF"])
    }
}
