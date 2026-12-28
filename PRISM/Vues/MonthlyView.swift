//
//  MonthlyView.swift
//  PRISM
//
//  Les gestes du mois : le rappel du versement au compte commun sur l'Accueil,
//  la saisie groupée des charges fixes en attente, et le contrôle avant clôture.
//

import Foundation
import SwiftUI

/// Bandeau de l'Accueil : ce qui attend un geste ce mois-ci.
struct MonthReminder: View {
    var symbol: String
    var tone: Tone
    var title: String
    var detail: String
    var action: String
    var perform: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            IconChip(symbol: symbol, tone: tone)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action, action: perform)
        }
        .padding(12)
        .background(tone.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
    }
}

/// Barre de l'écran Charges fixes : saisit d'un coup les échéances en attente.
struct BookingBar: View {
    var store: DataStore
    var entries: [FixedSchedule.Entry]
    var today: String
    @State private var isConfirming = false
    @State private var problem: String?

    private func book() {
        let chosen: [FixedSchedule.Entry] = entries
        let day: String = today
        let now: String = ISO8601DateFormatter().string(from: Date())
        let saved: Bool = store.update { database in
            _ = try database.book(chosen, today: day, now: now)
        }
        problem = saved ? nil : (store.errorMessage ?? "Les opérations n'ont pas pu être créées.")
    }

    var body: some View {
        let count: Int = entries.count
        let total: Double = entries.reduce(0) { $0 + ($1.recurrence.kind == .expense ? $1.recurrence.amount : 0) }
        let names: String = entries.prefix(4).map { $0.recurrence.label }.joined(separator: ", ")
        let more: String = count > 4 ? " et \(count - 4) de plus" : ""
        let title: String = count == 1 ? "1 échéance en attente" : "\(count) échéances en attente"
        let button: String = count == 1 ? "Saisir l'opération…" : "Saisir les \(count) opérations…"
        let question: String = count == 1 ? "Créer l'opération de cette échéance ?" : "Créer les \(count) opérations ?"
        let explanation: String = "Chacune est créée à la date de son échéance, au montant de la charge fixe, et lui est rattachée. "
            + "Dépenses : " + Formats.euros(total) + ". ⌘Z annule l'ensemble."
        VStack(alignment: .leading, spacing: 6) {
            MonthReminder(symbol: "clock.badge.exclamationmark", tone: .warn, title: title, detail: names + more,
                          action: button, perform: { isConfirming = true })
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.red)
            }
        }
        .confirmationDialog(question, isPresented: $isConfirming) {
            Button(count == 1 ? "Créer l'opération" : "Créer les \(count) opérations", action: book)
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(explanation)
        }
    }
}

struct ClosingRequest: Identifiable {
    let id = UUID()
    var period: Period
}

/// Avant de clôturer : ce qui reste à régler dans la période.
struct ClosingSheet: View {
    var store: DataStore
    var ledger: Ledger
    var period: Period
    @Environment(\.dismiss) private var dismiss

    private func close() {
        let target: Period = period
        store.update { $0.setClosed(target, true) }
        dismiss()
    }

    var body: some View {
        let check = ClosingCheck(period: period, flows: ledger.periodFlows, recurrences: ledger.recurrences,
                                 matching: ledger.matching, today: ledger.today, inbox: InboxFolder.shared.items.count, plan: ledger.plan)
        let ready: Bool = check.isReady
        let intro: String = ready
            ? "Tout est en ordre : la période peut être verrouillée."
            : "Quelques points restent ouverts. Vous pouvez les régler d'abord, ou clôturer quand même : une clôture se rouvre à tout moment."
        VStack(alignment: .leading, spacing: 14) {
            Text("Clôturer la période").font(.title3).fontWeight(.semibold)
            Text(period.label).foregroundStyle(.secondary)
            Text(intro).font(.callout).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(check.items) { item in
                    if item.id != check.items.first?.id { Divider() }
                    ClosingItemRow(item: item)
                }
            }
            .padding(.horizontal, 12)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(ready ? "Clôturer" : "Clôturer quand même", action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}

struct ClosingItemRow: View {
    var item: ClosingCheck.Item

    var body: some View {
        let done: Bool = item.isDone
        let left: String = item.id == "end" ? "en cours" : "\(item.count) restant" + (item.count > 1 ? "s" : "")
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(done ? Color.green : Color.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                if !done {
                    Text(item.advice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if !done {
                Pill(text: left, tone: .warn)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
