//
//  MarketChartView.swift
//  PRISM
//
//  Le graphique du bureau « Marché et signaux » : le cours, les indicateurs
//  que l'on choisit d'y superposer, et l'alerte de la règle qui a le mieux
//  marché sur l'historique du titre.
//

import Charts
import Foundation
import SwiftUI

/// L'alerte de la meilleure règle : verte pour un achat validé, rouge pour une vente, discrète sinon.
struct StrategyAlertBanner: View {
    var alert: StrategyAlert

    private var color: Color {
        switch alert.kind {
        case .buy: return Color.green
        case .sell: return Color.red
        case .holding, .waiting: return Color.secondary
        }
    }

    private var symbol: String {
        switch alert.kind {
        case .buy: return "arrow.up.circle.fill"
        case .sell: return "arrow.down.circle.fill"
        case .holding: return "checkmark.circle"
        case .waiting: return "pause.circle"
        }
    }

    var body: some View {
        let fresh: Bool = alert.isFresh
        var headline: String = alert.title
        if let move = alert.last, fresh {
            headline += " " + alert.when + ", à " + MarketFormat.level(move.price)
        }
        var detail: String = "Règle la plus performante sur l'historique : « " + alert.strategy.title + " », "
            + MarketFormat.percent(alert.result.total, digits: 0)
        if let reference = alert.reference {
            detail += " contre " + MarketFormat.percent(reference, digits: 0) + " pour « Acheter et garder »"
        }
        detail += "."
        if let move = alert.last, !fresh {
            detail += " Dernière " + (move.isBuy ? "entrée" : "sortie") + " le " + Formats.day(move.date) + ", " + alert.when + "."
        }
        if !alert.beatsHolding {
            detail += " Aucune règle n'a fait mieux que de garder le titre : lisez ce signal avec prudence."
        }
        let tint: Color = color
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: fresh ? 30 : 22, weight: .semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(fresh ? .title3 : .headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(fresh ? tint : Color.primary)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Une règle qui a marché hier peut échouer demain : ce n'est pas un conseil d'achat ou de vente.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(fresh ? 14 : 10)
        .background(tint.opacity(fresh ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(fresh ? 0.55 : 0.12), lineWidth: fresh ? 1.5 : 1))
        .accessibilityElement(children: .combine)
    }
}

/// Une bascule de la meilleure règle, placée sur le graphique.
struct ChartSwitch: Identifiable {
    var date: Date
    var price: Double
    var isBuy: Bool
    var id: String { String(date.timeIntervalSince1970) }
}

/// Un niveau clé tracé en travers du graphique.
struct ChartLevel: Identifiable {
    var name: String
    var value: Double
    var id: String { name }
}

/// Une séance dessinée en chandelier.
struct ChartCandle: Identifiable {
    var date: Date
    var open: Double
    var high: Double
    var low: Double
    var close: Double
    var id: String { String(date.timeIntervalSince1970) }
}

/// Un point du tracé d'une figure (les sommets et creux qui la composent, reliés entre eux).
struct ChartFigurePoint: Identifiable {
    var figure: String
    var date: Date
    var price: Double
    var isBuy: Bool
    var id: String { figure + "|" + String(date.timeIntervalSince1970) }
}

/// La séance où une figure est validée, avec son nom.
struct ChartFigureNote: Identifiable {
    var title: String
    var date: Date
    var price: Double
    var isBuy: Bool
    var id: String { title + "|" + String(date.timeIntervalSince1970) }
}

/// Le nuage d'Ichimoku à une date.
struct ChartCloud: Identifiable {
    var date: Date
    var low: Double
    var high: Double
    var isRising: Bool
    var id: String { String(date.timeIntervalSince1970) }
}

/// Un point du SAR parabolique.
struct ChartStop: Identifiable {
    var date: Date
    var price: Double
    var isLong: Bool
    var id: String { String(date.timeIntervalSince1970) }
}

/// Le volume d'une séance.
struct ChartVolume: Identifiable {
    var date: Date
    var volume: Double
    var isRising: Bool
    var id: String { String(date.timeIntervalSince1970) }
}

/// Le cours d'un titre, avec les indicateurs que l'on choisit d'y superposer.
struct PriceChartCard: View {
    var name: String
    var points: [QuotePoint]
    /// Les séances complètes du titre, quand elles sont connues (même nombre et mêmes dates que `points`).
    var candles: [Candle] = []
    /// Séances affichées ; 0 : tout l'historique.
    @AppStorage("prism.chart.span") private var span = 252
    /// Indicateurs affichés, retenus d'une ouverture à l'autre.
    @AppStorage("prism.chart.layers") private var layersText = "sma50,sma200,marks"

