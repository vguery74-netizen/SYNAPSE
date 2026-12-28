//
//  InboxView.swift
//  PRISM
//
//  Les opérations reçues de l'iPhone : on les vérifie, on les complète, on les
//  enregistre ou on les écarte. Rien n'entre dans les comptes sans validation.
//

import Foundation
import SwiftUI

struct InboxSheet: View {
    var store: DataStore
    var ledger: Ledger
    var inbox: InboxFolder
    @State private var drafts: [String: OperationDraft] = [:]
    @State private var problems: [String: String] = [:]
    /// Compte appliqué d'un geste à toutes les opérations qui n'en ont pas.
    @State private var commonAccount = ""
    /// Opération ouverte dans la fiche de saisie complète.
    @State private var editing: InboxEdit?
    @Environment(\.dismiss) private var dismiss

    private func draft(_ item: InboxItem) -> OperationDraft {
        drafts[item.id] ?? store.database?.draft(for: item) ?? OperationDraft(kind: item.kind, date: item.date, accountID: "")
    }

    private func binding(_ item: InboxItem) -> Binding<OperationDraft> {
        Binding(get: { draft(item) }, set: { drafts[item.id] = $0 })
    }

    /// Enregistre une opération, puis efface son fichier. Rend faux si l'enregistrement est refusé.
    @discardableResult
    private func save(_ item: InboxItem) -> Bool {
        let ready = draft(item)
        if ready.accountID.isEmpty {
            problems[item.id] = "Choisissez le compte."
            return false
        }
        if ready.kind == .transfer && ready.destinationID == nil {
            problems[item.id] = "Choisissez le compte d'arrivée."
            return false
        }
        let now = ISO8601DateFormatter().string(from: Date())
        let saved = store.update { database in
            try database.save(ready, now: now)
            database.markInboxSeen(item.id, token: item.token)
        }
        if saved {
            problems[item.id] = nil
            inbox.remove(item.id)
        } else {
            problems[item.id] = store.errorMessage ?? "Enregistrement refusé."
        }
        return saved
    }

    /// La fiche complète a enregistré l'opération : son fichier n'a plus lieu d'être.
    private func finish(_ id: String) {
        let token: String = inbox.items.first { $0.id == id }?.token ?? ""
        store.update { $0.markInboxSeen(id, token: token) }
        problems[id] = nil
        drafts[id] = nil
        inbox.remove(id)
    }

    private func discard(_ id: String) {
        let token: String = inbox.items.first { $0.id == id }?.token ?? ""
        store.update { $0.markInboxSeen(id, token: token) }
        inbox.remove(id)
    }

    /// Donne ce compte à toutes les opérations qui attendent le leur.
    private func applyCommonAccount() {
        guard !commonAccount.isEmpty else { return }
        for item in inbox.items {
            var copy = draft(item)
            if copy.accountID.isEmpty {
                copy.accountID = commonAccount
                drafts[item.id] = copy
                problems[item.id] = nil
            }
        }
    }

    private func saveAll() {
        for item in inbox.items { save(item) }
        if inbox.items.isEmpty && inbox.unreadable.isEmpty { dismiss() }
    }

