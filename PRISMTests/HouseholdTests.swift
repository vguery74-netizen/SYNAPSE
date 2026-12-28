//
//  HouseholdTests.swift
//  PRISMTests
//
//  Impôt sur le revenu, fiches de paie, dépenses déclarables et répartition du couple.
//

import Foundation
import Testing
@testable import PRISM

struct HouseholdTests {

    @Test func scaleAndAllowance() {
        #expect(IncomeTax.scale(11_600) == 0)
        #expect(abs(IncomeTax.scale(29_579) - 1977.69) < 0.01)
        #expect(abs(IncomeTax.scale(40_000) - (1977.69 + 10_421 * 0.30)) < 0.01)
        #expect(IncomeTax.marginalRate(40_000) == 0.30)
        #expect(IncomeTax.marginalRate(5_000) == 0)
        #expect(IncomeTax.allowance(30_000) == 3_000)
        #expect(IncomeTax.allowance(3_000) == 509)          // minimum
        #expect(IncomeTax.allowance(200_000) == 14_555)     // maximum
        #expect(IncomeTax.allowance(300) == 300)            // jamais plus que le revenu
        #expect(IncomeTax.allowance(0) == 0)
    }

    @Test func singleWithoutChildren() {
        let estimate = IncomeTax.estimate(declarant: 36_000, spouse: 99_999, household: TaxHousehold())
        // 36 000 − 10 % = 32 400 : 17 979 × 11 % + 2 821 × 30 % = 2 823,99 € ; pas de décote.
        #expect(abs(estimate.taxableIncome - 32_400) < 0.001)   // le « conjoint » d'un célibataire est ignoré
        #expect(abs(estimate.tax - 2823.99) < 0.01)
        #expect(estimate.relief == 0)
        #expect(estimate.marginalRate == 0.30)
        #expect(!estimate.isCapped)
    }

    @Test func reliefForSmallTax() {
        var household = TaxHousehold()
        household.manualParts = nil
        let estimate = IncomeTax.estimate(declarant: 20_000, spouse: 0, household: household)
        // 18 000 imposables : 6 400 × 11 % = 704 € ; décote = 897 − 45,25 % × 704 = 578,44 €.
        #expect(abs(estimate.beforeRelief - 704) < 0.001)
        #expect(abs(estimate.relief - 578.44) < 0.01)
        #expect(abs(estimate.tax - 125.56) < 0.01)
    }

    @Test func coupleWithChildrenIsCapped() {
        let household = TaxHousehold(json: .object(["statut": .string("couple"), "enfants": .number(2), "nomDeclarant": .string("Marie")]))
        #expect(household.parts == 3)
        #expect(household.firstName == "Marie")
        #expect(household.secondName == "Conjoint")
        let estimate = IncomeTax.estimate(declarant: 90_000, spouse: 70_000, household: household)
        // Imposable 144 000. À 2 parts : 2 × 14 703,99 = 29 407,98 € ; à 3 parts : 3 × 7 503,99 = 22 511,97 €.
        // L'avantage (6 896,01 €) dépasse 2 × 1 807 € : impôt = 29 407,98 − 3 614.
        #expect(abs(estimate.taxableIncome - 144_000) < 0.001)
        #expect(estimate.isCapped)
        #expect(abs(estimate.tax - 25_793.98) < 0.01)
        var three = household
        three.children = 3
        #expect(three.parts == 4)
        three.manualParts = 2.5
        #expect(three.parts == 2.5)
    }