    private func has(_ id: String) -> Bool {
        layersText.split(separator: ",").contains { String($0) == id }
    }

    private func layer(_ id: String) -> Binding<Bool> {
        Binding(get: { has(id) }, set: { isOn in
            var list: [String] = layersText.split(separator: ",").map { String($0) }.filter { $0 != id }
            if isOn { list.append(id) }
            layersText = list.joined(separator: ",")
        })
    }

    private var first: Int {
        span == 0 ? 0 : max(0, points.count - span)
    }

    /// Les séances, alignées sur les cours ; réduites à la clôture si elles ne sont pas fournies.
    private var sessions: [Candle] {
        candles.count == points.count ? candles : Candle.join(points: points, bars: [])
    }

    /// Les chandeliers ne se lisent que sur une période courte, et s'il y a des séances complètes à dessiner.
    private func showsCandles(_ list: [Candle]) -> Bool {
        has("candles") && points.count - first <= 260 && Candle.coverage(Array(list.suffix(points.count - first)), last: 260) >= 0.5
    }

    private func candleMarks(_ list: [Candle]) -> [ChartCandle] {
        guard showsCandles(list) else { return [] }
        var result: [ChartCandle] = []
        for index in first..<list.count {
            guard let date = Formats.date(fromISO: list[index].date) else { continue }
            result.append(ChartCandle(date: date, open: list[index].open, high: list[index].high, low: list[index].low, close: list[index].close))
        }
        return result
    }

    /// Les figures validées sur la période affichée (les six dernières), reliées de point en point.
    private func figures(_ list: [Candle]) -> (lines: [ChartFigurePoint], notes: [ChartFigureNote], targets: [ChartLevel]) {
        guard has("figures"), list.count > BacktestResult.warmup else { return ([], [], []) }
        let analysis: ChartAnalysis = ChartAnalysis(candles: list)
        var lines: [ChartFigurePoint] = []
        var notes: [ChartFigureNote] = []
        var targets: [ChartLevel] = []
        let shown: [ChartPattern] = Array(analysis.patterns.filter { $0.index >= first }.suffix(6))
        for pattern in shown {
            guard pattern.index < list.count, let confirmed = Formats.date(fromISO: list[pattern.index].date) else { continue }
            let isBuy: Bool = pattern.direction > 0
            notes.append(ChartFigureNote(title: pattern.kind.title, date: confirmed, price: list[pattern.index].close, isBuy: isBuy))
            guard pattern.marks.count >= 3 else { continue }
            for mark in pattern.marks where mark.index >= first && mark.index < list.count {
                guard let date = Formats.date(fromISO: list[mark.index].date) else { continue }
                lines.append(ChartFigurePoint(figure: pattern.id, date: date, price: mark.price, isBuy: isBuy))
            }
            lines.append(ChartFigurePoint(figure: pattern.id, date: confirmed, price: list[pattern.index].close, isBuy: isBuy))
        }
        for pattern in analysis.recent {
            if let target = pattern.target { targets.append(ChartLevel(name: "Objectif · " + pattern.kind.title, value: target)) }
        }
        return (lines, notes, targets)
    }

    private func fibonacciLevels(_ list: [Candle]) -> [ChartLevel] {
        guard has("fibo"), list.count > 60, let fibonacci = ChartAnalysis(candles: list).fibonacci else { return [] }
        return fibonacci.levels.map { ChartLevel(name: "Fibonacci " + $0.title, value: $0.price) }
    }

