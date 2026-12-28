//
//  ManagementTests.swift
//  PRISMTests
//
//  Abonnements, import de relevé, règles, clôture des périodes, charges fixes et contrats.
//

import Foundation
import Testing
@testable import PRISM

struct ManagementTests {

    private func flow(_ id: String, _ date: String, income: Bool = false, _ amount: Double, cat: String? = nil,
                      label: String? = nil, account: String = "cc") -> Flow {
        Flow(id: id, date: date, accountID: account, isIncome: income, amount: amount, category: cat,
             subcategory: nil, label: label, transferID: nil, cleared: false, note: nil, extra: [:])
    }

    private func emptyDatabase() -> Database {
        Database(export: ExportFile(format: "balance-export", version: 1, exportedAt: nil, today: nil, timeZone: nil, sheets: [:]), importedAt: "x")
    }

    @Test func labelKeysKeepOnlyTheName() {
        #expect(Labels.key("PRLV SEPA NETFLIX 202606") == "netflix")
        #expect(Labels.key("Carte 12/05 Café de la Gare x12") == "cafe la gare")
        #expect(Labels.key("VIR 4587") == "")
        #expect(Labels.normalized("  Électricité — EDF!  ") == "electricite edf")
        #expect(Labels.wordsIn("netflix", "netflix com"))
        #expect(!Labels.wordsIn("x", "netflix"))            // mot trop court
        #expect(!Labels.wordsIn("net", "netflix"))          // mot entier exigé
    }

    @Test func subscriptionsFollowRealPayments() {
        let netflix = Recurrence(id: "r1", kind: .expense, amount: 13.49, label: "Netflix", category: "Loisirs", subcategory: nil,
                                 accountID: "cc", destinationID: nil, frequency: "monthly", day: 5, start: "2026-01", end: nil, isActive: true)
        let gym = Recurrence(id: "r2", kind: .expense, amount: 30, label: "Salle de sport", category: "Sport", subcategory: nil,
                             accountID: "cc", destinationID: nil, frequency: "monthly", day: 1, start: "2026-01", end: nil, isActive: true)
        let salary = Recurrence(id: "r3", kind: .income, amount: 2400, label: "Salaire", category: nil, subcategory: nil,
                                accountID: "cc", destinationID: nil, frequency: "monthly", day: 28, start: "2026-01", end: nil, isActive: true)
        let flows = [
            flow("a", "2026-08-05", 13.49, label: "PRLV SEPA NETFLIX 202608"),
            flow("b", "2026-09-05", 13.49, label: "PRLV SEPA NETFLIX 202609"),
            flow("c", "2026-10-05", 14.99, label: "PRLV SEPA NETFLIX 202610"),
            flow("d", "2026-11-05", 14.99, label: "PRLV SEPA NETFLIX 202611"),
            flow("e", "2026-06-01", 30, label: "Salle de sport"),
            flow("f", "2026-11-06", 14.99, label: "PRLV SEPA NETFLIX 202611", account: "autre"),   // autre compte
            flow("g", "2026-11-07", 90, label: "Netflix cadeau")                                   // montant trop éloigné
        ]
        let list = Subscription.list(recurrences: [netflix, gym, salary], flows: flows, today: "2026-11-22")
        #expect(list.map { $0.id } == ["r2", "r1"])                   // par coût annuel ; le revenu n'en est pas
        let first = list[1]
        #expect(first.payments.map { $0.id } == ["a", "b", "c", "d"])
        #expect(abs((first.change?.difference ?? 0) - 1.5) < 0.001)
        #expect(first.change?.since == "2026-10-05")
        #expect(abs((first.change?.yearly ?? 0) - 18) < 0.001)
        #expect(!first.isStale)
        #expect(list[0].isStale)                                      // plus rien depuis juin
        #expect(list[0].change == nil)
        #expect(abs(first.annual - 161.88) < 0.001)
    }

