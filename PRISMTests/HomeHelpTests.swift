//
//  HomeHelpTests.swift
//  PRISMTests
//
//  Emploi à domicile : cascade de coût, CMG, plafonds et crédit d'impôt, obligations.
//

import Foundation
import Testing
@testable import PRISM

struct HomeHelpTests {

    private func person(_ id: String, _ activity: String, mode: String = "cesu", net: Double, hours: Double) -> HomeHelper {
        var person = HomeHelper(id: id)
        person.activity = activity
        person.mode = mode
        person.hourlyNet = net
        person.hours = hours
        return person
    }

    @Test func directEmploymentCostAndFlatDeduction() {
        let cost = HomeHelpCost(person("p", "menage", net: 12, hours: 10), rates: HomeHelpRates(), context: HomeHelpContext())
        // 120 € nets : brut = 120 / (1 − 21,97 %) ; patronales = 40,5 % du brut.
        let gross = 120 / 0.7803
        #expect(abs(cost.gross - gross) < 1e-9)
        #expect(abs(cost.employeeContributions - (gross - 120)) < 1e-9)
        #expect(abs(cost.employerContributions - gross * 0.405) < 1e-9)
        #expect(abs(cost.cost - gross * 1.405) < 1e-9)
        #expect(abs(cost.flatDeduction - 20) < 1e-9)                 // 2 € × 10 h
        #expect(cost.cmg == 0)
        #expect(cost.cmgBlocked == nil)
        #expect(abs(cost.remaining - (gross * 1.405 - 20)) < 1e-9)
        #expect(abs(cost.base - cost.remaining) < 1e-9)
        #expect(cost.months == 12)
    }

    @Test func providerInvoiceIsTheCost() {
        let cost = HomeHelpCost(person("p", "jardin", mode: "presta", net: 40, hours: 5), rates: HomeHelpRates(), context: HomeHelpContext())
        #expect(cost.cost == 200)
        #expect(cost.employerContributions == 0)
        #expect(cost.flatDeduction == 0)
        #expect(cost.base == 200)
    }

    @Test func childminderCMG() {
        var helper = person("a", "assmat", mode: "pajemploi", net: 4, hours: 100)
        helper.days = 16
        helper.upkeep = 4
        helper.meals = 5
        var context = HomeHelpContext(children: 1, childrenUnderSix: 1)
        context.monthlyIncome = 3000
        let cost = HomeHelpCost(helper, rates: HomeHelpRates(), context: context)
        let gross = 400 / 0.7803
        let contributions = (gross - 400) + gross * 0.405
        // Cotisations : prises en charge à 100 %. Rémunération : 100 h × (4,91 − 3000 × 0,0619 %) = 305,30 €.
        #expect(abs(cost.cmgContributions - contributions) < 1e-9)
        #expect(abs(cost.cmgPay - 305.3) < 1e-6)
        #expect(cost.cmgDetail?.childCount == 1)
        #expect(!cost.isOverHourlyCap)                               // (400 + 64 + 80) / 100 = 5,44 € < 8,09 €
        #expect(cost.upkeep == 64)
        #expect(cost.meals == 80)
        #expect(abs(cost.upkeepRetained - 42.4) < 1e-9)              // 16 jours × 2,65 €
        #expect(abs(cost.upkeepLost - 21.6) < 1e-9)
        #expect(cost.flatDeduction == 0)                             // pas de cumul avec le CMG
        let paid = gross * 1.405 + 144
        #expect(abs(cost.remaining - (paid - contributions - 305.3)) < 1e-6)
        #expect(abs(cost.base - (gross * 1.405 + 42.4 - contributions - 305.3)) < 1e-6)
        #expect(abs(cost.notEligible - (80 + 21.6)) < 1e-6)

        // Sans enfant de moins de 6 ans, le CMG n'est pas calculé, et on le dit.
        let blocked = HomeHelpCost(helper, rates: HomeHelpRates(), context: HomeHelpContext(children: 1))
        #expect(blocked.cmg == 0)
        #expect(blocked.cmgBlocked != nil)

        // Un montant relevé remplace l'estimation, et révèle les ressources qu'il suppose.
        helper.enteredCMG = 250
        let entered = HomeHelpCost(helper, rates: HomeHelpRates(), context: context)
        #expect(entered.cmgIsEntered)
        #expect(abs(entered.cmg - (contributions + 250)) < 1e-9)
        #expect(abs(entered.cmgEstimated - (contributions + 305.3)) < 1e-6)
        #expect(abs((entered.impliedIncome ?? 0) - (4.91 - 2.5) / 0.000619) < 1e-6)
    }

