//
//  WealthScreens.swift
//  BOURSE
//
//  Synthèse, performance et risque, répartition.
//

import Charts
import Foundation
import SwiftUI

struct SummaryScreen: View {
    var store: DataStore
    var analysis: StockAnalysis
    var refreshedOn: String
    var onOpen: (BourseSection) -> Void

    private var report: PerformanceReport { analysis.report }

    private var figures: some View {
        let total: Double = analysis.value + analysis.globals.reduce(0) { $0 + $1.value }
        let yearly: Double? = report.annualized(.all)
        let gainNote: String = (yearly.map { Look.percent($0) + " par an" } ?? "depuis le début") + (analysis.globals.isEmpty ? "" : ", titres suivis")
        let ytd: Double? = report.timeWeighted(.yearToDate)
        return SpanGrid(spacing: 12) {
            KeyFigure(title: "Valeur", value: Formats.euros(total), note: analysis.globals.isEmpty ? "titres et liquidités" : "tous les comptes de placement").gridSpan(3)
            KeyFigure(title: "Gain total", value: Formats.signedEuros(report.gain), note: gainNote, color: Look.color(report.gain)).gridSpan(3)
            KeyFigure(title: "Cette année", value: Look.percent(ytd), note: "hors versements", color: Look.color(ytd)).gridSpan(3)
            KeyFigure(title: "Liquidités", value: Formats.euros(analysis.cash), note: "non investies").gridSpan(3)
        }
    }

    private var curve: [SeriesPoint] {
        let values: [QuotePoint] = report.days.map { QuotePoint(date: $0.date, price: $0.value) }
        let paid: [QuotePoint] = report.days.map { QuotePoint(date: $0.date, price: $0.invested) }
        return SeriesPoint.make("Valeur", values) + SeriesPoint.make("Versé", paid)
    }

    /// Ce qui demande une action, avec la rubrique où la faire.
    private var tasks: [(String, String, BourseSection)] {
        var list: [(String, String, BourseSection)] = []
        let alerts: [PriceAlert] = (store.database?.priceAlerts ?? []).filter { $0.fired != nil }
        if !alerts.isEmpty { list.append(("bell.badge", alerts.count == 1 ? "1 niveau d'alerte atteint" : "\(alerts.count) niveaux d'alerte atteints", .alerts)) }
        let missing: Int = analysis.missingDividends.count
        if missing > 0 { list.append(("banknote", missing == 1 ? "1 dividende à enregistrer" : "\(missing) dividendes à enregistrer", .dividends)) }
        let issues: Int = analysis.issues.count
        if issues > 0 { list.append(("exclamationmark.triangle", issues == 1 ? "1 point à vérifier dans les données" : "\(issues) points à vérifier dans les données", .accounts)) }
        return list
    }

    private var movers: [TickerLine] { analysis.allocation.lines.sorted { $0.gain > $1.gain } }

    private func moverList(_ lines: [TickerLine]) -> some View {
        VStack(spacing: 0) {
            ForEach(lines) { line in
                HStack {
                    Text(line.name).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(Formats.signedEuros(line.gain)).monospacedDigit().foregroundStyle(Look.color(line.gain))
                }
                .padding(.vertical, 5)
            }
        }
    }

