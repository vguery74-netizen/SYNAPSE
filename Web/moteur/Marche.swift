//
//  Marche.swift
//  Marché et signaux : la lecture technique des titres suivis et des indices,
//  calculée par les mêmes indicateurs que sur le Mac, à partir des cours
//  connus. L'iPhone ne télécharge pas de cours : ils viennent du Mac, ou se
//  saisissent à la main.
//

import Foundation

extension Extra {
    private func pct(_ value: Double?, signed: Bool = true) -> String {
        guard let value else { return "—" }
        let rounded = (value * 1000).rounded() / 10
        let text = Formats.decimal(abs(rounded)) + " %"
        if !signed { return text }
        return (rounded > 0.04 ? "+" : (rounded < -0.04 ? "−" : "")) + text
    }
    private func tone(_ value: Double?) -> String { (value ?? 0) > 0.0004 ? "good" : ((value ?? 0) < -0.0004 ? "bad" : "soft") }
    private func price(_ value: Double?) -> String { value.map { Formats.euros($0) } ?? "—" }
    private func number(_ value: Double?) -> String { value.map { Formats.decimal(($0 * 100).rounded() / 100) } ?? "—" }

    private func bias(_ score: Int) -> (String, String) {
        if score >= 3 { return ("Haussier", "good") }
        if score <= -3 { return ("Baissier", "bad") }
        return ("Neutre", "soft")
    }

    /// Titres que l'on suit sans les détenir : la même liste que sur le Mac.
    var watchlist: [WatchedStock] { database.watchlist }

    /// Les titres suivis, avec leur nom ; puis les indices dont on a des cours.
    private var followed: [(ticker: String, name: String, isIndex: Bool)] {
        var seen: Set<String> = []
        var list: [(String, String, Bool)] = []
        for holding in database.holdings where !holding.ticker.isEmpty && seen.insert(holding.ticker).inserted {
            list.append((holding.ticker, holding.name, false))
        }
        for entry in watchlist where seen.insert(entry.ticker).inserted { list.append((entry.ticker, entry.name, false)) }
        for index in MarketIndex.all where database.quoteSeries[index.ticker] != nil { list.append((index.ticker, index.name, true)) }
        return list.map { (ticker: $0.0, name: $0.1, isIndex: $0.2) }
    }

    func market() -> J {
        let series = database.quoteSeries
        func line(_ entry: (ticker: String, name: String, isIndex: Bool)) -> J {
            let points = series[entry.ticker] ?? []
            let reading = TechnicalReading(points: points)
            guard let last = reading.last else {
                return row(entry.name, detail: "aucun cours connu", tone: "soft", badge: badge(entry.name),
                           action: readOnly || entry.isIndex ? nil : formAction("quote", ["ticker": s(entry.ticker)]))
            }
            let label = bias(reading.score)
            var detail = "Tendance " + reading.trend.title
            if let rsi = reading.rsi { detail += " · RSI " + String(Int(rsi.rounded())) }
            detail += " · " + label.0.lowercased()
            let value = (entry.isIndex ? Formats.decimal((last * 100).rounded() / 100) : Formats.euros(last)) + "  " + pct(reading.change)
            return row(entry.name, detail: detail, value: value, tone: tone(reading.change), badge: badge(entry.name), action: open("stock", ["ticker": s(entry.ticker)]))
        }
        let all = followed
        let stocks = all.filter { !$0.isIndex }.map { line($0) }
        let indices = all.filter { $0.isIndex }.map { line($0) }
        let latest = all.compactMap { series[$0.ticker]?.last?.date }.max()
        var sections: [J] = []
        if stocks.isEmpty && indices.isEmpty {
            sections.append(section("", [text(readOnly ? "Aucun titre suivi. Créez vos lignes dans Portefeuille sur le Mac, mettez les cours à jour, puis actualisez ici."
                                                       : "Aucun titre suivi. Les titres se créent dans Portefeuille sur le Mac ; l'iPhone lit ensuite leurs cours.")]))
        }
        var mine = stocks
        if !readOnly { mine.append(button("Suivre un titre", formAction("watch"))) }
        sections.append(section("Mes titres", mine, note: "Toucher un titre pour sa lecture complète : tendance, indicateurs, niveaux, signaux, stratégies."))
        sections.append(section("Indices", indices, note: indices.isEmpty ? "" : ReadingGuide.indices))
        var notes: [J] = [text((latest.map { "Derniers cours connus : " + Formats.day($0) + ". " } ?? "")
                               + (readOnly ? "Les cours se mettent à jour sur le Mac ; « Actualiser depuis le Mac » les apporte ici."
                                           : "L'iPhone ne télécharge pas de cours : saisissez-les à la main, ou passez par PRISM sur Mac."))]
        notes.append(row("Comprendre les indicateurs", icon: "help", action: open("glossary")))
        sections.append(section("À savoir", notes, note: "Ces lectures décrivent le passé des cours. Elles ne sont pas un conseil d'achat ou de vente."))
        return screen("Marché et signaux", sections)
    }