    @Test func csvParsing() {
        #expect(CSVImport.delimiter(of: "Date;Libellé;Montant\n01/11/2026;A;1") == ";")
        #expect(CSVImport.delimiter(of: "date,label,amount") == ",")
        let rows = CSVImport.parse("a;\"b;c\";\"d \"\"e\"\"\"\r\n\r\n1;2;3\n", delimiter: ";")
        #expect(rows == [["a", "b;c", "d \"e\""], ["1", "2", "3"]])
        #expect(CSVImport.money("1 234,56 €") == 1234.56)
        #expect(CSVImport.money("-12.50") == -12.5)
        #expect(CSVImport.money("(45,00)") == -45)
        #expect(CSVImport.money("1,234.56") == 1234.56)
        #expect(CSVImport.money("1.234,56") == 1234.56)
        #expect(CSVImport.money("abc") == nil)
        #expect(CSVImport.money("") == nil)
        #expect(CSVImport.date("22/11/2026", today: "2026-11-22") == "2026-11-22")
        #expect(CSVImport.date("3.1.26", today: "2026-11-22") == "2026-01-03")
        #expect(CSVImport.date("05/11", today: "2026-11-22") == "2026-11-05")
        #expect(CSVImport.date("2026-10-31", today: "2026-11-22") == "2026-10-31")
        #expect(CSVImport.date("31/13/2026", today: "2026-11-22") == nil)
        let map = CSVImport.guess(headers: ["Date opération", "Libellé", "Débit", "Crédit"])
        #expect(map.date == 0)
        #expect(map.label == 1)
        #expect(map.debit == 2)
        #expect(map.credit == 3)
        #expect(map.amount == nil)
    }