    @Test func homeChildcareCMGIsBounded() {
        var helper = person("g", "garde_dom", mode: "pajemploi", net: 11, hours: 120)
        helper.isUnderThree = false
        var context = HomeHelpContext(children: 2, childrenUnderSix: 1)
        context.monthlyIncome = 2000
        let cost = HomeHelpCost(helper, rates: HomeHelpRates(), context: context)
        // 120 h × (10,38 − 2000 × 0,0567 %) = 1 109,52 € : au-dessus du plafond mensuel de 825,16 €.
        #expect(abs((cost.cmgDetail?.raw ?? 0) - 1109.52) < 1e-6)
        #expect(cost.cmgDetail?.hitsMonthlyCap == true)
        #expect(abs(cost.cmgPay - 825.16) < 1e-9)
        // Cotisations : 50 %, plafonnées à 263 € pour un enfant de 3 à 6 ans.
        #expect(cost.cmgContributions == 263)
        #expect(cost.cmgDetail?.contributionsAreCapped == true)
    }

    @Test func yearlyCapsAndCredits() {
        var config = HomeHelpConfig()
        var cleaner = person("m", "menage", net: 12, hours: 40)
        cleaner.months = 11
        let gardener = person("j", "jardin", mode: "presta", net: 50, hours: 12)          // 7 200 € par an, sous-plafond 5 000 €
        let nursery = person("c", "creche", mode: "presta", net: 9, hours: 100)           // 10 800 € par an, case 7GA
        config.people = [cleaner, gardener, nursery]
        config.prefinanced = 500
        let context = HomeHelpContext(children: 1, childrenUnderSix: 1)
        let summary = HomeHelpSummary(year: "2026", config: config, context: context)
        let cleanerBase = (480 / 0.7803 * 1.405 - 80) * 11
        #expect(abs(summary.serviceCap - 13_500) < 1e-9)                              // 12 000 + 1 500 pour un enfant
        #expect(summary.subCaps.count == 1)
        #expect(abs((summary.subCaps.first?.lost ?? 0) - 2200) < 1e-9)
        let retained = min(cleanerBase + 5000, 13_500)
        #expect(abs(summary.serviceRetained - retained) < 1e-6)
        #expect(abs(summary.serviceCredit - retained / 2) < 1e-6)
        #expect(abs(summary.serviceSpent - (cleanerBase + 7200 - 500)) < 1e-6)
        // Garde hors du domicile : 3 500 € par enfant de moins de 6 ans.
        #expect(abs(summary.childcareSpent - 10_800) < 1e-9)
        #expect(summary.childcareRetained == 3500)
        #expect(summary.childcareCredit == 1750)
        #expect(abs(summary.childcareLost - 7300) < 1e-9)
        // La somme des crédits individuels égale le crédit total.
        #expect(abs(summary.lines.reduce(0) { $0 + $1.credit } - summary.credit) < 1e-6)
        #expect(abs(summary.totalAids - (80 * 11 + 500)) < 1e-9)
        #expect(abs(summary.netCost - (summary.totalPaid - summary.totalAids - summary.credit)) < 1e-9)

        // Première année d'emploi direct, puis invalidité.
        config.people[0].isFirstYear = true
        #expect(HomeHelpSummary.cap(config: config, context: context).cap == 16_500)
        var disabled = context
        disabled.isDisabled = true
        #expect(HomeHelpSummary.cap(config: config, context: disabled).cap == 20_000)
    }

