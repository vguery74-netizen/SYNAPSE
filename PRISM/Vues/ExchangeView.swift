//
//  ExchangeView.swift
//  PRISM
//
//  Ce qui sort de PRISM sous forme de fichier : le document texte à
//  enregistrer (CSV, page HTML) et la fenêtre du bilan annuel.
//

import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Un fichier texte à enregistrer là où l'on veut.
nonisolated struct TextFile: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText, .html, .plainText] }
    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// Le bilan d'une année : ses chiffres, et la page à imprimer ou à enregistrer.
struct YearReportSheet: View {
    var ledger: Ledger
    @State private var year: String
    @State private var isSaving = false
    @State private var file: TextFile?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(ledger: Ledger) {
        self.ledger = ledger
        let years: [String] = ledger.reportYears
        let current: String = String(ledger.currentMonth.prefix(4))
        // L'année écoulée d'abord : c'est d'elle que l'on fait le bilan.
        let previous: String = String((Int(current) ?? 2000) - 1)
        _year = State(initialValue: years.contains(previous) ? previous : (years.first ?? current))
    }

    /// La page contient les vrais montants, même s'ils sont masqués à l'écran : elle est faite pour être imprimée.
    private func page(_ report: YearReport) -> String {
        let locale = Locale(identifier: "fr_FR")
        return report.html(monthLabel: { Formats.monthLabel($0).capitalized }, dayLabel: { Formats.day($0) },
                           euros: { $0.formatted(.currency(code: "EUR").locale(locale)) })
    }

    private func openForPrinting(_ report: YearReport) {
        let url: URL = FileManager.default.temporaryDirectory.appendingPathComponent("PRISM-Bilan-" + report.year + ".html")
        do {
            try Data(page(report).utf8).write(to: url, options: .atomic)
            if NSWorkspace.shared.open(url) {
                problem = nil
            } else {
                problem = "La page n'a pas pu s'ouvrir : utilisez « Enregistrer… », puis ouvrez le fichier."
            }
        } catch {
            problem = "La page n'a pas pu être préparée : " + error.localizedDescription
        }
    }

    var body: some View {
        let years: [String] = ledger.reportYears
        let report = ledger.yearReport(year)
        let rate: String = report.savingsRate.map { "\(Int(($0 * 100).rounded())) %" } ?? "—"
        let span: String = report.isPartial ? "\(report.months.count) mois à ce jour" : "année complète"
        let top: [CategoryTotal] = Array(report.categories.prefix(6))
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Bilan annuel").font(.title3).fontWeight(.semibold)
                Spacer()
                Picker("Année", selection: $year) {
                    ForEach(years, id: \.self) { entry in
                        Text(entry).tag(entry)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
            }
            if years.isEmpty {
                Text("Aucune opération : rien à résumer pour l'instant.").foregroundStyle(.secondary)
            } else {
                SpanGrid(spacing: 10) {
                    KeyFigure(title: "Revenus", value: Formats.euros(report.income), note: span).gridSpan(4)
                    KeyFigure(title: "Dépenses", value: Formats.euros(report.expenses),
                              note: Formats.euros(report.averageExpenses) + " par mois").gridSpan(4)
                    KeyFigure(title: "Mis de côté", value: Formats.euros(report.saved), note: "taux d'épargne " + rate,
                              color: report.saved < -0.004 ? Color.red : Color.primary).gridSpan(4)
                }
                VStack(spacing: 0) {
                    ForEach(top) { entry in
                        if entry.id != top.first?.id { Divider() }
                        CompactRow(title: entry.name, detail: "", amount: Formats.euros(entry.amount))
                    }
                }
                Text("La page à imprimer détaille les douze mois, toutes les catégories et les plus grosses dépenses. Elle contient les montants, même masqués à l'écran, et reste sur ce Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("Fermer") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Enregistrer…") {
                    file = TextFile(text: page(report))
                    isSaving = true
                }
                .disabled(years.isEmpty)
                Button("Ouvrir pour imprimer") { openForPrinting(report) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(years.isEmpty)
                    .help("Ouvre la page dans le navigateur : ⌘P l'imprime ou l'enregistre en PDF")
            }
        }
        .padding(20)
        .frame(width: 560)
        .fileExporter(isPresented: $isSaving, document: file, contentType: .html, defaultFilename: "PRISM-Bilan-" + year) { result in
            if case .failure(let error) = result { problem = error.localizedDescription }
        }
    }
}

/// Dans l'import d'un relevé : quelle colonne du fichier porte quoi.
struct ColumnPicker: View {
    var title: String
    var headers: [String]
    @Binding var column: Int?

    var body: some View {
        Picker(title, selection: $column) {
            Text("Aucune").tag(Int?.none)
            ForEach(Array(headers.enumerated()), id: \.offset) { entry in
                Text(entry.element.isEmpty ? "Colonne \(entry.offset + 1)" : entry.element).tag(Int?.some(entry.offset))
            }
        }
    }
}
