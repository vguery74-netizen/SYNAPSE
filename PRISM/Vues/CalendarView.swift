//
//  CalendarView.swift
//  PRISM
//
//  Calendrier du mois : les opérations de chaque jour, et ce qui est attendu
//  (charges fixes à venir, échéances et dates limites des contrats).
//

import Foundation
import SwiftUI

struct CalendarView: View {
    var ledger: Ledger
    @State private var month: String?
    @State private var selected: String?

    private static let weekdays = ["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)

    private func figures(_ calendar: CalendarMonth) -> some View {
        var income = 0.0, spent = 0.0, expected = 0.0, count = 0
        for day in calendar.days {
            for flow in day.flows where !flow.isTransfer {
                if flow.isIncome { income += flow.amount } else { spent += flow.amount }
            }
            for event in day.events where event.isExpected {
                count += 1
                if let amount = event.amount, amount < 0 { expected -= amount }
            }
        }
        let net: Double = income - spent
        return SpanGrid(spacing: 12) {
            KeyFigure(title: "Entrées", value: Formats.euros(income), note: "hors virements", color: .green).gridSpan(3)
            KeyFigure(title: "Sorties", value: Formats.euros(spent), note: "hors virements").gridSpan(3)
            KeyFigure(title: "Solde de la période", value: Formats.signedEuros(net), note: "entrées moins sorties",
                      color: net < -0.004 ? Color.red : Color.primary).gridSpan(3)
            KeyFigure(title: "Encore attendu", value: String(count), note: Formats.euros(expected) + " de charges fixes à sortir",
                      color: count > 0 ? Color.orange : Color.primary).gridSpan(3)
        }
    }

    private func header(_ shown: String) -> some View {
        HStack(spacing: 8) {
            Button { month = Dates.addMonths(shown, -1); selected = nil } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Période précédente")
            Button { month = Dates.addMonths(shown, 1); selected = nil } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Période suivante")
            if month != nil {
                Button("Période en cours") { month = nil; selected = nil }
            }
        }
        .buttonStyle(.borderless)
    }

    var body: some View {
        // Le calendrier suit le découpage choisi : il montre les jours de la période qui porte ce mois.
        let shown: String = month ?? ledger.currentMonth
        let period: Period = ledger.periods.period(forMonth: shown)
        let calendar: CalendarMonth = ledger.calendar(of: period)
        let title: String = period.mode == .calendar ? Formats.monthLabel(shown).capitalized
            : period.label.prefix(1).uppercased() + String(period.label.dropFirst())
        let focus: CalendarDay? = calendar.days.first { $0.date == (selected ?? ledger.today) }

        HStack(spacing: 0) {
            ScreenScroll {
                figures(calendar)
                Card(title: title) {
                    header(shown)
                } content: {
                    LazyVGrid(columns: columns, spacing: 5) {
                        ForEach(0..<7, id: \.self) { index in
                            Text(CalendarView.weekdays[index])
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(0..<calendar.leadingBlanks, id: \.self) { _ in
                            Color.clear.frame(height: 74)
                        }
                        ForEach(calendar.days) { day in
                            Button {
                                selected = day.date
                            } label: {
                                DayCell(day: day, isToday: day.date == ledger.today, isSelected: day.date == focus?.date)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 14) {
                        HStack(spacing: 5) {
                            Circle().fill(Color.orange).frame(width: 7, height: 7)
                            Text("Échéance attendue : charge fixe pas encore passée, échéance ou date limite d'un contrat. Le calendrier suit vos périodes : il va du premier au dernier jour de chacune.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let focus {
                Divider()
                DayPane(ledger: ledger, day: focus)
            }
        }
        .navigationTitle("Calendrier")
    }
}

/// Le détail d'un jour : ce qui est attendu, puis ce qui est passé.
struct DayPane: View {
    var ledger: Ledger
    var day: CalendarDay

    var body: some View {
        let count: Int = day.flows.count
        let subtitle: String = count == 0 ? "aucune opération" : (count == 1 ? "1 opération" : "\(count) opérations") + " · " + Formats.signedEuros(day.net)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(Formats.longDay(day.date).capitalized).font(.title3.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                if day.flows.isEmpty && day.events.isEmpty {
                    Text("Rien ce jour-là.").font(.callout).foregroundStyle(.secondary)
                }
                if !day.events.isEmpty {
                    PaneHeading(text: "Attendu")
                    ForEach(day.events) { event in
                        HStack(spacing: 8) {
                            IconChip(symbol: "clock", tone: .warn)
                            Text(event.label).lineLimit(2)
                            Spacer(minLength: 8)
                            if let amount = event.amount {
                                Text(Formats.signedEuros(amount)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !day.flows.isEmpty {
                    PaneHeading(text: "Opérations")
                    ForEach(day.flows) { flow in
                        CompactRow(title: flow.label ?? flow.category ?? "Opération",
                                   detail: (flow.category.map { $0 + " · " } ?? "") + (ledger.accountName(flow.accountID) ?? ""),
                                   amount: Formats.signedEuros(flow.signedAmount), isPositive: flow.isIncome)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 310)
        .background(.background)
    }
}

struct DayCell: View {
    var day: CalendarDay
    var isToday: Bool
    var isSelected: Bool

    var body: some View {
        let number: Int = Int(day.date.suffix(2)) ?? 0
        let net: Double = day.net
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(String(number))
                    .font(.callout)
                    .fontWeight(isToday ? .bold : .regular)
                    .foregroundStyle(isToday ? Color.accentColor : Color.primary)
                Spacer(minLength: 0)
                if !day.events.isEmpty {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel("Échéance attendue")
                }
            }
            if let event = day.events.first {
                Text(day.events.count > 1 ? event.label + " +\(day.events.count - 1)" : event.label)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if !day.flows.isEmpty {
                Text(abs(net) > 0.004 ? Formats.signedEuros(net) : "\(day.flows.count) op.")
                    .font(.caption)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(net > 0.004 ? Color.green : Color.secondary)
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected || isToday ? Color.accentColor : Color.clear, lineWidth: isSelected ? 1.5 : 1))
        .contentShape(Rectangle())
    }
}
