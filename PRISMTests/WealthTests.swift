//
//  WealthTests.swift
//  PRISMTests
//
//  Prêts, portefeuille, contrats, réserve de sécurité et comptes suivis à part.
//

import Foundation
import Testing
@testable import PRISM

struct WealthTests {

    @Test func constantAnnuityLoan() throws {
        let loan = try #require(Loan(record: [
            "id": .string("l1"), "name": .string("Maison"), "capital": .number(200_000), "taux": .number(1.5),
            "duree": .number(240), "start": .string("2020-01"), "assurance": .number(20), "assetValue": .number(260_000)
        ]))
        // 200 000 € à 1,5 % sur 20 ans : 965,09 € par mois.
        #expect(abs(Loan.annuity(capital: 200_000, rate: 1.5, months: 240) - 965.09) < 0.01)
        let rows = loan.schedule
        #expect(rows.count == 240)
        #expect(abs(rows[0].interest - 250) < 0.001)
        #expect(abs((rows.last?.balance ?? 1)) < 0.01)
        #expect(rows.last?.month == "2039-12")
        // Au 22 novembre 2026 : 83 échéances prélevées, celle de novembre comprise.
        let state = loan.state(today: "2026-11-22")
        #expect(state.paidCount == 83)
        #expect(state.monthsLeft == 157)
        #expect(abs(state.remaining - rows[82].balance) < 0.001)
        #expect(abs(state.total - (965.09 + 20)) < 0.01)
        // Avant la première échéance : rien de remboursé.
        #expect(abs(loan.state(today: "2019-06-01").remaining - 200_000) < 0.001)
    }

    @Test func steppedLoanAndZeroRate() throws {
        let stepped = try #require(Loan(record: [
            "id": .string("l2"), "capital": .number(12_000), "taux": .number(0), "duree": .number(12),
            "start": .string("2026-01"), "steps": .string("[{\"n\":6,\"m\":500},{\"n\":6,\"m\":1500}]")
        ]))
        #expect(stepped.steps.count == 2)
        let rows = stepped.schedule
        #expect(abs(rows[5].balance - 9_000) < 0.001)
        #expect(abs(rows[11].balance) < 0.001)
        #expect(abs(stepped.state(today: "2026-07-15").payment - 1500) < 0.001)
        #expect(abs(Loan.annuity(capital: 1200, rate: 0, months: 12) - 100) < 0.001)
    }

    @Test func positionsUseTheAverageCost() {
        let trades = [
            Trade(id: "1", accountID: "pea", ticker: "EPA:AI", type: "buy", date: "2026-01-10", quantity: 10, price: 100, fees: 5),
            Trade(id: "2", accountID: "pea", ticker: "EPA:AI", type: "buy", date: "2026-02-10", quantity: 10, price: 120, fees: 5),
            Trade(id: "3", accountID: "pea", ticker: "EPA:AI", type: "sell", date: "2026-03-10", quantity: 5, price: 130, fees: 2),
            Trade(id: "4", accountID: "pea", ticker: "EPA:AI", type: "div", date: "2026-05-10", amount: 30)
        ]
        let position = Portfolio.positions(trades)["pea|EPA:AI"] ?? Position()
        #expect(abs(position.quantity - 15) < 1e-9)
        #expect(abs(position.averageCost - 110.5) < 1e-9)       // (1005 + 1205) / 20
        #expect(abs(position.cost - 1657.5) < 1e-9)
        #expect(abs(position.realized - (5 * (130 - 110.5) - 2)) < 1e-9)
        #expect(abs(position.dividends - 30) < 1e-9)
        // Sorti des liquidités : 1005 + 1205 − 648 − 30.
        #expect(abs(Portfolio.netSpent(trades, accountID: "pea") - 1532) < 1e-9)
        #expect(Portfolio.netSpent(trades, accountID: "autre") == 0)
    }

    @Test func contractDeadlines() throws {
        let renewing = try #require(Contract(id: "c1", data: .string(
            "{\"name\":\"Assurance auto\",\"kind\":\"Assurance\",\"end\":\"2026-03-31\",\"notice\":2,\"period\":12,\"tacit\":true}")))
        // Échéance passée et reconduction : la suivante est le 31 mars 2027, à résilier avant le 31 janvier.
        let state = renewing.state(today: "2026-11-22")
        #expect(state.end == "2027-03-31")
        #expect(state.deadline == "2027-01-31")
        #expect(state.days == 70)
        #expect(state.status == .fine)
        #expect(renewing.state(today: "2027-01-10").status == .soon)
        #expect(renewing.state(today: "2027-01-28").status == .urgent)
        #expect(renewing.state(today: "2027-02-15").status == .missed)
        // Le jour est ramené à la longueur du mois.
        #expect(Contract.addMonths("2026-03-31", -1) == "2026-02-28")

        let fixedTerm = try #require(Contract(id: "c2", data: .object([
            "name": .string("Box"), "end": .string("2026-06-30"), "notice": .number(1), "tacit": .bool(false)])))
        #expect(fixedTerm.state(today: "2026-11-22").status == .ended)

        let warranty = try #require(Contract(id: "c3", data: .object([
            "name": .string("Lave-linge"), "kind": .string("Garantie"), "end": .string("2026-12-10")])))
        #expect(warranty.state(today: "2026-11-22").status == .soon)
        #expect(warranty.state(today: "2026-11-22").deadline == nil)
        #expect(Contract(id: "c4", data: .string("{\"name\":\"Sans date\"}")) == nil)
    }

    private func export(_ json: String) throws -> Database {
        Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "2026-11-22")
    }

    @Test func reserveCountsLinkedGoalsAndRemovesTheOthers() throws {
        let database = try export("""
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Compte courant","Courant",null,null,1000,null,null],
            ["la",null,"Livret A","Épargne",null,null,9000,null,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer"],"rows":[
            ["f1","2026-08-05","cc","in",3000,"Revenus","Salaire",null,null],
            ["f2","2026-08-10","cc","out",1800,"Logement",null,null,null],
            ["f3","2026-09-05","cc","in",3000,"Revenus","Salaire",null,null],
            ["f4","2026-09-10","cc","out",2200,"Logement",null,null,null],
            ["f5","2026-10-05","cc","in",3000,"Revenus","Salaire",null,null],
            ["f6","2026-10-10","cc","out",2000,"Logement",null,null,null],
            ["f7","2026-10-12","cc","out",500,"Virement",null,null,"t1"],
            ["f8","2026-10-12","la","in",500,"Virement",null,null,"t1"],
            ["f9","2026-11-03","cc","out",700,"Logement",null,null,null]]},
          "Goals":{"columns":["id","name","target","accountId","saved","color"],"rows":[
            ["g1","Matelas de sécurité",12000,"la",6000,null],
            ["g2","Vacances",3000,"la",1500,null]]},
          "Contracts":{"columns":["id","data","savedAt"],"rows":[["_reserve","{\\"months\\":3,\\"target\\":6,\\"cash\\":false}",null]]}
        }}
        """)
        let ledger = Ledger(database: database, today: "2026-11-22")
        let reserve = ledger.reserve
        #expect(reserve.config.months == 3)
        #expect(abs(reserve.savings - 9500) < 0.001)
        #expect(abs(reserve.allocatedElsewhere - 1500) < 0.001)   // Vacances seulement
        #expect(abs(reserve.available - 8000) < 0.001)
        #expect(reserve.linkedGoals.map { $0.name } == ["Matelas de sécurité"])
        // Août, septembre, octobre : 2000 € par mois en moyenne ; novembre, en cours, n'est pas compté.
        #expect(reserve.monthsUsed == 3)
        #expect(abs(reserve.averageExpenses - 2000) < 0.001)
        #expect(abs((reserve.coverage ?? 0) - 4) < 0.001)
        #expect(abs(reserve.gap - 4000) < 0.001)
        #expect(abs((reserve.savingsRate ?? 0) - (3000.0 / 9000.0)) < 0.001)
        #expect(ledger.contracts.isEmpty)
    }

    @Test func separateAccountsLeaveTheHouseholdTotals() throws {
        let database = try export("""
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Compte courant","Courant",null,null,1000,null,null],
            ["kid",null,"Livret de Léa","Épargne",null,null,400,null,null],
            ["mine",null,"Livret de Marie","Épargne",null,null,2000,null,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer"],"rows":[
            ["f1","2026-11-05","cc","out",50,"Loisirs",null,null,null],
            ["f2","2026-11-06","kid","in",30,"Revenus",null,"Étrennes",null]]},
          "Loans":{"columns":["id","name","bank","capital","taux","duree","start","assurance","assetValue","steps"],"rows":[
            ["l1","Auto",null,6000,0,12,"2026-06",0,8000,null]]},
          "Meta":{"columns":["key","value"],"rows":[["foyer",
            "{\\"nomDeclarant\\":\\"Marie\\",\\"holders\\":[{\\"id\\":\\"h1\\",\\"name\\":\\"Léa\\"},{\\"id\\":\\"h2\\",\\"name\\":\\"marie\\"}],\\"accountHolders\\":{\\"kid\\":\\"h1\\",\\"mine\\":\\"h2\\"}}"]]}
        }}
        """)
        let ledger = Ledger(database: database, today: "2026-11-22")
        #expect(ledger.separateAccountIDs == ["kid"])
        #expect(ledger.separateAccounts.map { $0.name } == ["Livret de Léa"])
        #expect(abs(ledger.financialWorth - (950 + 2000)) < 0.001)
        let summary = ledger.summary(of: ledger.periods.current)
        #expect(abs(summary.income) < 0.001)
        #expect(abs(summary.expenses - 50) < 0.001)
        // Patrimoine net : comptes + bien financé − capital restant dû (6 échéances de 500 € prélevées).
        let worth = ledger.netWorth
        #expect(abs(worth.debts - 3000) < 0.001)
        #expect(abs(worth.total - (2950 + 8000 - 3000)) < 0.001)
    }

    @Test func portfolioValuedAtTheLastQuote() throws {
        let database = try export("""
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["pea",null,"PEA",null,"invest","PEA",5000,null,5400]]},
          "InvHoldings":{"columns":["id","account","ticker","name","isin","note"],"rows":[["h1","pea","EPA:AI","Air Liquide",null,null]]},
          "InvTrades":{"columns":["id","account","ticker","type","date","qty","price","fees","amount","init","note"],"rows":[
            ["t1","pea","EPA:AI","buy","2026-02-01",10,150,5,null,null,null]]},
          "InvQuotes":{"columns":["date","ticker","close"],"rows":[["2026-11-19","EPA:AI",168],["2026-11-20","EPA:AI",170],["2026-11-18","EPA:AI",160]]},
          "InvAccounts":{"columns":["id","cashAdj"],"rows":[["pea",12.5]]}
        }}
        """)
        let portfolio = try #require(Ledger(database: database, today: "2026-11-22").portfolios.first)
        let line = try #require(portfolio.lines.first)
        #expect(line.price == 170)
        #expect(line.priceDate == "2026-11-20")
        #expect(abs((line.latent ?? 0) - (1700 - 1505)) < 0.001)
        #expect(abs(portfolio.cash - (5000 - 1505 + 12.5)) < 0.001)
        #expect(abs(portfolio.value - (1700 + 3507.5)) < 0.001)
        #expect(portfolio.isFullyPriced)
    }

    @Test func numberFormats() {
        #expect(Formats.decimal(3.5) == "3,5")
        #expect(Formats.decimal(4) == "4")
        #expect(Formats.decimal(1.05) == "1,05")
        #expect(Formats.quantity(12) == "12")
        #expect(Formats.quantity(0.0125) == "0,0125")
    }
}

