//
//  Comfort.swift
//  PRISM
//
//  Les petits conforts : une note libre sur un compte, un contrat ou un bien,
//  les pièces jointes d'une opération, et le choix des colonnes d'un tableau.
//

import Foundation

// MARK: Notes

nonisolated extension Database {
    /// Clé d'une note : « account:… », « contract:… » ou « property:… ».
    static func noteKey(_ kind: String, _ id: String) -> String { kind + ":" + id }

    /// La note d'un contrat vit dans sa fiche, là où Balance la rangeait déjà.
    private func contractNote(_ id: String) -> String {
        for record in otherSheets["Contracts"]?.records ?? [] where record["id"]?.text == id {
            if case .object(let fields)? = record["data"]?.unwrapped { return fields["note"]?.text ?? "" }
        }
        return ""
    }

    func note(_ key: String) -> String {
        if key.hasPrefix("contract:") { return contractNote(String(key.dropFirst(9))) }
        guard case .object(let notes)? = meta("notes") else { return "" }
        return notes[key]?.text ?? ""
    }

    /// Enregistre une note ; vide, elle est retirée.
    mutating func setNote(_ key: String, _ text: String, now: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.hasPrefix("contract:") {
            let id = String(key.dropFirst(9))
            var fields: [String: JSONValue]?
            for record in otherSheets["Contracts"]?.records ?? [] where record["id"]?.text == id {
                if case .object(let current)? = record["data"]?.unwrapped { fields = current }
            }
            guard var changed = fields else { return }
            changed["note"] = .string(clean)
            upsertRow(sheet: "Contracts", columns: ["id", "data", "savedAt"], id: id,
                      values: ["data": .string(JSONValue.object(changed).jsonText), "savedAt": .string(now)])
            return
        }
        var notes: [String: JSONValue] = [:]
        if case .object(let current)? = meta("notes") { notes = current }
        if clean.isEmpty { notes.removeValue(forKey: key) } else { notes[key] = .string(clean) }
        setMeta("notes", .object(notes))
    }
}

// MARK: Pièces jointes

nonisolated extension Flow {
    /// Noms des fichiers joints à l'opération, dans l'ordre d'ajout.
    var attachments: [String] {
        (extra["files"]?.text ?? "").split(separator: "\n").map { String($0) }
    }
}

nonisolated enum Attachments {
    /// Un nom de fichier sûr et libre : sans séparateur de chemin, et numéroté s'il est déjà pris.
    static func storedName(_ original: String, existing: [String]) -> String {
        var clean = String(original.map { "/:\\\n\r".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.isEmpty { clean = "fichier" }
        guard existing.contains(clean) else { return clean }
        let dot = clean.lastIndex(of: ".")
        let base = dot.map { String(clean[..<$0]) } ?? clean
        let ending = dot.map { String(clean[$0...]) } ?? ""
        var number = 2
        while existing.contains(base + " \(number)" + ending) { number += 1 }
        return base + " \(number)" + ending
    }
}

nonisolated extension Database {
    /// Note qu'un fichier est joint à l'opération. Rend faux si l'opération n'existe pas.
    @discardableResult
    mutating func attach(_ name: String, to flowID: String) -> Bool {
        guard let index = flows.firstIndex(where: { $0.id == flowID }) else { return false }
        var names = flows[index].attachments
        if !names.contains(name) { names.append(name) }
        flows[index].extra["files"] = .string(names.joined(separator: "\n"))
        return true
    }

    mutating func detach(_ name: String, from flowID: String) {
        guard let index = flows.firstIndex(where: { $0.id == flowID }) else { return }
        let names = flows[index].attachments.filter { $0 != name }
        if names.isEmpty {
            flows[index].extra.removeValue(forKey: "files")
        } else {
            flows[index].extra["files"] = .string(names.joined(separator: "\n"))
        }
    }
}

// MARK: Colonnes

/// Les colonnes que l'on a choisi de masquer dans un tableau ; retenu sous forme de texte.
nonisolated struct ColumnSet: Equatable, Sendable {
    private(set) var hidden: [String]

    init(_ text: String = "") {
        hidden = text.split(separator: ",").map { String($0) }
    }

    var text: String { hidden.joined(separator: ",") }

    func shows(_ id: String) -> Bool { !hidden.contains(id) }

    func toggled(_ id: String) -> ColumnSet {
        var copy = self
        if let index = copy.hidden.firstIndex(of: id) { copy.hidden.remove(at: index) } else { copy.hidden.append(id) }
        return copy
    }
}
