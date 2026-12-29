//
//  DataStore.swift
//  PRISM
//
//  Charge, modifie et enregistre les données.
//  Fichier : Application Support/PRISM/prism.json, dans le dossier privé de
//  l'application. Chaque modification est écrite aussitôt, de façon atomique
//  (le fichier précédent reste intact si l'écriture échoue).
//

import Foundation
import Observation

@Observable
final class DataStore {
    /// Les données telles que les voit le profil entré : toutes pour un administrateur (ou sans profils), une
    /// partie seulement pour les autres ; nil tant qu'aucun export n'a été importé.
    private(set) var database: Database?
    /// Les données complètes, telles qu'elles sont enregistrées : c'est sur elles que portent les modifications.
    @ObservationIgnored private var full: Database?
    /// Le profil entré ; nil tant que personne n'est entré, ou quand le foyer n'a pas de profils.
    private(set) var session: Profile?

    /// Les profils du foyer. Vide : l'app s'ouvre directement, comme avant.
    var profiles: [Profile] { full?.profiles ?? [] }
    /// Faut-il montrer l'écran de choix du profil ?
    var needsProfile: Bool { session == nil && !profiles.isEmpty }
    /// Le profil entré peut-il tout voir et tout régler ? Vrai aussi quand le foyer n'a pas de profils.
    var isAdmin: Bool { session?.role == .admin || profiles.isEmpty }

    /// Le profil que désigne un code à douze chiffres.
    func profile(forCode code: String) -> Profile? { full?.profile(forCode: code) }

    private func forgetUndo() {
        #if os(macOS)
        undoManager?.removeAllActions()
        #endif
    }

    /// La vue des écrans. Toujours « Mes comptes » à l'ouverture de l'app et à l'entrée dans un profil.
    private(set) var scope: ViewScope = .mine
    /// Les vues proposées ; vide quand tous les comptes sont à la même personne.
    var scopes: [ViewScope] { database?.viewScopes(viewer: session) ?? [] }

    func show(_ scope: ViewScope) {
        guard scope != self.scope else { return }
        self.scope = scope
        install(full)
    }

    /// Entre dans un profil : les écrans ne montrent plus que ce qu'il voit.
    func enter(_ profile: Profile) {
        session = profile
        scope = .mine
        forgetUndo()
        install(full)
    }

    /// Quitte le profil : retour à l'écran de choix. L'historique d'annulation ne suit pas d'un profil à l'autre.
    func leave() {
        session = nil
        scope = .mine
        forgetUndo()
        install(full)
    }
    /// Soldes et opérations triées, recalculés après chaque modification.
    private(set) var ledger: Ledger?
    /// Message à montrer si la dernière action a échoué.
    var errorMessage: String?
    /// Le gestionnaire d'annulation de la fenêtre, confié par l'écran principal : chaque modification y inscrit
    /// l'état d'avant, ce qui donne « Annuler » et « Rétablir » dans le menu Édition (⌘Z, ⇧⌘Z).
    @ObservationIgnored weak var undoManager: UndoManager? {
        didSet { undoManager?.levelsOfUndo = 20 }
    }

    init() {
        load()
    }

    /// PRISM et Bourse partagent ce code, jamais leurs données : chacune a son dossier.
    private static let folderName = Bundle.main.bundleIdentifier == "MyFrBudget.BOURSE" ? "PRISM Bourse" : "PRISM"

