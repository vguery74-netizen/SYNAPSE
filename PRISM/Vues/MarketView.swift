//
//  MarketView.swift
//  PRISM
//
//  Marchés et signaux : les places boursières, la lecture technique de chaque
//  titre suivi, les signaux récents, et l'analyse d'une société par l'IA.
//  Des aides à la lecture, pas des conseils d'investissement.
//

import AppKit
import Charts
import Foundation
import SwiftUI

/// Couleur et libellé d'une tendance ou d'un signal.
enum MarketLook {
    static func tone(_ trend: TechnicalReading.Trend) -> Tone {
        switch trend {
        case .up: return .good
        case .down: return .bad
        case .flat: return .warn
        case .unknown: return .neutral
        }
    }

    static func tone(_ side: TechnicalSignal.Side) -> Tone {
        switch side {
        case .buy: return .good
        case .sell: return .bad
        case .watch: return .warn
        }
    }

    static func title(_ side: TechnicalSignal.Side) -> String {
        switch side {
        case .buy: return "haussier"
        case .sell: return "baissier"
        case .watch: return "à surveiller"
        }
    }

    static func color(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        return value > 0.0005 ? .green : (value < -0.0005 ? .red : .secondary)
    }
}

/// Un titre suivi et sa lecture technique.
struct TechnicalEntry: Identifiable {
    var holdingID: String
    var name: String
    var ticker: String
    var reading: TechnicalReading
    var id: String { ticker }
}

/// Un signal, avec le titre qu'il concerne.
struct SignalEntry: Identifiable {
    var holdingID: String
    var name: String
    var signal: TechnicalSignal
    var id: String { holdingID + "|" + signal.id }
}

/// Ce que le bureau peut afficher : un titre suivi ou un indice.
struct DeskInstrument: Identifiable {
    var ticker: String
    var name: String
    /// Ligne du portefeuille à ouvrir ; nil pour un indice.
    var holdingID: String?
    var points: [QuotePoint]
    var id: String { ticker }
}

struct MarketPane: View {
    var ledger: Ledger
    /// Tous les cours relevés, par code.
    var series: [String: [QuotePoint]]
    /// Le reste de chaque séance (ouverture, plus haut, plus bas, volume), par titre.
    var bars: [String: [DayBar]] = [:]
    var onOpen: (String) -> Void
    /// Titres suivis sans être détenus.
    var watched: [WatchedStock] = []
    var onWatch: (() -> Void)? = nil
    var onUnwatch: ((String) -> Void)? = nil
    /// Ouvre la recherche d'actions bien orientées dans un indice.
    var onScreen: (() -> Void)? = nil
    /// Titre ou indice affiché dans le bureau ; vide : le premier de la liste.
    @State private var selected = ""
    @AppStorage("prism.marketGuide") private var showsGuide = true
    /// Les alertes fraîches de chaque titre, calculées à l'ouverture et quand les cours changent.
    @State private var freshAlerts: [FreshAlertsCard.Entry] = []

    /// Change quand un cours arrive : c'est ce qui fait recalculer les alertes.
    private var quotesStamp: String {
        instruments.map { $0.ticker + ":" + String($0.points.count) + ":" + ($0.points.last?.date ?? "") }.joined(separator: "|")
    }

    private func computeAlerts() {
        var found: [FreshAlertsCard.Entry] = []
        for instrument in instruments {
            // Cinq ans suffisent pour juger une règle, et gardent le calcul rapide.
            if let alert = StrategyAlert(points: instrument.points, last: 1260), alert.isFresh {
                found.append(FreshAlertsCard.Entry(ticker: instrument.ticker, name: instrument.name, alert: alert))
            }
        }
        freshAlerts = found
    }

    /// Les titres suivis d'abord, puis les indices.
    private var instruments: [DeskInstrument] {
        var seen: Set<String> = []
        var result: [DeskInstrument] = []
        for portfolio in ledger.portfolios {
            for line in portfolio.lines where seen.insert(line.holding.ticker).inserted {
                result.append(DeskInstrument(ticker: line.holding.ticker, name: line.holding.name, holdingID: line.id, points: line.history))
            }
        }
        for stock in watched where seen.insert(stock.ticker).inserted {
            result.append(DeskInstrument(ticker: stock.ticker, name: stock.name, holdingID: nil, points: series[stock.ticker] ?? []))
        }
        result.sort { $0.name < $1.name }
        for index in MarketIndex.all {
            result.append(DeskInstrument(ticker: index.ticker, name: index.name, holdingID: nil, points: series[index.ticker] ?? []))
        }
        return result
    }

