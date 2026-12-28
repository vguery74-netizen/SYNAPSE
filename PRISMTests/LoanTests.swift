//
//  LoanTests.swift
//  PRISMTests
//
//  Module de prêt : tableau au centime, différé, assurance, taux, remboursement
//  anticipé, coût, et répartition d'un prêt porté à deux.
//

import Foundation
import Testing
@testable import PRISM

struct LoanTests {

    private func near(_ value: Double, _ expected: Double, _ tolerance: Double = 0.011) -> Bool {
        abs(value - expected) <= tolerance
    }

    /// 240 000 € à 3,6 % sur 25 ans, première échéance en mars 2025.
    private func base(_ details: Loan.Details = Loan.Details()) -> Loan {
        Loan(id: "l", name: "Maison", capital: 240_000, rate: 3.6, months: 300, start: "2025-03", assetValue: 320_000, details: details)
    }

    @Test func scheduleIsRoundedToTheCent() {
        let rows = base().schedule
        #expect(rows.count == 300)
        #expect(near(rows[0].payment, 1214.41) && near(rows[0].interest, 720) && near(rows[0].principal, 494.41))
        #expect(near(rows[20].balance, 229_299.91))
        #expect(rows[299].balance == 0)
        #expect(near(rows[299].payment, 1212.63, 0.2))               // la dernière échéance solde le capital
        #expect(rows.last?.month == "2050-02")
        #expect(near(base().cost().interest, 124_321.22, 0.5))
        // Chaque ligne tient au centime : échéance = intérêts + capital.
        #expect(rows.allSatisfy { abs($0.payment - $0.interest - $0.principal) < 0.005 })
        #expect(near(rows.reduce(0) { $0 + $1.principal }, 240_000, 0.005))
    }

    @Test func paymentDayDecidesWhatIsPaid() {
        var details = Loan.Details()
        details.paymentDay = 5
        let early = base(details).state(today: "2026-11-23")
        #expect(early.paidCount == 21)
        #expect(near(early.remaining, 229_299.91))
        #expect(near(early.principalPaid, 10_700.09))
        #expect(near(early.interestPaid, 14_802.52, 0.05))
        #expect(early.nextMonth == "2026-12")
        details.paymentDay = 28
        let late = base(details).state(today: "2026-11-23")
        #expect(late.paidCount == 20)                                // l'échéance du 28 n'est pas encore passée
        #expect(near(late.remaining, 229_824.85))
        #expect(late.nextMonth == "2026-11")
        #expect(base(details).dueDate(month: "2026-02") == "2026-02-28")
        details.paymentDay = 31
        #expect(base(details).dueDate(month: "2026-02") == "2026-02-28")
    }

    @Test func partialDeferralPaysInterestOnly() {
        var details = Loan.Details()
        details.deferKind = .partial
        details.deferMonths = 12
        details.insuranceKind = .initial
        details.insuranceRate = 0.30
        let loan = base(details)
        let rows = loan.schedule
        #expect(rows.count == 300)
        #expect(rows[0].isDeferred && near(rows[0].payment, 720) && rows[0].principal == 0 && rows[0].balance == 240_000)
        #expect(near(rows[0].insurance, 60))
        #expect(!rows[12].isDeferred && near(rows[12].payment, 1245.71) && near(rows[12].balance, 239_474.29))
        #expect(rows[299].balance == 0)
        let cost = loan.cost()
        #expect(near(cost.interest, 127_406.29, 0.5))
        #expect(near(cost.insurance, 18_000, 0.01))
    }

    @Test func totalDeferralCapitalisesInterest() {
        var details = Loan.Details()
        details.deferKind = .total
        details.deferMonths = 6
        details.insuranceKind = .remaining
        details.insuranceRate = 0.30
        let loan = base(details)
        let rows = loan.schedule
        #expect(rows[0].payment == 0 && near(rows[0].balance, 240_720))
        #expect(near(rows[5].balance, 244_352.54, 0.02))
        #expect(near(rows[6].payment, 1252.02, 0.02))
        #expect(near(rows[6].insurance, 61.09, 0.02))                // assurance dégressive, sur le capital restant
        #expect(rows[299].balance == 0)
        #expect(near(loan.cost().interest, 128_094.92, 1))
        // Pendant le différé total rien n'est versé hors assurance.
        var paying = details
        paying.paymentDay = 1
        let state = base(paying).state(today: "2025-08-15")
        #expect(state.paidCount == 6 && state.interestPaid == 0 && state.principalPaid == 0)
        #expect(near(state.remaining, 244_352.54, 0.02))
    }