    @Test func yearReportProjectsPayslipsAndUsesTheRegister() {
        let slips = [
            Payslip(id: "a", month: "2026-01", net: 2400, taxable: 2500, withheld: 150),
            Payslip(id: "b", month: "2026-02", net: 2400, taxable: 2500, withheld: 150),
            Payslip(id: "c", month: "2026-02", label: "Prime", net: 900, taxable: 1000, withheld: 60),
            Payslip(id: "d", month: "2025-12", net: 1, taxable: 1, withheld: 1)
        ]
        var household = TaxHousehold()
        household.isCouple = true
        household.spouseIncome = 20_000
        let declared = JSONValue.object(["p2": .object(["netImposable": .number(24_000), "prelevement": .number(1_200)])])
        let flows = [
            Flow(id: "f1", date: "2026-03-01", accountID: "cc", isIncome: false, amount: 800, category: "Dons", subcategory: nil,
                 label: nil, transferID: nil, cleared: false, note: nil, extra: ["tax": .string("7UD")]),
            Flow(id: "f2", date: "2026-04-01", accountID: "cc", isIncome: false, amount: 400, category: "Dons", subcategory: nil,
                 label: nil, transferID: nil, cleared: false, note: nil, extra: ["tax": .string("7UD")]),
            Flow(id: "f3", date: "2026-05-01", accountID: "cc", isIncome: false, amount: 2000, category: "Garde", subcategory: nil,
                 label: nil, transferID: nil, cleared: false, note: nil, extra: ["tax": .string("7GA")]),
            Flow(id: "f4", date: "2026-06-01", accountID: "cc", isIncome: true, amount: 500, category: "Garde", subcategory: nil,
                 label: nil, transferID: nil, cleared: false, note: nil, extra: ["tax": .string("7GA")]),
            Flow(id: "f5", date: "2025-06-01", accountID: "cc", isIncome: false, amount: 999, category: "Dons", subcategory: nil,
                 label: nil, transferID: nil, cleared: false, note: nil, extra: ["tax": .string("7UD")])
        ]
        let report = TaxYearReport(year: "2026", household: household, payslips: slips, declared: declared, flows: flows)
        #expect(report.monthCount == 2)                                 // deux fiches en février : un seul mois
        #expect(abs(report.projectedTaxable - 36_000) < 0.001)          // 6 000 sur 2 mois
        #expect(abs(report.projectedWithheld - 2_160) < 0.001)
        #expect(report.declarantSource == "fiches (2 mois)")
        #expect(report.spouseTaxable == 24_000)                         // le registre l'emporte sur le foyer
        #expect(report.spouseSource == "saisi")
        #expect(abs(report.withheldYear - 3_360) < 0.001)
        #expect(report.monthsLeft == 10)
        #expect(abs(report.estimate.taxableIncome - 54_000) < 0.001)
        #expect(abs(report.balance - (3_360 - report.estimate.tax)) < 0.001)
        // Dons : 1 200 € plafonnés à 1 000 €, 75 %. Garde : 2 000 − 500 remboursés, 50 %.
        #expect(report.cases.map { $0.definition.code } == ["7GA", "7UD"])
        #expect(abs(report.reductions - 750) < 0.001)
        #expect(abs(report.credits - 750) < 0.001)
        #expect(report.cases.last?.isCapped == true)
    }

    @Test func payslipsAndHouseholdAreSaved() {
        var database = Database(export: ExportFile(format: "balance-export", version: 1, exportedAt: nil, today: nil, timeZone: nil, sheets: [:]), importedAt: "x")
        database.setMeta("foyer", .object(["statut": .string("single"), "holders": .array([.object(["id": .string("h1"), "name": .string("Léa")])])]))
        database.savePayslip(Payslip(id: "p1", month: "2026-11", gross: 3200, net: 2500, taxable: 2600, withheld: 180))
        database.savePayslip(Payslip(id: "p1", month: "2026-11", gross: 3300, net: 2550, taxable: 2650, withheld: 185))
        #expect(database.payslips.count == 1)
        #expect(database.payslips.first?.taxable == 2650)
        var household = database.taxHousehold
        household.isCouple = true
        household.children = 1
        household.declarantName = "Marie"
        database.saveTaxHousehold(household)
        #expect(database.taxHousehold.parts == 2.5)
        #expect(database.taxHousehold.declarantName == "Marie")
        // Les titulaires de comptes, rangés au même endroit, sont conservés.
        #expect(database.meta("foyer")?["holders"]?.items.count == 1)
    }

