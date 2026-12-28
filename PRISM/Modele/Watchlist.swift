//
//  Watchlist.swift
//  PRISM
//
//  Les titres que l'on suit sans les détenir : ils entrent dans « Marché et
//  signaux » et leurs cours sont relevés avec ceux du portefeuille.
//

import Foundation

nonisolated struct WatchedStock: Identifiable, Equatable, Sendable {
    /// Code du titre, tel qu'il sert à relever ses cours (« AI.PA »).
    var ticker: String
    var name: String
    var id: String { ticker }
}

nonisolated extension Database {
    /// Les titres suivis sans être détenus, par ordre alphabétique.
    var watchlist: [WatchedStock] {
        let list: [WatchedStock] = (meta("watchlist")?.items ?? []).compactMap { entry in
            guard case .object(let fields) = entry, let ticker = fields["ticker"]?.text, !ticker.isEmpty else { return nil }
            return WatchedStock(ticker: ticker, name: fields["name"]?.text ?? ticker)
        }
        return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private mutating func writeWatchlist(_ list: [WatchedStock]) {
        setMeta("watchlist", .array(list.map { .object(["ticker": .string($0.ticker), "name": .string($0.name)]) }))
    }

    /// Ajoute un titre au suivi. Refuse un code vide, un indice, un titre déjà suivi ou déjà en portefeuille.
    mutating func watch(ticker: String, name: String) throws {
        let code = ticker.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { throw OperationError.invalid("Indiquez le code du titre, par exemple AI.PA.") }
        guard !MarketIndex.isIndex(code) else { throw OperationError.invalid("Les indices sont déjà suivis.") }
        if holdings.contains(where: { $0.ticker.uppercased() == code }) { throw OperationError.invalid("Ce titre est déjà dans votre portefeuille.") }
        var list = watchlist
        if list.contains(where: { $0.ticker.uppercased() == code }) { throw OperationError.invalid("Ce titre est déjà suivi.") }
        list.append(WatchedStock(ticker: code, name: label.isEmpty ? code : label))
        writeWatchlist(list)
    }

    /// Retire un titre du suivi. Ses cours déjà relevés sont gardés.
    mutating func unwatch(_ ticker: String) {
        writeWatchlist(watchlist.filter { $0.ticker != ticker })
    }

    /// Les codes dont il faut relever les cours : titres détenus, titres suivis, sans doublon.
    var quotedTickers: [String] {
        var seen: Set<String> = []
        var list: [String] = []
        for ticker in holdings.map({ $0.ticker }) + watchlist.map({ $0.ticker }) where !ticker.isEmpty && seen.insert(ticker).inserted { list.append(ticker) }
        return list.sorted()
    }
}