    @Test func statementPreviewAppliesRulesAndSkipsDuplicates() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Compte courant","Courant",null,null,0,null,null],["la",null,"Livret A","Épargne",null,null,0,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Divers",null],["out","Alimentation","Courses"],["in","Revenus",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer"],"rows":[
            ["f1","2026-11-03","cc","out",42.5,"Alimentation","Courses","CB LIDL 0311",null]]},
          "Rules":{"columns":["id","match","cat","sub"],"rows":[["r1","lidl","Alimentation","Courses"]]}
        }}
        """
        var database = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        let csv = """
        Date;Libellé;Débit;Crédit;Compte
        03/11/2026;CB LIDL 0311;42,50;;
        04/11/2026;CB LIDL 0411;18,20;;
        05/11/2026;VIR SALAIRE;;2 400,00;
        06/11/2026;Retrait;60,00;;
        07/11/2026;Intérêts;;3,10;livret a
        08/11/2026;Ligne vide;;;
        """
        let preview = CSVImport.preview(text: csv, database: database, accountID: "cc", today: "2026-11-22")
        #expect(preview.rows.count == 5)
        #expect(preview.unreadable == 1)
        #expect(preview.duplicates == 1)                              // le Lidl du 3 existe déjà
        #expect(preview.fresh.count == 4)
        let lidl = preview.fresh[0]
        #expect(lidl.category == "Alimentation")
        #expect(lidl.subcategory == "Courses")
        #expect(!lidl.isIncome)
        #expect(lidl.amount == 18.2)
        #expect(preview.fresh[1].isIncome)
        #expect(preview.fresh[1].amount == 2400)
        #expect(preview.fresh[1].category == "Revenus")               // catégorie par défaut du sens
        #expect(preview.fresh[2].category == "Divers")
        #expect(preview.fresh[3].accountID == "la")                   // compte reconnu à son nom
        database.importRows(preview.fresh, now: "2026-11-22T10:00:00Z")
        #expect(database.flows.count == 5)
        #expect(database.flows.last?.extra["source"]?.text == "import")
        // Un second import du même fichier n'ajoute rien.
        #expect(CSVImport.preview(text: csv, database: database, accountID: "cc", today: "2026-11-22").fresh.isEmpty)
    }

    @Test func closedPeriodsAreLocked() throws {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[["cc",null,"Courant","Courant",null,null,0,null,null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer"],"rows":[
            ["f1","2026-10-10","cc","out",20,"Divers",null,"Octobre",null],["f2","2026-11-10","cc","out",30,"Divers",null,"Novembre",null]]},
          "Meta":{"columns":["key","value"],"rows":[["closed","[\\"2026-10-01\\"]"]]}
        }}
        """
        var database = Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
        #expect(database.closedPeriods == ["2026-10-01"])
        let ledger = Ledger(database: database, today: "2026-11-22")
        #expect(ledger.isLocked("2026-10-31"))
        #expect(!ledger.isLocked("2026-11-01"))
        #expect(ledger.isClosed(ledger.periods.previous(of: ledger.periods.current)))

        // Modifier une opération d'octobre, ou déplacer une opération vers octobre : refusé.
        let october = try #require(database.flow(id: "f1"))
        var draft = OperationDraft(flow: october, in: database)
        draft.amount = 25
        #expect(throws: (any Error).self) { try database.save(draft, now: "now") }
        let november = try #require(database.flow(id: "f2"))
        var moved = OperationDraft(flow: november, in: database)
        moved.date = "2026-10-15"
        #expect(throws: (any Error).self) { try database.save(moved, now: "now") }
        #expect(throws: (any Error).self) { try database.requireUnlocked(["2026-10-10"], today: "2026-11-22") }
        // Novembre reste modifiable.
        var free = OperationDraft(flow: november, in: database)
        free.amount = 35
        try database.save(free, now: "now")
        #expect(database.flow(id: "f2")?.amount == 35)
        // Rouvrir la période lève le verrou.
        database.setClosed("2026-10-01", false)
        #expect(database.closedPeriods.isEmpty)
        try database.save(draft, now: "now")
        #expect(database.flow(id: "f1")?.amount == 25)
        database.setClosed("2026-11-01", true)
        #expect(database.closedPeriods == ["2026-11-01"])
    }

    @Test func recurrencesContractsAndRulesAreSaved() throws {
        var database = emptyDatabase()
        var rent = Recurrence(id: "r1", kind: .expense, amount: 780, label: "Loyer", category: "Logement", subcategory: nil,
                              accountID: "cc", destinationID: nil, frequency: "monthly", day: 2, start: "2026-01", end: nil, isActive: true)
        database.saveRecurrence(rent)
        rent.amount = 800
        rent.isActive = false
        database.saveRecurrence(rent)
        #expect(database.recurrences.count == 1)
        #expect(database.recurrences.first?.amount == 800)
        #expect(database.recurrences.first?.isActive == false)
        #expect(database.recurrences.first?.category == "Logement")

        database.upsertRow(sheet: "Contracts", columns: ["id", "data", "savedAt"], id: "c1",
                           values: ["data": .string("{\"name\":\"Box\",\"end\":\"2027-03-31\",\"note\":\"à renégocier\",\"tacit\":true}")])
        var contract = try #require(database.contracts.first)
        contract.doneFor = "2027-03-31"
        contract.recurrenceID = "r1"
        database.saveContract(contract, now: "now")
        let saved = try #require(database.contracts.first)
        #expect(saved.doneFor == "2027-03-31")
        #expect(saved.recurrenceID == "r1")
        #expect(saved.renews)
        // La note, que PRISM n'affiche pas, n'est pas perdue.
        #expect(database.otherSheets["Contracts"]?.records.first?["data"]?.unwrapped["note"]?.text == "à renégocier")

        database.saveRule(Rule(id: "ru1", match: "LIDL", category: "Alimentation", subcategory: "Courses"))
        #expect(Rule.matching("cb lidl 0311", in: database.rules)?.category == "Alimentation")
        #expect(Rule.matching("carrefour", in: database.rules) == nil)

        database.addCategory(name: "Animaux", sub: nil, isIncome: false)
        database.addCategory(name: "Animaux", sub: "Vétérinaire", isIncome: false)
        database.addCategory(name: "Animaux", sub: "Vétérinaire", isIncome: false)
        #expect(database.categoryNames(isIncome: false) == ["Animaux"])
        #expect(database.subcategories(of: "Animaux", isIncome: false) == ["Vétérinaire"])

        var reserve = database.reserveConfig
        reserve.months = 12
        reserve.includesCash = true
        database.saveReserveConfig(reserve, now: "now")
        #expect(database.reserveConfig.months == 12)
        #expect(database.reserveConfig.includesCash)
        #expect(database.contracts.count == 1)                        // le réglage n'est pas un contrat

        database.saveGoal(id: "g1", name: "Vacances", target: 2000, accountID: nil, saved: 500)
        #expect(database.goals.first?.saved == 500)
    }
}

