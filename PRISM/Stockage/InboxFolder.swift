//
//  InboxFolder.swift
//  PRISM
//
//  Le dossier de dépôt sur le disque : celui que l'on a désigné une fois, et
//  dont PRISM garde l'autorisation d'accès. Lit les fichiers déposés, efface
//  ceux qui sont traités, dépose la liste des comptes si on le souhaite.
//

import Foundation
import Observation

@Observable
final class InboxFolder {
    static let shared = InboxFolder()

    private static let bookmarkKey = "prism.inboxBookmark"
    /// Dépose-t-on la liste des comptes et des catégories dans le dossier ?
    static let listsKey = "prism.inboxLists"
    /// Dépose-t-on une copie des données, pour l'app de l'iPhone ? Non par défaut.
    static let snapshotKey = "prism.inboxSnapshot"

    /// Opérations en attente dans le dossier.
    private(set) var items: [InboxItem] = []
    /// Fichiers présents mais illisibles (montant absent, format inconnu).
    private(set) var unreadable: [String] = []
    /// Fichiers pas encore descendus d'iCloud.
    private(set) var pending = 0
    private(set) var errorMessage: String?
    /// Nom du dossier désigné, pour l'afficher.
    private(set) var folderName: String?

    private init() {
        folderName = resolve()?.lastPathComponent
    }

    var isConfigured: Bool { UserDefaults.standard.data(forKey: InboxFolder.bookmarkKey) != nil }

    /// Retient le dossier choisi dans le sélecteur de fichiers.
    func choose(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(data, forKey: InboxFolder.bookmarkKey)
            folderName = url.lastPathComponent
            errorMessage = nil
        } catch {
            errorMessage = "Impossible de retenir ce dossier : " + error.localizedDescription
        }
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: InboxFolder.bookmarkKey)
        folderName = nil
        items = []
        unreadable = []
        pending = 0
        errorMessage = nil
    }

    private func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: InboxFolder.bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale, url.startAccessingSecurityScopedResource() {
            if let fresh = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(fresh, forKey: InboxFolder.bookmarkKey)
            }
            url.stopAccessingSecurityScopedResource()
        }
        return url
    }

    /// Ouvre le dossier le temps d'une action. Rend nil, avec un message, s'il n'est plus accessible.
    private func withFolder<T>(_ action: (URL) throws -> T) -> T? {
        guard isConfigured else { return nil }
        guard let url = resolve() else {
            errorMessage = "Le dossier de dépôt n'est plus accessible. Désignez-le de nouveau dans Réglages."
            return nil
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let result = try action(url)
            errorMessage = nil
            return result
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// Relit le dossier. `seen` : fichiers déjà traités, à ne pas reproposer.
    /// `tokens` : jetons des dépôts déjà traités, pour reconnaître une annulation arrivée trop tard.
    func scan(seen: Set<String>, today: String, tokens: Set<String> = []) {
        guard isConfigured else { return }
        var cancellations: [(name: String, token: String)] = []
        var found: [InboxItem] = []
        var bad: [String] = []
        var waiting = 0
        _ = withFolder { folder in
            let manager = FileManager.default
            let names = try manager.contentsOfDirectory(atPath: folder.path).sorted()
            for name in names where !InboxParser.isOwnFile(name) {
                let url = folder.appendingPathComponent(name)
                if name.hasPrefix("."), name.hasSuffix(".icloud") {
                    // Fichier resté dans iCloud : on demande sa descente, il sera lu au prochain passage.
                    try? manager.startDownloadingUbiquitousItem(at: url)
                    waiting += 1
                    continue
                }
                let lower = name.lowercased()
                guard !name.hasPrefix("."), lower.hasSuffix(".json") || lower.hasSuffix(".txt") else { continue }
                if seen.contains(name) {
                    // Déjà traité : le fichier est revenu, ou sa suppression n'avait pas abouti.
                    try? manager.removeItem(at: url)
                    continue
                }
                guard let data = try? Data(contentsOf: url) else {
                    waiting += 1
                    continue
                }
                let content: String = String(decoding: data, as: UTF8.self)
                if let token = InboxParser.cancellation(content) {
                    // L'iPhone demande d'annuler un envoi : traité après la lecture de tous les fichiers.
                    cancellations.append((name, token))
                    continue
                }
                let created = (try? manager.attributesOfItem(atPath: url.path)[.creationDate]) as? Date
                let fallback = created.map { Formats.iso(from: $0) } ?? today
                if let item = InboxParser.parse(text: content, fileName: name, fallbackDate: min(fallback, today)) {
                    found.append(item)
                } else {
                    bad.append(name)
                }
            }
            // Une annulation retire l'opération qu'elle vise et s'efface avec elle. Si l'opération a déjà été
            // traitée ici, l'annulation arrive trop tard et s'efface seule ; sinon elle attend son fichier.
            for cancellation in cancellations {
                let targets: [InboxItem] = found.filter { $0.token == cancellation.token }
                guard !targets.isEmpty || tokens.contains(cancellation.token) else { continue }
                for target in targets { try? manager.removeItem(at: folder.appendingPathComponent(target.id)) }
                found.removeAll { $0.token == cancellation.token }
                try? manager.removeItem(at: folder.appendingPathComponent(cancellation.name))
            }
        }
        items = found
        unreadable = bad
        pending = waiting
    }

    /// Efface le fichier d'une opération traitée. Rend faux si la suppression a échoué.
    @discardableResult
    func remove(_ id: String) -> Bool {
        let done = withFolder { folder in
            try FileManager.default.removeItem(at: folder.appendingPathComponent(id))
        } != nil
        items.removeAll { $0.id == id }
        unreadable.removeAll { $0 == id }
        return done
    }

    /// Dépose (ou retire) la copie des données destinée à l'app de l'iPhone. Le Mac reste seul à l'écrire.
    func writeSnapshot(_ data: Data?) {
        _ = withFolder { folder in
            let url = folder.appendingPathComponent(InboxParser.snapshotName)
            if let data {
                if (try? Data(contentsOf: url)) != data { try data.write(to: url, options: .atomic) }
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Dépose (ou retire) la liste des comptes et des catégories.
    func writeReference(_ text: String?) {
        _ = withFolder { folder in
            let url = folder.appendingPathComponent(InboxParser.referenceName)
            if let text {
                let data = Data(text.utf8)
                if (try? Data(contentsOf: url)) != data { try data.write(to: url, options: .atomic) }
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }
}