    private func cloud(_ list: [Candle]) -> [ChartCloud] {
        guard has("ichimoku"), list.count > 80, Candle.coverage(list) >= 0.5 else { return [] }
        let ichimoku = CandleIndicators.ichimoku(list)
        var result: [ChartCloud] = []
        for index in first..<list.count {
            guard let date = Formats.date(fromISO: list[index].date), let a = ichimoku.spanA[index], let b = ichimoku.spanB[index] else { continue }
            result.append(ChartCloud(date: date, low: min(a, b), high: max(a, b), isRising: a >= b))
        }
        return result
    }

    private func stops(_ list: [Candle]) -> [ChartStop] {
        guard has("sar"), list.count > 10, Candle.coverage(list) >= 0.5 else { return [] }
        let sar = CandleIndicators.parabolicSAR(list)
        var result: [ChartStop] = []
        for index in first..<list.count {
            guard let date = Formats.date(fromISO: list[index].date), let level = sar.level[index] else { continue }
            result.append(ChartStop(date: date, price: level, isLong: sar.isLong[index]))
        }
        return result
    }

    private func volumes(_ list: [Candle]) -> [ChartVolume] {
        var result: [ChartVolume] = []
        for index in first..<list.count where list[index].isFull {
            guard let date = Formats.date(fromISO: list[index].date) else { continue }
            result.append(ChartVolume(date: date, volume: list[index].volume, isRising: list[index].isRising))
        }
        return result
    }

    private func stochasticLines(_ list: [Candle]) -> [TechnicalPoint] {
        let stochastic = CandleIndicators.stochastic(list)
        var result: [TechnicalPoint] = []
        for index in first..<list.count {
            guard let date = Formats.date(fromISO: list[index].date) else { continue }
            if let value = stochastic.k[index] { result.append(TechnicalPoint(series: "%K", date: date, value: value)) }
            if let value = stochastic.d[index] { result.append(TechnicalPoint(series: "%D", date: date, value: value)) }
        }
        return result
    }

    private func trendLines(_ list: [Candle]) -> [TechnicalPoint] {
        let adx = CandleIndicators.adx(list)
        var result: [TechnicalPoint] = []
        for index in first..<list.count {
            guard let date = Formats.date(fromISO: list[index].date) else { continue }
            if let value = adx.adx[index] { result.append(TechnicalPoint(series: "ADX", date: date, value: value)) }
            if let value = adx.plus[index] { result.append(TechnicalPoint(series: "+DI", date: date, value: value)) }
            if let value = adx.minus[index] { result.append(TechnicalPoint(series: "−DI", date: date, value: value)) }
        }
        return result
    }

    /// Le cours et les courbes choisies, sur la période affichée.
    private func curves(_ list: [Candle]) -> [TechnicalPoint] {
        let values: [Double] = points.map { $0.price }
        let hidesPrice: Bool = showsCandles(list)
        let showsCloud: Bool = has("ichimoku") && list.count > 80 && Candle.coverage(list) >= 0.5
        let ichimoku = CandleIndicators.ichimoku(showsCloud ? list : [])
        let short: [Double?] = has("sma20") ? Indicators.sma(values, 20) : []
        let middle: [Double?] = has("sma50") ? Indicators.sma(values, 50) : []
        let long: [Double?] = has("sma200") ? Indicators.sma(values, 200) : []
        let showsBands: Bool = has("bands")
        let bands = Indicators.bollinger(values)
        var result: [TechnicalPoint] = []
        for index in first..<points.count {
            guard let date = Formats.date(fromISO: points[index].date) else { continue }
            if !hidesPrice { result.append(TechnicalPoint(series: "Cours", date: date, value: values[index])) }
            if showsCloud {
                if let value = ichimoku.fast[index] { result.append(TechnicalPoint(series: "Ichimoku rapide", date: date, value: value)) }
                if let value = ichimoku.slow[index] { result.append(TechnicalPoint(series: "Ichimoku lente", date: date, value: value)) }
            }
            if index < short.count, let value = short[index] { result.append(TechnicalPoint(series: "Moyenne 20", date: date, value: value)) }
            if index < middle.count, let value = middle[index] { result.append(TechnicalPoint(series: "Moyenne 50", date: date, value: value)) }
            if index < long.count, let value = long[index] { result.append(TechnicalPoint(series: "Moyenne 200", date: date, value: value)) }
            if showsBands {
                if let value = bands.upper[index] { result.append(TechnicalPoint(series: "Bande haute", date: date, value: value)) }
                if let value = bands.lower[index] { result.append(TechnicalPoint(series: "Bande basse", date: date, value: value)) }
            }
        }
        return result
    }

