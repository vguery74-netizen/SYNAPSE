//
//  Parts.swift
//  BOURSE
//
//  Les pièces communes des écrans de Bourse.
//

import Charts
import Foundation
import SwiftUI

/// Les rubriques, dans l'ordre de la barre latérale.
enum BourseSection: String, CaseIterable, Identifiable {
    case summary, portfolio, performance, allocation, dividends, gains, markets, alerts, plans, reinforce, importer, accounts
    var id: String { rawValue }

    var title: String {
        switch self {
        case .summary: return "Synthèse"
        case .portfolio: return "Portefeuille"
        case .performance: return "Performance et risque"
        case .allocation: return "Répartition"
        case .dividends: return "Dividendes"
        case .gains: return "Plus-values"
        case .markets: return "Marchés et signaux"
        case .alerts: return "Alertes"
        case .plans: return "Plans de position"
        case .reinforce: return "Placer un versement"
        case .importer: return "Importer un relevé"
        case .accounts: return "Comptes et contrôle"
        }
    }

    var symbol: String {
        switch self {
        case .summary: return "square.grid.2x2"
        case .portfolio: return "briefcase"
        case .performance: return "chart.line.uptrend.xyaxis"
        case .allocation: return "chart.pie"
        case .dividends: return "banknote"
        case .gains: return "percent"
        case .markets: return "globe.europe.africa"
        case .alerts: return "bell"
        case .plans: return "scope"
        case .reinforce: return "plus.forwardslash.minus"
        case .importer: return "square.and.arrow.down"
        case .accounts: return "checklist"
        }
    }

    static let wealth: [BourseSection] = [.summary, .portfolio, .performance, .allocation, .dividends, .gains]
    static let trading: [BourseSection] = [.markets, .alerts, .plans, .reinforce]
    static let data: [BourseSection] = [.importer, .accounts]
    /// Les rubriques où l'on peut ne regarder qu'un compte.
    var isScoped: Bool { [.summary, .performance, .allocation, .dividends, .gains, .plans, .reinforce].contains(self) }
}

enum Look {
    static func percent(_ value: Double?, signed: Bool = true) -> String {
        guard let value, value.isFinite else { return "—" }
        let rounded: Double = (abs(value) * 1000).rounded() / 10
        var sign: String = ""
        if rounded > 0 { sign = value < 0 ? "−" : (signed ? "+" : "") }
        return sign + Formats.decimal(rounded) + " %"
    }

    /// Un écart entre deux rendements.
    static func points(_ value: Double?) -> String {
        guard value != nil else { return "—" }
        return percent(value).replacingOccurrences(of: " %", with: " pts")
    }

    static func color(_ value: Double?) -> Color {
        guard let value, abs(value) > 0.00004 else { return .primary }
        return value > 0 ? .green : .red
    }

    static func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return Formats.decimal(value)
    }

    /// Une seule valeur par pixel environ : une courbe de vingt ans reste fluide.
    static func thinned<T>(_ list: [T], to count: Int = 700) -> [T] {
        guard list.count > count, count > 1 else { return list }
        let step: Double = Double(list.count - 1) / Double(count - 1)
        return (0..<count).map { list[Int((Double($0) * step).rounded())] }
    }
}

/// Une ligne « intitulé, valeur », avec une explication au besoin.
struct FactRow: View {
    var title: String
    var value: String
    var help: String = ""
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                Spacer(minLength: 12)
                Text(value).fontWeight(.medium).monospacedDigit().foregroundStyle(color)
            }
            if !help.isEmpty {
                Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
    }
}

struct Notice: View {
    var text: String
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct SeriesPoint: Identifiable {
    var series: String
    var date: Date
    var value: Double
    var id: String { series + String(date.timeIntervalSince1970) }

    static func make(_ series: String, _ points: [QuotePoint]) -> [SeriesPoint] {
        Look.thinned(points).compactMap { point in
            Formats.date(fromISO: point.date).map { SeriesPoint(series: series, date: $0, value: point.price) }
        }
    }
}

/// Une ou deux courbes dans le temps, avec la valeur du jour survolé.
struct TimeChart: View {
    var points: [SeriesPoint]
    var colors: KeyValuePairs<String, Color>
    var height: CGFloat = 260
    var label: String
    var format: (Double) -> String
    var showsAxis = true
    @State private var hovered: Date?

    private var nearest: [SeriesPoint] {
        guard let hovered else { return [] }
        var best: [String: SeriesPoint] = [:]
        for point in points {
            let gap: Double = abs(point.date.timeIntervalSince(hovered))
            if let current = best[point.series], abs(current.date.timeIntervalSince(hovered)) <= gap { continue }
            best[point.series] = point
        }
        return best.values.sorted { $0.series < $1.series }
    }

    private var caption: String {
        let found: [SeriesPoint] = nearest
        guard let first = found.first else { return " " }
        let day: String = Formats.day(Formats.iso(from: first.date))
        return day + " : " + found.map { $0.series + " " + format($0.value) }.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            chart
        }
    }

    private var chart: some View {
        Chart {
            ForEach(points) { point in
                LineMark(x: .value("Date", point.date), y: .value("Valeur", point.value), series: .value("Courbe", point.series))
                    .foregroundStyle(by: .value("Courbe", point.series))
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
            if let hovered {
                RuleMark(x: .value("Date", hovered)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartForegroundStyleScale(colors)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis(showsAxis ? .automatic : .hidden)
        .chartXSelection(value: $hovered)
        .frame(height: height)
        .accessibilityLabel(label)
    }
}

/// Une barre horizontale : nom, part, valeur.
struct ShareRow: View {
    var name: String
    var share: Double
    var value: String
    var note: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).lineLimit(1)
                if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
                Spacer(minLength: 8)
                Text(value).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Text(Look.percent(share, signed: false)).monospacedDigit().frame(width: 64, alignment: .trailing)
            }
            ThinBar(ratio: share)
        }
        .padding(.vertical, 3)
    }
}

/// Recherche d'un titre par son nom, son code ou son ISIN, auprès de la source des cours.
struct SymbolField: View {
    var prompt: String
    /// Ce qui est cherché d'emblée.
    var initial: String = ""
    var onPick: (SymbolMatch) -> Void
    @State private var text = ""
    @State private var matches: [SymbolMatch] = []
    @State private var isSearching = false
    @State private var note: String?

    private func search() async {
        let wanted: String = text.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty, !isSearching else { return }
        isSearching = true
        note = nil
        do {
            matches = try await SymbolSearch.find(wanted)
            if matches.isEmpty { note = "Aucun titre trouvé pour « " + wanted + " »." }
        } catch {
            matches = []
            note = "Recherche impossible : " + error.localizedDescription
        }
        isSearching = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(prompt, text: $text).textFieldStyle(.roundedBorder).onSubmit { Task { await search() } }
                Button(isSearching ? "Recherche…" : "Chercher") { Task { await search() } }.disabled(isSearching)
            }
            ForEach(matches) { match in
                Button { onPick(match) } label: {
                    HStack {
                        Text(match.name).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(match.symbol + ", " + match.exchange).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let note { Notice(text: note) }
        }
        .onAppear { if text.isEmpty { text = initial } }
    }
}
