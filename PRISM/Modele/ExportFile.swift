//
//  ExportFile.swift
//  PRISM
//
//  Le fichier produit par « Export complet » dans l'appli Google :
//  une entrée par feuille du classeur, avec ses en-têtes et ses lignes.
//

import Foundation

/// Une feuille du classeur : noms de colonnes, puis une ligne par enregistrement.
nonisolated struct ExportTable: Codable, Sendable {
    var columns: [String]
    var rows: [[JSONValue]]

    /// Chaque ligne sous forme de dictionnaire « colonne → valeur ».
    var records: [[String: JSONValue]] {
        rows.map { row in
            var record: [String: JSONValue] = [:]
            for (index, column) in columns.enumerated() where index < row.count {
                record[column] = row[index]
            }
            return record
        }
    }
}

nonisolated struct ExportFile: Codable, Sendable {
    /// Toujours « balance-export » : sert à refuser un fichier qui n'en est pas un.
    var format: String
    var version: Int
    var exportedAt: String?
    var today: String?
    var timeZone: String?
    var sheets: [String: ExportTable]

    static let expectedFormat = "balance-export"

    /// Enregistrements d'une feuille ; liste vide si elle n'existe pas.
    func records(_ sheet: String) -> [[String: JSONValue]] {
        sheets[sheet]?.records ?? []
    }
}

nonisolated enum ImportError: LocalizedError {
    case notAnExport
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .notAnExport:
            return "Ce fichier n'est pas un export complet de Balance."
        case .unreadable(let detail):
            return "Fichier illisible : \(detail)"
        }
    }
}
