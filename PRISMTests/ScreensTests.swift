//
//  ScreensTests.swift
//  PRISMTests
//
//  L'activité d'un compte et les échéances du mois, telles que les écrans les montrent.
//

import Foundation
import Testing
@testable import PRISM

struct ScreensTests {

    private func flow(_ id: String, _ date: String, _ amount: Double, isIncome: Bool = false, cleared: Bool = false) throws -> Flow {
        try #require(Flow(record: ["id": .string(id), "date": .string(date), "account": .string("cc"), "type": .string(isIncome ? "in" : "out"),
                                   "amount": .number(amount), "label": .string(id), "cleared": .bool(cleared)]))
    }

    @Test func accountSeriesWalksBackFromTodaysBalance() throws {
        let flows = [try flow("a", "2026-11-23", 10), try flow("b", "2026-11-21", 100, isIncome: true, cleared: true),
                     try flow("c", "2026-11-20", 40, cleared: true), try flow("d", "2026-10-30", 5),
                     try flow("futur", "2026-11-28", 999)]
        let activity = AccountActivity(balance: 500, flows: flows, today: "2026-11-23", days: 5)
        // 19, 20, 21, 22, 23 novembre.
        #expect(activity.series == [450, 410, 510, 510, 500])
        #expect(activity.uncleared == 2)
        #expect(activity.lastCleared == "2026-11-21")
        #expect(activity.recent.map { $0.id } == ["a", "b", "c", "d"])
        #expect(activity.monthNet == 50)
        let empty = AccountActivity(balance: 12.5, flows: [], today: "2026-11-23")
        #expect(empty.series.count == 30 && empty.series.allSatisfy { $0 == 12.5 })
        #expect(empty.uncleared == 0 && empty.lastCleared == nil && empty.recent.isEmpty)
    }

    private func charge(_ id: String, day: Int, _ amount: Double, kind: Recurrence.Kind = .expense, frequency: String = "monthly",
                        start: String = "2026-01") -> Recurrence {
        Recurrence(id: id, kind: kind, amount: amount, label: id, category: nil, subcategory: nil, accountID: "cc", destinationID: nil,
                   frequency: frequency, day: day, start: start, end: nil, isActive: true)
    }

    @Test func scheduleSortsEachDueDateIntoItsState() {
        let list = [charge("loyer", day: 2, 980), charge("sport", day: 15, 30), charge("mobile", day: 31, 20),
                    charge("salaire", day: 28, 2400, kind: .income), charge("epargne", day: 27, 300, kind: .transfer),
                    charge("plus tard", day: 5, 50, start: "2026-12")]
        let none = FixedSchedule(month: "2026-11", recurrences: list, matching: RecurrenceMatching(), today: "2026-11-23")
        #expect(none.entries.map { $0.id } == ["loyer", "sport", "epargne", "salaire", "mobile"])
        // Le 31 est ramené au dernier jour de novembre.
        #expect(none.entries.last?.date == "2026-11-30" && none.entries.last?.day == 30)
        #expect(none.entries(.waiting).map { $0.id } == ["loyer", "sport"])
        #expect(none.entries(.upcoming).map { $0.id } == ["epargne", "salaire", "mobile"])
        #expect(none.entries(.paid).isEmpty)
        #expect(none.outflow(.waiting) == 1010)
        // Le revenu ne compte pas dans les sorties à venir ; le virement, si.
        #expect(none.outflow(.upcoming) == 320)
        #expect(none.pending.count == 5)
        #expect(none.statuses(on: 15) == [.waiting] && none.statuses(on: 16).isEmpty)
        #expect(none.entries.first { $0.id == "salaire" }?.signed == 2400)
        #expect(none.entries.first { $0.id == "loyer" }?.signed == -980)
        // Une échéance du jour est encore « à venir ».
        let sameDay = FixedSchedule(month: "2026-11", recurrences: list, matching: RecurrenceMatching(), today: "2026-11-15")
        #expect(sameDay.entries.first { $0.id == "sport" }?.status == .upcoming)
    }
}