struct LoanSavingTests {
    @Test func loanIsSavedAndKeepsItsSteps() throws {
        var database = Database(export: ExportFile(format: "balance-export", version: 1, exportedAt: nil, today: nil, timeZone: nil, sheets: [:]), importedAt: "x")
        database.upsertRow(sheet: "Loans", columns: ["id", "name", "bank", "capital", "taux", "duree", "start", "assurance", "assetValue", "steps"],
                           id: "l1", values: ["name": .string("Maison"), "capital": .number(100_000), "taux": .number(2), "duree": .number(120),
                                              "start": .string("2024-01"), "steps": .string("[{\"n\":60,\"m\":500},{\"n\":60,\"m\":1400}]")])
        database.saveLoan(id: "l1", name: "Maison", capital: 100_000, rate: 2, months: 120, start: "2024-01", insurance: 25, assetValue: 150_000)
        let loan = try #require(database.loans.first)
        #expect(loan.steps.count == 2)
        #expect(loan.insurance == 25)
        #expect(loan.assetValue == 150_000)
        database.saveLoan(id: "l2", name: "Auto", capital: 12_000, rate: 0, months: 24, start: "2026-06", insurance: 0, assetValue: nil)
        #expect(database.loans.count == 2)
        #expect(abs(database.loans[1].state(today: "2026-11-22").payment - 500) < 0.001)
    }
}

