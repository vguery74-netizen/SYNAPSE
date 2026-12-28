//
//  AnalysisView.swift
//  PRISM
//
//  Analyse : revenus et dépenses mois par mois, taux d'épargne, et dépenses par
//  catégorie comparées à la durée précédente.
//

import Charts
import Foundation
import SwiftUI

struct AnalysisBar: Identifiable {
    var month: Date
    var series: String
    var amount: Double
    var id: String { series + "|" + String(month.timeIntervalSince1970) }
}

struct AnalysisView: View {
    var ledger: Ledger
    @State private var count = 6
    @State private var showsYearReport = false

    private func bars(_ analysis: Analysis) -> [AnalysisBar] {
        analysis.months.flatMap { entry -> [AnalysisBar] in
            guard let date = Formats.date(fromISO: entry.month + "-01") else { return [] }
            return [AnalysisBar(month: date, series: "Revenus", amount: entry.income),
                    AnalysisBar(month: date, series: "Dépenses", amount: entry.expenses)]
        }
    }

    private func percent(_ value: Double) -> String {
        (value > 0 ? "+" : (value < 0 ? "−" : "")) + String(Int((abs(value) * 100).rounded())) + " %"
    }

    var body: some View {
        let analysis = ledger.analysis(count: count)
        let saved: Double = analysis.averageIncome - analysis.averageExpenses
        let rate: String = analysis.savingsRate.map { "\(Int(($0 * 100).rounded())) %" } ?? "—"
        let analysed: Int = analysis.months.count
        let top: Double = analysis.categories.map { $0.total }.max() ?? 0
        let scale: Double = analysis.months.map { max($0.income, $0.expenses) }.max() ?? 0

        ScreenScroll {
            SpanGrid(spacing: 12) {
                KeyFigure(title: "Revenus moyens", value: Formats.euros(analysis.averageIncome), note: "par mois", color: .green).gridSpan(3)
                KeyFigure(title: "Dépenses moyennes", value: Formats.euros(analysis.averageExpenses), note: "par mois").gridSpan(3)
                KeyFigure(title: "Mis de côté", value: Formats.signedEuros(saved), note: "en moyenne par mois",
                          color: saved < -0.004 ? Color.red : Color.primary).gridSpan(3)
                KeyFigure(title: "Taux d'épargne", value: rate, note: analysed == 1 ? "sur 1 mois complet" : "sur \(analysed) mois complets").gridSpan(3)
            }
            Card(title: "Revenus et dépenses") {
                Picker("Durée", selection: $count) {
                    Text("3 mois").tag(3)
                    Text("6 mois").tag(6)
                    Text("12 mois").tag(12)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            } content: {
                if analysis.months.isEmpty {
                    Text("Il faut au moins un mois complet d'opérations.")
                        .foregroundStyle(.secondary)
                } else {
                    Chart(bars(analysis)) { bar in
                        BarMark(x: .value("Mois", bar.month, unit: .month), y: .value("Montant", bar.amount), width: .ratio(0.7))
                            .foregroundStyle(by: .value("Nature", bar.series))
                            .position(by: .value("Nature", bar.series))
                            .cornerRadius(4)
                    }
                    .chartForegroundStyleScale(["Revenus": Color.green, "Dépenses": Color.accentColor])
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month)) { _ in
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    }
                    .frame(height: 230)
                    .accessibilityLabel("Revenus et dépenses par mois")
                    if let best = analysis.best, let worst = analysis.worst, analysed > 1 {
                        HStack(spacing: 8) {
                            Pill(text: "meilleur mois : " + Formats.monthLabel(best.month) + ", " + Formats.signedEuros(best.net), tone: .good)
                            Pill(text: "le plus lourd : " + Formats.monthLabel(worst.month) + ", " + Formats.signedEuros(worst.net), tone: .warn)
                        }
                    }
                }
                Text("Mois civils complets seulement : le mois en cours n'est pas compté.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            SpanGrid(spacing: 14) {
                Card(title: "Dépenses par catégorie") {
                    Text("par rapport aux \(count) mois précédents").font(.caption).foregroundStyle(.secondary)
                } content: {
                    if analysis.categories.isEmpty {
                        Text("Aucune dépense sur la période.").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(analysis.categories) { category in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(category.name).lineLimit(1)
                                if let change = category.change, abs(change) >= 0.05 {
                                    Pill(text: percent(change), tone: change > 0 ? .warn : .good)
                                }
                                Spacer(minLength: 8)
                                Text(Formats.euros(category.monthly) + " par mois").font(.caption).foregroundStyle(.secondary)
                                Text(Formats.euros(category.total)).monospacedDigit().frame(width: 96, alignment: .trailing)
                            }
                            ThinBar(ratio: top > 0 ? category.total / top : 0, color: CategoryTint.color(for: category.name))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .gridSpan(7)
                Card(title: "Mois par mois") {
                    Text("revenus, dépenses, solde").font(.caption).foregroundStyle(.secondary)
                } content: {
                    ForEach(analysis.months.reversed()) { entry in
                        HStack(spacing: 10) {
                            Text(Formats.monthLabel(entry.month)).frame(width: 78, alignment: .leading)
                            VStack(spacing: 3) {
                                ThinBar(ratio: scale > 0 ? entry.income / scale : 0, color: .green)
                                ThinBar(ratio: scale > 0 ? entry.expenses / scale : 0)
                            }
                            Text(Formats.signedEuros(entry.net))
                                .monospacedDigit()
                                .foregroundStyle(entry.net < -0.004 ? Color.red : Color.primary)
                                .frame(width: 96, alignment: .trailing)
                        }
                        .padding(.vertical, 3)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Formats.monthLabel(entry.month) + " : revenus " + Formats.euros(entry.income) + ", dépenses " + Formats.euros(entry.expenses))
                    }
                }
                .gridSpan(5)
            }
        }
        .navigationTitle("Analyse")
        .toolbar {
            ToolbarItem {
                Button {
                    showsYearReport = true
                } label: {
                    Label("Bilan annuel", systemImage: "doc.text")
                }
                .help("Le bilan d'une année, à imprimer ou à enregistrer")
            }
        }
        .sheet(isPresented: $showsYearReport) {
            YearReportSheet(ledger: ledger)
        }
    }
}
