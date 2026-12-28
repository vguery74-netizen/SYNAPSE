//
//  ComfortView.swift
//  PRISM
//
//  La note libre d'un compte, d'un contrat ou d'un bien : une ligne qui
//  l'affiche, et une bulle pour l'écrire.
//

import Foundation
import SwiftUI

struct NoteLine: View {
    var store: DataStore
    /// « account:… », « contract:… » ou « property:… ».
    var key: String
    @State private var isEditing = false
    @State private var draft = ""

    private func save(_ text: String) {
        let target: String = key
        let now: String = ISO8601DateFormatter().string(from: Date())
        store.update { $0.setNote(target, text, now: now) }
        isEditing = false
    }

    var body: some View {
        let text: String = store.database?.note(key) ?? ""
        let isEmpty: Bool = text.isEmpty
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "note.text")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(isEmpty ? "Aucune note" : text)
                .font(.callout)
                .foregroundStyle(isEmpty ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            Button(isEmpty ? "Ajouter une note…" : "Modifier…") {
                draft = text
                isEditing = true
            }
            .buttonStyle(.link)
            .popover(isPresented: $isEditing, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Note").fontWeight(.semibold)
                    TextEditor(text: $draft)
                        .font(.body)
                        .frame(width: 320, height: 130)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15), lineWidth: 1))
                    HStack {
                        if !isEmpty {
                            Button("Effacer", role: .destructive) { save("") }
                        }
                        Spacer()
                        Button("Annuler") { isEditing = false }
                        Button("Enregistrer") { save(draft) }
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(14)
            }
        }
    }
}
