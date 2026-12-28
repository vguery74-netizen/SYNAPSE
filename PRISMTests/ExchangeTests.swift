//
//  ExchangeTests.swift
//  PRISMTests
//
//  Format de relevé retenu, export CSV, bilan annuel.
//

import Foundation
import Testing
@testable import PRISM

struct ExchangeTests {

    private func database() throws -> Database {
        let json = """
        {"format":"balance-export","version":1,"sheets":{
          "Accounts":{"columns":["id","bank","name","type","class","assetType","start","real","value"],"rows":[
            ["cc",null,"Courant","Courant",null,null,3000,null,null],["la",null,"Livret","Épargne",null,null,0,null,null]]},
          "Categories":{"columns":["direction","cat","sub"],"rows":[["out","Courses",null],["out","Loisirs",null],["in","Salaire",null]]},
          "Flows":{"columns":["id","date","account","type","amount","cat","sub","label","transfer","cleared","note"],"rows":[
            ["f1","2026-01-28","cc","in",2400,"Salaire",null,"Paie",null,true,null],
            ["f2","2026-01-10","cc","out",300.5,"Courses",null,"Marché; bio",null,true,"dit \\"frais\\""],
            ["f3","2026-02-12","cc","out",1200,"Loisirs","Voyage","Billets",null,false,null],
            ["f4","2026-02-15","cc","out",200,null,null,"Épargne","t1",true,null],
            ["f5","2026-02-15","la","in",200,null,null,"Épargne","t1",true,null],
            ["f6","2025-12-20","cc","out",50,"Courses",null,"Noël",null,true,null]]}
        }}
        """
        return Database(export: try JSONDecoder().decode(ExportFile.self, from: Data(json.utf8)), importedAt: "x")
    }

    @Test func aStatementFormatIsRememberedByItsHeaders() throws {
        var data = try database()
        let text = "Jour;Détail;Sortie;Entrée\n05/03/2026;Boulangerie;4,20;\n06/03/2026;Remboursement;;15,00\n"
        let headers = CSVImport.headers(of: text)
        #expect(headers == ["Jour", "Détail", "Sortie", "Entrée"])
        // Rien n'est reconnu à ces en-têtes : aucune ligne lisible.
        #expect(CSVImport.preview(text: text, database: data, accountID: "cc", today: "2026-03-10").rows.isEmpty)
        let mapping = CSVImport.Mapping(date: 0, label: 1, amount: nil, debit: 2, credit: 3, category: nil, account: nil)
        let preview = CSVImport.preview(text: text, database: data, accountID: "cc", today: "2026-03-10", mapping: mapping)
        #expect(preview.rows.map { $0.date } == ["2026-03-05", "2026-03-06"] && preview.rows.map { $0.isIncome } == [false, true])
        #expect(preview.rows.first?.amount == 4.2 && preview.rows.first?.label == "Boulangerie")
        // Retenu, il est retrouvé à la casse et aux accents près, avec son compte.
        data.saveCSVFormat(headers: headers, mapping: mapping, accountID: "cc", now: "2026-03-10T10:00:00Z")
        let found = try #require(data.csvFormat(for: ["JOUR", "detail", "Sortie", "Entree"]))
        #expect(found.mapping == mapping && found.accountID == "cc" && found.name == "Jour, Détail, Sortie, Entrée")
        #expect(data.csvFormat(for: ["Date", "Libellé"]) == nil)
        // Le retenir de nouveau le remplace ; le retirer l'oublie.
        var other = mapping
        other.label = 0
        data.saveCSVFormat(headers: headers, mapping: other, accountID: "la", now: "2026-03-11T10:00:00Z")
        #expect(data.csvFormats.count == 1 && data.csvFormats.first?.accountID == "la")
        data.deleteCSVFormat(id: found.id)
        #expect(data.csvFormats.isEmpty)
    }

    @Test func operationsExportToCSVAndComeBack() throws {
        let data = try database()
        let ledger = Ledger(database: data, today: "2026-03-10")
        let text = CSVExport.operations(data.flows.filter { $0.id == "f2" || $0.id == "f1" || $0.id == "f4" }) { ledger.accountName($0) }
        let lines = text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: "\r\n")
        #expect(lines.first == "Date;Libellé;Catégorie;Sous-catégorie;Compte;Montant;Pointée;Note")
        #expect(lines.contains("28/01/2026;Paie;Salaire;;Courant;2400,00;oui;"))
        #expect(lines.contains("10/01/2026;\"Marché; bio\";Courses;;Courant;-300,50;oui;\"dit \"\"frais\"\"\""))
        #expect(lines.contains("15/02/2026;Épargne;Virement;;Courant;-200,00;oui;"))
        #expect(CSVExport.amount(-0.5) == "-0,50" && CSVExport.amount(1234.567) == "1234,57" && CSVExport.amount(0) == "0,00")
        #expect(CSVExport.fileName(title: "Du 1er au 30 nov.", today: "2026-11-29") == "PRISM-Du-1er-au-30-nov-2026-11-29")
        // L'export se relit : les mêmes opérations sont reconnues comme déjà présentes.
        let back = CSVImport.preview(text: text, database: data, accountID: "cc", today: "2026-03-10")
        #expect(back.rows.count == 3 && back.duplicates == 3 && back.unreadable == 0)
        #expect(back.rows.first { $0.label == "Marché; bio" }?.amount == 300.5)
    }

    @Test func yearReportAddsUpTheYear() throws {
        let data = try database()
        let ledger = Ledger(database: data, today: "2026-03-10")
        #expect(YearReport.years(flows: ledger.householdFlows, today: "2026-03-10") == ["2026", "2025"])
        let report = YearReport(year: "2026", flows: ledger.householdFlows, today: "2026-03-10")
        #expect(report.months.map { $0.month } == ["2026-01", "2026-02", "2026-03"] && report.isPartial)
        #expect(report.income == 2400 && report.expenses == 1500.5 && report.saved == 899.5)
        #expect(report.categories.map { $0.name } == ["Loisirs", "Courses"] && report.incomes.map { $0.name } == ["Salaire"])
        // Le virement n'est ni une dépense ni un revenu.
        #expect(report.largest.map { $0.id } == ["f3", "f2"])
        let last = YearReport(year: "2025", flows: ledger.householdFlows, today: "2026-03-10")
        #expect(last.months.count == 12 && !last.isPartial && last.expenses == 50 && last.savingsRate == nil)
        let html = report.html(monthLabel: { $0 }, dayLabel: { $0 }, euros: { String(Int($0)) + " EUR" })
        #expect(html.hasPrefix("<!DOCTYPE html>") && html.contains("<h1>Bilan 2026</h1>") && html.contains("Billets") && html.contains("2400 EUR"))
        #expect(!html.contains("http") && YearReport.escape("a<b & \"c\"") == "a&lt;b &amp; &quot;c&quot;")
    }
}
