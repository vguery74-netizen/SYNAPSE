//
//  SearchView.swift
//  PRISM
//
//  La recherche globale (⌘K) : on tape, on choisit, on y est.
//

import Foundation
import SwiftUI

struct SearchPalette: View {
    var ledger: Ledger
    /// Appelé avec le résultat choisi ; la fenêtre se ferme ensuite.
    var onPick: (SearchHit) -> Void
    @State private var query = ""
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private func symbol(_ kind: SearchHit.Kind) -> String {
        switch kind {
        case .screen: return "rectangle.on.rectangle"
        case .operation: return "list.bullet"
        case .account: return "creditcard"
        case .recurrence: return "arrow.triangle.2.circlepath"
        case .contract: return "doc.text"
        case .goal: return "flag"
        case .help: return "questionmark.circle"
        }
    }

    private func pick(_ hit: SearchHit) {
        onPick(hit)
        dismiss()
    }

    var body: some View {
        let hits: [SearchHit] = GlobalSearch.search(query, ledger: ledger)
        let kinds: [SearchHit.Kind] = SearchHit.Kind.allCases.filter { kind in hits.contains { $0.kind == kind } }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Rechercher", text: $query, prompt: Text("Écran, opération, montant, compte, contrat…"))
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFocused)
                    .onSubmit {
                        if let first = hits.first { pick(first) }
                    }
                Button("Fermer") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if query.trimmingCharacters(in: .whitespaces).count < 2 {
                        Text("Tapez au moins deux caractères. Un montant retrouve les opérations de ce montant ; Entrée ouvre le premier résultat.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else if hits.isEmpty {
                        Text("Rien ne correspond à « " + query + " ».")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    }
                    ForEach(kinds, id: \.self) { kind in
                        Text(kind.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                        ForEach(hits.filter { $0.kind == kind }) { hit in
                            Button {
                                pick(hit)
                            } label: {
                                HStack(spacing: 10) {
                                    IconChip(symbol: symbol(hit.kind), tone: hit.kind == .screen ? .accent : .neutral)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(hit.title).lineLimit(1)
                                        Text(hit.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        .onAppear { isFocused = true }
    }
}