    private func strength() -> [TechnicalPoint] {
        let levels: [Double?] = Indicators.rsi(points.map { $0.price })
        var result: [TechnicalPoint] = []
        for index in first..<points.count {
            guard let date = Formats.date(fromISO: points[index].date), let value = levels[index] else { continue }
            result.append(TechnicalPoint(series: "RSI", date: date, value: value))
        }
        return result
    }

    private func momentum() -> [TechnicalPoint] {
        let macd = Indicators.macd(points.map { $0.price })
        var result: [TechnicalPoint] = []
        for index in first..<points.count {
            guard let date = Formats.date(fromISO: points[index].date) else { continue }
            if let value = macd.line[index] { result.append(TechnicalPoint(series: "MACD", date: date, value: value)) }
            if let value = macd.signal[index] { result.append(TechnicalPoint(series: "Signal", date: date, value: value)) }
        }
        return result
    }

    /// Les entrées et sorties de la meilleure règle, sur la période affichée.
    private func switches(_ alert: StrategyAlert?) -> [ChartSwitch] {
        guard let alert, has("marks"), let start = points.indices.contains(first) ? points[first].date : nil else { return [] }
        var result: [ChartSwitch] = []
        for move in StrategyAlert.switches(alert.strategy, points: points) where move.date >= start {
            guard let date = Formats.date(fromISO: move.date) else { continue }
            result.append(ChartSwitch(date: date, price: move.price, isBuy: move.isBuy))
        }
        return result
    }

    private func levels() -> [ChartLevel] {
        guard has("levels") else { return [] }
        return KeyLevel.all(points).filter { !$0.isPrice }.map { ChartLevel(name: $0.name, value: $0.value) }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Picker("Période", selection: $span) {
                Text("3 mois").tag(63)
                Text("6 mois").tag(126)
                Text("1 an").tag(252)
                Text("5 ans").tag(1260)
                Text("Tout").tag(0)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 320)
            Menu {
                Section("Sur le cours") {
                    Toggle("Moyenne 20 séances", isOn: layer("sma20"))
                    Toggle("Moyenne 50 séances", isOn: layer("sma50"))
                    Toggle("Moyenne 200 séances", isOn: layer("sma200"))
                    Toggle("Bandes de Bollinger", isOn: layer("bands"))
                    Toggle("Niveaux clés", isOn: layer("levels"))
                    Toggle("Entrées et sorties de la meilleure règle", isOn: layer("marks"))
                }
                Section("Analyse graphique") {
                    Toggle("Chandeliers (un an au plus)", isOn: layer("candles"))
                    Toggle("Figures (M, W, tête-épaules, triangles…)", isOn: layer("figures"))
                    Toggle("Retracements de Fibonacci", isOn: layer("fibo"))
                    Toggle("Ichimoku", isOn: layer("ichimoku"))
                    Toggle("SAR parabolique", isOn: layer("sar"))
                }
                Section("Sous le cours") {
                    Toggle("Volume", isOn: layer("volume"))
                    Toggle("RSI", isOn: layer("rsi"))
                    Toggle("MACD", isOn: layer("macd"))
                    Toggle("Stochastique", isOn: layer("stoch"))
                    Toggle("ADX", isOn: layer("adx"))
                }
            } label: {
                Label("Indicateurs", systemImage: "slider.horizontal.3")
            }
            .fixedSize()
            .help("Choisir les indicateurs tracés sur le graphique")
        }
    }

