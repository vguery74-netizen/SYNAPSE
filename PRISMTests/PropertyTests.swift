//
//  PropertyTests.swift
//  PRISMTests
//
//  Un bien et ses prêts : la part d'équilibre se calcule sur l'ensemble.
//

import Foundation
import Testing
@testable import PRISM

struct PropertyTests {

    private let today = "2026-11-23"

    private func near(_ value: Double, _ expected: Double, _ tolerance: Double = 0.011) -> Bool {
        abs(value - expected) <= tolerance
    }

    /// 200 000 € à 3,6 % sur 25 ans.
    private func main() -> Loan {
        var details = Loan.Details()
        details.paymentDay = 5
        details.propertyID = "p"
        return Loan(id: "a", name: "Prêt principal", capital: 200_000, rate: 3.6, months: 300, start: "2025-03", details: details)
    }

    /// 40 000 € à 1 % sur 15 ans, avec ou sans clé propre.
    private func side(own: Double? = nil) -> Loan {
        var details = Loan.Details()
        details.paymentDay = 5
        details.propertyID = "p"
        details.shareOverride = own
        return Loan(id: "b", name: "Prêt à taux réduit", capital: 40_000, rate: 1, months: 180, start: "2025-03", details: details)
    }

    /// Bien à 300 000 € détenu à 50/50, 60 000 € d'apport d'un côté, rien de l'autre, 240 000 € empruntés en deux prêts.
    private func home() -> Property {
        var property = Property(id: "p", name: "Maison")
        property.value = 320_000
        property.price = 300_000
        property.isShared = true
        property.ownership = 50
        property.myDown = 60_000
        return property
    }

    @Test func balanceIsComputedOnAllLoans() {
        let report = PropertyReport(property: home(), loans: [main(), side()], today: today)
        #expect(report.balancedShare == 0.375)                       // (150 000 − 60 000) ÷ 240 000, sur les deux prêts
        #expect(report.items.map { $0.share } == [0.375, 0.375])
        #expect(report.capital == 240_000 && report.financingGap == 0)
        #expect(near(report.remaining, 226_719.56) && near(report.payment, 1251.41))
        #expect(report.asset == 160_000)
        #expect(near(report.debt, 85_019.83, 0.02) && near(report.myPayment, 469.28, 0.02))
        #expect(near(report.contributed, 64_980.17, 0.02) && near(report.fairContribution, 36_640.22, 0.02))
        #expect(report.advanceAtEnd == 0)
        #expect(near(report.overallShare, 0.375, 1e-9))
    }

    @Test func aLoanCanKeepItsOwnShare() {
        // Le petit prêt est entièrement à ma charge : l'équilibre se refait sur le prêt principal.
        let report = PropertyReport(property: home(), loans: [main(), side(own: 100)], today: today)
        #expect(report.balancedShare == 0.25)                        // (90 000 − 40 000) ÷ 200 000
        #expect(report.items[0].share == 0.25 && !report.items[0].hasOwnShare)
        #expect(report.items[1].share == 1 && report.items[1].hasOwnShare)
        #expect(near(report.overallShare, 0.375, 1e-9))              // la dette totale reste à l'équilibre
        #expect(near(report.debt, 83_407.15, 0.02) && near(report.myPayment, 492.40, 0.02))
        #expect(near(report.contributed, 66_592.85, 0.02))
        #expect(report.advanceAtEnd == 0)
    }

    @Test func customKeyLeavesAnAdvance() {
        var property = home()
        property.shareMode = .custom
        property.customShare = 50
        let report = PropertyReport(property: property, loans: [main(), side()], today: today)
        #expect(report.items.map { $0.share } == [0.5, 0.5])
        #expect(report.balancedShare == 0.375)
        #expect(report.advanceAtEnd == 30_000)                       // 60 000 + 120 000 − 150 000
        #expect(near(report.advance, 30_000, 0.02))
        let sale = report.sale(price: 320_000, costs: 10_000)
        #expect(near(sale.penalty, 3617.68, 0.02))                   // plafond légal, prêt par prêt
        #expect(near(sale.net, 79_662.76, 0.03))
        #expect(near(sale.byOwnership, sale.net / 2) && near(sale.withAdvance, sale.net / 2 + 30_000, 0.03))
    }

