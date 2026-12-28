//
//  Profiles.swift
//  PRISM
//
//  Les profils du foyer. À l'ouverture, un code à douze chiffres dit qui est là :
//  un administrateur voit toutes les vignettes, les autres seulement la leur.
//  Un adulte ne voit que ses comptes et les comptes communs ; un enfant, ses
//  seuls comptes, sur un écran simplifié.
//
//  Le code n'est jamais enregistré : seule son empreinte l'est (SHA-256 salé,
//  répété). C'est une barrière d'affichage dans l'app : le fichier de données,
//  lui, n'est pas chiffré.
//

import Foundation

nonisolated struct Profile: Identifiable, Equatable, Sendable {
    enum Role: String, CaseIterable, Sendable {
        case admin
        case adult
        case child

        var title: String {
            switch self {
            case .admin: return "Administrateur"
            case .adult: return "Adulte"
            case .child: return "Enfant"
            }
        }

        var detail: String {
            switch self {
            case .admin: return "voit tout, gère les profils et les réglages"
            case .adult: return "ses comptes et les comptes communs"
            case .child: return "ses comptes seulement, sur un écran simplifié"
            }
        }
    }

    var id: String
    var name: String
    var role: Role
    /// Couleur de la vignette : une des clés de `Profile.colors`.
    var color: String
    /// Les comptes personnels de ce profil. Un compte qui n'appartient à personne est commun.
    var accountIDs: [String]
    var salt: String
    /// Empreinte du code ; vide tant qu'aucun code n'a été choisi.
    var hash: String

    static let colors = ["blue", "red", "green", "orange", "purple", "pink", "teal", "indigo"]
    static let codeLength = 12

    var initial: String { String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased() }

    init(id: String, name: String, role: Role, color: String = "blue", accountIDs: [String] = [], salt: String = "", hash: String = "") {
        self.id = id
        self.name = name
        self.role = role
        self.color = color
        self.accountIDs = accountIDs
        self.salt = salt
        self.hash = hash
    }

    init?(json: JSONValue) {
        guard case .object(let fields) = json, let id = fields["id"]?.text, let name = fields["name"]?.text else { return nil }
        self.id = id
        self.name = name
        self.role = Role(rawValue: fields["role"]?.text ?? "") ?? .adult
        self.color = fields["color"]?.text ?? "blue"
        if case .array(let list)? = fields["accounts"] { accountIDs = list.compactMap { $0.text } } else { accountIDs = [] }
        self.salt = fields["salt"]?.text ?? ""
        self.hash = fields["hash"]?.text ?? ""
    }

    var json: JSONValue {
        .object(["id": .string(id), "name": .string(name), "role": .string(role.rawValue), "color": .string(color),
                 "accounts": .array(accountIDs.map { .string($0) }), "salt": .string(salt), "hash": .string(hash)])
    }

    func matches(code: String) -> Bool {
        !hash.isEmpty && CodeHash.hash(code: code, salt: salt) == hash
    }
}

