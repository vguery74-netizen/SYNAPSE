//
//  DataView.swift
//  PRISM
//
//  Contrôle de la reprise : chaque feuille du classeur avec son nombre de
//  lignes, pour vérifier que rien ne manque. Permet aussi de réimporter.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct DataView: View {
    var store: DataStore
    var ledger: Ledger
    @State private var isPickingFile = false
    @State private var isConfirmingErase = false
    @State private var isConfirmingReplace = false

    /// Sauvegardes présentes, relues à l'affichage et après chaque action.
    @State private var backups: [DataStore.BackupFile] = []
    /// Sauvegarde que l'on s'apprête à restaurer.
    @State private var restoring: String?

    private func refreshBackups() {
        backups = store.backups
    }

    private func sizeText(_ bytes: Int) -> String {
        bytes >= 1_000_000 ? Formats.decimal((Double(bytes) / 100_000).rounded() / 10) + " Mo" : String(max(1, bytes / 1000)) + " ko"
    }

    /// La corbeille : les opérations supprimées depuis moins de trente jours.
    @ViewBuilder
    private var trashSection: some View {
        let entries: [TrashEntry] = store.database?.trash ?? []
        Section {
            if entries.isEmpty {
                Text("La corbeille est vide.").foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                TrashRow(entry: entry, accountName: entry.main.flatMap { ledger.accountName($0.accountID) }) {
                    if !store.update({ _ = try $0.restoreFromTrash(entry.id) }) {
                        store.errorMessage = store.errorMessage ?? "Cette opération n'a pas pu être remise en place."
                    }
                }
            }
            if !entries.isEmpty {
                Button("Vider la corbeille", role: .destructive) { store.update { $0.emptyTrash() } }
            }
        } header: {
            Text("Corbeille")
        } footer: {
            Text("Une opération supprimée reste ici \(Database.trashDays) jours, puis disparaît pour de bon. « Remettre » la replace telle qu'elle était ; un virement revient avec ses deux écritures.")
        }
    }

    /// Les sauvegardes automatiques : une copie par jour d'ouverture, les dix dernières.
    @ViewBuilder
    private var backupSection: some View {
        Section {
            if backups.isEmpty {
                Text("Aucune sauvegarde pour l'instant : la première sera faite à la prochaine ouverture de PRISM.").foregroundStyle(.secondary)
            }
            ForEach(backups) { file in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Formats.longDay(file.day).capitalized)
                        Text(sizeText(file.size)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Restaurer…") { restoring = file.name }
                }
            }
            Button("Sauvegarder maintenant") {
                store.backup(force: true)
                refreshBackups()
            }
        } header: {
            Text("Sauvegardes automatiques")
        } footer: {
            Text("À la première ouverture de chaque jour, PRISM garde une copie de vos données. Les \(BackupPlan.kept) dernières sont conservées.")
        }
    }

    var body: some View {
        List {
            Section("Import") {
                LabeledContent("Export Balance du", value: exportDate)
                LabeledContent("Repris dans PRISM le", value: Formats.day(ledger.importedAt))
                LabeledContent("Comptes", value: "\(ledger.accounts.count)")
                LabeledContent("Opérations", value: "\(ledger.flows.count)")
                LabeledContent("Périodes", value: ledger.periods.config.summary)
                if let message = store.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                Button("Remplacer par un nouvel export…") {
                    isConfirmingReplace = true
                }
                Button("Effacer les données de PRISM…", role: .destructive) {
                    isConfirmingErase = true
                }
            }
            Section {
                ForEach(ledger.tables) { table in
                    LabeledContent(table.name, value: "\(table.count)")
                }
            } header: {
                Text("Feuilles du classeur")
            } footer: {
                Text("Toutes les feuilles de l'export sont conservées, y compris celles que PRISM n'affiche pas encore (historique des cours).")
            }
            trashSection
            backupSection
            StockTransferSection(store: store, ledger: ledger)
            #if os(macOS)
            Section {
                Button("Afficher le fichier de données dans le Finder") {
                    if let url = store.dataFileURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                Button("Afficher le dossier des sauvegardes dans le Finder") {
                    if let url = store.backupsFolderURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            } header: {
                Text("Fichiers")
            } footer: {
                Text("Toutes vos données tiennent dans le fichier prism.json. Les sauvegardes automatiques sont sur le même disque : pour vous protéger d'une panne, copiez-en une ailleurs de temps en temps ; Time Machine les sauvegarde aussi. Ces fichiers contiennent vos données financières : ne les partagez pas.")
            }
            #endif
        }
        .navigationTitle("Données")
        .confirmationDialog("Revenir à cette sauvegarde ?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })) {
            Button("Restaurer", role: .destructive) {
                if let name = restoring { store.restoreBackup(named: name) }
                restoring = nil
                refreshBackups()
            }
            Button("Annuler", role: .cancel) { restoring = nil }
        } message: {
            Text("Toutes les données reviennent à l'état de ce jour-là : ce qui a été saisi depuis disparaît. Vous pourrez encore annuler ce retour par Édition › Annuler, tant que PRISM reste ouvert.")
        }
        .onAppear { refreshBackups() }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                store.importExport(from: url)
            case .failure(let error):
                store.errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog("Remplacer toutes les données ?", isPresented: $isConfirmingReplace) {
            Button("Choisir un fichier…", role: .destructive) {
                isPickingFile = true
            }
            Button("Annuler", role: .cancel) { }
        } message: {
            Text("Un nouvel import remplace tout, y compris les opérations saisies ou modifiées dans PRISM depuis la reprise.")
        }
        .confirmationDialog("Effacer les données de PRISM ?", isPresented: $isConfirmingErase) {
            Button("Effacer", role: .destructive) {
                store.eraseAll()
            }
            Button("Annuler", role: .cancel) { }
        } message: {
            Text("Les données de PRISM sont supprimées, y compris ce que vous y avez saisi. Votre fichier d'export et le classeur Google ne sont pas touchés.")
        }
    }

    private var exportDate: String {
        guard let stamp = ledger.exportedAt else { return "inconnu" }
        return Formats.day(String(stamp.prefix(10)))
    }
}

/// Une suppression dans la corbeille : ce que c'était, quand elle a été supprimée, et le bouton pour la remettre.
struct TrashRow: View {
    var entry: TrashEntry
    var accountName: String?
    var onRestore: () -> Void

    var body: some View {
        let flow: Flow? = entry.main
        let title: String = flow?.label ?? flow?.category ?? "Opération"
        let kind: String = (flow?.isTransfer ?? false) ? "Virement" : ((flow?.isIncome ?? false) ? "Revenu" : "Dépense")
        let when: String = flow.map { Formats.day($0.date) } ?? ""
        let detail: String = kind + " du " + when + (accountName.map { " · " + $0 } ?? "") + " · supprimée le " + Formats.day(entry.deletedOn)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Formats.euros(flow?.amount ?? 0)).monospacedDigit()
            Button("Remettre", action: onRestore)
        }
    }
}