    private func folderURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = support.appendingPathComponent(Self.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Emplacement du fichier de données, pour le montrer ou le sauvegarder.
    var dataFileURL: URL? { try? databaseURL() }

    private func databaseURL() throws -> URL {
        try folderURL().appendingPathComponent("prism.json")
    }

    /// Copie brute de l'export, gardée par la première version de PRISM.
    private func legacyExportURL() throws -> URL {
        try folderURL().appendingPathComponent("donnees.json")
    }

    /// Augmente à chaque changement des données : de quoi recalculer une lecture coûteuse une seule fois.
    private(set) var revision = 0

    private func install(_ complete: Database?) {
        revision += 1
        full = complete
        // Le profil entré suit ses propres modifications ; supprimé, il n'y a plus de profil entré.
        if let current = session { session = complete?.profiles.first { $0.id == current.id } }
        let visible: Database? = complete.map { data in session.map { data.scoped(to: $0) } ?? data }
        self.database = visible
        // Une vue qui n'existe plus (un compte n'est plus commun, par exemple) rend la vue par défaut.
        if scope != .mine, !scopes.contains(scope) { scope = .mine }
        if let visible {
            ledger = Ledger(database: visible, today: Formats.todayISO(), hiding: visible.hiddenAccountIDs(scope: scope, viewer: session))
        } else {
            ledger = nil
        }
    }

    /// Le jour a changé pendant que l'app restait ouverte : les soldes « à ce jour », les échéances et la période
    /// en cours sont recalculés pour la nouvelle date. Sans effet si le jour est le même.
    func refreshDay() {
        guard let full, let ledger, ledger.today != Formats.todayISO() else { return }
        install(full)
        recordWealthIfNeeded()
        backup()
    }

    /// Relevé hebdomadaire du patrimoine : au plus une écriture par jour, la dernière de la semaine fait foi.
    private func recordWealthIfNeeded() {
        // Seule une vue complète des comptes donne un relevé de patrimoine juste.
        guard isAdmin, !needsProfile, var copy = full, let ledger, copy.needsWealthPoint(today: ledger.today) else { return }
        // Le relevé enregistré porte sur tout le foyer, quelle que soit la vue à l'écran.
        let whole = ledger.hiddenAccountIDs.isEmpty ? ledger : Ledger(database: copy, today: ledger.today)
        copy.saveWealthPoint(whole.wealthPoint)
        guard (try? write(copy)) != nil else { return }
        install(copy)
    }

    /// Le fichier de données tel qu'il est sur le disque : la copie déposée pour l'app de l'iPhone.
    var snapshotData: Data? {
        guard let url = dataFileURL else { return nil }
        return try? Data(contentsOf: url)
    }

    private func write(_ database: Database) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(database).write(to: databaseURL(), options: .atomic)
    }

    /// Relit les données. Reprend automatiquement l'export gardé par la première version.
    func load() {
        do {
            let url = try databaseURL()
            if FileManager.default.fileExists(atPath: url.path) {
                install(try JSONDecoder().decode(Database.self, from: Data(contentsOf: url)))
                // Le fichier vient d'être lu sans erreur : c'est le bon moment pour en garder la copie du jour.
                backup()
            } else {
                let legacy = try legacyExportURL()
                if FileManager.default.fileExists(atPath: legacy.path) {
                    let export = try Self.decodeExport(Data(contentsOf: legacy))
                    let database = Database(export: export, importedAt: Formats.todayISO())
                    try write(database)
                    install(database)
                } else {
                    install(nil)
                }
            }
            recordWealthIfNeeded()
            errorMessage = nil
        } catch {
            install(nil)
            errorMessage = "Données illisibles : \(error.localizedDescription)"
        }
    }

