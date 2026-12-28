//
//  JointPaymentView.swift
//  PRISM
//
//  Créer l'opération du versement au compte commun : le montant vient de la
//  répartition du couple, les sous-lignes de ses charges. On
//  vérifie, on choisit le compte et la date, puis on crée.
//

import Foundation
import SwiftUI

/// Le mois dont on veut créer le versement.
struct JointPaymentRequest: Identifiable {
    let id = UUID()
    var month: String
}

struct JointPaymentSheet: View {
    var store: DataStore
    var ledger: Ledger
    @State private var month: String
    @State private var accountID: String
    @State private var day: Date
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, ledger: Ledger, month: String) {
        self.store = store
        self.ledger = ledger
        _month = State(initialValue: month)
        _accountID = State(initialValue: ledger.cashAccounts.first?.id ?? "")
        _day = State(initialValue: JointPaymentSheet.defaultDay(month, today: ledger.today, currentMonth: ledger.currentMonth))
    }

    /// Aujourd'hui pour le mois en cours, sinon le premier jour du mois choisi.
    private static func defaultDay(_ month: String, today: String, currentMonth: String) -> Date {
        let iso: String = currentMonth == month ? today : month + "-01"
        return Formats.date(fromISO: iso) ?? Date()
    }

    private func move(_ offset: Int) {
        month = Dates.addMonths(month, offset)
        day = JointPaymentSheet.defaultDay(month, today: ledger.today, currentMonth: ledger.currentMonth)
        problem = nil
    }

    private func create(_ payment: JointPayment) {
        let date: String = Formats.iso(from: day)
        let now: String = ISO8601DateFormatter().string(from: Date())
        let account: String = accountID
        let saved: Bool = store.update { database in
            _ = try database.createJointPayment(payment, accountID: account, date: date, now: now)
        }
        if saved {
            dismiss()
        } else {
            problem = store.errorMessage ?? "L'opération n'a pas pu être créée."
        }
    }

    var body: some View {
        let version = ledger.sharing(month: month)
        let payment: JointPayment? = store.database?.jointPayment(month: month, data: version.data)
        let existing: [Flow] = store.database?.jointPaymentFlows(month: month) ?? []
        let existingTotal: Double = existing.reduce(0) { $0 + $1.amount }
        let total: Double = payment?.total ?? 0
        let accounts: [Account] = ledger.householdAccounts.filter { !$0.isInvestment }
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 8) {
                        Button { move(-1) } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("Mois précédent")
                        Text(Formats.monthLabel(month).capitalized).fontWeight(.semibold)
                        Button { move(1) } label: { Image(systemName: "chevron.right") }
                            .accessibilityLabel("Mois suivant")
                        Spacer(minLength: 8)
                        Text(Formats.euros(total)).font(.title3.weight(.semibold)).monospacedDigit()
                    }
                    .buttonStyle(.borderless)
                    Text("Part de " + version.data.first.name + " dans les charges payées par le compte commun, d'après la répartition du couple.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let payment, total > 0 {
                    Section("Sous-lignes de l'opération") {
                        ForEach(payment.parts) { part in
                            JointPartRow(part: part)
                        }
                        if payment.hasUncategorized {
                            Label("Une part n'a pas de catégorie : elle ne comptera dans aucune enveloppe. Donnez une catégorie à ses lignes dans la Répartition, ou classez la part après coup dans Opérations.", systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .foregroundStyle(.orange)
                        }
                    }
                    Section("Opération") {
                        Picker("Compte débité", selection: $accountID) {
                            if accountID.isEmpty {
                                Text("À choisir").tag("")
                            }
                            ForEach(accounts) { account in
                                Text(account.name).tag(account.id)
                            }
                        }
                        DatePicker("Date", selection: $day, displayedComponents: .date)
                        LabeledContent("Libellé", value: JointPayment.label)
                    }
                    if !existing.isEmpty {
                        Section {
                            Label("Une opération de " + Formats.euros(existingTotal) + " existe déjà pour ce mois, datée du "
                                  + Formats.day(existing[0].date) + ". Elle sera remplacée, pas doublée.", systemImage: "arrow.triangle.2.circlepath")
                                .font(.callout)
                        }
                    }
                } else {
                    Section {
                        Text("Rien à verser au compte commun ce mois-là : la répartition n'a aucune ligne payée par le compte commun.")
                            .foregroundStyle(.secondary)
                    }
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
                Section {
                    Text("Le compte commun n'étant pas suivi dans PRISM, le versement est enregistré comme une dépense ventilée : une sous-ligne par charge de la répartition, à son libellé, qui compte dans l'enveloppe de sa catégorie.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Versement au compte commun")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing.isEmpty ? "Créer l'opération" : "Remplacer l'opération") {
                        if let payment { create(payment) }
                    }
                    .disabled(total <= 0 || accountID.isEmpty)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 520)
    }
}

/// Une sous-ligne de l'opération : le libellé de la charge, sa catégorie de budget, son montant.
struct JointPartRow: View {
    var part: JointPayment.Part

    var body: some View {
        let category: String = part.category.map { name in part.subcategory.map { name + " › " + $0 } ?? name } ?? "Sans catégorie"
        HStack(spacing: 10) {
            Circle()
                .fill(part.category.map { CategoryTint.color(for: $0) } ?? Color.orange)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(part.flowLabel).lineLimit(1)
                Text(category).font(.caption).foregroundStyle(part.category == nil ? Color.orange : Color.secondary)
            }
            Spacer(minLength: 8)
            Text(Formats.euros(part.amount)).monospacedDigit()
        }
    }
}