struct WealthHistoryTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,1000,null,null],
            ["pea",null,"PEA",null,"invest","PEA",5000,null,4000],
            ["av",null,"Assurance vie",null,"invest","AV",2000,null,2600]]},
          "InvQuotes":{"columns":["date","ticker","close"],"rows":[["2026-11-18","EPA:AI",160]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func portfolioValueReplacesTheTypedOne() throws {
        var data = try database()
        var ledger = Ledger(database: data, today: "2026-11-22")
        let pea = try #require(ledger.account(id: "pea"))
        #expect(ledger.worth(of: pea) == 4000)                       // sans ligne : la valeur saisie
        #expect(!ledger.isValuedByPortfolio(pea))
        data.saveHolding(id: "h1", accountID: "pea", ticker: "EPA:AI", name: "Air Liquide")
        data.saveTrade(Trade(id: "t1", accountID: "pea", ticker: "EPA:AI", type: "buy", date: "2026-02-01", quantity: 10, price: 150, fees: 0))
        ledger = Ledger(database: data, today: "2026-11-22")
        #expect(ledger.isValuedByPortfolio(pea))
        #expect(abs(ledger.worth(of: pea) - (10 * 160 + 3500)) < 1e-9)   // titres au dernier cours + liquidités
        #expect(abs(ledger.netWorth.investments - (5100 + 2600)) < 1e-9)
        // Un titre détenu sans cours : on revient à la valeur saisie plutôt que de le compter pour zéro.
        data.saveHolding(id: "h2", accountID: "pea", ticker: "EPA:XX", name: "Sans cours")
        data.saveTrade(Trade(id: "t2", accountID: "pea", ticker: "EPA:XX", type: "buy", date: "2026-03-01", quantity: 1, price: 100, fees: 0))
        ledger = Ledger(database: data, today: "2026-11-22")
        #expect(ledger.worth(of: pea) == 4000)
    }

    @Test func wealthPointIsWrittenOncePerDay() throws {
        var data = try database()
        #expect(data.needsWealthPoint(today: "2026-11-23"))
        data.saveWealthPoint(Ledger(database: data, today: "2026-11-23").wealthPoint)
        #expect(data.wealthHistory.count == 1)
        #expect(!data.needsWealthPoint(today: "2026-11-23"))
    }

    @Test func wealthPointIsRefreshedWithinItsWeek() throws {
        var data = try database()
        data.saveWealthPoint(Ledger(database: data, today: "2026-11-23").wealthPoint)
        #expect(data.needsWealthPoint(today: "2026-11-25"))
        data.saveWealthPoint(Ledger(database: data, today: "2026-11-25").wealthPoint)
        #expect(data.wealthHistory.count == 1)
        #expect(data.wealthHistory.first?.savedOn == "2026-11-25")
    }

    @Test func wealthPointWeekIsItsMonday() throws {
        let data = try database()
        #expect(Ledger(database: data, today: "2026-11-25").wealthPoint.week == "2026-11-23")
        #expect(Ledger(database: data, today: "2026-11-30").wealthPoint.week == "2026-11-30")
    }

    @Test func aNewWeekAddsAPoint() throws {
        var data = try database()
        data.saveWealthPoint(Ledger(database: data, today: "2026-11-25").wealthPoint)
        #expect(data.needsWealthPoint(today: "2026-11-30"))
        data.saveWealthPoint(Ledger(database: data, today: "2026-11-30").wealthPoint)
        let weeks: [String] = Ledger(database: data, today: "2026-11-30").wealthHistory.map { $0.week }
        #expect(weeks == ["2026-11-23", "2026-11-30"])
    }

    @Test func wealthPointKeepsTheTotal() throws {
        var data = try database()
        data.saveWealthPoint(Ledger(database: data, today: "2026-11-30").wealthPoint)
        let point = try #require(data.wealthHistory.last)
        #expect(point.cash == 1000)
        #expect(point.investments == 6600)
        #expect(point.net == 7600)
    }

    @Test func wealthPointKeepsEachInvestmentAccount() throws {
        var data = try database()
        data.saveWealthPoint(Ledger(database: data, today: "2026-11-30").wealthPoint)
        let point = try #require(data.wealthHistory.last)
        #expect(point.accounts == ["pea": 4000, "av": 2600])
    }
}
