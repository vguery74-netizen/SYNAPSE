//
//  MonthlyTests.swift
//  PRISMTests
//
//  Les gestes du mois : rappel du versement, saisie groupée des charges fixes, contrôle avant clôture.
//

import Foundation
import Testing
@testable import PRISM

struct MonthlyTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,3000,null,null],["la",null,"Livret","Épargne",null,null,0,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Logement",null],["out","Abonnements",null],["in","Salaire",null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],"rows":[
            ["loyer","out",980,"Loyer","Logement",null,"cc",null,"monthly",5,"2026-01",null,true,null],
            ["sport","out",30,"Salle de sport","Abonnements",null,"cc",null,"monthly",12,"2026-01",null,true,null],
            ["epargne","tr",200,"Épargne","",null,"cc","la","monthly",15,"2026-01",null,true,null],
            ["paie","in",2400,"Salaire","Salaire",null,"cc",null,"monthly",28,"2026-01",null,true,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-11-05","cc","out",980,"Logement",null,"Loyer",null,true,null],
            ["f2","2026-11-08","cc","out",12,null,null,"Inconnu",null,false,null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func waitingFixedChargesAreBookedTogether() throws {
        var data = try database()
        var ledger = Ledger(database: data, today: "2026-11-20")
        var schedule = FixedSchedule(month: "2026-11", recurrences: ledger.recurrences, matching: ledger.matching, today: "2026-11-20")
        // Le loyer est payé ; le sport et l'épargne attendent ; le salaire est à venir.
        #expect(schedule.entries(.waiting).map { $0.id } == ["sport", "epargne"] && schedule.entries(.paid).map { $0.id } == ["loyer"])
        #expect(try data.book(schedule.entries(.waiting), today: "2026-11-20", now: "n") == 2)
        let gym = try #require(data.flows.first { $0.label == "Salle de sport" })
        #expect(gym.date == "2026-11-12" && gym.amount == 30 && gym.category == "Abonnements" && gym.extra["rec"]?.text == "sport" && !gym.isIncome)
        #expect(data.flows.filter { $0.isTransfer }.count == 2)
        // Elles sont maintenant reconnues comme payées : plus rien n'attend, et rien n'est doublé si l'on recommence.
        ledger = Ledger(database: data, today: "2026-11-20")
        schedule = FixedSchedule(month: "2026-11", recurrences: ledger.recurrences, matching: ledger.matching, today: "2026-11-20")
        #expect(schedule.entries(.waiting).isEmpty && schedule.entries(.paid).count == 3)
        #expect(try data.book(schedule.entries(.waiting), today: "2026-11-20", now: "n") == 0)
        // Une échéance à venir se saisit au plus tard à la date du jour.
        try data.book(schedule.entries(.upcoming), today: "2026-11-20", now: "n")
        #expect(data.flows.first { $0.label == "Salaire" }?.date == "2026-11-20")
    }

    @Test func bookingIsAllOrNothing() throws {
        var data = try database()
        let ledger = Ledger(database: data, today: "2026-11-20")
        let schedule = FixedSchedule(month: "2026-11", recurrences: ledger.recurrences, matching: ledger.matching, today: "2026-11-20")
        var orphan = schedule.entries(.waiting)
        orphan[1].recurrence.accountID = nil
        let before = data.flows
        // La seconde n'a pas de compte : l'ensemble est refusé (le magasin de données ne garde alors rien).
        #expect(throws: (any Error).self) { try data.book(orphan, today: "2026-11-20", now: "n") }
        data.flows = before
        data.setClosed(Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar), true)
        #expect(throws: (any Error).self) { try data.book(schedule.entries(.waiting), today: "2026-11-20", now: "n") }
    }

    @Test func closingCheckListsWhatIsLeft() throws {
        let data = try database()
        let ledger = Ledger(database: data, today: "2026-12-03")
        let november = Period(start: "2026-11-01", end: "2026-11-30", mode: .calendar)
        let check = ClosingCheck(period: november, flows: ledger.householdFlows, recurrences: ledger.recurrences, matching: ledger.matching,
                                 today: "2026-12-03", inbox: 2)
        func count(_ id: String) -> Int { check.items.first { $0.id == id }?.count ?? -1 }
        // Période finie ; f2 n'est ni pointée ni classée ; sport, épargne et salaire n'ont pas été reconnus.
        #expect(count("end") == 0 && count("cleared") == 1 && count("categorized") == 1 && count("fixed") == 3 && count("inbox") == 2)
        #expect(!check.isReady && check.items.count == 5)
        // La période en cours n'est pas terminée.
        let december = Period(start: "2026-12-01", end: "2026-12-31", mode: .calendar)
        let current = ClosingCheck(period: december, flows: ledger.householdFlows, recurrences: ledger.recurrences, matching: ledger.matching, today: "2026-12-03")
        #expect(current.items.first { $0.id == "end" }?.isDone == false)
        // Une période sans rien en suspens est prête.
        let empty = ClosingCheck(period: Period(start: "2025-01-01", end: "2025-01-31", mode: .calendar), flows: [], recurrences: [],
                                 matching: RecurrenceMatching(), today: "2026-12-03")
        #expect(empty.isReady)
    }

    @Test func jointPaymentIsDueUntilCreated() throws {
        var data = try database()
        var sharing = SharingData()
        sharing.first.income = 2000
        sharing.second.income = 2000
        #expect(data.jointPaymentDue(month: "2026-11", data: sharing) == nil)
        sharing.blocks = [SharingData.Block(id: "b", name: "Charges", mode: "split", usesGrossIncome: false, lines: [
            SharingData.Line(id: "l", label: "Loyer", amount: 900, first: 0, second: 0, account: "joint", category: "Logement")])]
        #expect(data.jointPaymentDue(month: "2026-11", data: sharing) == 450)
        try data.createJointPayment(data.jointPayment(month: "2026-11", data: sharing), accountID: "cc", date: "2026-11-20", now: "n")
        #expect(data.jointPaymentDue(month: "2026-11", data: sharing) == nil)
        #expect(data.jointPaymentDue(month: "2026-12", data: sharing) == 450)
    }
}