    @Test func earlyRepaymentShortensOrLowers() {
        var shorten = Loan.Details()
        shorten.events = [Loan.Event(id: "e", month: "2026-11", kind: .early, amount: 20_000, mode: .shorten, penalty: 360)]
        let short = base(shorten)
        let rows = short.schedule
        #expect(rows.count == 264)
        #expect(near(rows[20].early, 20_000) && near(rows[20].balance, 209_299.91))
        #expect(near(rows[21].payment, 1214.41))                     // mensualité conservée
        #expect(rows.last?.month == "2047-02")
        #expect(near(short.cost().interest, 100_569.83, 0.5))
        #expect(short.cost().penalties == 360)

        var lower = Loan.Details()
        lower.events = [Loan.Event(id: "e", month: "2026-11", kind: .early, amount: 20_000, mode: .lower)]
        let low = base(lower).schedule
        #expect(low.count == 300)
        #expect(near(low[21].payment, 1108.48))                      // durée conservée
        #expect(near(base(lower).cost().interest, 114_769.95, 0.5))

        let simulation = base().simulateEarly(amount: 20_000, month: "2026-11", mode: .shorten)
        #expect(simulation?.monthsSaved == 36)
        #expect(near(simulation?.interestSaved ?? 0, 124_321.22 - 100_569.83, 1))
        #expect(simulation?.newLastMonth == "2047-02")
        #expect(near(simulation?.penaltyCap ?? 0, 360))              // six mois d'intérêts sur 20 000 €, sous le plafond de 3 %
        #expect(base().simulateEarly(amount: 0, month: "2026-11", mode: .shorten) == nil)
        #expect(Loan.penaltyCap(repaid: 200_000, remaining: 200_000, rate: 4) == 4000)   // 6 mois = 4 000 € ; 3 % = 6 000 €
        #expect(Loan.penaltyCap(repaid: 200_000, remaining: 200_000, rate: 8) == 6000)   // plafonné à 3 %
    }

    @Test func rateChangeRecomputesThePayment() {
        var details = Loan.Details()
        details.events = [Loan.Event(id: "r", month: "2027-03", kind: .rate, amount: 2.9)]
        let rows = base(details).schedule
        #expect(near(rows[23].payment, 1214.41) && rows[23].rate == 3.6)
        #expect(near(rows[24].payment, 1131.54) && rows[24].rate == 2.9 && near(rows[24].interest, 550.31))
        #expect(rows.count == 300 && rows[299].balance == 0)
        #expect(near(base(details).cost().interest, 101_449.83, 0.5))
    }

    @Test func effectiveRateIncludesInsuranceAndFees() throws {
        var loan = Loan(id: "a", name: "A", capital: 200_000, rate: 1.5, months: 240, start: "2020-01", insurance: 20)
        #expect(near(try #require(loan.effectiveRate()), 1.7296, 0.001))
        loan.details.fees = 1500
        loan.details.guarantee = 2000
        #expect(near(try #require(loan.effectiveRate()), 1.9200, 0.001))
        #expect(loan.cost().total == loan.cost().interest + 4800 + 3500)
        // Sans assurance ni frais, le taux effectif est le taux nominal capitalisé : (1 + 1,5 % / 12)^12 − 1.
        let bare = Loan(id: "b", name: "B", capital: 200_000, rate: 1.5, months: 240, start: "2020-01")
        #expect(near(try #require(bare.effectiveRate()), 1.5104, 0.001))
    }

    @Test func yearsSummariseTheSchedule() {
        let years = Loan.years(base().schedule)
        #expect(years.count == 26)                                   // mars 2025 → février 2050
        #expect(years.first?.year == "2025" && years.first?.rows.count == 10)
        #expect(years.last?.year == "2050" && years.last?.rows.count == 2 && years.last?.balance == 0)
        #expect(near(years.reduce(0) { $0 + $1.repaid }, 240_000, 0.005))
    }

    // MARK: Prêt porté à deux

    /// Bien à 300 000 € détenu à 50/50, 60 000 € d'apport d'un côté, rien de l'autre.
    private func shared(_ mode: Loan.ShareMode, custom: Double = 50) -> Loan {
        var details = Loan.Details()
        details.paymentDay = 5
        details.isShared = true
        details.price = 300_000
        details.ownership = 50
        details.myDown = 60_000
        details.otherDown = 0
        details.shareMode = mode
        details.customShare = custom
        return base(details)
    }

    @Test func balancedShareOffsetsTheDownPayment() {
        let loan = shared(.balanced)
        let state = loan.state(today: "2026-11-23")
        let stake = loan.stake(state: state)
        #expect(stake.balancedShare == 0.375 && stake.loanShare == 0.375)   // (150 000 − 60 000) ÷ 240 000
        #expect(stake.financingGap == 0)
        #expect(stake.asset == 160_000)                                      // 50 % de 320 000 €
        #expect(near(stake.debt, 0.375 * 229_299.91))
        #expect(near(stake.payment, 455.40))                                 // 37,5 % de 1 214,41 €
        #expect(stake.advanceAtEnd == 0)                                     // au terme, chacun a financé sa moitié
        // Aujourd'hui l'apport est une avance, que le prêt résorbe mois après mois.
        #expect(near(stake.contributed, 60_000 + 0.375 * 10_700.09))
        #expect(near(stake.fairContribution, 0.5 * 70_700.09))
        #expect(near(stake.advance, 28_662.49, 0.02))
        let start = loan.stake(state: loan.state(today: "2025-01-01"))
        #expect(start.advance == 30_000)
    }

