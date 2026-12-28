//
//  Keychain.swift
//  PRISM
//
//  La clé de l'API est rangée dans le trousseau du Mac, jamais dans le fichier
//  de données ni dans les préférences.
//

import Foundation
import Security

enum Keychain {
    private static let service = "PRISM"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func read(_ account: String) -> String? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        let value = String(decoding: data, as: UTF8.self)
        return value.isEmpty ? nil : value
    }

    /// Enregistre la valeur, ou l'efface si elle est vide. Rend faux si le trousseau a refusé.
    @discardableResult
    static func save(_ value: String, account: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        var request = query(account)
        request[kSecValueData as String] = Data(trimmed.utf8)
        return SecItemAdd(request as CFDictionary, nil) == errSecSuccess
    }
}
