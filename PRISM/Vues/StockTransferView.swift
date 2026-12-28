//
//  StockTransferView.swift
//  PRISM
//
//  Dans Données : préparer le fichier de la bourse pour son app à part.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct StockTransferDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct StockTransferSection: View {
    var store: DataStore
    var ledger: Ledger
    @State private var document: StockTransferDocument?
    @State private var isSaving = false
    @State private var result: String?

    private func prepare() {
        guard let database = store.database else { return }
        do {
            document = StockTransferDocument(data: try JSONEncoder().encode(StockTransfer(database: database, day: ledger.today)))
            isSaving = true
        } catch {
            result = "Le fichier n'a pas pu être préparé : " + error.localizedDescription
        }
    }

    var body: some View {
        Section {
            Button("Préparer le fichier pour l'app Bourse…") { prepare() }
            if let result { Text(result).font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("App Bourse")
        } footer: {
            Text("Le fichier contient vos comptes de placement, leurs versements, vos titres, vos ordres et les cours. Rien d'autre n'y figure, et rien n'est retiré de PRISM. Il n'est pas chiffré : supprimez-le une fois la reprise faite.")
        }
        .fileExporter(isPresented: $isSaving, document: document, contentType: .json, defaultFilename: "PRISM vers Bourse") { outcome in
            document = nil
            switch outcome {
            case .success: result = "Fichier prêt. Ouvrez l'app PRISM Bourse et choisissez-le."
            case .failure(let error): result = "Le fichier n'a pas été enregistré : " + error.localizedDescription
            }
        }
    }
}
