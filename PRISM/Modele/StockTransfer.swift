//
//  StockTransfer.swift
//  PRISM
//
//  Le passage de la bourse vers son app à part. PRISM écrit un fichier qui ne
//  contient que les comptes de placement, leurs versements et tout ce qui touche
//  aux titres, avec les valeurs qu'il calcule lui-même. L'autre app refait le
//  calcul et compare, compte par compte, avant de reprendre quoi que ce soit.
//

import Foundation

nonisolated struct StockTransfer: Codable, Sendable {
    /// Ce que PRISM affiche pour un compte, au jour du fichier.
    struct Check: Codable, Equatable, Identifiable, Sendable {
        var id: String
        var name: String
        var stock: Double
        var cash: Double
        var paid: Double
        var isFullyPriced: Bool
        var value: Double { stock + cash }

        init(_ portfolio: PortfolioAccount) {
            id = portfolio.id
            name = portfolio.account.name
            stock = portfolio.stock
            cash = portfolio.cash
            paid = portfolio.paid
            isFullyPriced = portfolio.isFullyPriced
        }
    }

    /// Un compte vu des deux côtés.
    struct Comparison: Identifiable, Sendable {
        var id: String
        var name: String
        var expected: Double?
        var found: Double?
        var isExact: Bool
    }

    static let expectedFormat = "prism-bourse"

    var format: String
    var version: Int
    var day: String
    var checks: [Check]
    var database: Database

    init(database: Database, day: String) {
        format = StockTransfer.expectedFormat
        version = 1
        self.day = day
        checks = Ledger(database: database, today: day).portfolios.map { Check($0) }
        self.database = database.stocksOnly
    }

    static func read(_ data: Data) throws -> StockTransfer {
        let file: StockTransfer
        do {
            file = try JSONDecoder().decode(StockTransfer.self, from: data)
        } catch {
            throw OperationError.invalid("Ce fichier n'est pas un passage de PRISM vers Bourse.")
        }
        guard file.format == expectedFormat, file.version == 1 else {
            throw OperationError.invalid("Ce fichier vient d'une autre version de PRISM.")
        }
        return file
    }

    /// Refait le calcul sur les données du fichier et le compare, au centime, à ce que PRISM affichait.
    var comparisons: [Comparison] {
        let found: [Check] = Ledger(database: database, today: day).portfolios.map { Check($0) }
        var ids: [String] = checks.map { $0.id }
        for check in found where !ids.contains(check.id) { ids.append(check.id) }
        return ids.map { id in
            let before = checks.first { $0.id == id }
            let after = found.first { $0.id == id }
            var isExact = false
            if let before, let after {
                isExact = abs(before.stock - after.stock) < 0.005 && abs(before.cash - after.cash) < 0.005
                    && abs(before.paid - after.paid) < 0.005 && before.isFullyPriced == after.isFullyPriced
            }
            return Comparison(id: id, name: before?.name ?? after?.name ?? "Compte", expected: before?.value, found: after?.value, isExact: isExact)
        }
    }
}

nonisolated extension Database {
    /// Les feuilles de la bourse : titres, ordres, cours, séances, liquidités, analyses.
    static let stockSheets: Set<String> = ["InvHoldings", "InvTrades", "InvQuotes", "InvHistory", "InvBars", "InvAccounts", "Analyses",
                                           "InvInfo", "InvTargets", "InvDividends", "InvSplits", "InvAlerts", "InvPlans"]
    /// Les réglages de la bourse, rangés dans Meta.
    static let stockMetaKeys: [String] = ["watchlist", "quotesDeep", "barsDeep", "universes", "dividendsIgnored", "splitsSettled"]

    /// La part « bourse » des données, et rien d'autre : ni compte courant, ni dépense, ni paie, ni foyer, ni profil.
    /// Des versements sur les comptes de placement, il ne reste que la date, le sens et le montant.
    var stocksOnly: Database {
        var copy = self
        copy.accounts = accounts.filter { $0.isInvestment }
        let kept = Set(copy.accounts.map { $0.id })
        copy.banks = []
        copy.categories = []
        copy.flows = flows.filter { kept.contains($0.accountID) }.map { flow in
            var bare = flow
            bare.category = nil
            bare.subcategory = nil
            bare.label = flow.isIncome ? "Versement" : "Retrait"
            bare.transferID = nil
            bare.note = nil
            bare.extra = [:]
            return bare
        }
        copy.otherSheets = otherSheets.filter { Database.stockSheets.contains($0.key) }
        for key in Database.stockMetaKeys {
            if let value = meta(key) { copy.setMeta(key, value) }
        }
        return copy
    }

    /// Reprend de PRISM les comptes et leurs versements, sans toucher aux titres, aux ordres ni aux cours d'ici.
    /// Un compte absent du fichier est gardé s'il porte encore des titres.
    mutating func refreshDeposits(from other: Database) {
        let incoming = other.stocksOnly
        let known = Set(incoming.accounts.map { $0.id })
        let used = Set(holdings.map { $0.accountID })
        let orphans = accounts.filter { !known.contains($0.id) && (used.contains($0.id) || Database.isBookOwned($0.id)) }
        let orphanIDs = Set(orphans.map { $0.id })
        // Un versement saisi ici est gardé, sauf si PRISM l'apporte à son tour (même compte, même montant, à cinq jours près).
        let own = flows.filter { flow in
            guard !orphanIDs.contains(flow.accountID) else { return true }
            guard known.contains(flow.accountID), Database.isBookOwned(flow.id) else { return false }
            return !incoming.flows.contains { $0.accountID == flow.accountID && $0.isIncome == flow.isIncome && abs($0.amount - flow.amount) < 0.005 && abs(Dates.daysBetween($0.date, flow.date)) <= 5 }
        }
        flows = incoming.flows + own
        accounts = incoming.accounts + orphans
    }
}