    @Test func customShareLeavesAnAdvance() {
        let loan = shared(.custom, custom: 50)
        let state = loan.state(today: "2026-11-23")
        let stake = loan.stake(state: state)
        #expect(stake.loanShare == 0.5 && stake.balancedShare == 0.375)
        #expect(stake.advanceAtEnd == 30_000)                                // 60 000 + 120 000 − 150 000
        #expect(near(stake.advance, 30_000))                                 // constante : la clé du prêt suit la propriété
        #expect(near(stake.debt, 114_649.96))
        let sale = loan.sale(price: 320_000, costs: 10_000, state: state, stake: stake)
        #expect(near(sale.penalty, 4127.40))                                 // 6 mois d'intérêts sur le capital restant
        #expect(near(sale.net, 320_000 - 10_000 - 229_299.91 - 4127.40, 0.02))
        #expect(near(sale.byOwnership, sale.net / 2))
        #expect(near(sale.withAdvance, sale.net / 2 + 30_000, 0.02))
    }

    @Test func unevenDownPaymentsAndOwnership() {
        // 60 % du bien, 80 000 € d'apport contre 20 000 € : il manque 40 000 € au plan de financement saisi.
        var details = Loan.Details()
        details.isShared = true
        details.price = 380_000
        details.ownership = 60
        details.myDown = 80_000
        details.otherDown = 20_000
        let stake = base(details).stake(state: base(details).state(today: "2025-01-01"))
        #expect(stake.financingGap == 40_000)
        #expect(near(stake.balancedShare, (0.6 * 380_000 - 80_000) / 240_000, 1e-9))
        // Un apport supérieur à sa part du bien : rien à emprunter, et une avance qui demeure.
        details.price = 300_000
        details.ownership = 20
        let small = base(details).stake(state: base(details).state(today: "2025-01-01"))
        #expect(small.balancedShare == 0 && small.debt == 0 && small.payment == 0)
        #expect(near(small.advanceAtEnd, 12_000))
    }

    @Test func netWorthCountsOnlyMyShare() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["cc",null,"Courant","Courant",null,null,1000,null,null]]}
        }}
        """
        var data = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        var loan = shared(.balanced)
        data.saveLoan(loan)
        var ledger = Ledger(database: data, today: "2026-11-23")
        #expect(ledger.netWorth.assets == 160_000)
        #expect(near(ledger.netWorth.debts, 0.375 * 229_299.91))
        // Relu depuis la feuille, le prêt garde tous ses réglages.
        let stored = try #require(ledger.loans.first)
        #expect(stored.details == loan.details)
        #expect(stored.capital == 240_000 && stored.start == "2025-03")
        // L'avance peut être comptée dans le patrimoine, sur demande.
        loan.details.countsAdvance = true
        data.saveLoan(loan)
        ledger = Ledger(database: data, today: "2026-11-23")
        #expect(near(ledger.netWorth.assets, 160_000 + 28_662.49, 0.02))
        // Seul sur le prêt : tout compte.
        loan.details.isShared = false
        data.saveLoan(loan)
        ledger = Ledger(database: data, today: "2026-11-23")
        #expect(ledger.netWorth.assets == 320_000)
        #expect(near(ledger.netWorth.debts, 229_299.91))
    }

    @Test func loanInstalmentGoesToTheSharing() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{}}
        """
        var data = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        let loan = shared(.balanced)
        data.postInstalmentToSharing(lineID: "p", label: loan.name, month: "2026-11", mine: 455.40, other: 759.01, base: SharingData(), now: "now")
        var saved = try #require(data.sharingVersions["2026-11"])
        #expect(saved.blocks.count == 1 && saved.blocks[0].mode == "fixed" && saved.blocks[0].name == "Prêts")
        #expect(saved.blocks[0].lines.first?.first == 455.40 && saved.blocks[0].lines.first?.second == 759.01)
        // Reporté une seconde fois : la ligne est mise à jour, pas doublée.
        data.postInstalmentToSharing(lineID: "p", label: loan.name, month: "2026-11", mine: 500, other: 714.41, base: saved, now: "now")
        saved = try #require(data.sharingVersions["2026-11"])
        #expect(saved.blocks.count == 1 && saved.blocks[0].lines.count == 1 && saved.blocks[0].lines[0].first == 500)
    }
}