    private func sample() -> SharingData {
        SharingData(json: .object([
            "p1": .object(["name": .string("Marie"), "income": .number(3000)]),
            "p2": .object(["name": .string("Paul"), "income": .number(2000)]),
            "blocks": .array([
                .object(["id": .string("b1"), "name": .string("Apport"), "mode": .string("fixed"), "lines": .array([
                    .object(["id": .string("l1"), "label": .string("Prêt"), "a1": .number(500), "a2": .number(0), "account": .string("joint")])])]),
                .object(["id": .string("b2"), "name": .string("Logement"), "mode": .string("prorata"), "lines": .array([
                    .object(["id": .string("l2"), "label": .string("Loyer"), "amount": .number(900), "account": .string("joint")]),
                    .object(["id": .string("l3"), "label": .string("Internet"), "amount": .number(45), "account": .string("p1")])])]),
                .object(["id": .string("b3"), "name": .string("Courses"), "mode": .string("half"), "lines": .array([
                    .object(["id": .string("l4"), "label": .string("Courses"), "amount": .number(600), "account": .string("p2")])])])
            ])
        ]))
    }

    @Test func sharingByBlocks() {
        let result = SharingResult(sample())
        // Après l'apport fixe : 2 500 et 2 000, soit une clé de 5/9 et 4/9.
        #expect(abs(result.firstKey - 5.0 / 9.0) < 1e-9)
        #expect(abs(result.blocks[1].first - 945 * 5.0 / 9.0) < 1e-9)
        #expect(abs(result.blocks[1].second - 420) < 1e-9)
        #expect(abs(result.first - (500 + 525 + 300)) < 1e-9)
        #expect(abs(result.second - (420 + 300)) < 1e-9)
        #expect(abs(result.total - 2045) < 1e-9)
        // Compte commun : l'apport et le loyer.
        #expect(abs(result.firstToJoint - (500 + 500)) < 1e-9)
        #expect(abs(result.secondToJoint - 400) < 1e-9)
        // Marie a avancé Internet (Paul lui doit 20), Paul les courses (Marie lui doit 300).
        #expect(abs(result.betweenPartners - 280) < 1e-9)
        #expect(abs(result.firstLeft - 1675) < 1e-9)
        #expect(abs(result.secondLeft - 1280) < 1e-9)
        #expect(!result.isDegraded)
    }

    @Test func equalizeLevelsWhatIsLeft() {
        var data = SharingData()
        data.first.income = 3000
        data.second.income = 2000
        data.blocks = [SharingData.Block(id: "b", name: "Tout", mode: "equalize", usesGrossIncome: false, lines: [
            SharingData.Line(id: "l", label: "Charges", amount: 1500, first: 0, second: 0, account: "joint")])]
        let result = SharingResult(data)
        #expect(abs(result.first - 1250) < 1e-9)
        #expect(abs(result.firstLeft - result.secondLeft) < 1e-9)
        #expect(result.blocks.first?.isCapped == false)
        // Bloc plus petit que l'écart de revenus : tout pour le plus haut revenu, et c'est signalé.
        data.blocks[0].lines[0].amount = 600
        let capped = SharingResult(data)
        #expect(abs(capped.first - 600) < 1e-9)
        #expect(capped.blocks.first?.isCapped == true)
        // Sans revenus, le prorata devient 50 / 50.
        var empty = SharingData()
        empty.blocks = [SharingData.Block(id: "b", name: "x", mode: "prorata", usesGrossIncome: false, lines: [
            SharingData.Line(id: "l", label: "", amount: 100, first: 0, second: 0, account: "joint")])]
        #expect(SharingResult(empty).isDegraded)
        #expect(abs(SharingResult(empty).first - 50) < 1e-9)
    }

    @Test func sharingIsInheritedAndRoundTrips() {
        var database = Database(export: ExportFile(format: "balance-export", version: 1, exportedAt: nil, today: nil, timeZone: nil, sheets: [:]), importedAt: "x")
        let data = sample()
        #expect(SharingData(json: data.json) == data)
        database.saveSharing(month: "2026-09", data: data, now: "now")
        let ledger = Ledger(database: database, today: "2026-11-22")
        #expect(ledger.hasSharing)
        #expect(ledger.sharing(month: "2026-09").isOwn)
        let november = ledger.sharing(month: "2026-11")
        #expect(!november.isOwn)
        #expect(november.source == "2026-09")
        #expect(november.data.blocks.count == 3)
        #expect(ledger.sharing(month: "2026-08").data.blocks.isEmpty)
    }
}