    @Test func aPropertyOfMyOwnCountsInFull() {
        var property = home()
        property.isShared = false
        let report = PropertyReport(property: property, loans: [main(), side(own: 10)], today: today)
        #expect(report.ownership == 1 && report.items.allSatisfy { $0.share == 1 })
        #expect(report.asset == 320_000 && near(report.debt, 226_719.56))
        #expect(report.advance == 0 && report.advanceAtEnd == 0)
    }

    @Test func propertiesAreStoredAndLoansAttached() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{}}
        """
        var data = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        data.saveLoan(main())
        data.saveLoan(side())
        // Sans bien enregistré, chaque prêt forme le sien.
        var ledger = Ledger(database: data, today: today)
        #expect(ledger.propertyReports.count == 2 && ledger.propertyReports.allSatisfy { $0.property.isImplicit })
        data.saveProperty(home())
        ledger = Ledger(database: data, today: today)
        #expect(ledger.propertyReports.count == 1)
        let report = try #require(ledger.propertyReports.first)
        #expect(report.property == home() && report.items.count == 2)
        #expect(ledger.netWorth.assets == 160_000 && near(ledger.netWorth.debts, 85_019.83, 0.02))
        // Supprimer le bien détache ses prêts sans les effacer.
        data.deleteProperty(id: "p")
        #expect(data.properties.isEmpty && data.loans.count == 2)
        #expect(data.loans.allSatisfy { $0.details.propertyID == nil })
    }

    @Test func anIsolatedLoanBecomesARealProperty() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{}}
        """
        var data = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        // Un prêt saisi avant les biens, avec son partage et la valeur du bien sur le prêt.
        var details = Loan.Details()
        details.isShared = true
        details.price = 300_000
        details.myDown = 60_000
        data.saveLoan(Loan(id: "old", name: "Maison", capital: 240_000, rate: 3.6, months: 300, start: "2025-03", assetValue: 320_000, details: details))
        var implicit = try #require(Ledger(database: data, today: today).propertyReports.first).property
        #expect(implicit.isImplicit && implicit.isShared && implicit.value == 320_000 && implicit.myDown == 60_000)
        implicit.name = "Maison de famille"
        let id = data.saveProperty(implicit)
        let stored = try #require(data.properties.first)
        #expect(stored.id == id && stored.name == "Maison de famille" && !stored.isImplicit && stored.isShared)
        let loan = try #require(data.loans.first)
        #expect(loan.details.propertyID == id && !loan.details.isShared && loan.assetValue == nil)
        let report = try #require(Ledger(database: data, today: today).propertyReports.first)
        #expect(Ledger(database: data, today: today).propertyReports.count == 1)
        #expect(report.balancedShare == 0.375 && report.asset == 160_000)
    }

    // MARK: Revente

    /// Clé du prêt à 50/50 malgré l'apport : 30 000 € apportés au-delà de sa part.
    private func evenKey() -> PropertyReport {
        var property = home()
        property.shareMode = .custom
        property.customShare = 50
        return PropertyReport(property: property, loans: [main(), side()], today: today)
    }

    @Test func saleRulesChangeWhatEachReceives() {
        let report = evenKey()
        let deed = report.settlement(price: 320_000, costs: 10_000, rules: .preset(.deed))
        #expect(near(deed.net, 79_662.76, 0.03) && near(deed.mine, 39_831.38, 0.03) && near(deed.other, 39_831.38, 0.03))
        #expect(deed.downBasis == 30_000 && deed.repaymentBasis == 0)
        // Reprise des apports avant partage, ou créance au montant versé : même résultat quand le prix suffit.
        let clause = report.settlement(price: 320_000, costs: 10_000, rules: .preset(.clause))
        #expect(near(clause.mine, 69_831.38, 0.03) && near(clause.other, 9_831.38, 0.03) && !clause.isShort)
        let cohabiting = report.settlement(price: 320_000, costs: 10_000, rules: .preset(.cohabiting))
        #expect(near(cohabiting.mine, 69_831.38, 0.03))
        // En proportion de la valeur du bien : 30 000 × 320 000 ÷ 300 000 = 32 000.
        let pacs = report.settlement(price: 320_000, costs: 10_000, rules: .preset(.pacs))
        #expect(pacs.downMine == 32_000 && near(pacs.mine, 71_831.38, 0.03))
        let separation = report.settlement(price: 320_000, costs: 10_000, rules: .preset(.separation))
        #expect(separation.downMine == 32_000)
        // Bien vendu moins cher qu'il n'a coûté : la plus forte des deux reste le montant versé.
        let lower = report.settlement(price: 270_000, costs: 0, rules: .preset(.separation))
        #expect(lower.downMine == 30_000)
        #expect(report.settlement(price: 270_000, costs: 0, rules: .preset(.pacs)).downMine == 27_000)
        #expect(report.settlement(price: 270_000, costs: 0, rules: SaleRules(context: .custom, down: .lesser, repayment: .none)).downMine == 27_000)
        // Chacun reçoit toujours, à eux deux, le prix net.
        #expect(near(pacs.mine + pacs.other, pacs.net))
    }

    @Test func recoveringDownPaymentsIsLimitedByThePrice() {
        let report = evenKey()
        // Prix qui laisse 40 000 € après la banque, moins que l'apport de 60 000 €.
        let price = 40_000 + report.remaining + report.sale(price: 0, costs: 0).penalty
        let clause = report.settlement(price: price, costs: 0, rules: .preset(.clause))
        #expect(near(clause.net, 40_000) && clause.isShort)
        #expect(near(clause.mine, 40_000) && near(clause.other, 0))
        // Une créance, elle, reste due au-delà du prix : l'autre devrait encore 10 000 €.
        let claim = report.settlement(price: price, costs: 0, rules: SaleRules(context: .custom, down: .nominal, repayment: .none))
        #expect(near(claim.mine, 50_000) && near(claim.other, -10_000))
        // Prix inférieur au capital restant dû : la perte suit la propriété, rien n'est repris.
        let loss = report.settlement(price: 200_000, costs: 0, rules: .preset(.clause))
        #expect(loss.net < 0 && loss.downMine == 0 && near(loss.mine, loss.net / 2))
    }

    @Test func repaymentsBeyondOwnershipAreCounted() {
        // Part d'équilibre : 37,5 % des prêts pour 50 % du bien. L'apport est une avance, le prêt la résorbe.
        let report = PropertyReport(property: home(), loans: [main(), side()], today: today)
        let rules = SaleRules(context: .custom, down: .nominal, repayment: .nominal)
        let now = report.settlement(price: 320_000, costs: 10_000, rules: rules)
        #expect(now.downBasis == 30_000 && near(now.repaymentBasis, -1_660.06, 0.02))
        #expect(near(now.mine, now.deedMine + 30_000 - 1_660.06, 0.03))
        var withInterest = rules
        withInterest.countsInterest = true
        #expect(report.settlement(price: 320_000, costs: 10_000, rules: withInterest).repaymentBasis < now.repaymentBasis)
        // Sans compte sur les remboursements (époux séparés de biens), seul l'apport joue.
        #expect(report.settlement(price: 320_000, costs: 10_000, rules: .preset(.separation)).repaymentMine == 0)
        // Prêts soldés : l'autre a remboursé 30 000 € de plus que sa part, exactement l'apport. Les comptes s'annulent.
        let end = PropertyReport(property: home(), loans: [main(), side()], today: "2051-01-01")
        let final = end.settlement(price: 320_000, costs: 0, rules: rules)
        #expect(end.remaining == 0 && near(final.repaymentBasis, -30_000, 0.02))
        #expect(near(final.mine, 160_000, 0.03) && near(final.other, 160_000, 0.03))
    }

    @Test func saleRulesAreStoredWithTheProperty() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{}}
        """
        var data = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        var property = home()
        property.saleRules = .preset(.pacs)
        property.saleRules.countsInterest = true
        data.saveProperty(property)
        #expect(data.properties.first?.saleRules == property.saleRules)
        #expect(SaleRules.preset(.clause).down == .recoverFirst && SaleRules.preset(.deed).down == .none)
        // Seul propriétaire : tout le prix net lui revient, quelles que soient les règles.
        property.isShared = false
        let alone = PropertyReport(property: property, loans: [main(), side()], today: today)
        let sold = alone.settlement(price: 320_000, costs: 10_000, rules: .preset(.pacs))
        #expect(sold.mine == sold.net && sold.other == 0)
    }
}