    var body: some View {
        let count: Int = inbox.items.count
        let missing: Int = inbox.items.filter { draft($0).accountID.isEmpty }.count
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if missing > 0 {
                        HStack(spacing: 10) {
                            Text(missing == 1 ? "1 opération attend son compte." : "\(missing) opérations attendent leur compte.")
                            Spacer(minLength: 8)
                            Picker("Compte pour toutes", selection: $commonAccount) {
                                Text("Choisir…").tag("")
                                ForEach(ledger.accounts) { account in
                                    Text(account.name).tag(account.id)
                                }
                            }
                            .frame(maxWidth: 280)
                            .onChange(of: commonAccount) { _, _ in applyCommonAccount() }
                        }
                        .padding(12)
                        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if count == 0 && inbox.unreadable.isEmpty {
                        Text(inbox.pending > 0 ? "Des fichiers descendent encore d'iCloud. Revenez dans un instant."
                                               : "Aucune opération en attente.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(inbox.items) { item in
                        InboxRow(item: item, draft: binding(item), accounts: ledger.accounts,
                                 categories: store.database?.categoryNames(isIncome: item.kind == .income) ?? [],
                                 problem: problems[item.id], onOpen: { editing = InboxEdit(itemID: item.id, draft: draft(item)) },
                                 onSave: { save(item) }, onDiscard: { discard(item.id) })
                    }
                    ForEach(inbox.unreadable, id: \.self) { name in
                        HStack(spacing: 10) {
                            IconChip(symbol: "exclamationmark.triangle", tone: .warn)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name).lineLimit(1)
                                Text("Fichier illisible : le montant manque ou n'est pas un nombre.").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button("Supprimer le fichier") { discard(name) }
                        }
                        .padding(12)
                        .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if let message = inbox.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    Text("« Compléter… » ouvre la fiche de saisie habituelle, avec tous ses champs : date, sous-catégorie, note, pointage, case fiscale, remboursement, objectif. « Enregistrer tel quel » garde ce qui est affiché ici. Chaque fichier est effacé du dossier de dépôt dès que son opération est enregistrée ou écartée.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .modifier(CanvasBackground())
            .navigationTitle(count == 1 ? "1 opération reçue de l'iPhone" : "\(count) opérations reçues de l'iPhone")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Plus tard") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tout enregistrer tel quel") { saveAll() }
                        .disabled(count == 0)
                }
            }
        }
        .frame(minWidth: 700, minHeight: 460)
        .sheet(item: $editing) { request in
            OperationEditor(store: store, draft: request.draft, onSaved: { finish(request.itemID) })
        }
    }
}

/// Une opération reçue, ouverte dans la fiche de saisie complète.
struct InboxEdit: Identifiable {
    let id = UUID()
    var itemID: String
    var draft: OperationDraft
}

/// Une opération reçue : ce qui a été saisi sur l'iPhone, et ce que PRISM en a compris.
struct InboxRow: View {
    var item: InboxItem
    @Binding var draft: OperationDraft
    var accounts: [Account]
    var categories: [String]
    var problem: String?
    var onOpen: () -> Void
    var onSave: () -> Void
    var onDiscard: () -> Void

    var body: some View {
        let symbol: String = item.kind == .transfer ? "arrow.left.arrow.right" : (item.kind == .income ? "arrow.down.left" : "arrow.up.right")
        let typed: String = item.account.isEmpty ? "" : " · saisi : " + item.account + (item.destination.isEmpty ? "" : " vers " + item.destination)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconChip(symbol: symbol, tone: item.kind == .income ? .good : .accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.label.isEmpty ? item.kind.title : item.label).fontWeight(.semibold).lineLimit(1)
                    Text(item.kind.title + " du " + Formats.day(item.date) + typed).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(Formats.euros(item.amount)).font(.title3.weight(.semibold)).monospacedDigit()
            }
            HStack(spacing: 10) {
                Picker(item.kind == .transfer ? "Depuis" : "Compte", selection: $draft.accountID) {
                    if draft.accountID.isEmpty {
                        Text("À choisir").tag("")
                    }
                    ForEach(accounts) { account in
                        Text(account.name).tag(account.id)
                    }
                }
                .frame(maxWidth: 240)
                if item.kind == .transfer {
                    Picker("Vers", selection: $draft.destinationID) {
                        Text("À choisir").tag(String?.none)
                        ForEach(accounts.filter { $0.id != draft.accountID }) { account in
                            Text(account.name).tag(String?.some(account.id))
                        }
                    }
                    .frame(maxWidth: 240)
                } else {
                    Picker("Catégorie", selection: $draft.category) {
                        Text("Sans catégorie").tag(String?.none)
                        ForEach(categories, id: \.self) { name in
                            Text(name).tag(String?.some(name))
                        }
                    }
                    .frame(maxWidth: 240)
                    .onChange(of: draft.category) { _, _ in draft.subcategory = nil }
                }
                Spacer(minLength: 8)
                Button("Écarter", role: .destructive, action: onDiscard)
                Button("Enregistrer tel quel", action: onSave)
                Button("Compléter…", action: onOpen).buttonStyle(.borderedProminent)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red)
            }
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}