    var body: some View {
        let lines: [TickerLine] = movers
        let best: [TickerLine] = Array(lines.filter { $0.gain > 0.004 }.prefix(5))
        let worst: [TickerLine] = Array(lines.filter { $0.gain < -0.004 }.suffix(5).reversed())
        ScreenScroll {
            figures
            if report.days.count > 1 {
                Card(title: "Valeur et argent versé") {
                    TimeChart(points: curve, colors: ["Valeur": Color.accentColor, "Versé": Color.gray], label: "Valeur du portefeuille et argent versé",
                              format: { Formats.euros($0) }, showsAxis: !Formats.hidesAmounts)
                }
            }
            SpanGrid(spacing: 14) {
                Card(title: "À faire") {
                    if tasks.isEmpty { Text("Rien à signaler.").foregroundStyle(.secondary) }
                    ForEach(tasks, id: \.1) { task in
                        Button { onOpen(task.2) } label: {
                            HStack(spacing: 10) {
                                IconChip(symbol: task.0, tone: .warn)
                                Text(task.1)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }.gridSpan(4)
                Card(title: "Ont le plus rapporté") {
                    if best.isEmpty { Text("Aucun gain pour l'instant.").foregroundStyle(.secondary) } else { moverList(best) }
                }.gridSpan(4)
                Card(title: "Ont le plus coûté") {
                    if worst.isEmpty { Text("Aucune perte.").foregroundStyle(.secondary) } else { moverList(worst) }
                }.gridSpan(4)
                Card(title: "Répartition par nature") {
                    ForEach(analysis.allocation.slices(.kind)) { slice in
                        ShareRow(name: slice.name, share: slice.share, value: Formats.euros(slice.value))
                    }
                }.gridSpan(6)
                Card(title: "Comptes") {
                    ForEach(analysis.portfolios) { portfolio in
                        FactRow(title: portfolio.account.name, value: Formats.euros(portfolio.value))
                    }
                    ForEach(analysis.globals, id: \.account.id) { entry in
                        FactRow(title: entry.account.name, value: Formats.euros(entry.value), help: "Suivi par sa valeur globale, hors performance")
                    }
                }.gridSpan(6)
            }
            Notice(text: (refreshedOn.isEmpty ? "Cours jamais mis à jour." : "Cours de clôture relevés le " + Formats.day(refreshedOn) + ".")
                   + " Source : Yahoo Finance, gratuite et non officielle. Ces calculs décrivent le passé et ne sont pas un conseil d'investissement.")
        }
        .navigationTitle("Synthèse")
    }
}

struct PerformanceScreen: View {
    var store: DataStore
    var analysis: StockAnalysis
    @AppStorage("bourse.span") private var spanCode = PerformanceReport.Span.all.rawValue
    @AppStorage("bourse.benchmark") private var benchmark = "INDEX:^STOXX50E"

    private var report: PerformanceReport { analysis.report }
    private var span: PerformanceReport.Span {
        let wanted: PerformanceReport.Span = PerformanceReport.Span(rawValue: spanCode) ?? .all
        return report.start(of: wanted) == nil ? .all : wanted
    }
    private var spans: [PerformanceReport.Span] { PerformanceReport.Span.allCases.filter { report.start(of: $0) != nil } }
    private var indexName: String { MarketIndex.all.first { $0.ticker == benchmark }?.name ?? "Indice" }

    /// L'indice du portefeuille ramené à 100 au début de la durée choisie.
    private func portfolioIndex() -> [QuotePoint] {
        guard let from = report.start(of: span) else { return [] }
        let base: Double = span == .all || from == report.first?.date ? 100 : (report.days.last { $0.date <= from }?.index ?? 100)
        return report.days.filter { $0.date >= from }.map { QuotePoint(date: $0.date, price: $0.index / base * 100) }
    }

    private func drawdowns(_ points: [QuotePoint]) -> [QuotePoint] {
        var top: Double = 0
        return points.map { point in
            top = max(top, point.price)
            return QuotePoint(date: point.date, price: top > 0 ? (point.price / top - 1) * 100 : 0)
        }
    }

    private func figures(_ comparison: BenchmarkReport?) -> some View {
        let total: Double? = report.timeWeighted(span)
        let gap: Double? = comparison.map { $0.portfolioReturn - $0.benchmarkReturn }
        return SpanGrid(spacing: 12) {
            KeyFigure(title: "Rendement", value: Look.percent(total), note: "effet des versements retiré", color: Look.color(total)).gridSpan(3)
            KeyFigure(title: "Par an", value: Look.percent(report.annualized(span)), note: "à partir d'un an d'historique").gridSpan(3)
            KeyFigure(title: indexName, value: Look.percent(comparison?.benchmarkReturn), note: "même durée, dividendes exclus").gridSpan(3)
            KeyFigure(title: "Écart avec l'indice", value: Look.points(gap), note: "rendement du portefeuille moins celui de l'indice", color: Look.color(gap)).gridSpan(3)
        }
    }

    private func riskCard(_ risk: RiskReport?) -> some View {
        let worst: Drawdown? = risk?.worst
        let recovery: String = worst.map { $0.recovery.map { "Effacée le " + Formats.day($0) } ?? "Pas encore effacée" } ?? ""
        let worstHelp: String = worst.map { "Du " + Formats.day($0.peak) + " au " + Formats.day($0.trough) + ". " + recovery + "." } ?? ""
        return Card(title: "Risque") {
            FactRow(title: "Plus forte baisse", value: Look.percent(worst?.depth), help: worstHelp)
            FactRow(title: "Baisse en cours", value: Look.percent(risk?.current), help: "Depuis le plus haut de la durée choisie.")
            FactRow(title: "Volatilité annuelle", value: Look.percent(risk?.volatility, signed: false), help: "Amplitude habituelle des variations. Une action isolée dépasse souvent 25 %.")
            FactRow(title: "Rendement par unité de risque", value: Look.number(risk?.efficiency), help: "Rendement annuel divisé par la volatilité, à partir d'un an d'historique.")
            FactRow(title: "Mauvaise séance sur vingt", value: Look.percent(risk?.valueAtRisk), help: "Une séance sur vingt a été au moins aussi mauvaise.")
            FactRow(title: "Meilleure séance", value: Look.percent(risk?.bestDay?.price), help: risk?.bestDay.map { Formats.day($0.date) } ?? "")
            FactRow(title: "Pire séance", value: Look.percent(risk?.worstDay?.price), help: risk?.worstDay.map { Formats.day($0.date) } ?? "")
        }
    }

    private func moneyCard(_ comparison: BenchmarkReport?) -> some View {
        Card(title: "Votre argent") {
            FactRow(title: "Rendement de vos versements", value: Look.percent(report.moneyWeighted), help: "Par an, en tenant compte de la date de chaque versement, depuis le début.")
            FactRow(title: "Versé net", value: Formats.euros(report.last?.invested ?? 0))
            FactRow(title: "Gain total", value: Formats.signedEuros(report.gain), color: Look.color(report.gain))
            if let same = comparison?.sameDeposits {
                FactRow(title: "Les mêmes versements sur l'indice", value: Formats.euros(same), help: "Ce qu'ils vaudraient placés aux mêmes dates sur " + indexName + ", sans frais ni dividendes.")
            }
            FactRow(title: "Sensibilité à l'indice", value: Look.number(comparison?.beta), help: "1 : le portefeuille bouge autant que l'indice. 0,5 : deux fois moins.")
            FactRow(title: "Corrélation avec l'indice", value: Look.number(comparison?.correlation), help: "1 : ils montent et baissent ensemble. 0 : sans lien.")
        }
    }

    private var months: some View {
        let years = report.monthly
        let names: [String] = ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"]
        return Card(title: "Rendement mois par mois") {
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    Text("")
                    ForEach(0..<12, id: \.self) { Text(names[$0]).font(.caption).foregroundStyle(.secondary) }
                    Text("Année").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(years, id: \.year) { entry in
                    GridRow {
                        Text(entry.year).font(.caption.weight(.semibold))
                        ForEach(0..<12, id: \.self) { ReturnCell(value: entry.months[$0]) }
                        ReturnCell(value: entry.total, isStrong: true)
                    }
                }
            }
        }
    }

    var body: some View {
        let quotes: [QuotePoint] = store.database?.quoteSeries[benchmark] ?? []
        let comparison: BenchmarkReport? = report.compare(to: quotes, span: span)
        let mine: [QuotePoint] = portfolioIndex()
        ScreenScroll {
            if report.days.count < 2 {
                Card(title: "Pas encore d'historique") {
                    Text("La performance se calcule à partir de vos ordres et des cours relevés. Enregistrez un achat, puis mettez les cours à jour.").foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 14) {
                    Picker("Durée", selection: $spanCode) { ForEach(spans) { Text($0.title).tag($0.rawValue) } }.frame(maxWidth: 230)
                    Picker("Comparer à", selection: $benchmark) { ForEach(MarketIndex.all) { Text($0.name).tag($0.ticker) } }.frame(maxWidth: 260)
                    Spacer(minLength: 0)
                }
                figures(comparison)
                Card(title: "Base 100 au début de la durée") {
                    TimeChart(points: SeriesPoint.make("Portefeuille", mine) + SeriesPoint.make("Indice", comparison?.index ?? []),
                              colors: ["Portefeuille": Color.accentColor, "Indice": Color.orange], label: "Portefeuille et indice, base 100", format: { Formats.decimal($0) })
                    if comparison == nil { Notice(text: "Cours de l'indice insuffisants sur cette durée : mettez les cours à jour.") }
                }
                Card(title: "Baisse depuis le plus haut, en %") {
                    TimeChart(points: SeriesPoint.make("Baisse", drawdowns(mine)), colors: ["Baisse": Color.red], height: 130, label: "Baisse depuis le plus haut", format: { Formats.decimal($0) + " %" })
                }
                SpanGrid(spacing: 14) {
                    riskCard(report.risk(span)).gridSpan(6)
                    moneyCard(comparison).gridSpan(6)
                }
                months
                if report.impliedDeposits > 1 {
                    Notice(text: "Achats sans versement correspondant : " + Formats.euros(report.impliedDeposits) + ", comptés comme versés le jour même.")
                }
                if abs(report.adjustments) > 1 {
                    Notice(text: "Ajustement de liquidités saisi à la main : " + Formats.signedEuros(report.adjustments) + ", compté comme présent dès le départ.")
                }
                Notice(text: "Les indices sont ceux de la source, sans dividendes : l'écart avec un portefeuille qui en touche s'en trouve flatté.")
            }
        }
        .navigationTitle("Performance et risque")
    }
}

struct ReturnCell: View {
    var value: Double?
    var isStrong = false

    var body: some View {
        let amount: Double = value ?? 0
        let depth: Double = min(0.55, abs(amount) * 5 + (value == nil ? 0 : 0.06))
        let tint: Color = amount < 0 ? Color.red : Color.green
        Text(value.map { Formats.decimal(($0 * 1000).rounded() / 10) } ?? "")
            .font(.caption.weight(isStrong ? .semibold : .regular))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 26)
            .background(value == nil ? Color.primary.opacity(0.03) : tint.opacity(depth), in: RoundedRectangle(cornerRadius: 5))
    }
}

struct AllocationScreen: View {
    var store: DataStore
    var analysis: StockAnalysis
    @AppStorage("bourse.allocation") private var viewCode = AllocationView.line.rawValue
    @State private var editing: LabelRequest?

