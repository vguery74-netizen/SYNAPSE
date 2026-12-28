//
//  Safety.swift
//  PRISM
//
//  Ce qui protège des erreurs : la corbeille des opérations supprimées, et le
//  plan des sauvegardes automatiques. (L'annulation, elle, vit dans le magasin
//  de données, qui garde l'état d'avant chaque modification.)
//

import Foundation

/// Une suppression gardée dans la corbeille : une opération, ou les deux écritures d'un virement.
nonisolated struct TrashEntry: Identifiable, Equatable, Sendable {
    var id: String
    /// Jour de la suppression.
    var deletedOn: String
    var flows: [Flow]

    /// L'écriture à montrer : la sortie d'un virement, sinon l'opération elle-même.
    var main: Flow? { flows.first { !($0.isTransfer && $0.isIncome) } ?? flows.first }
}

nonisolated extension Database {
    /// Durée de conservation dans la corbeille, en jours.
    static let trashDays = 30

    /// Le contenu de la corbeille, la suppression la plus récente d'abord.
    var trash: [TrashEntry] {
        var entries: [TrashEntry] = []
        for record in otherSheets["Trash"]?.records ?? [] {
            guard let id = record["id"]?.text, let day = record["deletedOn"]?.text, let raw = record["data"]?.text,
                  let flows = try? JSONDecoder().decode([Flow].self, from: Data(raw.utf8)), !flows.isEmpty else { continue }
            entries.append(TrashEntry(id: id, deletedOn: String(day.prefix(10)), flows: flows))
        }
        return entries.sorted { $0.deletedOn != $1.deletedOn ? $0.deletedOn > $1.deletedOn : $0.id > $1.id }
    }

    /// Range des opérations supprimées dans la corbeille, et en retire ce qui a plus de trente jours.
    mutating func moveToTrash(_ removed: [Flow], today: String) {
        guard !removed.isEmpty else { return }
        purgeTrash(today: today)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(removed) else { return }
        upsertRow(sheet: "Trash", columns: ["id", "deletedOn", "data"], id: Identifiers.make("tr"),
                  values: ["deletedOn": .string(today), "data": .string(String(decoding: data, as: UTF8.self))])
    }

    /// Retire de la corbeille ce qui y est depuis plus de trente jours.
    mutating func purgeTrash(today: String) {
        let limit = Dates.addDays(today, -Database.trashDays)
        for entry in trash where entry.deletedOn < limit {
            deleteRow(sheet: "Trash", id: entry.id)
        }
    }

    /// Remet une suppression à sa place. Refusé si sa période est clôturée. Une opération dont l'identifiant
    /// existe déjà n'est pas remise une seconde fois. Rend le nombre d'écritures remises.
    @discardableResult
    mutating func restoreFromTrash(_ id: String) throws -> Int {
        guard let entry = trash.first(where: { $0.id == id }) else { return 0 }
        try requireUnlocked(entry.flows.map { $0.date })
        let known = Set(flows.map { $0.id })
        let back = entry.flows.filter { !known.contains($0.id) }
        flows.append(contentsOf: back)
        // Un virement qui faisait avancer un objectif le fait avancer de nouveau.
        for flow in back where flow.isTransfer && !flow.isIncome {
            if let goal = flow.extra["goal"]?.text {
                advanceGoal(id: goal, by: flow.extra["goalAmount"]?.number ?? flow.amount)
            }
        }
        deleteRow(sheet: "Trash", id: id)
        return back.count
    }

    mutating func emptyTrash() {
        for entry in trash { deleteRow(sheet: "Trash", id: entry.id) }
    }
}

/// Le plan des sauvegardes automatiques : une copie par jour d'ouverture, les dix dernières gardées.
nonisolated enum BackupPlan {
    static let kept = 10
    static let prefix = "prism-"
    static let suffix = ".json"

    /// « prism-2026-11-29.json »
    static func name(for day: String) -> String { prefix + day + suffix }

    /// Le jour d'une sauvegarde d'après son nom ; nil si ce n'en est pas une.
    static func day(of name: String) -> String? {
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        let day = String(name.dropFirst(prefix.count).dropLast(suffix.count))
        return day.count == 10 && Dates.parts(day) != nil ? day : nil
    }

    /// Faut-il sauvegarder aujourd'hui ? Oui s'il n'existe pas déjà une copie du jour.
    static func isDue(existing: [String], today: String) -> Bool {
        !existing.contains(name(for: today))
    }

    /// Les copies à supprimer pour n'en garder que `keep`, les plus anciennes d'abord.
    /// Les fichiers qui ne sont pas des sauvegardes ne sont jamais désignés.
    static func toDelete(existing: [String], keep: Int = kept) -> [String] {
        let backups = existing.filter { day(of: $0) != nil }.sorted()
        return backups.count > keep ? Array(backups.prefix(backups.count - keep)) : []
    }
}