    func stock(_ p: [String: J]) -> J {
        let ticker = p.str("ticker")
        let points = database.quoteSeries[ticker] ?? []
        let index = MarketIndex.all.first { $0.ticker == ticker }
        let name = index?.name ?? database.holdings.first { $0.ticker == ticker }?.name ?? watchlist.first { $0.ticker == ticker }?.name ?? ticker
        let isWatched = watchlist.contains { $0.ticker == ticker }
        let unfollow: [J] = isWatched && !readOnly ? [button("Ne plus suivre ce titre", act("watch.remove", ["ticker": s(ticker)], confirm: "Le titre quitte la liste. Ses cours saisis sont gardés."), style: "danger")] : []
        let reading = TechnicalReading(points: points)
        func money(_ value: Double?) -> String { index == nil ? price(value) : number(value) }
        guard reading.last != nil else {
            var items: [J] = [text("Aucun cours connu pour ce titre.")]
            if !readOnly && index == nil { items.append(button("Saisir un cours", formAction("quote", ["ticker": s(ticker)]))) }
            return screen(name, subtitle: ticker, [section("", items + unfollow)])
        }
        let label = bias(reading.score)
        var sections: [J] = [section("", [figures([
            figure("Dernier cours", money(reading.last), note: reading.lastDate.map { Formats.day($0) } ?? ""),
            figure("Séance", pct(reading.change), tone: tone(reading.change)),
            figure("Biais", label.0, note: "score " + (reading.score > 0 ? "+" : "") + String(reading.score) + " sur 5", tone: label.1)
        ])])]
        if let alert = StrategyAlert(points: points, last: 1260) {
            let look = alert.kind == .buy ? ("good", "up") : (alert.kind == .sell ? ("bad", "in") : ("soft", "check"))
            var detail = "« " + alert.strategy.title + " » : " + pct(alert.result.total)
            if let reference = alert.reference { detail += " contre " + pct(reference) + " en gardant le titre" }
            var items: [J] = [row(alert.title, detail: alert.isFresh ? alert.when + (alert.last.map { ", à " + money($0.price) } ?? "") : alert.when,
                                  tone: alert.isFresh ? look.0 : "", badge: badge(symbol: look.1, tone: look.0)), text(detail + ".")]
            if !alert.beatsHolding { items.append(text("Aucune règle n'a fait mieux que de garder le titre : lisez ce signal avec prudence.")) }
            sections.append(section("Meilleure règle sur l'historique", items, note: "Une règle qui a marché hier peut échouer demain : ce n'est pas un conseil d'achat ou de vente."))
        }
        // La décision du jour : tous les outils votent (figures, chandeliers, indicateurs de trader quand le Mac a
        // relevé les séances complètes), avec le plan de risque.
        let candles = database.candles(for: ticker)
        let reference = MarketIndex.benchmark(for: ticker)
        if let decision = TradeDecision(candles: candles, benchmark: reference.flatMap { database.quoteSeries[$0.ticker] } ?? [], benchmarkName: reference?.name ?? "") {
            let look = decision.verdict == .buy ? ("good", "up") : (decision.verdict == .sell ? ("bad", "in") : ("soft", "check"))
            var items: [J] = [row(decision.verdict.title, detail: decision.headline, tone: decision.verdict == .wait ? "" : look.0, badge: badge(symbol: look.1, tone: look.0))]
            if let plan = decision.plan {
                items.append(figures([
                    figure("Stop", money(plan.stop), note: plan.stopReason, tone: "bad"),
                    figure("Objectif", money(plan.target), note: plan.targetReason, tone: "good"),
                    figure("Gain pour risque", plan.ratio.map { Formats.decimal($0) + " pour 1" } ?? "—")
                ]))
            }
            for vote in decision.forBuying { items.append(row(vote.title, detail: vote.detail, value: "achat", tone: "good")) }
            for vote in decision.forSelling { items.append(row(vote.title, detail: vote.detail, value: "vente", tone: "bad")) }
            for vote in decision.neutral { items.append(row(vote.title, detail: vote.detail, value: "sans avis")) }
            if decision.lacksSessions {
                items.append(text("Les séances complètes de ce titre ne sont pas relevées : chandeliers, volume, ATR, ADX, Ichimoku et SAR ne votent pas. Elles se téléchargent sur le Mac (« Mettre à jour les cours »)."))
            }
            sections.append(section("Décision du jour", items, note: "Chaque outil vote avec un poids fixé par PRISM ; une figure ne pèse que selon ce qu'elle a donné par le passé sur ce titre. Ce n'est pas un conseil d'achat ou de vente."))
            let recent = decision.chart.recent
            if !recent.isEmpty {
                sections.append(section("Figures validées récemment", recent.map { pattern in
                    var detail = "Validée le " + Formats.day(pattern.date) + " à " + money(pattern.level)
                    if let target = pattern.target { detail += " ; objectif " + money(target) }
                    if let stop = pattern.stop { detail += " ; invalidée " + (pattern.direction > 0 ? "sous " : "au-dessus de ") + money(stop) }
                    detail += ". Sur ce titre : " + decision.chart.stats(for: pattern.kind).summary + "."
                    return row(pattern.kind.title, detail: detail, value: pattern.direction > 0 ? "achat" : "vente", tone: pattern.direction > 0 ? "good" : "bad")
                }, note: "Double sommet, double creux, tête-épaules, triangles, canaux, drapeaux, cassures, divergences : voir le lexique."))
            }
            if !decision.candleSignals.isEmpty {
                sections.append(section("Chandeliers des trois dernières séances", decision.candleSignals.map {
                    row($0.kind.title, detail: Formats.day($0.date) + " : " + $0.kind.meaning, tone: $0.kind.direction > 0 ? "good" : ($0.kind.direction < 0 ? "bad" : ""))
                }))
            }
        }
        let curve = points.suffix(260).map { n($0.price) }
        if curve.count > 2 { sections.append(section("Un an de cours", [obj(["type": s("spark"), "values": .array(Array(curve)), "label": s("Cours de " + name + " sur un an")])])) }

        var lecture: [J] = [row("Tendance " + reading.trend.title, detail: "d'après les moyennes, le RSI et le MACD", badge: badge(symbol: reading.score >= 0 ? "up" : "in", tone: label.1))]
        lecture.append(contentsOf: reading.reasons.map { text($0) })
        sections.append(section("Lecture du jour", lecture, note: ReadingGuide.bias))

        sections.append(section("Tendance par horizon", HorizonTrend.all(points.map { $0.price }).map {
            row($0.title, value: pct($0.change), tone: tone($0.change), badge: badge(symbol: $0.direction > 0 ? "up" : ($0.direction < 0 ? "in" : "dot"), tone: tone($0.change)))
        }, note: ReadingGuide.trend))

        var indicators: [J] = []
        if let rsi = reading.rsi {
            indicators.append(bar("RSI 14 séances", detail: rsi >= 70 ? "surachat : la hausse a été rapide" : (rsi <= 30 ? "survente : la baisse a été rapide" : "zone neutre"),
                                  value: String(Int(rsi.rounded())), ratio: rsi / 100, tone: rsi >= 70 || rsi <= 30 ? "warn" : ""))
        }
        if let macd = reading.macd, let signal = reading.macdSignal {
            indicators.append(row("MACD", detail: macd >= signal ? "au-dessus de son signal : l'élan est haussier" : "sous son signal : l'élan est baissier",
                                  value: number(macd), tone: macd >= signal ? "good" : "bad"))
        }
        func average(_ title: String, _ value: Double?) {
            guard let value, let last = reading.last else { return }
            indicators.append(row(title, detail: last >= value ? "le cours est au-dessus" : "le cours est en dessous", value: money(value), tone: last >= value ? "good" : "bad"))
        }
        average("Moyenne 20 séances", reading.sma20)
        average("Moyenne 50 séances", reading.sma50)
        average("Moyenne 200 séances", reading.sma200)
        if let upper = reading.upper, let lower = reading.lower { indicators.append(row("Bandes de Bollinger", detail: "couloir habituel du cours", value: money(lower) + " à " + money(upper))) }
        if let high = reading.high, let low = reading.low { indicators.append(row("Plus bas et plus haut d'un an", value: money(low) + " à " + money(high))) }
        if let drawdown = reading.drawdown { indicators.append(row("Repli depuis le plus haut", value: pct(drawdown), tone: drawdown < -0.1 ? "bad" : "soft")) }
        if let volatility = reading.volatility { indicators.append(row("Volatilité annualisée", value: pct(volatility, signed: false))) }
        sections.append(section("Indicateurs", indicators))

        sections.append(section("Niveaux clés", KeyLevel.all(points).map {
            $0.isPrice ? row($0.name, value: money($0.value), badge: badge(symbol: "dot", tone: "accent"))
                       : row($0.name, detail: $0.distance > 0 ? "résistance, " + pct($0.distance) : "support, " + pct($0.distance), value: money($0.value), tone: "soft")
        }, note: ReadingGuide.levels))

        let signals = reading.signals.sorted { $0.date > $1.date }.prefix(8).map { signal -> J in
            let side = signal.side == .buy ? ("haussier", "good", "up") : (signal.side == .sell ? ("baissier", "bad", "in") : ("à surveiller", "warn", "clock"))
            return row(signal.title, detail: Formats.day(signal.date) + " · " + signal.detail, value: side.0, tone: side.1, badge: badge(symbol: side.2, tone: side.1))
        }
        sections.append(section("Signaux récents", signals.isEmpty ? [text("Aucun franchissement sur les trente dernières séances.")] : Array(signals), note: ReadingGuide.signals))

        let results = BacktestResult.ranking(points)
        sections.append(section("Stratégies rejouées sur l'historique", results.map { result in
            var detail = result.strategy == .buyHold ? "la référence à battre" : "\(result.trades) aller\(result.trades > 1 ? "s" : "")-retour\(result.trades > 1 ? "s" : "")"
            if let rate = result.winRate, result.strategy != .buyHold { detail += ", " + pct(rate, signed: false) + " gagnants" }
            detail += " · repli max " + pct(result.maxDrawdown)
            if let yearly = result.annualized { detail += " · " + pct(yearly) + " par an" }
            return row(result.strategy.title, detail: detail, value: pct(result.total), tone: tone(result.total))
        }, note: results.isEmpty ? "Il faut environ un an de cours pour rejouer une stratégie." : ReadingGuide.backtest))

        if let analysis = database.analysis(for: ticker) {
            sections.append(section("Analyse de la société", [text(analysis.text, style: "body")],
                                    note: "Rédigée par l'IA sur le Mac le " + Formats.day(String(analysis.date.prefix(10))) + ". Une nouvelle analyse se lance depuis le Mac."))
        }
        if !readOnly && index == nil { sections.append(section("", [button("Saisir un cours", formAction("quote", ["ticker": s(ticker)]))] + unfollow)) }
        sections.append(section("", [text("Ces lectures décrivent le passé des cours. Elles ne sont pas un conseil d'achat ou de vente.")]))
        return screen(name, subtitle: index.map { "Indice · " + $0.place } ?? ticker, sections)
    }

    func glossary() -> J {
        screen("Comprendre les indicateurs", [
            section("", ReadingGuide.glossary.map { obj(["type": s("term"), "term": s($0.term), "what": s($0.what), "how": s($0.how)]) })
        ])
    }

    func quoteForm(_ p: [String: J]) -> J {
        let ticker = p.str("ticker")
        let name = database.holdings.first { $0.ticker == ticker }?.name ?? watchlist.first { $0.ticker == ticker }?.name ?? ticker
        return formSheet("Cours de " + name, fields: [
            field("price", "Cours de clôture", type: "amount"),
            field("date", "Date", type: "date", value: s(ledger.today))
        ], submit: "quote.save", params: ["ticker": s(ticker)], note: "Un cours par jour de bourse suffit. Il en faut une vingtaine pour les premières moyennes, environ deux cents pour la tendance de fond.")
    }
}