    @ChartContentBuilder
    private func candleContent(_ items: [ChartCandle]) -> some ChartContent {
        let width: CGFloat = max(1.5, min(9, 620 / CGFloat(max(items.count, 1))))
        ForEach(items) { item in
            RuleMark(x: .value("Date", item.date), yStart: .value("Bas", item.low), yEnd: .value("Haut", item.high))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(item.close >= item.open ? Color.green : Color.red)
            RectangleMark(x: .value("Date", item.date), yStart: .value("Ouverture", item.open), yEnd: .value("Clôture", item.close), width: .fixed(width))
                .foregroundStyle(item.close >= item.open ? Color.green : Color.red)
        }
    }

    @ChartContentBuilder
    private func figureContent(_ lines: [ChartFigurePoint], _ notes: [ChartFigureNote], _ targets: [ChartLevel]) -> some ChartContent {
        ForEach(lines) { point in
            LineMark(x: .value("Date", point.date), y: .value("Cours", point.price), series: .value("Figure", point.figure))
                .lineStyle(StrokeStyle(lineWidth: 1.6, dash: [5, 3]))
                .foregroundStyle(point.isBuy ? Color.green : Color.red)
        }
        ForEach(notes) { note in
            PointMark(x: .value("Date", note.date), y: .value("Cours", note.price))
                .symbol(BasicChartSymbolShape.circle)
                .symbolSize(70)
                .foregroundStyle(note.isBuy ? Color.green : Color.red)
                .annotation(position: note.isBuy ? .bottom : .top) {
                    Text(note.title).font(.caption2).foregroundStyle(note.isBuy ? Color.green : Color.red)
                }
        }
        ForEach(targets) { target in
            RuleMark(y: .value("Objectif", target.value))
                .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [8, 4]))
                .foregroundStyle(Color.accentColor)
                .annotation(position: .top, alignment: .leading) {
                    Text(target.name).font(.caption2).foregroundStyle(Color.accentColor)
                }
        }
    }

    @ChartContentBuilder
    private func overlayContent(_ fibonacci: [ChartLevel], _ clouds: [ChartCloud], _ stops: [ChartStop]) -> some ChartContent {
        ForEach(clouds) { band in
            AreaMark(x: .value("Date", band.date), yStart: .value("Bas du nuage", band.low), yEnd: .value("Haut du nuage", band.high))
                .foregroundStyle(Color.gray.opacity(0.18))
        }
        ForEach(fibonacci) { level in
            RuleMark(y: .value("Fibonacci", level.value))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                .foregroundStyle(Color.brown.opacity(0.8))
                .annotation(position: .top, alignment: .trailing) {
                    Text(level.name).font(.caption2).foregroundStyle(Color.brown)
                }
        }
        ForEach(stops) { stop in
            PointMark(x: .value("Date", stop.date), y: .value("SAR", stop.price))
                .symbol(BasicChartSymbolShape.circle)
                .symbolSize(10)
                .foregroundStyle(stop.isLong ? Color.green : Color.red)
        }
    }

    /// Le cours et les courbes choisies. Chaque famille de tracés a sa fonction : réunis dans un seul bloc, le
    /// compilateur n'arrive pas à en déduire les types en un temps raisonnable.
    @ChartContentBuilder
    private func curveContent(_ lines: [TechnicalPoint]) -> some ChartContent {
        ForEach(lines) { point in
            LineMark(x: .value("Date", point.date), y: .value("Cours", point.value))
                .foregroundStyle(by: .value("Courbe", point.series))
                .lineStyle(StrokeStyle(lineWidth: point.series == "Cours" ? 2.2 : 1.1))
        }
    }

    @ChartContentBuilder
    private func markContent(_ marks: [ChartSwitch], _ rules: [ChartLevel]) -> some ChartContent {
        ForEach(rules) { rule in
            RuleMark(y: .value("Niveau", rule.value))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
        ForEach(marks) { mark in
            PointMark(x: .value("Date", mark.date), y: .value("Cours", mark.price))
                .symbol(mark.isBuy ? BasicChartSymbolShape.triangle : BasicChartSymbolShape.diamond)
                .symbolSize(90)
                .foregroundStyle(mark.isBuy ? Color.green : Color.red)
        }
    }

    @ViewBuilder
    private func priceChart(_ lines: [TechnicalPoint], _ marks: [ChartSwitch], _ rules: [ChartLevel], _ list: [Candle]) -> some View {
        let figure: (lines: [ChartFigurePoint], notes: [ChartFigureNote], targets: [ChartLevel]) = figures(list)
        let bars: [ChartCandle] = candleMarks(list)
        let fibonacci: [ChartLevel] = fibonacciLevels(list)
        let clouds: [ChartCloud] = cloud(list)
        let dots: [ChartStop] = stops(list)
        let figureLines: [ChartFigurePoint] = figure.lines
        let figureNotes: [ChartFigureNote] = figure.notes
        let figureTargets: [ChartLevel] = figure.targets
        Chart {
            overlayContent(fibonacci, clouds, dots)
            candleContent(bars)
            curveContent(lines)
            markContent(marks, rules)
            figureContent(figureLines, figureNotes, figureTargets)
        }
        .chartForegroundStyleScale(["Cours": Color.accentColor, "Moyenne 20": Color.teal, "Moyenne 50": Color.orange, "Moyenne 200": Color.purple,
                                    "Bande haute": Color.gray, "Bande basse": Color.gray, "Ichimoku rapide": Color.pink, "Ichimoku lente": Color.indigo])
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 320)
        .accessibilityLabel("Cours de " + name + " et indicateurs choisis")
    }

    @ViewBuilder
    private func volumeChart(_ items: [ChartVolume]) -> some View {
        Chart {
            ForEach(items) { item in
                BarMark(x: .value("Date", item.date), y: .value("Volume", item.volume))
                    .foregroundStyle(item.isRising ? Color.green.opacity(0.7) : Color.red.opacity(0.7))
            }
        }
        .frame(height: 90)
        .accessibilityLabel("Volume échangé par séance")
    }

    @ViewBuilder
    private func stochasticChart(_ lines: [TechnicalPoint]) -> some View {
        Chart {
            ForEach(lines) { point in
                LineMark(x: .value("Date", point.date), y: .value("Stochastique", point.value))
                    .foregroundStyle(by: .value("Courbe", point.series))
            }
            RuleMark(y: .value("Zone haute", 80.0))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Color.orange)
            RuleMark(y: .value("Zone basse", 20.0))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Color.blue)
        }
        .chartForegroundStyleScale(["%K": Color.accentColor, "%D": Color.orange])
        .chartYScale(domain: 0.0...100.0)
        .frame(height: 110)
        .accessibilityLabel("Stochastique, avec les seuils 20 et 80")
    }

    @ViewBuilder
    private func trendChart(_ lines: [TechnicalPoint]) -> some View {
        Chart {
            ForEach(lines) { point in
                LineMark(x: .value("Date", point.date), y: .value("ADX", point.value))
                    .foregroundStyle(by: .value("Courbe", point.series))
                    .lineStyle(StrokeStyle(lineWidth: point.series == "ADX" ? 2 : 1.1))
            }
            RuleMark(y: .value("Tendance installée", 25.0))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Color.secondary)
        }
        .chartForegroundStyleScale(["ADX": Color.accentColor, "+DI": Color.green, "−DI": Color.red])
        .frame(height: 110)
        .accessibilityLabel("ADX et ses deux composantes, avec le seuil 25")
    }

    @ViewBuilder
    private func strengthChart(_ levels: [TechnicalPoint]) -> some View {
        Chart {
            ForEach(levels) { point in
                LineMark(x: .value("Date", point.date), y: .value("RSI", point.value))
                    .foregroundStyle(Color.accentColor)
            }
            RuleMark(y: .value("Surachat", 70.0))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Color.orange)
            RuleMark(y: .value("Survente", 30.0))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Color.blue)
        }
        .chartYScale(domain: 0.0...100.0)
        .frame(height: 110)
        .accessibilityLabel("RSI sur 14 séances, avec les seuils 30 et 70")
    }

    @ViewBuilder
    private func momentumChart(_ lines: [TechnicalPoint]) -> some View {
        Chart {
            ForEach(lines) { point in
                LineMark(x: .value("Date", point.date), y: .value("MACD", point.value))
                    .foregroundStyle(by: .value("Courbe", point.series))
            }
            RuleMark(y: .value("Zéro", 0.0))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(Color.secondary.opacity(0.4))
        }
        .chartForegroundStyleScale(["MACD": Color.accentColor, "Signal": Color.orange])
        .frame(height: 110)
        .accessibilityLabel("MACD et son signal")
    }

    var body: some View {
        let alert: StrategyAlert? = StrategyAlert(points: points)
        let list: [Candle] = sessions
        let lines: [TechnicalPoint] = curves(list)
        let hasSessions: Bool = Candle.coverage(list) >= 0.5
        let marks: [ChartSwitch] = switches(alert)
        let rules: [ChartLevel] = levels()
        let last: Double? = points.last?.price
        let start: Double? = points.indices.contains(first) ? points[first].price : nil
        var change: String = ""
        if let last, let start, start > 0 { change = MarketFormat.percent(last / start - 1) + " sur la période" }
        return Card(title: name) {
            HStack(spacing: 8) {
                Text(MarketFormat.level(last)).font(.title3).fontWeight(.semibold).monospacedDigit()
                Text(change).font(.callout).foregroundStyle(.secondary)
            }
        } content: {
            if let alert {
                StrategyAlertBanner(alert: alert)
            }
            controls
            if lines.count > 2 || showsCandles(list) {
                priceChart(lines, marks, rules, list)
                if !marks.isEmpty {
                    HStack(spacing: 14) {
                        Label("entrée de la règle", systemImage: "triangle.fill").foregroundStyle(Color.green)
                        Label("sortie de la règle", systemImage: "diamond.fill").foregroundStyle(Color.red)
                    }
                    .font(.caption)
                }
                if has("volume") && hasSessions {
                    Text("Volume").font(.caption).foregroundStyle(.secondary)
                    volumeChart(volumes(list))
                }
                if has("rsi") {
                    Text("RSI").font(.caption).foregroundStyle(.secondary)
                    strengthChart(strength())
                }
                if has("macd") {
                    Text("MACD").font(.caption).foregroundStyle(.secondary)
                    momentumChart(momentum())
                }
                if has("stoch") && hasSessions {
                    Text("Stochastique (%K et %D)").font(.caption).foregroundStyle(.secondary)
                    stochasticChart(stochasticLines(list))
                }
                if has("adx") && hasSessions {
                    Text("ADX, +DI et −DI").font(.caption).foregroundStyle(.secondary)
                    trendChart(trendLines(list))
                }
                if !hasSessions && (has("candles") || has("volume") || has("stoch") || has("adx") || has("ichimoku") || has("sar")) {
                    Text("Chandeliers, volume, stochastique, ADX, Ichimoku et SAR demandent les séances complètes : « Mettre à jour les cours » les télécharge.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Trop peu de cours pour tracer une courbe.").foregroundStyle(.secondary)
            }
        }
    }
}

/// Les titres dont la meilleure règle vient de valider un achat ou une vente.
struct FreshAlertsCard: View {
    struct Entry: Identifiable {
        var ticker: String
        var name: String
        var alert: StrategyAlert
        var id: String { ticker }
    }

    var entries: [Entry]
    var onSelect: (String) -> Void

    var body: some View {
        Card(title: "Signaux validés par la meilleure règle") {
            Text("sur les cinq dernières séances").font(.caption).foregroundStyle(.secondary)
        } content: {
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    if entry.id != entries.first?.id { Divider() }
                    let isBuy: Bool = entry.alert.kind == .buy
                    Button {
                        onSelect(entry.ticker)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isBuy ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                                .foregroundStyle(isBuy ? Color.green : Color.red)
                                .accessibilityHidden(true)
                            Text(entry.name).fontWeight(.medium)
                            Text(isBuy ? "achat" : "vente").foregroundStyle(isBuy ? Color.green : Color.red)
                            Text(entry.alert.when).foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text(entry.alert.strategy.title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