struct SuggestionTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,0,null,null],["la",null,"Livret","Épargne",null,null,0,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[
            ["out","Alimentation",null],["out","Alimentation","Courses"],["out","Alimentation","Restaurant"],["out","Santé",null],
            ["out","Épargne",null],["out","Épargne","Livret A"],["in","Revenus",null],["in","Revenus","Salaire"]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer"],"rows":[
            ["a","2026-10-01","cc","out",40,"Alimentation","Courses","CB Lidl 0110",null],
            ["b","2026-10-08","cc","out",35,"Alimentation","Courses","Lidl",null],
            ["c","2026-10-09","cc","out",18,"Alimentation","Restaurant","Lidl",null],
            ["d","2026-10-15","cc","out",22,"Alimentation","Courses","Lidl",null],
            ["e","2026-10-28","cc","in",2400,"Revenus","Salaire","Paie ACME",null],
            ["f","2026-10-29","cc","out",300,"Épargne","Livret A","Épargne mensuelle","t1"],
            ["g","2026-10-29","la","in",300,"Virement",null,"Épargne mensuelle","t1"],
            ["h","2026-10-30","cc","out",12,"Ancienne",null,"Tabac",null]]},
          "Rules":{"columns":["id","match","cat","sub"],"rows":[["r1","pharmacie","Santé",null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func categoryIsSuggestedFromRulesThenHistory() throws {
        let data = try database()
        // Une règle l'emporte.
        #expect(data.suggestion(label: "Pharmacie du centre", kind: .expense) == CategorySuggestion(category: "Santé", subcategory: nil, count: 0, isRule: true))
        // L'historique : trois opérations « Lidl » classées en courses (dont « CB Lidl 0110 »), une au restaurant.
        let lidl = try #require(data.suggestion(label: "lidl", kind: .expense))
        #expect(lidl.title == "Alimentation › Courses")
        #expect(lidl.count == 3)
        #expect(!lidl.isRule)
        // Libellé contenu dans un plus long : proposé aussi.
        #expect(data.suggestion(label: "CB Lidl", kind: .expense)?.subcategory == "Courses")
        // Le sens compte : un revenu ne reçoit pas une catégorie de dépense.
        #expect(data.suggestion(label: "Lidl", kind: .income) == nil)
        #expect(data.suggestion(label: "paie acme", kind: .income)?.title == "Revenus › Salaire")
        // Trop court, inconnu, ou catégorie disparue du référentiel : rien.
        #expect(data.suggestion(label: "li", kind: .expense) == nil)
        #expect(data.suggestion(label: "Boulangerie", kind: .expense) == nil)
        #expect(data.suggestion(label: "Tabac", kind: .expense) == nil)
        // Virement : d'après les virements déjà rangés dans le budget.
        #expect(data.suggestion(label: "Épargne mensuelle", kind: .transfer)?.title == "Épargne › Livret A")
        #expect(data.suggestion(label: "Lidl", kind: .transfer) == nil)
    }

    @Test func categorizedTransferCountsInTheBudgetOnly() throws {
        var data = try database()
        // Nouveau virement rangé dans le budget.
        var draft = OperationDraft(kind: .transfer, date: "2026-11-05", accountID: "cc")
        draft.destinationID = "la"
        draft.amount = 200
        draft.category = "Épargne"
        draft.subcategory = "Livret A"
        try data.save(draft, now: "now")
        let out = try #require(data.flows.first { $0.date == "2026-11-05" && !$0.isIncome })
        let into = try #require(data.flows.first { $0.date == "2026-11-05" && $0.isIncome })
        #expect(out.category == "Épargne")
        #expect(out.subcategory == "Livret A")
        #expect(into.category == "Virement")
        #expect(out.isTransfer)
        // La fiche le relit ; depuis un compte d'épargne, la catégorie est ignorée.
        #expect(OperationDraft(flow: out, in: data).category == "Épargne")
        var back = OperationDraft(kind: .transfer, date: "2026-11-06", accountID: "la")
        back.destinationID = "cc"
        back.amount = 50
        back.category = "Épargne"
        try data.save(back, now: "now")
        #expect(data.flows.first { $0.date == "2026-11-06" && !$0.isIncome }?.category == "Virement")

        try data.saveBudget(key: "2026-11-01", income: nil, lines: [
            BudgetLine(id: "e", category: "Épargne", subcategory: nil, isWeekly: false, amount: 300)], now: "now")
        let ledger = Ledger(database: data, today: "2026-11-22")
        let period = ledger.periods.current
        // Dans le budget : une dépense de 200 € sur l'enveloppe Épargne.
        #expect(ledger.budgetReport(of: period).rows.first?.spent == 200)
        // Ailleurs : toujours un virement, neutre pour le bilan de la période.
        #expect(ledger.summary(of: period).expenses == 0)
    }

    @Test func severalOperationsAreDeletedTogether() throws {
        var data = Database.empty(today: "2026-11-28")
        data.addFirstAccount(name: "Courant", bank: "", balance: 1000)
        let account = try #require(data.accounts.first?.id)
        var second = Database.empty(today: "2026-11-28")
        second.addFirstAccount(name: "Livret", bank: "", balance: 0)
        data.accounts.append(try #require(second.accounts.first))
        let savings = try #require(data.accounts.last?.id)
        func expense(_ amount: Double, _ date: String) throws {
            var draft = OperationDraft(kind: .expense, date: date, accountID: account)
            draft.amount = amount
            draft.label = "Dépense " + String(amount)
            try data.save(draft, now: "n")
        }
        try expense(10, "2026-11-02")
        try expense(20, "2026-11-03")
        try expense(30, "2026-11-04")
        try expense(40, "2026-10-15")
        var transfer = OperationDraft(kind: .transfer, date: "2026-11-05", accountID: account)
        transfer.destinationID = savings
        transfer.amount = 100
        try data.save(transfer, now: "n")
        #expect(data.flows.count == 6)
        let ten = try #require(data.flows.first { $0.amount == 10 }?.id)
        let twenty = try #require(data.flows.first { $0.amount == 20 }?.id)
        let arriving = try #require(data.flows.first { $0.isTransfer && $0.isIncome }?.id)
        // Deux dépenses et une seule écriture du virement : le virement part en entier et compte pour une opération.
        #expect(try data.deleteFlows([ten, twenty, arriving, "inconnu"]) == 3)
        #expect(data.flows.map { $0.amount }.sorted() == [30, 40])
        #expect(try data.deleteFlows([]) == 0 && data.deleteFlows(["inconnu"]) == 0)
        // Tout ou rien : une opération d'une période clôturée bloque toute la suppression.
        data.setClosed(Period(start: "2026-10-01", end: "2026-10-31", mode: .calendar), true)
        let rest = Set(data.flows.map { $0.id })
        #expect(throws: (any Error).self) { try data.deleteFlows(rest) }
        #expect(data.flows.count == 2)
        let thirty = try #require(data.flows.first { $0.amount == 30 }?.id)
        #expect(try data.deleteFlows([thirty]) == 1)
        #expect(data.flows.map { $0.amount } == [40])
    }
}