    struct LabelRequest: Identifiable {
        var id: String
        var name: String
    }

    private var view: AllocationView { AllocationView(rawValue: viewCode) ?? .line }

    private var concentration: some View {
        let allocation: Allocation = analysis.allocation
        let top: Double = allocation.topShare(1)
        return Card(title: "Concentration") {
            FactRow(title: "Première ligne", value: Look.percent(top, signed: false), help: allocation.held.first?.name ?? "")
            FactRow(title: "Cinq premières lignes", value: Look.percent(allocation.topShare(5), signed: false))
            FactRow(title: "Équivalent en lignes égales", value: Formats.decimal((allocation.effectiveCount * 10).rounded() / 10),
                    help: "Vous détenez \(allocation.held.count) titres. Plus ce chiffre est bas, plus tout dépend de quelques-uns.")
        }
    }

    private var links: some View {
        let lines: [TickerLine] = Array(analysis.allocation.held.prefix(8))
        let grid: [[Double?]] = Allocation.correlations(lines.map { $0.ticker }, quotes: store.database?.quoteSeries ?? [:])
        return Card(title: "Titres qui bougent ensemble") {
            Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(lines.indices, id: \.self) { row in
                    GridRow {
                        Text(lines[row].name).font(.caption).lineLimit(1).frame(width: 130, alignment: .leading)
                        ForEach(lines.indices, id: \.self) { column in LinkCell(value: column <= row ? grid[row][column] : nil, isShown: column <= row) }
                    }
                }
            }
            Notice(text: "Corrélation des variations quotidiennes sur un an, dans l'ordre des lignes. Près de 1 : les deux titres montent et baissent ensemble, l'un ne protège pas de l'autre.")
        }
    }