    private func guide(_ text: String) -> String? { showsGuide ? text : nil }

    @ViewBuilder
    private func desk(_ all: [DeskInstrument]) -> some View {
        let current: DeskInstrument? = all.first { $0.ticker == selected } ?? all.first
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(all) { instrument in
                        let isOn: Bool = instrument.ticker == current?.ticker
                        Button {
                            selected = instrument.ticker
                        } label: {
                            Text(instrument.name)
                                .font(.callout.weight(isOn ? .semibold : .regular))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .foregroundStyle(isOn ? Color.white : Color.primary)
                                .background(isOn ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
            if let onScreen {
                Button {
                    onScreen()
                } label: {
                    Label("Rechercher dans un indice", systemImage: "magnifyingglass")
                }
                .controlSize(.small)
                .help("Chercher dans un indice les actions bien orientées")
            }
            if let onWatch {
                Button {
                    onWatch()
                } label: {
                    Label("Suivre un titre", systemImage: "plus")
                }
                .controlSize(.small)
                .help("Ajouter au suivi un titre que vous ne détenez pas")
            }
            Toggle("Aide à la lecture", isOn: $showsGuide)
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        if let current, let onUnwatch, watched.contains(where: { $0.ticker == current.ticker }) {
            let code: String = current.ticker
            HStack(spacing: 8) {
                Image(systemName: "eye").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(current.name + " (" + code + ") est suivi sans être dans votre portefeuille.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Ne plus suivre") {
                    selected = ""
                    onUnwatch(code)
                }
                .controlSize(.small)
            }
        }
        if let current {
            let reading = TechnicalReading(points: current.points)
            let values: [Double] = current.points.map { $0.price }
            if current.points.isEmpty {
                Card(title: current.name) {
                    Text("Aucun cours relevé pour l'instant. Utilisez « Mettre à jour les cours » ; si rien ne vient, vérifiez le code du titre.").foregroundStyle(.secondary)
                }
            } else {
                let candles: [Candle] = Candle.join(points: current.points, bars: bars[current.ticker] ?? [])
                let benchmark: MarketIndex? = MarketIndex.benchmark(for: current.ticker)
                let decision: TradeDecision? = TradeDecision(candles: candles, benchmark: benchmark.flatMap { series[$0.ticker] } ?? [],
                                                             benchmarkName: benchmark?.name ?? "")
                if let decision {
                    DecisionCard(name: current.name, decision: decision)
                }
                PriceChartCard(name: current.name, points: current.points, candles: candles)
                if let decision {
                    FiguresCard(decision: decision, candles: candles)
                }
                SpanGrid(spacing: 14) {
                    BiasCard(name: current.name, reading: reading, guide: guide(ReadingGuide.bias),
                             holdingID: current.holdingID, onOpen: onOpen).gridSpan(4)
                    TrendCard(reading: reading, trends: HorizonTrend.all(values), guide: guide(ReadingGuide.trend)).gridSpan(4)
                    LevelsCard(levels: KeyLevel.all(current.points), guide: guide(ReadingGuide.levels)).gridSpan(4)
                }
                BacktestCard(name: current.name, points: current.points, guide: guide(ReadingGuide.backtest))
            }
        }
    }

    /// Une lecture par titre : un même titre détenu sur deux comptes n'est lu qu'une fois.
    private var entries: [TechnicalEntry] {
        var seen: Set<String> = []
        var result: [TechnicalEntry] = []
        for portfolio in ledger.portfolios {
            for line in portfolio.lines where seen.insert(line.holding.ticker).inserted {
                result.append(TechnicalEntry(holdingID: line.id, name: line.holding.name, ticker: line.holding.ticker,
                                             reading: TechnicalReading(points: line.history)))
            }
        }
        // Les titres suivis sans être détenus : même lecture, mais aucune ligne de portefeuille à ouvrir.
        for stock in watched where seen.insert(stock.ticker).inserted {
            result.append(TechnicalEntry(holdingID: "", name: stock.name, ticker: stock.ticker,
                                         reading: TechnicalReading(points: series[stock.ticker] ?? [])))
        }
        return result.sorted { $0.name < $1.name }
    }

    private func signals(_ entries: [TechnicalEntry]) -> [SignalEntry] {
        var result: [SignalEntry] = []
        for entry in entries {
            for signal in entry.reading.signals {
                result.append(SignalEntry(holdingID: entry.holdingID, name: entry.name, signal: signal))
            }
        }
        return result.sorted { $0.signal.date != $1.signal.date ? $0.signal.date > $1.signal.date : $0.name < $1.name }
    }

    var body: some View {
        let list: [TechnicalEntry] = entries
        let recent: [SignalEntry] = Array(signals(list).prefix(14))
        let rising: Int = list.filter { $0.reading.trend == .up }.count
        let falling: Int = list.filter { $0.reading.trend == .down }.count
        if !freshAlerts.isEmpty {
            FreshAlertsCard(entries: freshAlerts, onSelect: { selected = $0 })
        }
        desk(instruments)
        Color.clear
            .frame(height: 0)
            .task(id: quotesStamp) { computeAlerts() }
        SpanGrid(spacing: 12) {
            KeyFigure(title: "Titres suivis", value: String(list.count), note: "lus sur leurs cours de clôture").gridSpan(3)
            KeyFigure(title: "Tendance haussière", value: String(rising), note: "au moins 3 critères sur 5", color: rising > 0 ? Color.green : Color.primary).gridSpan(3)
            KeyFigure(title: "Tendance baissière", value: String(falling), note: "au moins 3 critères sur 5", color: falling > 0 ? Color.red : Color.primary).gridSpan(3)
            KeyFigure(title: "Signaux récents", value: String(signals(list).count), note: "sur les 30 dernières séances").gridSpan(3)
        }
        Card(title: "Places boursières") {
            Text("indices, cours de clôture").font(.caption).foregroundStyle(.secondary)
        } content: {
            IndexHeader()
            ForEach(MarketIndex.all) { index in
                Divider()
                IndexRow(index: index, points: series[index.ticker] ?? [])
            }
            GuideNote(text: guide(ReadingGuide.indices))
        }
        Card(title: "Signaux récents") {
            Text("ce que les cours viennent de faire").font(.caption).foregroundStyle(.secondary)
        } content: {
            if recent.isEmpty {
                Text("Aucun signal sur les trente dernières séances. Il faut au moins quelques semaines de cours pour qu'un signal apparaisse.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(recent) { entry in
                Button {
                    onOpen(entry.holdingID)
                } label: {
                    SignalRow(name: entry.name, signal: entry.signal)
                }
                .buttonStyle(.plain)
            }
            GuideNote(text: guide(ReadingGuide.signals))
        }
        Card(title: "Lecture technique de vos titres") {
            Text("cliquez un titre pour son détail et son analyse").font(.caption).foregroundStyle(.secondary)
        } content: {
            if list.isEmpty {
                Text("Aucun titre suivi. Ajoutez-en un dans l'onglet Portefeuille.").font(.callout).foregroundStyle(.secondary)
            } else {
                ReadingHeader()
            }
            ForEach(list) { entry in
                Divider()
                Button {
                    onOpen(entry.holdingID)
                } label: {
                    ReadingRow(entry: entry)
                }
                .buttonStyle(.plain)
            }
        }
        if showsGuide {
            GlossaryCard()
        }
        Text("Ces indicateurs décrivent le passé récent des cours ; ils ne prédisent rien et ne constituent pas un conseil d'investissement. Un signal « haussier » ou « baissier » se lit avec le reste : la société, ses comptes, votre horizon.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

struct IndexHeader: View {
    var body: some View {
        HStack(spacing: 12) {
            Text("Indice").frame(maxWidth: .infinity, alignment: .leading)
            Text("6 mois").frame(width: 96, alignment: .leading)
            Text("Dernier").frame(width: 96, alignment: .trailing)
            Text("Séance").frame(width: 70, alignment: .trailing)
            Text("1 mois").frame(width: 70, alignment: .trailing)
            Text("1 an").frame(width: 70, alignment: .trailing)
            Text("Tendance").frame(width: 110, alignment: .trailing)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

struct IndexRow: View {
    var index: MarketIndex
    var points: [QuotePoint]

    var body: some View {
        let reading = TechnicalReading(points: points)
        let trail: [Double] = points.suffix(126).map { $0.price }
        let rising: Bool = (trail.last ?? 0) >= (trail.first ?? 0)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(index.name)
                Text(points.isEmpty ? "pas encore de cours : mettez les cours à jour" : index.place)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if trail.count > 1 {
                    Sparkline(values: trail, color: rising ? Color.green : Color.red)
                } else {
                    Color.clear
                }
            }
            .frame(width: 96, height: 26)
            Text(MarketFormat.level(reading.last)).monospacedDigit().frame(width: 96, alignment: .trailing)
            Text(MarketFormat.percent(reading.change)).monospacedDigit().foregroundStyle(MarketLook.color(reading.change)).frame(width: 70, alignment: .trailing)
            Text(MarketFormat.percent(reading.month)).monospacedDigit().foregroundStyle(MarketLook.color(reading.month)).frame(width: 70, alignment: .trailing)
            Text(MarketFormat.percent(reading.year)).monospacedDigit().foregroundStyle(MarketLook.color(reading.year)).frame(width: 70, alignment: .trailing)
            HStack {
                Spacer(minLength: 0)
                Pill(text: reading.trend.title, tone: MarketLook.tone(reading.trend))
            }
            .frame(width: 110)
        }
        .padding(.vertical, 6)
    }
}

struct SignalRow: View {
    var name: String
    var signal: TechnicalSignal

    var body: some View {
        HStack(spacing: 10) {
            IconChip(symbol: signal.side == .buy ? "arrow.up.right" : (signal.side == .sell ? "arrow.down.right" : "eye"),
                     tone: MarketLook.tone(signal.side))
            VStack(alignment: .leading, spacing: 1) {
                Text(name.isEmpty ? signal.title : name + " · " + signal.title).lineLimit(1)
                Text(signal.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Pill(text: MarketLook.title(signal.side), tone: MarketLook.tone(signal.side))
            Text(Formats.day(signal.date)).font(.caption).foregroundStyle(.secondary).frame(width: 96, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

struct ReadingHeader: View {
    var body: some View {
        HStack(spacing: 12) {
            Text("Titre").frame(maxWidth: .infinity, alignment: .leading)
            Text("RSI").frame(width: 50, alignment: .trailing)
            Text("Écart à la moy. 200").frame(width: 120, alignment: .trailing)
            Text("1 mois").frame(width: 70, alignment: .trailing)
            Text("3 mois").frame(width: 70, alignment: .trailing)
            Text("1 an").frame(width: 70, alignment: .trailing)
            Text("Tendance").frame(width: 130, alignment: .trailing)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

struct ReadingRow: View {
    var entry: TechnicalEntry

    var body: some View {
        let reading = entry.reading
        let gap: Double? = reading.sma200.flatMap { average in reading.last.map { $0 / average - 1 } }
        let strength: String = reading.rsi.map { String(Int($0.rounded())) } ?? "—"
        let hot: Bool = (reading.rsi ?? 50) > 70
        let cold: Bool = (reading.rsi ?? 50) < 30
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name).lineLimit(1)
                Text(entry.ticker + " · " + MarketFormat.level(reading.last)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(strength).monospacedDigit().foregroundStyle(hot ? Color.orange : (cold ? Color.blue : Color.primary)).frame(width: 50, alignment: .trailing)
            Text(MarketFormat.percent(gap)).monospacedDigit().foregroundStyle(MarketLook.color(gap)).frame(width: 120, alignment: .trailing)
            Text(MarketFormat.percent(reading.month)).monospacedDigit().foregroundStyle(MarketLook.color(reading.month)).frame(width: 70, alignment: .trailing)
            Text(MarketFormat.percent(reading.quarter)).monospacedDigit().foregroundStyle(MarketLook.color(reading.quarter)).frame(width: 70, alignment: .trailing)
            Text(MarketFormat.percent(reading.year)).monospacedDigit().foregroundStyle(MarketLook.color(reading.year)).frame(width: 70, alignment: .trailing)
            HStack {
                Spacer(minLength: 0)
                Pill(text: reading.trend == .unknown ? reading.trend.title : reading.trend.title + " " + String(reading.score),
                     tone: MarketLook.tone(reading.trend))
            }
            .frame(width: 130)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// Un point d'une courbe technique.
struct TechnicalPoint: Identifiable {
    var series: String
    var date: Date
    var value: Double
    var id: String { series + "|" + String(date.timeIntervalSince1970) }
}

/// Le détail technique d'un titre : cours, moyennes et bandes ; RSI ; état du jour ; signaux.
struct TechnicalSection: View {
    var history: [QuotePoint]

    private func curves(_ shown: Int) -> [TechnicalPoint] {
        let values: [Double] = history.map { $0.price }
        let middle = Indicators.sma(values, 50), long = Indicators.sma(values, 200)
        let bands = Indicators.bollinger(values)
        var result: [TechnicalPoint] = []
        for index in max(0, history.count - shown)..<history.count {
            guard let date = Formats.date(fromISO: history[index].date) else { continue }
            result.append(TechnicalPoint(series: "Cours", date: date, value: values[index]))
            if let value = middle[index] { result.append(TechnicalPoint(series: "Moyenne 50", date: date, value: value)) }
            if let value = long[index] { result.append(TechnicalPoint(series: "Moyenne 200", date: date, value: value)) }
            if let value = bands.upper[index] { result.append(TechnicalPoint(series: "Bande haute", date: date, value: value)) }
            if let value = bands.lower[index] { result.append(TechnicalPoint(series: "Bande basse", date: date, value: value)) }
        }
        return result
    }

    private func strength(_ shown: Int) -> [TechnicalPoint] {
        let levels = Indicators.rsi(history.map { $0.price })
        var result: [TechnicalPoint] = []
        for index in max(0, history.count - shown)..<history.count {
            guard let date = Formats.date(fromISO: history[index].date), let value = levels[index] else { continue }
            result.append(TechnicalPoint(series: "RSI", date: date, value: value))
        }
        return result
    }

    private func row(_ title: String, _ value: String, _ note: String = "") -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            if !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(value).monospacedDigit()
        }
    }

    var body: some View {
        let reading = TechnicalReading(points: history)
        let lines: [TechnicalPoint] = curves(252)
        let levels: [TechnicalPoint] = strength(252)
        let macdNote: String = (reading.macd ?? 0) > (reading.macdSignal ?? 0) ? "au-dessus de son signal" : "sous son signal"
        Section("Analyse technique") {
            HStack(spacing: 8) {
                Text("Tendance")
                Pill(text: reading.trend.title, tone: MarketLook.tone(reading.trend))
                Spacer(minLength: 8)
                if reading.trend != .unknown {
                    Text("score \(reading.score) sur 5").font(.callout).foregroundStyle(.secondary)
                }
            }
            ForEach(reading.reasons, id: \.self) { reason in
                Text(reason).font(.callout).foregroundStyle(reason.hasPrefix("+") ? Color.green : Color.red)
            }
            if lines.count > 2 {
                Chart(lines) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Cours", point.value))
                        .foregroundStyle(by: .value("Courbe", point.series))
                        .lineStyle(StrokeStyle(lineWidth: point.series == "Cours" ? 2 : 1))
                }
                .chartForegroundStyleScale(["Cours": Color.accentColor, "Moyenne 50": Color.orange, "Moyenne 200": Color.purple,
                                            "Bande haute": Color.gray, "Bande basse": Color.gray])
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 240)
                .accessibilityLabel("Cours, moyennes mobiles 50 et 200 séances, bandes de Bollinger")
            }
            if levels.count > 2 {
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
            row("RSI 14", reading.rsi.map { String(Int($0.rounded())) } ?? "—", "au-dessus de 70 : surachat ; sous 30 : survente")
            row("MACD", MarketFormat.level(reading.macd), reading.macd == nil ? "" : macdNote)
            row("Moyenne 20 séances", MarketFormat.level(reading.sma20))
            row("Moyenne 50 séances", MarketFormat.level(reading.sma50))
            row("Moyenne 200 séances", MarketFormat.level(reading.sma200))
            row("Bandes de Bollinger", MarketFormat.level(reading.lower) + " à " + MarketFormat.level(reading.upper))
            row("Plus bas et plus haut d'un an", MarketFormat.level(reading.low) + " à " + MarketFormat.level(reading.high))
            row("Repli depuis le plus haut", MarketFormat.percent(reading.drawdown))
            row("Volatilité annualisée", MarketFormat.percent(reading.volatility).replacingOccurrences(of: "+", with: ""))
        }
        Section("Signaux des 30 dernières séances") {
            if reading.signals.isEmpty {
                Text("Aucun signal récent.").foregroundStyle(.secondary)
            }
            ForEach(reading.signals) { signal in
                SignalRow(name: "", signal: signal)
            }
            Text("Un signal décrit ce que le cours vient de faire ; il ne dit pas ce qu'il fera. Ce n'est pas un conseil d'investissement.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// L'analyse d'une société par l'IA : lancée à la main, gardée jusqu'à la suivante.
struct AnalysisSection: View {
    var store: DataStore
    var name: String
    var ticker: String
    var history: [QuotePoint]
    @State private var isRunning = false
    @State private var isConfirming = false
    @State private var problem: String?
    @State private var didCopy = false
    @AppStorage("prism.aiModel") private var model = AIAnalysis.defaultModel

    private var prompt: String {
        CompanyBrief.prompt(name: name, ticker: ticker, reading: TechnicalReading(points: history), today: Formats.todayISO())
    }

    private func copyBrief() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        didCopy = true
    }

    private func run() async {
        guard !isRunning else { return }
        isRunning = true
        problem = nil
        do {
            let chosen: String = model.trimmingCharacters(in: .whitespaces).isEmpty ? AIAnalysis.defaultModel : model
            let analysis = try await AIClient.analyse(prompt: prompt, ticker: ticker, model: chosen, today: Formats.todayISO())
            if !store.update(undoable: false, { $0.saveAnalysis(analysis) }) {
                problem = store.errorMessage ?? "L'analyse n'a pas pu être enregistrée."
            }
        } catch {
            problem = error.localizedDescription
        }
        isRunning = false
    }

    var body: some View {
        let saved: StoredAnalysis? = store.database?.analysis(for: ticker)
        let hasKey: Bool = Keychain.read(AIAnalysis.keyAccount) != nil
        Section("Analyse de la société par l'IA") {
            HStack(spacing: 10) {
                Button(saved == nil ? "Lancer l'analyse…" : "Refaire l'analyse…") { isConfirming = true }
                    .disabled(isRunning || !hasKey)
                Button(didCopy ? "Dossier copié" : "Copier le dossier") { copyBrief() }
                if isRunning {
                    ProgressView().controlSize(.small)
                    Text("Recherche et rédaction en cours, une à deux minutes…").font(.callout).foregroundStyle(.secondary)
                }
            }
            if !hasKey {
                Text("Pour lancer l'analyse depuis PRISM, enregistrez une clé API dans Réglages › Analyse par l'IA. Sans clé, « Copier le dossier » prépare la même demande, à coller dans Claude.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let saved {
                Text("Analyse du " + Formats.day(saved.date) + (saved.model.isEmpty ? "" : " · " + saved.model))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(saved.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if !saved.sources.isEmpty {
                    Text("Sources").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(saved.sources) { source in
                        if let url = URL(string: source.url) {
                            Link(source.title.isEmpty ? source.url : source.title, destination: url)
                                .font(.callout)
                        }
                    }
                }
            }
            Text("L'analyse ne se lance que sur votre demande et consomme des tokens facturés sur votre compte API. Seuls le nom du titre, son code et des indicateurs tirés de cours publics sont envoyés ; rien de votre portefeuille. Le texte est produit par une IA à partir du web : il peut contenir des erreurs, vérifiez les sources. Ce n'est pas un conseil d'investissement.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .confirmationDialog("Lancer l'analyse de " + name + " ?", isPresented: $isConfirming) {
            Button("Lancer l'analyse") {
                Task { await run() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("PRISM appelle l'API avec recherche sur le web. Cette analyse consomme des tokens, facturés sur votre compte.")
        }
    }
}

// MARK: - Le bureau : biais, tendance, niveaux, rejeu des règles

/// Une explication, affichée quand l'aide à la lecture est active.
struct GuideNote: View {
    var text: String?

    var body: some View {
        if let text {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lightbulb")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Comment lire : " + text)
        }
    }
}

/// Le biais du jour : un mot, un score, les cinq critères.
struct BiasCard: View {
    var name: String
    var reading: TechnicalReading
    var guide: String?
    /// Ligne du portefeuille à ouvrir ; nil pour un indice.
    var holdingID: String?
    var onOpen: (String) -> Void

    private var word: String {
        switch reading.trend {
        case .up: return "Haussier"
        case .down: return "Baissier"
        case .flat: return "Indécis"
        case .unknown: return "Trop tôt"
        }
    }

    private var summary: String {
        switch reading.trend {
        case .up: return "Les critères jouent en majorité pour la hausse."
        case .down: return "Les critères jouent en majorité pour la baisse."
        case .flat: return "Les critères se contredisent : pas de direction nette."
        case .unknown: return "Il faut plus de cours relevés pour juger."
        }
    }

    var body: some View {
        let tone: Tone = MarketLook.tone(reading.trend)
        let missing: Int = max(0, 5 - reading.reasons.count)
        Card(title: "Biais du jour") {
            Text(reading.trend == .unknown ? "—" : "\(reading.score) / 5").font(.callout).monospacedDigit().foregroundStyle(.secondary)
        } content: {
            Text(word)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(tone == .neutral ? Color.secondary : tone.color)
            Text(name + " · " + summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                ForEach(reading.reasons, id: \.self) { reason in
                    Capsule().fill(reason.hasPrefix("+") ? Color.green : Color.red).frame(height: 6)
                }
                ForEach(0..<missing, id: \.self) { _ in
                    Capsule().fill(Color.primary.opacity(0.1)).frame(height: 6)
                }
            }
            .accessibilityHidden(true)
            ForEach(reading.reasons, id: \.self) { reason in
                let isUp: Bool = reason.hasPrefix("+")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: isUp ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                        .font(.caption2)
                        .foregroundStyle(isUp ? Color.green : Color.red)
                        .accessibilityLabel(isUp ? "Pour la hausse" : "Pour la baisse")
                    Text(String(reason.dropFirst(2))).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let holdingID {
                Button("Détail et analyse du titre…") { onOpen(holdingID) }.buttonStyle(.link)
            }
            GuideNote(text: guide)
        }
    }
}

/// Le cours, et la direction sur chaque horizon.
struct TrendCard: View {
    var reading: TechnicalReading
    var trends: [HorizonTrend]
    var guide: String?

    private func tile(_ trend: HorizonTrend) -> some View {
        let direction: Int = trend.direction
        let color: Color = direction > 0 ? Color.green : (direction < 0 ? Color.red : Color.secondary)
        let symbol: String = direction > 0 ? "arrowtriangle.up.fill" : (direction < 0 ? "arrowtriangle.down.fill" : "minus")
        let spoken: String = trend.change == nil ? "inconnu" : (direction > 0 ? "en hausse" : (direction < 0 ? "en baisse" : "stable"))
        return VStack(spacing: 4) {
            Text(trend.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Image(systemName: trend.change == nil ? "questionmark" : symbol).font(.caption).foregroundStyle(color)
            Text(MarketFormat.percent(trend.change, digits: 0)).font(.caption2).monospacedDigit().foregroundStyle(color).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(trend.title + " : " + spoken)
    }

    var body: some View {
        let gap: Double? = reading.sma200.flatMap { average in reading.last.map { $0 / average - 1 } }
        Card(title: "Tendance et cours") {
            Text(reading.lastDate.map { "clôture du " + Formats.day($0) } ?? "").font(.caption).foregroundStyle(.secondary)
        } content: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(MarketFormat.level(reading.last)).font(.system(size: 26, weight: .semibold)).monospacedDigit()
                Text(MarketFormat.percent(reading.change)).monospacedDigit().foregroundStyle(MarketLook.color(reading.change))
            }
            HStack {
                Text("Écart à la moyenne 200").font(.callout)
                Spacer(minLength: 8)
                Text(MarketFormat.percent(gap)).monospacedDigit().foregroundStyle(MarketLook.color(gap))
            }
            HStack {
                Text("Repli depuis le plus haut d'un an").font(.callout)
                Spacer(minLength: 8)
                Text(MarketFormat.percent(reading.drawdown)).monospacedDigit().foregroundStyle(MarketLook.color(reading.drawdown))
            }
            Text("Direction par horizon").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                ForEach(trends) { trend in
                    tile(trend)
                }
            }
            GuideNote(text: guide)
        }
    }
}

/// Les niveaux clés, du plus haut au plus bas, avec le cours à sa place.
struct LevelsCard: View {
    var levels: [KeyLevel]
    var guide: String?

    var body: some View {
        Card(title: "Niveaux clés") {
            Text("écart au cours").font(.caption).foregroundStyle(.secondary)
        } content: {
            VStack(spacing: 0) {
                ForEach(levels) { level in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(level.isPrice ? Color.accentColor : (level.distance > 0 ? Color.red.opacity(0.7) : Color.green.opacity(0.7)))
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        Text(level.name).font(.callout).fontWeight(level.isPrice ? .semibold : .regular).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(MarketFormat.level(level.value)).font(.callout).monospacedDigit().fontWeight(level.isPrice ? .semibold : .regular)
                        Text(level.isPrice ? "" : MarketFormat.percent(level.distance))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .background(level.isPrice ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                }
            }
            Text("Point rouge : au-dessus du cours (résistance possible). Point vert : en dessous (support possible).")
                .font(.caption2)
                .foregroundStyle(.secondary)
            GuideNote(text: guide)
        }
    }
}

/// Ce que chaque règle aurait donné sur l'historique, face à « acheter et garder ».
struct BacktestCard: View {
    var name: String
    var points: [QuotePoint]
    var guide: String?
    /// Séances rejouées : 0 pour tout l'historique, sinon les dernières (252 par an).
    @State private var span = 0

    private var header: some View {
        HStack(spacing: 10) {
            Text("#").frame(width: 18, alignment: .leading)
            Text("Règle").frame(maxWidth: .infinity, alignment: .leading)
            Text("Résultat").frame(width: 90, alignment: .trailing)
            Text("Par an").frame(width: 70, alignment: .trailing)
            Text("Repli maximal").frame(width: 100, alignment: .trailing)
            Text("Opérations").frame(width: 80, alignment: .trailing)
            Text("Réussite").frame(width: 70, alignment: .trailing)
            Text("Temps investi").frame(width: 100, alignment: .trailing)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    private func row(_ rank: Int, _ result: BacktestResult) -> some View {
        let isReference: Bool = result.strategy == .buyHold
        let rate: String = result.winRate.map { String(Int(($0 * 100).rounded())) + " %" } ?? "—"
        let count: String = String(result.trades) + (result.isOpen ? " *" : "")
        return HStack(spacing: 10) {
            Text(String(rank)).foregroundStyle(.secondary).frame(width: 18, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(result.strategy.title).lineLimit(1)
                    if isReference { Pill(text: "référence", tone: .accent) }
                }
                Text(result.strategy.rule).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(MarketFormat.percent(result.total, digits: 0)).fontWeight(.semibold).foregroundStyle(MarketLook.color(result.total)).frame(width: 90, alignment: .trailing)
            Text(MarketFormat.percent(result.annualized)).foregroundStyle(MarketLook.color(result.annualized)).frame(width: 70, alignment: .trailing)
            Text(MarketFormat.percent(result.maxDrawdown)).foregroundStyle(result.maxDrawdown < -0.0005 ? Color.red : Color.secondary).frame(width: 100, alignment: .trailing)
            Text(count).frame(width: 80, alignment: .trailing)
            Text(rate).frame(width: 70, alignment: .trailing)
            Text(String(Int((result.exposure * 100).rounded())) + " %").frame(width: 100, alignment: .trailing)
        }
        .monospacedDigit()
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(isReference ? Color.accentColor.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }

    var body: some View {
        let sessions: Int = points.count
        let results: [BacktestResult] = BacktestResult.ranking(points, last: span == 0 ? nil : span)
        let tested: Int = results.first?.sessions ?? 0
        let years: String = Formats.decimal((Double(tested) / 252 * 10).rounded() / 10)
        Card(title: "Les signaux rejoués sur " + name) {
            Picker("Période", selection: $span) {
                Text("1 an").tag(252)
                Text("5 ans").tag(1260)
                Text("10 ans").tag(2520)
                Text("Tout").tag(0)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 260)
        } content: {
            if results.isEmpty {
                Text("Il faut au moins \(BacktestResult.warmup + 21) cours relevés pour rejouer les règles ; \(sessions) le sont. La première mise à jour des cours d'un titre télécharge vingt ans d'historique.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text("\(tested) séances rejouées, soit environ " + years + " an(s) · brut, sans frais, dividendes non comptés")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                header
                VStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                        if index > 0 { Divider() }
                        row(index + 1, result)
                    }
                }
                Text("* position encore ouverte, comptée à son cours du jour. Les \(BacktestResult.warmup) séances d'avant la période servent à amorcer les moyennes. Une position décidée à la clôture vaut pour la séance suivante. « Par an » n'est affiché qu'à partir d'un an de recul. Les dividendes ne sont pas comptés, ce qui désavantage « Acheter et garder ». Résultats passés, bruts, sur un seul titre : ils ne prédisent rien et ne sont pas un conseil.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            GuideNote(text: guide)
        }
    }
}

/// Le lexique : les mots du métier, ce qu'ils sont, comment les lire.
struct GlossaryCard: View {
    var body: some View {
        Card(title: "Lexique") {
            Text("\(ReadingGuide.glossary.count) notions").font(.caption).foregroundStyle(.secondary)
        } content: {
            ForEach(ReadingGuide.glossary) { entry in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.what).font(.callout)
                        Text(entry.how).font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                } label: {
                    Text(entry.term).fontWeight(.medium)
                }
            }
        }
    }
}
