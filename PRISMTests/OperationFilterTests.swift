//
//  OperationFilterTests.swift
//  PRISMTests
//
//  Filtres et totaux de l'écran Opérations.
//

import Foundation
import Testing
@testable import PRISM

struct OperationFilterTests {

    private func flow(_ id: String, _ date: String, income: Bool = false, _ amount: Double, cat: String? = "Courses",
                      label: String? = nil, account: String = "cc", transfer: String? = nil, cleared: Bool = false,
                      extra: [String: JSONValue] = [:]) -> Flow {
        Flow(id: id, date: date, accountID: account, isIncome: income, amount: amount, category: cat, subcategory: nil,
             label: label, transferID: transfer, cleared: cleared, note: nil, extra: extra)
    }

    private var sample: [Flow] {
        [
            flow("a", "2026-11-20", 42.5, label: "Marché d'été", cleared: true),
            flow("b", "2026-11-18", income: true, 2500, cat: "Salaire", label: "Paie"),
            flow("c", "2026-11-15", 300, cat: nil, label: "Virement livret", transfer: "t1"),
            flow("d", "2026-11-15", income: true, 300, cat: nil, label: "Virement livret", account: "la", transfer: "t1"),
            flow("e", "2026-10-30", 12, cat: nil, label: "Inconnu")
        ]
    }

    private func names(_ id: String) -> String? { id == "la" ? "Livret Bleu" : "Compte courant" }

    @Test func kindSeparatesTransfersFromTheRest() {
        var filter = OperationFilter()
        filter.kind = .expense
        #expect(filter.apply(to: sample, accountName: names).map(\.id) == ["a", "e"])
        filter.kind = .income
        #expect(filter.apply(to: sample, accountName: names).map(\.id) == ["b"])
        filter.kind = .transfer
        #expect(filter.apply(to: sample, accountName: names).map(\.id) == ["c", "d"])
    }

    @Test func datesAccountAndFlagsNarrowTheList() {
        var filter = OperationFilter()
        filter.start = "2026-11-01"
        filter.end = "2026-11-30"
        #expect(filter.apply(to: sample, accountName: names).count == 4)
        #expect(!filter.isNarrowed)
        filter.accountID = "la"
        #expect(filter.apply(to: sample, accountName: names).map(\.id) == ["d"])
        #expect(filter.isNarrowed)

        var pending = OperationFilter()
        pending.onlyUncleared = true
        #expect(pending.apply(to: sample, accountName: names).count == 4)

        var loose = OperationFilter()
        loose.onlyUncategorized = true
        #expect(loose.apply(to: sample, accountName: names).map(\.id) == ["e"])
    }

    @Test func searchIgnoresAccentsAndReadsTheAccountName() {
        var filter = OperationFilter()
        filter.query = "marche ETE"
        #expect(filter.apply(to: sample, accountName: names).map(\.id) == ["a"])
        filter.query = "bleu"
        #expect(filter.apply(to: sample, accountName: names).map(\.id) == ["d"])
        filter.query = "42,5"
        #expect(filter.apply(to: sample, accountName: names).map(\.id) == ["a"])
    }

    @Test func totalsLeaveTransfersOut() {
        let totals = OperationTotals(sample)
        #expect(totals.count == 5)
        #expect(totals.income == 2500)
        #expect(totals.spent == 54.5)
        #expect(totals.net == 2445.5)
        #expect(totals.unclearedCount == 4)
        #expect(totals.unclearedAmount == 2488)
    }

    @Test func focusKeepsOnlyTheRequestedOperations() {
        var filter = OperationFilter()
        #expect(!filter.isNarrowed)
        filter.flowIDs = ["a", "c"]
        #expect(filter.isNarrowed)
        let flows = ["a", "b", "c"].compactMap { id in
            Flow(record: ["id": .string(id), "date": .string("2026-11-0" + (id == "a" ? "1" : "9")), "account": .string("cc"),
                          "type": .string("out"), "amount": .number(10), "label": .string(id)])
        }
        #expect(filter.apply(to: flows) { _ in nil }.map { $0.id } == ["a", "c"])
        // Les autres critères continuent de s'appliquer par-dessus.
        filter.start = "2026-11-05"
        #expect(filter.apply(to: flows) { _ in nil }.map { $0.id } == ["c"])
        filter.flowIDs = []
        #expect(filter.apply(to: flows) { _ in nil }.isEmpty)
        let focus = OperationFocus.envelope(title: "Courses", flows: [flows[0]], fixed: [flows[2], flows[0]])
        #expect(focus.flowIDs == ["a", "c"] && focus.keepsPeriod && focus.title == "Enveloppe : Courses")
    }
}