    private var labels: some View {
        let infos: [String: AssetInfo] = store.database?.assetInfos ?? [:]
        return Card(title: "Secteur et zone de chaque titre") {
            Notice(text: "La source des cours ne donne pas ces deux informations de façon fiable : indiquez-les vous-même.")
            ForEach(analysis.allocation.held) { line in
                let info: AssetInfo = infos[line.ticker] ?? AssetInfo(ticker: line.ticker)
                let parts: [String] = [info.sector, info.zone].filter { !$0.isEmpty }
                HStack {
                    Text(line.name).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(parts.isEmpty ? "Non renseigné" : parts.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Button("Modifier…") { editing = LabelRequest(id: line.ticker, name: line.name) }.controlSize(.small)
                }
                .padding(.vertical, 2)
            }
        }
    }

    var body: some View {
        let slices: [AllocationSlice] = analysis.allocation.slices(view)
        ScreenScroll {
            Picker("Répartir par", selection: $viewCode) { ForEach(AllocationView.allCases) { Text($0.title).tag($0.rawValue) } }.frame(maxWidth: 300)
            SpanGrid(spacing: 14) {
                Card(title: "Répartition par " + view.title.lowercased()) {
                    if slices.isEmpty { Text("Aucun titre détenu.").foregroundStyle(.secondary) }
                    ForEach(slices) { ShareRow(name: $0.name, share: $0.share, value: Formats.euros($0.value)) }
                }.gridSpan(6)
                concentration.gridSpan(6)
            }
            if analysis.allocation.held.count > 1 { links }
            if !analysis.allocation.held.isEmpty { labels }
        }
        .navigationTitle("Répartition")
        .sheet(item: $editing) { LabelEditor(store: store, ticker: $0.id, name: $0.name) }
    }
}

struct LinkCell: View {
    var value: Double?
    var isShown: Bool

    var body: some View {
        let level: Double = value ?? 0
        Text(isShown ? (value.map { Formats.decimal(($0 * 100).rounded() / 100) } ?? "—") : "")
            .font(.caption)
            .monospacedDigit()
            .frame(maxWidth: .infinity, minHeight: 24)
            .background(isShown ? (level < 0 ? Color.blue : Color.orange).opacity(abs(level) * 0.45) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
    }
}

struct LabelEditor: View {
    var store: DataStore
    var ticker: String
    var name: String
    @State private var sector = ""
    @State private var zone = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section(name) {
                TextField("Secteur", text: $sector, prompt: Text("ex. Santé"))
                TextField("Zone", text: $zone, prompt: Text("ex. Monde"))
            }
            HStack {
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Enregistrer") {
                    let a: String = sector, b: String = zone, code: String = ticker
                    if store.update({ $0.setLabels(ticker: code, sector: a, zone: b) }) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 230)
        .onAppear {
            let info: AssetInfo? = store.database?.assetInfos[ticker]
            sector = info?.sector ?? ""
            zone = info?.zone ?? ""
        }
    }
}
