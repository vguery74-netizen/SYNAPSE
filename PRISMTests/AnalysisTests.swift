//
//  AnalysisTests.swift
//  PRISMTests
//

import Foundation
import Testing
@testable import PRISM

struct AnalysisTests {

    private func flow(_ id: String, _ date: String, income: Bool = false, _ amount: Double, cat: String?, transfer: String? = nil) -> Flow {
        Flow(id: id, date: date, accountID: "cc", isIncome: income, amount: amount, category: cat, subcategory: nil,
             label: nil, transferID: transfer, cleared: false, note: nil, extra: [:])
    }

    @Test func monthlyTotalsAndCategoryTrends() {
        let flows = [
            flow("a", "2026-05-10", 100, cat: "Loisirs"),
            flow("b", "2026-07-05", income: true, 2000, cat: "Revenus"),
            flow("c", "2026-07-10", 400, cat: "Alimentation"),
            flow("d", "2026-08-05", income: true, 2000, cat: "Revenus"),
            flow("e", "2026-08-10", 300, cat: "Alimentation"),
            flow("f", "2026-09-05", income: true, 2200, cat: "Revenus"),
            flow("g", "2026-09-10", 500, cat: "Alimentation"),
            flow("h", "2026-09-12", 250, cat: "Loisirs"),
            flow("i", "2026-10-05", income: true, 2000, cat: "Revenus"),
            flow("j", "2026-10-10", 700, cat: "Alimentation"),
            flow("k", "2026-10-15", 900, cat: "Virement", transfer: "t"),
            flow("l", "2026-11-03", 999, cat: "Alimentation")                    // mois en cours : exclu
        ]
        let analysis = Analysis(flows: flows, today: "2026-11-22", count: 2)
        #expect(analysis.months.map { $0.month } == ["2026-09", "2026-10"])
        #expect(abs(analysis.income - 4200) < 1e-9)
        #expect(abs(analysis.expenses - 1450) < 1e-9)
        #expect(abs(analysis.averageExpenses - 725) < 1e-9)
        #expect(abs((analysis.savingsRate ?? 0) - 2750.0 / 4200) < 1e-9)
        #expect(analysis.best?.month == "2026-09")                               // +1 450 contre +1 300
        #expect(analysis.worst?.month == "2026-10")
        #expect(analysis.categories.map { $0.name } == ["Alimentation", "Loisirs"])
        // Alimentation : 1 200 € contre 700 € sur juillet-août.
        #expect(abs((analysis.categories[0].change ?? 0) - (1200.0 / 700 - 1)) < 1e-9)
        #expect(abs(analysis.categories[0].monthly - 600) < 1e-9)
        #expect(analysis.categories[1].change == nil)                            // rien à comparer
        // Historique trop court pour comparer : pas de variation affichée.
        let long = Analysis(flows: flows, today: "2026-11-22", count: 6)
        #expect(long.months.map { $0.month } == ["2026-05", "2026-06", "2026-07", "2026-08", "2026-09", "2026-10"])
        #expect(long.categories.allSatisfy { $0.change == nil })
        #expect(Analysis(flows: [], today: "2026-11-22", count: 6).months.isEmpty)
    }

    @Test func calendarShowsFlowsAndWhatIsExpected() throws {
        let flows = [
            flow("a", "2026-11-02", 780, cat: "Logement"),
            flow("b", "2026-11-02", income: true, 50, cat: "Revenus"),
            flow("c", "2026-11-10", 300, cat: "Virement", transfer: "t")
        ]
        let rent = Recurrence(id: "r1", kind: .expense, amount: 780, label: "Loyer", category: "Logement", subcategory: nil,
                              accountID: "cc", destinationID: nil, frequency: "monthly", day: 2, start: "2026-01", end: nil, isActive: true)
        let power = Recurrence(id: "r2", kind: .expense, amount: 60, label: "Électricité", category: nil, subcategory: nil,
                               accountID: "cc", destinationID: nil, frequency: "monthly", day: 26, start: "2026-01", end: nil, isActive: true)
        let contract = Contract(id: "c1", name: "Box", provider: nil, kind: "Abonnement", end: "2026-12-28", notice: 1, period: 12,
                                renews: true, amount: 0, recurrenceID: nil, doneFor: nil)
        let november = CalendarMonth(month: "2026-11", flows: flows, recurrences: [rent, power], contracts: [contract], today: "2026-11-22")
        #expect(november.days.count == 30)
        #expect(november.leadingBlanks == 6)                                     // le 1er novembre 2026 est un dimanche
        #expect(abs(november.days[1].net - (-730)) < 1e-9)
        #expect(november.days[9].net == 0)                                       // un virement est neutre
        #expect(november.days[1].events.isEmpty)                                 // loyer passé
        #expect(november.days[25].events.map { $0.label } == ["Électricité"])
        #expect(november.days[25].events.first?.amount == -60)
        #expect(november.days[27].events.map { $0.id } == ["c|c1"])              // dernier jour pour résilier : 28 novembre
        let december = CalendarMonth(month: "2026-12", flows: flows, recurrences: [rent, power], contracts: [contract], today: "2026-11-22")
        #expect(december.leadingBlanks == 1)
        #expect(december.days[1].events.map { $0.label } == ["Loyer"])
        #expect(december.days[27].events.map { $0.id } == ["e|c1"])
    }
}