    @Test func tasksFollowTheCalendar() {
        var declare = HomeHelpTask.defaults[0]                       // mensuelle, avant le 5
        #expect(declare.status(year: "2026", today: "2026-11-04") == .todo)
        #expect(declare.status(year: "2026", today: "2026-11-22") == .late)
        declare.done.insert("2026-11")
        #expect(declare.status(year: "2026", today: "2026-11-22") == .done)
        #expect(declare.status(year: "2026", today: "2026-12-10") == .late)   // nouveau mois, à refaire
        let certificate = HomeHelpTask.defaults[3]                   // annuelle, en février
        #expect(certificate.status(year: "2026", today: "2026-02-10") == .todo)
        #expect(certificate.status(year: "2026", today: "2026-03-01") == .late)
        #expect(certificate.status(year: "2025", today: "2026-01-05") == .late)
        #expect(HomeHelpTask.defaults[7].key(year: "2026", today: "2026-11-22") == "once")
    }

    @Test func yearIsInheritedSavedAndReadBack() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "SAP":{"columns":["id","data","savedAt"],"rows":[["2025",
            "{\\"rates\\":{\\"forfaitH\\":1.5,\\"cmgEffort\\":{\\"1\\":0.0007}},\\"people\\":[{\\"id\\":\\"p1\\",\\"nom\\":\\"Anne\\",\\"mode\\":\\"cesu\\",\\"act\\":\\"menage\\",\\"net\\":12,\\"heures\\":10}],\\"cesuPrefinance\\":300}",null]]},
          "Meta":{"columns":["key","value"],"rows":[["foyer","{\\"statut\\":\\"couple\\",\\"enfants\\":2,\\"enfants6\\":1,\\"conjointRevenu\\":20000}"]]},
          "Incomes":{"columns":["id","data","savedAt"],"rows":[["2024","{\\"p1\\":{\\"netImposable\\":30000}}",null]]}
        }}
        """
        var database = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        var ledger = Ledger(database: database, today: "2026-11-22")
        let inherited = ledger.homeHelp(year: "2026")
        #expect(!inherited.isOwn)
        #expect(inherited.source == "2025")
        #expect(inherited.config.rates["forfaitH"] == 1.5)
        #expect(inherited.config.rates["cpat"] == 40.5)                       // défaut conservé
        #expect(inherited.config.rates.effort == [0.0007, 0.000567, 0.000516])
        #expect(inherited.config.people.first?.months == 12)
        #expect(inherited.config.people.first?.isUnderThree == true)
        #expect(inherited.config.tasks.count == 8)
        #expect(ledger.homeHelp(year: "2024").config.people.isEmpty)

        // Ressources du CMG : revenus de 2024, abattement de 10 % déduit, sur 12 mois.
        let context = ledger.homeHelpContext(year: "2026", config: inherited.config)
        #expect(context.incomeYear == "2024")
        #expect(abs(context.monthlyIncome - (27_000 + 18_000) / 12.0) < 1e-9)
        #expect(!context.incomeIsReliable)                                    // le conjoint n'est pas relevé
        #expect(context.children == 2)
        #expect(context.childrenUnderSix == 1)

        var config = inherited.config
        config.people[0].hours = 20
        config.tasks[0].done.insert("2026-11")
        config.monthlyIncome = 3500
        database.saveHomeHelp(year: "2026", config: config, now: "now")
        ledger = Ledger(database: database, today: "2026-11-22")
        #expect(ledger.homeHelp(year: "2026").isOwn)
        #expect(ledger.homeHelp(year: "2026").config == config)
        #expect(ledger.homeHelp(year: "2025").config.people.first?.hours == 10)   // l'exercice passé n'a pas bougé
        let saved = ledger.homeHelpContext(year: "2026", config: config)
        #expect(saved.monthlyIncome == 3500)
        #expect(saved.incomeIsReliable)
        #expect(ledger.homeHelpSummary(year: "2026").lines.count == 1)

        var household = database.taxHousehold
        household.childrenUnderSix = 2
        household.over65 = 1
        database.saveTaxHousehold(household)
        #expect(database.taxHousehold.childrenUnderSix == 2)
        #expect(database.taxHousehold.over65 == 1)
    }
}
