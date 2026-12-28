//
//  ImportView.swift
//  PRISM
//
//  Premier lancement : on choisit le fichier produit par « Export complet »
//  dans l'appli Google.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    var store: DataStore
    @State private var isPickingFile = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Reprendre vos données")
                .font(.title2.weight(.semibold))
            Text("Dans l'appli Balance (Google), ouvrez Réglages puis « Export complet » et téléchargez le fichier. Choisissez-le ensuite ici : il est copié dans PRISM, et l'original n'est pas modifié.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460)
            Button("Choisir le fichier d'export…") {
                isPickingFile = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            if let message = store.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .frame(maxWidth: 460)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                store.importExport(from: url)
            case .failure(let error):
                store.errorMessage = error.localizedDescription
            }
        }
    }
}