    /// Importe un fichier « balance-export ». REMPLACE toutes les données de PRISM.
    func importExport(from url: URL) {
        // Un fichier choisi dans le sélecteur n'est lisible qu'entre ces deux appels.
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let export = try Self.decodeExport(Data(contentsOf: url))
            let database = Database(export: export, importedAt: Formats.todayISO())
            try write(database)
            install(database)
            recordWealthIfNeeded()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Lit un fichier « balance-export » sans rien enregistrer, pour le montrer avant de l'adopter.
    func readExport(from url: URL) -> Database? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let export = try Self.decodeExport(Data(contentsOf: url))
            errorMessage = nil
            return Database(export: export, importedAt: Formats.todayISO())
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// Adopte une base préparée au premier démarrage. REMPLACE toutes les données de PRISM.
    @discardableResult
    func adopt(_ database: Database) -> Bool {
        do {
            try write(database)
            install(database)
            recordWealthIfNeeded()
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Applique une modification puis l'enregistre. En cas d'échec, rien ne change.
    /// `undoable` : faux pour ce que l'on ne veut pas voir défait par « Annuler » (un relevé de cours, par exemple).
    @discardableResult
    func update(undoable: Bool = true, _ change: (inout Database) throws -> Void) -> Bool {
        guard var copy = full else { return false }
        let previous = copy
        do {
            try change(&copy)
            try write(copy)
            install(copy)
            if undoable { registerUndo(previous) }
            recordWealthIfNeeded()
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Inscrit l'état d'avant auprès du gestionnaire d'annulation.
    private func registerUndo(_ snapshot: Database) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.restore(snapshot) }
        }
        undoManager.setActionName("la dernière modification")
    }

    /// Revient à un état antérieur ; l'état quitté est inscrit à son tour, pour « Rétablir ».
    private func restore(_ snapshot: Database) {
        guard let current = full else { return }
        do {
            try write(snapshot)
            install(snapshot)
            registerUndo(current)
            errorMessage = nil
        } catch {
            errorMessage = "Annulation impossible : " + error.localizedDescription
        }
    }

    // MARK: Sauvegardes automatiques

    /// Une copie datée du fichier de données.
    struct BackupFile: Identifiable, Equatable {
        var name: String
        var day: String
        var size: Int
        var id: String { name }
    }

    private func backupsURL() throws -> URL {
        let folder = try folderURL().appendingPathComponent("Sauvegardes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Dossier des sauvegardes, pour le montrer dans le Finder.
    var backupsFolderURL: URL? { try? backupsURL() }

    /// Les sauvegardes présentes, la plus récente d'abord.
    var backups: [BackupFile] {
        guard let folder = try? backupsURL(), let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        var files: [BackupFile] = []
        for name in names {
            guard let day = BackupPlan.day(of: name) else { continue }
            let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)
            files.append(BackupFile(name: name, day: day, size: (attributes?[.size] as? NSNumber)?.intValue ?? 0))
        }
        return files.sorted { $0.name > $1.name }
    }

    /// Copie le fichier de données sous le nom du jour. `force` : même s'il existe déjà une copie du jour.
    /// Ne garde que les dix dernières copies. Sans effet s'il n'y a pas encore de données.
    @discardableResult
    func backup(force: Bool = false) -> Bool {
        do {
            let source = try databaseURL()
            guard FileManager.default.fileExists(atPath: source.path) else { return false }
            let folder = try backupsURL()
            let existing = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let today = Formats.todayISO()
            guard force || BackupPlan.isDue(existing: existing, today: today) else { return false }
            let target = folder.appendingPathComponent(BackupPlan.name(for: today))
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: source, to: target)
            let after = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in BackupPlan.toDelete(existing: after) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
            return true
        } catch {
            return false
        }
    }

    /// Remplace les données par celles d'une sauvegarde. L'état quitté reste annulable.
    @discardableResult
    func restoreBackup(named name: String) -> Bool {
        guard BackupPlan.day(of: name) != nil else { return false }
        do {
            let url = try backupsURL().appendingPathComponent(name)
            let restored = try JSONDecoder().decode(Database.self, from: Data(contentsOf: url))
            let previous = full
            try write(restored)
            install(restored)
            if let previous { registerUndo(previous) }
            errorMessage = nil
            return true
        } catch {
            errorMessage = "Sauvegarde illisible : " + error.localizedDescription
            return false
        }
    }

    /// Supprime les données de PRISM. Le fichier d'export d'origine n'est pas touché.
    func eraseAll() {
        do {
            for url in [try databaseURL(), try legacyExportURL()] where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            install(nil)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func decodeExport(_ data: Data) throws -> ExportFile {
        let export: ExportFile
        do {
            export = try JSONDecoder().decode(ExportFile.self, from: data)
        } catch {
            throw ImportError.unreadable(error.localizedDescription)
        }
        guard export.format == ExportFile.expectedFormat else {
            throw ImportError.notAnExport
        }
        return export
    }
}
