//
//  OverviewView.swift
//  PRISM
//
//  Éléments partagés par plusieurs écrans : navigation de période, lignes de montant et d'opération.
//

import Foundation
import SwiftUI

/// Titre de la période, avec les flèches pour passer à la précédente ou à la suivante.
struct PeriodHeader: View {
    var period: Period
    var isCurrent: Bool
    var onPrevious: () -> Void
    var onNext: () -> Void
    var onToday: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onPrevious) {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("Période précédente")
            Text(period.label)
                .font(.headline)
                .foregroundStyle(.primary)
            Button(action: onNext) {
                Image(systemName: "chevron.right")
            }
            .accessibilityLabel("Période suivante")
            if !isCurrent {
                Button("Aujourd'hui", action: onToday)
            }
            Spacer()
            Text("\(period.days) jours")
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .textCase(nil)
    }
}

/// Une catégorie de dépense : nom, part du total, barre proportionnelle à la plus grosse.
struct CategoryBar: View {
    var entry: CategoryTotal
    var largest: Double
    var total: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(entry.name)
                Spacer()
                if total > 0.004, entry.amount > 0 {
                    Text("\(Int((entry.amount / total * 100).rounded())) %")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(Formats.euros(entry.amount))
                    .monospacedDigit()
            }
            if largest > 0.004, entry.amount > 0 {
                ProgressView(value: min(1, entry.amount / largest))
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Une ligne « intitulé … montant ».
struct AmountRow: View {
    var title: String
    var amount: Double
    var isEmphasized = false

    var body: some View {
        HStack {
            Text(title)
                .fontWeight(isEmphasized ? .semibold : .regular)
            Spacer()
            Text(Formats.euros(amount))
                .monospacedDigit()
                .fontWeight(isEmphasized ? .semibold : .regular)
                .foregroundStyle(amount < -0.004 ? Color.red : Color.primary)
        }
    }
}

/// Une opération dans une liste : intitulé, détail, montant signé.
struct FlowRow: View {
    var flow: Flow
    var accountName: String?
    /// Faux dans une liste déjà regroupée par jour.
    var showsDate = true

    private var detail: String {
        var parts: [String] = showsDate ? [Formats.day(flow.date)] : []
        if flow.extra["split"]?.text != nil {
            parts.append("part d'une ventilation")
        }
        if flow.isTransfer {
            parts.append(flow.isIncome ? "Virement reçu" : "Virement émis")
        } else if let category = flow.category {
            if let subcategory = flow.subcategory {
                parts.append(category + " › " + subcategory)
            } else {
                parts.append(category)
            }
        } else {
            parts.append("Sans catégorie")
        }
        if let accountName {
            parts.append(accountName)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(flow.title)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if flow.cleared {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Pointée")
            }
            Text(Formats.signedEuros(flow.signedAmount))
                .monospacedDigit()
                .foregroundStyle(flow.isTransfer ? Color.secondary : (flow.isIncome ? Color.green : Color.primary))
        }
    }
}
