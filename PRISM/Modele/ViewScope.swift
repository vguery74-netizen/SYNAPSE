//
//  ViewScope.swift
//  PRISM
//
//  Ce que montrent les écrans. Par défaut : les comptes de l'utilisateur, et eux seuls. Le compte commun et ceux
//  d'un autre membre du foyer n'entrent dans les totaux que si on le demande.
//
//  Seul l'affichage change : ni les opérations, ni le découpage des périodes, ni les clôtures n'en dépendent.
//

import Foundation

/// La vue choisie, de la plus personnelle à la plus large.
nonisolated enum ViewScope: String, CaseIterable, Identifiable, Sendable {
    case mine, withCommon, household

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mine: return "Mes comptes"
        case .withCommon: return "Avec le compte commun"
        case .household: return "Tout le foyer"
        }
    }
}

/// À qui est un compte, pour la personne qui regarde.
nonisolated enum AccountHolding: Sendable {
    /// À elle.
    case mine
    /// Au couple ou au foyer.
    case common
    /// À un autre membre du foyer.
    case other
    /// Suivi à part (enfant, proche) : hors de tous les totaux, quelle que soit la vue.
    case apart
}

nonisolated extension Database {
    private static let commonKey = "commonAccounts"

    /// Les choix faits à la main dans la fiche d'un compte : commun, ou non.
    private var commonChoices: [String: Bool] {
        guard case .object(let fields)? = meta(Self.commonKey) else { return [:] }
        return fields.compactMapValues { $0.number.map { $0 != 0 } }
    }

    mutating func setCommon(_ isCommon: Bool, accountID: String) {
        var fields: [String: JSONValue] = [:]
        if case .object(let known)? = meta(Self.commonKey) { fields = known }
        fields[accountID] = .number(isCommon ? 1 : 0)
        setMeta(Self.commonKey, .object(fields))
    }

    /// Un compte nommé « Compte joint » ou « Commun » est commun, sauf avis contraire.
    static func soundsCommon(_ name: String) -> Bool {
        let words = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter }
        return words.contains { ["commun", "communs", "commune", "joint", "joints"].contains($0) }
    }

    /// À qui est chaque compte. `viewer` : le profil entré ; sans lui, l'administrateur du foyer, ou le déclarant.
    /// Dans l'ordre : suivi à part, titulaire désigné dans les profils, choix fait sur le compte, puis ce que l'on
    /// peut déduire (les comptes sans titulaire quand j'ai les miens, le titulaire repris de Balance, le nom).
    func holdings(viewer: Profile?) -> [String: AccountHolding] {
        let apart = separateAccountIDs, owners = accountOwners, choices = commonChoices
        let me = viewer ?? profiles.first { $0.role == .admin }
        let hasOwn = me.map { !$0.accountIDs.isEmpty } ?? false
        let holders = me == nil ? balanceHoldings : [:]
        var result: [String: AccountHolding] = [:]
        for account in accounts {
            if apart.contains(account.id) {
                result[account.id] = .apart
            } else if let owner = owners[account.id] {
                result[account.id] = owner.id == me?.id ? .mine : .other
            } else if let isCommon = choices[account.id] {
                result[account.id] = isCommon ? .common : .mine
            } else if hasOwn {
                result[account.id] = .common
            } else if let known = holders[account.id] {
                result[account.id] = known
            } else {
                result[account.id] = Self.soundsCommon(account.name) ? .common : .mine
            }
        }
        return result
    }

    /// Les titulaires repris de Balance : le déclarant, son conjoint, ou un titulaire du foyer comme « Commun ».
    private var balanceHoldings: [String: AccountHolding] {
        guard case .object(let foyer)? = meta("foyer"), case .array(let holders)? = foyer["holders"],
              case .object(let owners)? = foyer["accountHolders"] else { return [:] }
        func plain(_ text: String?) -> String? {
            text?.trimmingCharacters(in: .whitespaces).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        }
        let first = plain(foyer["nomDeclarant"]?.text), second = plain(foyer["nomConjoint"]?.text)
        var kinds: [String: AccountHolding] = [:]
        for holder in holders {
            guard case .object(let fields) = holder, let id = fields["id"]?.text else { continue }
            let name = plain(fields["name"]?.text)
            if let first, name == first { kinds[id] = .mine } else if let second, name == second { kinds[id] = .other } else { kinds[id] = .common }
        }
        return owners.compactMapValues { $0.text.flatMap { kinds[$0] } }
    }

    /// Les comptes que la vue laisse de côté. Vide si elle ne laisserait rien : mieux vaut tout montrer qu'un écran vide.
    func hiddenAccountIDs(scope: ViewScope, viewer: Profile?) -> Set<String> {
        let holdings = holdings(viewer: viewer)
        let hidden: Set<String> = Set(holdings.filter { entry in
            switch entry.value {
            case .common: return scope == .mine
            case .other: return scope != .household
            case .mine, .apart: return false
            }
        }.map { $0.key })
        let remains = holdings.contains { $0.value != .apart && !hidden.contains($0.key) }
        return remains ? hidden : []
    }

    /// Les vues utiles : une seule quand tous les comptes sont à la même personne.
    func viewScopes(viewer: Profile?) -> [ViewScope] {
        guard !hiddenAccountIDs(scope: .mine, viewer: viewer).isEmpty else { return [] }
        let kinds = holdings(viewer: viewer).values
        var scopes: [ViewScope] = [.mine]
        if kinds.contains(where: { $0 == .common }) { scopes.append(.withCommon) }
        if kinds.contains(where: { $0 == .other }) { scopes.append(.household) }
        return scopes
    }
}
