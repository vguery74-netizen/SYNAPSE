//
//  QuoteFeed.swift
//  BOURSE
//
//  Le relevé des cours de l'app Bourse : cours, séances, dividendes et divisions, convertis en
//  euros au taux du jour, puis les alertes comparées aux nouvelles clôtures.
//

import Foundation
import Observation
import UserNotifications

@Observable
final class QuoteFeed {
    static let dayKey = "prism.quotesRefreshedOn"
    static let automaticKey = "prism.quotesAutomatic"
    static let notifyKey = "bourse.alerts.notify"

    private(set) var isRunning = false
    private(set) var report: String?
    private(set) var done = 0
    private(set) var total = 0

    private static func rates(_ currency: String, deep: Bool) async throws -> [QuotePoint] {
        guard let code = Conversion.rateTicker(currency) else { throw OperationError.invalid("devise " + currency + " non reconnue") }
        return try await QuoteFetcher.fetch(ticker: code, deep: deep).points
    }

    func run(store: DataStore) async {
        guard !isRunning, let database = store.database else { return }
        isRunning = true
        defer { isRunning = false }
        let held: Set<String> = Set(database.holdings.map { $0.ticker } + database.watchlist.map { $0.ticker } + database.priceAlerts.map { $0.ticker })
        let tickers: [String] = held.sorted() + MarketIndex.all.map { $0.ticker }
        let known: Set<String> = database.deepQuoteTickers
        let knownSessions: Set<String> = database.deepBarTickers
        let infos: [String: AssetInfo] = database.assetInfos
        done = 0
        total = tickers.count
        var points: [String: [QuotePoint]] = [:]
        var sessions: [String: [DayBar]] = [:]
        var dividends: [String: [QuotePoint]] = [:]
        var splits: [String: [QuotePoint]] = [:]
        var learned: [AssetInfo] = []
        var deepened: [String] = []
        var problems: [String] = []
        var rateCache: [String: [QuotePoint]] = [:]

        for ticker in tickers {
            if Task.isCancelled { break }
            do {
                let isIndex: Bool = MarketIndex.isIndex(ticker)
                // Tout l'historique la première fois, trois mois ensuite.
                let isDeep: Bool = !known.contains(ticker) || !knownSessions.contains(ticker) || (!isIndex && infos[ticker] == nil)
                let result = try await QuoteFetcher.fetch(ticker: ticker, deep: isDeep)
                let currency: String = result.currency ?? "EUR"
                var closes: [QuotePoint] = result.points
                var bars: [DayBar] = result.bars
                var paid: [QuotePoint] = result.extras.dividends
                if !isIndex, currency != "EUR" {
                    let key: String = currency + (isDeep ? "|deep" : "")
                    if rateCache[key] == nil { rateCache[key] = try await QuoteFeed.rates(currency, deep: isDeep) }
                    let rates: [QuotePoint] = rateCache[key] ?? []
                    closes = Conversion.euros(closes, rates: rates, currency: currency)
                    bars = Conversion.euros(bars, rates: rates, currency: currency)
                    paid = Conversion.euros(paid, rates: rates, currency: currency)
                }
                if closes.isEmpty {
                    problems.append(ticker + " : aucun cours")
                } else {
                    points[ticker] = closes
                    if !bars.isEmpty { sessions[ticker] = bars }
                    if !isIndex {
                        dividends[ticker] = paid
                        splits[ticker] = result.extras.splits
                        learned.append(AssetInfo(ticker: ticker, kind: result.extras.kind, currency: currency, exchange: result.extras.exchange))
                    }
                    if isDeep { deepened.append(ticker) }
                }
            } catch {
                problems.append(ticker + " : " + error.localizedDescription)
            }
            done += 1
        }

        var fired: [PriceAlert] = []
        if !points.isEmpty {
            store.update(undoable: false) { database in
                database.mergeQuotes(points)
                database.markDeepQuotes(deepened)
                database.mergeBars(sessions)
                database.markDeepBars(deepened)
                database.mergeDividends(dividends)
                database.mergeSplits(splits)
                for info in learned { database.learnInfo(ticker: info.ticker, kind: info.kind, currency: info.currency, exchange: info.exchange) }
                fired = database.checkAlerts()
            }
            UserDefaults.standard.set(Formats.todayISO(), forKey: QuoteFeed.dayKey)
        }
        var text: String = "\(points.count) sur \(tickers.count) titres et indices à jour."
        if !problems.isEmpty { text += " Non mis à jour : " + problems.joined(separator: " ; ") + "." }
        report = text
        QuoteFeed.notify(fired)
    }

    private static func notify(_ alerts: [PriceAlert]) {
        guard !alerts.isEmpty, UserDefaults.standard.bool(forKey: notifyKey) else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = AlertDelegate.shared
        for alert in alerts.prefix(5) {
            let content = UNMutableNotificationContent()
            content.title = alert.name + " : " + alert.kind.title.lowercased()
            content.body = "Le niveau choisi a été atteint à la clôture du " + Formats.day(alert.fired ?? "") + "."
            content.userInfo = ["section": BourseSection.alerts.rawValue]
            center.add(UNNotificationRequest(identifier: "bourse." + alert.id, content: content, trigger: nil))
        }
    }
}
