//
//  JSONValue.swift
//  PRISM
//
//  Une valeur JSON quelconque. Les feuilles exportées de Balance mélangent
//  textes, nombres, booléens et cellules vides dans une même colonne : on les
//  lit telles quelles, puis chaque modèle y prend ce dont il a besoin.
//

import Foundation

nonisolated enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Valeur JSON non reconnue")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// Texte de la cellule, ou nil si elle est vide. Un nombre entier s'écrit sans décimale.
    var text: String? {
        switch self {
        case .string(let value):
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .number(let value):
            if value == value.rounded(), abs(value) < 1e15 {
                return String(Int64(value))
            }
            return String(value)
        case .bool(let value):
            return value ? "true" : "false"
        default:
            return nil
        }
    }

    /// Nombre de la cellule. Accepte « 12,50 » comme « 12.50 » ; nil si ce n'est pas un nombre.
    var number: Double? {
        switch self {
        case .number(let value):
            return value
        case .string(let value):
            let cleaned = value
                .replacingOccurrences(of: "\u{00A0}", with: "")
                .replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: ",", with: ".")
            return Double(cleaned)
        default:
            return nil
        }
    }

    /// Vrai pour `true`, « TRUE », « true » ou 1.
    var flag: Bool {
        switch self {
        case .bool(let value): return value
        case .string(let value): return value.lowercased() == "true"
        case .number(let value): return value == 1
        default: return false
        }
    }
}

nonisolated extension JSONValue {
    /// Une cellule peut contenir du JSON sous forme de texte : rend alors la valeur décodée.
    var unwrapped: JSONValue {
        guard case .string(let text) = self else { return self }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else { return self }
        return (try? JSONDecoder().decode(JSONValue.self, from: Data(trimmed.utf8))) ?? self
    }

    /// Texte JSON de la valeur, pour l'écrire dans une cellule.
    var jsonText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self), let text = String(data: data, encoding: .utf8) else { return "null" }
        return text
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    var items: [JSONValue] {
        if case .array(let list) = self { return list }
        return []
    }
}
