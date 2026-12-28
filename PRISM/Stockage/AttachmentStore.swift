//
//  AttachmentStore.swift
//  PRISM
//
//  Les fichiers joints aux opérations : copiés dans le dossier privé de PRISM,
//  un sous-dossier par opération. Rien ne quitte ce Mac.
//

import AppKit
import Foundation

enum AttachmentStore {
    /// Le dossier des pièces jointes d'une opération ; `creates` : le crée s'il manque.
    static func folder(for flowID: String, creates: Bool) throws -> URL {
        let support: URL = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let safe: String = String(flowID.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "_" })
        let folder: URL = support.appendingPathComponent("PRISM", isDirectory: true)
            .appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent(safe.isEmpty ? "_" : safe, isDirectory: true)
        if creates { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        return folder
    }

    static func url(flowID: String, name: String) -> URL? {
        (try? folder(for: flowID, creates: false))?.appendingPathComponent(name)
    }

    /// Copie un fichier choisi par l'utilisateur. Rend le nom sous lequel il est gardé.
    static func add(_ source: URL, flowID: String, existing: [String]) throws -> String {
        let scoped: Bool = source.startAccessingSecurityScopedResource()
        defer {
            if scoped { source.stopAccessingSecurityScopedResource() }
        }
        let target: URL = try folder(for: flowID, creates: true)
        let present: [String] = (try? FileManager.default.contentsOfDirectory(atPath: target.path)) ?? []
        let name: String = Attachments.storedName(source.lastPathComponent, existing: existing + present)
        try FileManager.default.copyItem(at: source, to: target.appendingPathComponent(name))
        return name
    }

    /// Ouvre la pièce jointe dans son application habituelle. Rend faux si le fichier manque.
    static func open(flowID: String, name: String) -> Bool {
        guard let file = url(flowID: flowID, name: name), FileManager.default.fileExists(atPath: file.path) else { return false }
        return NSWorkspace.shared.open(file)
    }

    /// Met le fichier à la corbeille du Mac : on peut encore l'y reprendre.
    static func remove(flowID: String, name: String) {
        guard let file = url(flowID: flowID, name: name), FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            try FileManager.default.trashItem(at: file, resultingItemURL: nil)
        } catch {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