/// Empreinte d'un code : SHA-256 du sel et du code, répété. Écrit ici pour ne dépendre d'aucune bibliothèque.
nonisolated enum CodeHash {
    static let rounds = 4000

    static func isValid(_ code: String) -> Bool {
        code.count == Profile.codeLength && code.allSatisfy { $0 >= "0" && $0 <= "9" }
    }

    static func hash(code: String, salt: String) -> String {
        var digest = sha256(Array((salt + ":" + code).utf8))
        let tail = Array(salt.utf8)
        for _ in 1..<rounds { digest = sha256(digest + tail) }
        return hex(digest)
    }

    static func newSalt() -> String {
        hex((0..<16).map { _ in UInt8.random(in: 0...255) })
    }

    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef")
        var text = ""
        for byte in bytes {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 15)])
        }
        return text
    }

    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    static func sha256(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var data = message
        let bitLength = UInt64(message.count) * 8
        data.append(0x80)
        while data.count % 64 != 56 { data.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) { data.append(UInt8((bitLength >> UInt64(shift)) & 0xff)) }
        var w = [UInt32](repeating: 0, count: 64)
        var offset = 0
        while offset < data.count {
            for i in 0..<16 {
                let base = offset + i * 4
                w[i] = UInt32(data[base]) << 24 | UInt32(data[base + 1]) << 16 | UInt32(data[base + 2]) << 8 | UInt32(data[base + 3])
            }
            for i in 16..<64 {
                let a = w[i - 15], b = w[i - 2]
                let s0 = (a >> 7 | a << 25) ^ (a >> 18 | a << 14) ^ (a >> 3)
                let s1 = (b >> 17 | b << 15) ^ (b >> 19 | b << 13) ^ (b >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var v = h
            for i in 0..<64 {
                let e = v[4], a = v[0]
                let s1 = (e >> 6 | e << 26) ^ (e >> 11 | e << 21) ^ (e >> 25 | e << 7)
                let ch = (e & v[5]) ^ (~e & v[6])
                let t1 = v[7] &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = (a >> 2 | a << 30) ^ (a >> 13 | a << 19) ^ (a >> 22 | a << 10)
                let maj = (a & v[1]) ^ (a & v[2]) ^ (v[1] & v[2])
                let t2 = s0 &+ maj
                v = [t1 &+ t2, v[0], v[1], v[2], v[3] &+ t1, v[4], v[5], v[6]]
            }
            for i in 0..<8 { h[i] = h[i] &+ v[i] }
            offset += 64
        }
        var out: [UInt8] = []
        for word in h { for shift in stride(from: 24, through: 0, by: -8) { out.append(UInt8((word >> UInt32(shift)) & 0xff)) } }
        return out
    }
}

nonisolated extension Database {
    /// Les profils du foyer, dans l'ordre de leur création. Vide : l'app s'ouvre directement, comme avant.
    var profiles: [Profile] {
        guard case .array(let list)? = meta("profiles") else { return [] }
        return list.compactMap { Profile(json: $0) }
    }

    private mutating func writeProfiles(_ list: [Profile]) {
        setMeta("profiles", .array(list.map { $0.json }))
    }

    /// Le profil que désigne un code, s'il y en a un.
    func profile(forCode code: String) -> Profile? {
        guard CodeHash.isValid(code) else { return nil }
        return profiles.first { $0.matches(code: code) }
    }

    /// Crée ou modifie un profil. `code` : son nouveau code à douze chiffres ; nil garde le code actuel.
    /// Le premier profil est forcément un administrateur, et il en reste toujours un.
    mutating func saveProfile(_ profile: Profile, code: String?) throws {
        var list = profiles
        var saved = profile
        saved.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !saved.name.isEmpty else { throw OperationError.invalid("Donnez un nom au profil.") }
        if list.contains(where: { $0.id != saved.id && $0.name.lowercased() == saved.name.lowercased() }) {
            throw OperationError.invalid("Un autre profil porte déjà ce nom.")
        }
        let existing = list.first { $0.id == saved.id }
        if list.filter({ $0.id != saved.id }).allSatisfy({ $0.role != .admin }) && saved.role != .admin {
            throw OperationError.invalid(list.isEmpty ? "Le premier profil doit être un administrateur."
                                                      : "Il doit rester au moins un administrateur.")
        }
        if let code {
            guard CodeHash.isValid(code) else { throw OperationError.invalid("Le code doit compter douze chiffres.") }
            if list.contains(where: { $0.id != saved.id && $0.matches(code: code) }) {
                throw OperationError.invalid("Ce code est déjà celui d'un autre profil.")
            }
            saved.salt = CodeHash.newSalt()
            saved.hash = CodeHash.hash(code: code, salt: saved.salt)
        } else if let existing {
            saved.salt = existing.salt
            saved.hash = existing.hash
        }
        guard !saved.hash.isEmpty else { throw OperationError.invalid("Choisissez un code à douze chiffres pour ce profil.") }
        let known = Set(accounts.map { $0.id })
        saved.accountIDs = saved.accountIDs.filter { known.contains($0) }
        // Un compte n'a qu'un titulaire : l'attribuer ici le retire aux autres.
        for index in list.indices where list[index].id != saved.id {
            list[index].accountIDs.removeAll { saved.accountIDs.contains($0) }
        }
        if let index = list.firstIndex(where: { $0.id == saved.id }) { list[index] = saved } else { list.append(saved) }
        writeProfiles(list)
    }

    /// Supprime un profil. Ses comptes redeviennent communs. Le dernier administrateur ne part qu'avec tous les autres.
    mutating func deleteProfile(id: String) throws {
        var list = profiles
        guard let target = list.first(where: { $0.id == id }) else { return }
        list.removeAll { $0.id == id }
        if target.role == .admin && !list.isEmpty && list.allSatisfy({ $0.role != .admin }) {
            throw OperationError.invalid("Il doit rester au moins un administrateur. Supprimez d'abord les autres profils, ou nommez un autre administrateur.")
        }
        writeProfiles(list)
    }

    /// Le titulaire de chaque compte personnel : identifiant de compte → profil.
    var accountOwners: [String: Profile] {
        var owners: [String: Profile] = [:]
        for profile in profiles { for id in profile.accountIDs { owners[id] = profile } }
        return owners
    }

    /// Les comptes que voit un profil : tous pour un administrateur ; les siens et les communs pour un adulte ;
    /// les siens seulement pour un enfant.
    func visibleAccountIDs(for profile: Profile) -> Set<String> {
        let all = Set(accounts.map { $0.id })
        switch profile.role {
        case .admin: return all
        case .child: return all.intersection(profile.accountIDs)
        case .adult:
            let owned = Set(profiles.filter { $0.id != profile.id }.flatMap { $0.accountIDs })
            return all.subtracting(owned)
        }
    }

    /// Les données telles que les voit un profil : les comptes cachés disparaissent, avec leurs opérations et
    /// tout ce qui leur est rattaché (charges fixes, objectifs, titres). Rien d'autre n'est modifié.
    func scoped(to profile: Profile) -> Database {
        guard profile.role != .admin else { return self }
        let visible = visibleAccountIDs(for: profile)
        let hidden = Set(accounts.map { $0.id }).subtracting(visible)
        guard !hidden.isEmpty else { return self }
        var copy = self
        copy.accounts = accounts.filter { visible.contains($0.id) }
        copy.flows = flows.filter { visible.contains($0.accountID) }
        let accountColumns: Set<String> = ["account", "accountId", "dest"]
        for (name, table) in otherSheets {
            var indexes = table.columns.indices.filter { accountColumns.contains(table.columns[$0]) }
            // Les réglages d'un compte-titres sont rangés sous l'identifiant du compte.
            if name == "InvAccounts", let idIndex = table.columns.firstIndex(of: "id") { indexes.append(idIndex) }
            guard !indexes.isEmpty else { continue }
            var kept = table
            kept.rows = table.rows.filter { row in
                !indexes.contains { $0 < row.count && row[$0].text.map { hidden.contains($0) } == true }
            }
            copy.otherSheets[name] = kept
        }
        return copy
    }
}
