//
//  CoherenceTests.swift
//  PRISMTests
//
//  Clôtures à deux dates, renommage des catégories, objectifs, emploi à domicile prévu et réel.
//

import Foundation
import Testing
@testable import PRISM

struct CoherenceTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,1000,null,null],["la",null,"Livret","Épargne",null,null,500,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[
            ["out","Courses",null],["out","Courses","Marché"],["out","Loisirs",null],["out","Divers",null],["in","Divers",null],["in","Salaire",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-10-10","cc","out",40,"Courses","Marché","Marché",null,false,null],
            ["f2","2026-11-05","cc","out",60,"Courses",null,"Supermarché",null,false,null],
            ["f3","2026-11-06","cc","out",15,"Divers",null,"Clé",null,false,null],
            ["f4","2026-11-07","cc","in",20,"Divers",null,"Vente",null,false,null],
            ["f5","2026-11-08","cc","out",30,"Loisirs",null,"Cinéma",null,false,null]]},
          "Rules":{"columns":["id","match","cat","sub"],"rows":[["r1","marché","Courses","Marché"],["r2","clé","Divers",null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["rc1","expense",200,"Drive","Courses",null,"cc",null,"monthly",5,"2026-01",null,true,null]]},
          "Goals":{"columns":["id","name","target","accountId","saved","color"],"rows":[["g1","Vacances",2000,"la",450,null],["g2","Vélo",600,"la",100,null]]},
          "Budgets":{"columns":["id","data","savedAt"],"rows":[
            ["2026-10-01","{\\"income\\":null,\\"lines\\":[{\\"id\\":\\"l1\\",\\"cat\\":\\"Courses\\",\\"sub\\":\\"\\",\\"cad\\":\\"month\\",\\"amount\\":400},{\\"id\\":\\"l2\\",\\"cat\\":\\"Loisirs\\",\\"sub\\":\\"\\",\\"cad\\":\\"month\\",\\"amount\\":80}]}","x"]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    private func october() -> Period { Period(start: "2026-10-01", end: "2026-10-31", mode: .calendar) }

    @Test func closureKeepsItsTwoDatesWhenTheSplitChanges() throws {
        var data = try database()
        data.setClosed(october(), true)
        #expect(data.closedPeriods == ["2026-10-01"])
        #expect(data.closures.spans == [ClosedSpan(start: "2026-10-01", end: "2026-10-31")])
        #expect(throws: (any Error).self) { try data.requireUnlocked(["2026-10-31"], today: "2026-11-22") }
        try data.requireUnlocked(["2026-11-01"], today: "2026-11-22")
        // On passe à des périodes du 25 au 24 : la clôture ne bouge pas.
        data.setPeriodConfig(PeriodConfig(mode: .fixed, anchorDay: 25))
        #expect(throws: (any Error).self) { try data.requireUnlocked(["2026-10-01"], today: "2026-11-22") }
        #expect(throws: (any Error).self) { try data.requireUnlocked(["2026-10-31"], today: "2026-11-22") }
        try data.requireUnlocked(["2026-09-30"], today: "2026-11-22")
        try data.requireUnlocked(["2026-11-01"], today: "2026-11-22")
        let ledger = Ledger(database: data, today: "2026-11-22")
        #expect(ledger.isLocked("2026-10-15") && !ledger.isLocked("2026-11-01") && !ledger.isLocked("2026-09-30"))
        // Aucune des nouvelles périodes n'est couverte en entier : aucune ne s'affiche « clôturée ».
        #expect(!ledger.isClosed(Period(start: "2026-09-25", end: "2026-10-24", mode: .fixed)))
        #expect(ledger.isClosed(Period(start: "2026-10-05", end: "2026-10-20", mode: .fixed)))
        // Rouvrir une période efface la clôture qui la chevauche.
        data.setClosed(Period(start: "2026-09-25", end: "2026-10-24", mode: .fixed), false)
        #expect(data.closures.isEmpty && data.closedEnds.isEmpty)
    }

    @Test func legacyClosureFollowsTheCurrentSplit() throws {
        var data = try database()
        data.setClosed("2026-10-01", true)
        #expect(data.closures.spans == [ClosedSpan(start: "2026-10-01", end: nil)])
        #expect(throws: (any Error).self) { try data.requireUnlocked(["2026-10-20"], today: "2026-11-22") }
        #expect(Ledger(database: data, today: "2026-11-22").isClosed(october()))
        // Clôturer de nouveau la même période lui donne ses deux dates.
        data.setClosed(october(), true)
        #expect(data.closures.spans == [ClosedSpan(start: "2026-10-01", end: "2026-10-31")])
        data.reopen("2026-10-01")
        #expect(data.closedPeriods.isEmpty)
    }

    @Test func closedPeriodLocksItsBudget() throws {
        var data = try database()
        data.setClosed(october(), true)
        #expect(data.budgetIsLocked("2026-10-01") && !data.budgetIsLocked("2026-11-01"))
        #expect(throws: (any Error).self) { try data.saveBudget(key: "2026-10-01", income: 1, lines: [], now: "n") }
        try data.saveBudget(key: "2026-11-01", income: 1, lines: [], now: "n")
        data.setClosed(october(), false)
        try data.saveBudget(key: "2026-10-01", income: 1, lines: [], now: "n")
    }

    @Test func renamingACategoryReachesEverything() throws {
        var data = try database()
        let touched = try data.renameCategory(isIncome: false, name: "Courses", to: " Alimentation ")
        #expect(touched == 2)
        #expect(data.flow(id: "f1")?.category == "Alimentation" && data.flow(id: "f1")?.subcategory == "Marché")
        #expect(data.flow(id: "f2")?.category == "Alimentation")
        #expect(data.categoryNames(isIncome: false) == ["Alimentation", "Loisirs", "Divers"])
        #expect(data.categories.contains { $0.name == "Alimentation" && $0.sub == "Marché" })
        #expect(data.rules.first { $0.id == "r1" }?.category == "Alimentation")
        #expect(data.recurrences.first?.category == "Alimentation")
        #expect(data.budgetConfig(for: "2026-10-01").lines.map { $0.category } == ["Alimentation", "Loisirs"])
        #expect(data.budgetConfig(for: "2026-10-01").lines.first?.amount == 400)
        // Une sous-catégorie.
        try data.renameCategory(isIncome: false, name: "Alimentation", sub: "Marché", to: "Primeur")
        #expect(data.flow(id: "f1")?.subcategory == "Primeur" && data.flow(id: "f2")?.subcategory == nil)
        #expect(data.rules.first { $0.id == "r1" }?.subcategory == "Primeur")
        // Rien à faire, ou nom vide.
        #expect(try data.renameCategory(isIncome: false, name: "Loisirs", to: "Loisirs") == 0)
        #expect(throws: (any Error).self) { try data.renameCategory(isIncome: false, name: "Loisirs", to: "  ") }
    }

    @Test func renamingASharedNameTouchesOneDirectionOnly() throws {
        var data = try database()
        // « Divers » existe en dépense et en revenu : seule la dépense change, et la règle, ambiguë, reste.
        try data.renameCategory(isIncome: false, name: "Divers", to: "Imprévus")
        #expect(data.flow(id: "f3")?.category == "Imprévus")
        #expect(data.flow(id: "f4")?.category == "Divers")
        #expect(data.categoryNames(isIncome: true).contains("Divers") && !data.categoryNames(isIncome: false).contains("Divers"))
        #expect(data.rules.first { $0.id == "r2" }?.category == "Divers")
        // Renommer vers un nom existant fusionne.
        try data.renameCategory(isIncome: false, name: "Imprévus", to: "Loisirs")
        #expect(data.flow(id: "f3")?.category == "Loisirs")
        #expect(data.categoryNames(isIncome: false) == ["Courses", "Loisirs"])
    }

    @Test func aTransferAdvancesItsGoal() throws {
        var data = try database()
        data.advanceGoal(id: "g1", by: 150.555)
        #expect(data.goals.first { $0.id == "g1" }?.saved == 600.56)
        #expect(data.goals.first { $0.id == "g1" }?.target == 2000 && data.goals.first { $0.id == "g1" }?.accountID == "la")
        data.advanceGoal(id: "inconnu", by: 10)
        #expect(data.goals.count == 2)
        // Le livret contient 500 € : 600,56 + 100 d'objectifs, soit 200,56 de trop.
        let ledger = Ledger(database: data, today: "2026-11-22")
        #expect(ledger.goalExcess == ["la": 200.56])
        #expect(GoalCheck.excess(goals: data.goals) { _ in 5000 }.isEmpty)
        #expect(GoalCheck.excess(goals: data.goals) { _ in nil }.isEmpty)
    }

    @Test func plannedHomeHelpIsComparedWithTaggedOperations() {
        #expect(HomeHelpCheck(planned: 4000, actual: 4150).isAligned)
        #expect(!HomeHelpCheck(planned: 4000, actual: 4300).isAligned)
        #expect(HomeHelpCheck(planned: 4000, actual: 3000).gap == -1000)
        #expect(HomeHelpCheck(planned: 300, actual: 340).isAligned && !HomeHelpCheck(planned: 300, actual: 360).isAligned)
        #expect(!HomeHelpCheck(planned: 4000, actual: 0).hasActual)
    }

    private func goalSaved(_ data: Database, _ id: String = "g1") -> Double? { data.goals.first { $0.id == id }?.saved }

    private func transfer(_ amount: Double, goal: String?, to destination: String = "la") -> OperationDraft {
        var draft = OperationDraft(kind: .transfer, date: "2026-11-20", accountID: "cc")
        draft.destinationID = destination
        draft.amount = amount
        draft.goalID = goal
        return draft
    }

    @Test func editingOrDeletingATransferCorrectsItsGoal() throws {
        var data = try database()
        // Vacances part de 450.
        try data.save(transfer(100, goal: "g1"), now: "n")
        #expect(goalSaved(data) == 550)
        let leaving = try #require(data.flows.first { $0.isTransfer && !$0.isIncome })
        #expect(leaving.extra["goal"]?.text == "g1" && leaving.extra["goalAmount"]?.number == 100)
        // La fiche rouverte retrouve l'objectif.
        var edit = OperationDraft(flow: leaving, in: data)
        #expect(edit.goalID == "g1" && edit.editingTransferID != nil)
        // Montant porté à 160 : l'objectif suit, sans compter deux fois.
        edit.amount = 160
        try data.save(edit, now: "n")
        #expect(goalSaved(data) == 610)
        #expect(data.flows.filter { $0.isTransfer }.count == 2)
        // L'objectif change : l'ancien rend, le nouveau reçoit.
        var moved = OperationDraft(flow: try #require(data.flows.first { $0.isTransfer && !$0.isIncome }), in: data)
        moved.goalID = "g2"
        try data.save(moved, now: "n")
        #expect(goalSaved(data) == 450 && goalSaved(data, "g2") == 260)
        // L'objectif est retiré du virement.
        var freed = OperationDraft(flow: try #require(data.flows.first { $0.isTransfer && !$0.isIncome }), in: data)
        freed.goalID = nil
        try data.save(freed, now: "n")
        #expect(goalSaved(data) == 450 && goalSaved(data, "g2") == 100)
        #expect(data.flows.first { $0.isTransfer && !$0.isIncome }?.extra["goal"] == nil)
        // Suppression : l'objectif rend ce que le virement avait apporté.
        try data.save(transfer(75, goal: "g2"), now: "n")
        #expect(goalSaved(data, "g2") == 175)
        let last = try #require(data.flows.last { $0.isTransfer && $0.extra["goal"] != nil })
        data.delete(last)
        #expect(goalSaved(data, "g2") == 100)
        // Supprimer par l'écriture d'arrivée corrige de même.
        try data.save(transfer(40, goal: "g2"), now: "n")
        let arriving = try #require(data.flows.last { $0.isTransfer && $0.isIncome })
        data.delete(arriving)
        #expect(goalSaved(data, "g2") == 100)
    }

    @Test func aTransferOnlyAdvancesAGoalOfItsDestination() throws {
        var data = try database()
        // Le virement arrive sur le compte courant, pas sur le livret de l'objectif : il ne le fait pas avancer.
        var away = OperationDraft(kind: .transfer, date: "2026-11-20", accountID: "la")
        away.destinationID = "cc"
        away.amount = 50
        away.goalID = "g1"
        try data.save(away, now: "n")
        #expect(goalSaved(data) == 450)
        #expect(data.flows.first { $0.isTransfer && !$0.isIncome }?.extra["goal"] == nil)
        // Un virement sans objectif, modifié puis supprimé, ne touche à rien.
        try data.save(transfer(30, goal: nil), now: "n")
        let plain = try #require(data.flows.last { $0.isTransfer && !$0.isIncome })
        var edit = OperationDraft(flow: plain, in: data)
        edit.amount = 35
        try data.save(edit, now: "n")
        data.delete(try #require(data.flows.last { $0.isTransfer }))
        #expect(goalSaved(data) == 450 && goalSaved(data, "g2") == 100)
        // Un objectif ne descend pas sous zéro.
        data.advanceGoal(id: "g2", by: -500)
        #expect(goalSaved(data, "g2") == 0)
    }
}