struct PayslipPostingTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["cc",null,"Courant","Courant",null,null,1000,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["in","Revenus","Salaire"],["out","Courses",null]]},
          "Recurrences":{"columns":["id","type","amount","label","cat","sub","account","dest","freq","day","start","end","active","lastGen"],
            "rows":[["r1","in",2400,"Salaire","Revenus","Salaire","cc",null,"monthly",28,"2026-01",null,true,null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func payslipCreatesThenUpdatesItsOperation() throws {
        var data = try database()
        var payslip = Payslip(id: "ps1", month: "2026-11", gross: 3200, net: 2450, taxable: 2600, withheld: 150)
        let posting = PayslipPosting(createsOperation: true, date: "2026-11-27", accountID: "cc", updatesRecurrence: true)
        try data.savePayslip(payslip, posting: posting, now: "now")
        let flow = try #require(data.salaryFlow(forPayslip: "ps1"))
        #expect(flow.isIncome && flow.amount == 2450 && flow.date == "2026-11-27")
        #expect(flow.category == "Revenus" && flow.subcategory == "Salaire")
        #expect(PeriodEngine.isSalary(flow))
        #expect(data.salaryRecurrence?.amount == 2450)             // le budget en tire son revenu attendu
        #expect(data.payslips.count == 1)
        // Correction de la fiche : la même opération est mise à jour, pas doublée.
        payslip.net = 2475
        try data.savePayslip(payslip, posting: PayslipPosting(createsOperation: true, date: "2026-11-28", accountID: "cc", updatesRecurrence: false), now: "now")
        #expect(data.flows.count == 1)
        #expect(data.salaryFlow(forPayslip: "ps1")?.amount == 2475)
        #expect(data.salaryFlow(forPayslip: "ps1")?.date == "2026-11-28")
        #expect(data.salaryRecurrence?.amount == 2450)
        // Sans report : seule la fiche change.
        payslip.net = 2500
        try data.savePayslip(payslip, posting: PayslipPosting(createsOperation: false, date: "2026-11-28", accountID: "cc", updatesRecurrence: false), now: "now")
        #expect(data.salaryFlow(forPayslip: "ps1")?.amount == 2475)
        #expect(data.payslips.first?.net == 2500)
        let ledger = Ledger(database: data, today: "2026-11-29")
        #expect(ledger.salaryFlow(forPayslip: "ps1")?.amount == 2475)
        #expect(ledger.salaryRecurrence?.id == "r1")
    }

    @Test func payslipNeedsAKnownAccount() throws {
        var data = try database()
        let payslip = Payslip(id: "ps1", month: "2026-11", net: 2450, taxable: 2600)
        #expect(throws: (any Error).self) {
            try data.savePayslip(payslip, posting: PayslipPosting(createsOperation: true, date: "2026-11-27", accountID: "?", updatesRecurrence: false), now: "now")
        }
        #expect(data.payslips.isEmpty)
        #expect(data.flows.isEmpty)
    }

    @Test func sharingProposesTheLatestPayslipOnce() {
        let slips = [Payslip(id: "a", month: "2026-09", net: 2400, taxable: 2500), Payslip(id: "b", month: "2026-10", net: 2450, taxable: 2600),
                     Payslip(id: "c", month: "2026-12", net: 9999, taxable: 9999)]
        let proposal = SharingIncomeProposal.make(month: "2026-11", currentMonth: "2026-11", income: 2400, payslips: slips, dismissed: nil)
        #expect(proposal?.payslipID == "b")
        #expect(proposal?.amount == 2450)
        #expect(proposal?.key == "b|2450")
        // Déjà à jour, refusée, ou mois passé : rien n'est proposé.
        #expect(SharingIncomeProposal.make(month: "2026-11", currentMonth: "2026-11", income: 2450, payslips: slips, dismissed: nil) == nil)
        #expect(SharingIncomeProposal.make(month: "2026-11", currentMonth: "2026-11", income: 2400, payslips: slips, dismissed: "b|2450") == nil)
        #expect(SharingIncomeProposal.make(month: "2026-10", currentMonth: "2026-11", income: 2400, payslips: slips, dismissed: nil) == nil)
        // La fiche corrigée redevient une proposition.
        #expect(SharingIncomeProposal.make(month: "2026-11", currentMonth: "2026-11", income: 2400, payslips: slips, dismissed: "b|2400") != nil)
    }
}
