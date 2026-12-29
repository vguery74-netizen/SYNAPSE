//
//  PortfolioView.swift
//  PRISM
//
//  Le portefeuille : chaque compte de placement suivi ligne par ligne. On y
//  saisit les ordres et les cours ; le détail d'un titre montre son évolution,
//  ses moyennes mobiles et sa tendance.
//

import Charts
import Foundation
import SwiftUI

struct HoldingSelection: Identifiable {
    var id: String
}

/// Un relevé des cours conduit par l'appelant, à la place de celui de cet écran.
struct QuoteRefresher {
    var isRunning: Bool
    var report: String?
    var run: () async -> Void
}

struct PortfolioView: View {
    var store: DataStore
    var ledger: Ledger
    /// Un seul onglet, sans sélecteur : 0 le portefeuille, 1 les marchés.
    var fixedTab: Int? = nil
    var refresher: QuoteRefresher? = nil
    @State private var selection: HoldingSelection?
    @State private var isAddingLine = false
    @State private var isWatching = false
    @State private var isScreening = false
    @State private var cashAccount: PortfolioAccount?
    @State private var isWorking = false
    /// 0 : le portefeuille ; 1 : marchés et signaux.
    @State private var tab = 0
    @State private var ownReport: String?
    private var isRefreshing: Bool { refresher?.isRunning ?? isWorking }
    private var refreshReport: String? { refresher == nil ? ownReport : refresher?.report }
    @AppStorage("prism.quotesRefreshedOn") private var refreshedOn = ""
    @AppStorage("prism.quotesAutomatic") private var isAutomatic = true

    /// Télécharge les cours de tous les titres suivis, puis les enregistre en une fois.
    private func refresh() async {
        if let refresher { await refresher.run(); return }
        guard !isRefreshing else { return }
        // Les titres détenus, et ceux que l'on suit sans les détenir.
        let watchedCodes: [String] = (store.database?.watchlist ?? []).map { $0.ticker }
        let held = Array(Set(ledger.portfolios.flatMap { $0.lines.map { $0.holding.ticker } } + watchedCodes)).sorted()
        // Les indices des places boursières sont relevés avec les titres.
        let tickers: [String] = held + MarketIndex.all.map { $0.ticker }
        isWorking = true
        var fetched: [String: [QuotePoint]] = [:]
        var sessions: [String: [DayBar]] = [:]
        var problems: [String] = []
        let known: Set<String> = store.database?.deepQuoteTickers ?? []
        // Les séances complètes (ouverture, plus haut, plus bas, volume) : tout l'historique la première fois aussi.
        let knownSessions: Set<String> = store.database?.deepBarTickers ?? []
        var deepened: [String] = []
        for ticker in tickers {
            do {
                // Vingt ans la première fois qu'un titre est relevé, les trois derniers mois ensuite.
                let isDeep: Bool = !known.contains(ticker) || !knownSessions.contains(ticker)
                let result = try await QuoteFetcher.fetch(ticker: ticker, deep: isDeep)
                if let currency = result.currency, currency != "EUR", !MarketIndex.isIndex(ticker) {
                    problems.append(ticker + " : coté en " + currency + ", non repris")
                } else if result.points.isEmpty {
                    problems.append(ticker + " : aucun cours")
                } else {
                    fetched[ticker] = result.points
                    if !result.bars.isEmpty { sessions[ticker] = result.bars }
                    if isDeep { deepened.append(ticker) }
                }
            } catch {
                problems.append(ticker + " : " + error.localizedDescription)
            }
        }
        var written = 0
        if !fetched.isEmpty {
            store.update(undoable: false) { database in
                written = database.mergeQuotes(fetched)
                database.markDeepQuotes(deepened)
                database.mergeBars(sessions)
                database.markDeepBars(deepened)
            }
            refreshedOn = Formats.todayISO()
        }
        var report = "\(fetched.count) titre\(fetched.count > 1 ? "s" : "") et indice\(fetched.count > 1 ? "s" : "") à jour sur \(tickers.count), \(written) cours enregistré\(written > 1 ? "s" : "")."
        if !problems.isEmpty { report += " Non mis à jour : " + problems.joined(separator: " ; ") + "." }
        ownReport = report
        isWorking = false
    }

    var body: some View {
        let portfolios = ledger.portfolios

        ScreenScroll {
            if fixedTab == nil {
                Picker("Vue", selection: $tab) {
                    Text("Portefeuille").tag(0)
                    Text("Marchés et signaux").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
            }
            if (fixedTab ?? tab) == 1 {
                quotesBar
                MarketPane(ledger: ledger, series: store.database?.quoteSeries ?? [:], bars: store.database?.downloadedBars ?? [:],
                           onOpen: { id in
                               // Un titre suivi sans être détenu n'a pas de ligne à ouvrir.
                               if !id.isEmpty { selection = HoldingSelection(id: id) }
                           },
                           watched: store.database?.watchlist ?? [],
                           onWatch: { isWatching = true },
                           onUnwatch: { code in store.update { $0.unwatch(code) } },
                           onScreen: { isScreening = true })
            } else {
                portfolioPane(portfolios)
            }
        }
        .navigationTitle(fixedTab == 1 ? "Marchés et signaux" : "Portefeuille")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await refresh() }
                } label: {
                    Label(isRefreshing ? "Mise à jour…" : "Mettre à jour les cours", systemImage: "arrow.clockwise")
                }
                .disabled(isRefreshing)
                .help("Mettre à jour les cours des titres et des indices")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isAddingLine = true
                } label: {
                    Label("Nouvelle ligne", systemImage: "plus")
                }
                .disabled(ledger.investmentAccounts.isEmpty)
            }
        }
        .task {
            if refresher == nil, isAutomatic, refreshedOn != Formats.todayISO() { await refresh() }
        }
        .sheet(item: $selection) { selection in
            HoldingDetailView(store: store, holdingID: selection.id)
        }
        .sheet(isPresented: $isScreening, onDismiss: { Task { await refresh() } }) {
            ScreenerSheet(store: store)
        }
        .sheet(isPresented: $isWatching) {
            WatchSheet(store: store, onAdded: { Task { await refresh() } })
        }
        .sheet(isPresented: $isAddingLine) {
            HoldingEditor(store: store, accounts: ledger.investmentAccounts)
        }
        .sheet(item: $cashAccount) { portfolio in
            CashAdjustmentEditor(store: store, portfolio: portfolio)
        }
    }

    /// L'onglet Portefeuille : les comptes, leurs lignes, leur bilan.
    @ViewBuilder
    private func portfolioPane(_ portfolios: [PortfolioAccount]) -> some View {
            figures(portfolios)
            if portfolios.isEmpty {
                Card(title: "Aucune ligne suivie") {
                    Text("Aucun compte de placement n'est suivi ligne par ligne. Ajoutez un titre avec le bouton + : sa valeur sera suivie au dernier cours.")
                        .foregroundStyle(.secondary)
                }
            } else {
                quotesBar
            }
            ForEach(portfolios) { portfolio in
                PortfolioCard(portfolio: portfolio, onOpen: { selection = HoldingSelection(id: $0) }, onCash: { cashAccount = portfolio })
            }
            if !portfolios.isEmpty {
                Text("Cours de clôture téléchargés depuis Yahoo Finance, un service gratuit mais non officiel, qui peut s'interrompre. Seuls les codes des titres sont envoyés. Vous pouvez toujours saisir un cours à la main dans le détail d'un titre.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
    }
}

extension PortfolioView {
    fileprivate func figures(_ portfolios: [PortfolioAccount]) -> some View {
        let value: Double = portfolios.reduce(0) { $0 + $1.value }
        let stock: Double = portfolios.reduce(0) { $0 + $1.stock }
        let cost: Double = portfolios.reduce(0) { $0 + $1.cost }
        let paid: Double = portfolios.reduce(0) { $0 + $1.paid }
        let cash: Double = portfolios.reduce(0) { $0 + $1.cash }
        let latent: Double = stock - cost
        let rate: String = cost > 0.004 ? Formats.decimal((latent / cost * 1000).rounded() / 10) + " % sur le prix de revient" : "aucun titre en portefeuille"
        let complete: Bool = !portfolios.contains { !$0.isFullyPriced }
        return SpanGrid(spacing: 12) {
            KeyFigure(title: "Valeur", value: Formats.euros(value), note: complete ? "titres au dernier cours et liquidités" : "incomplète : un titre sans cours",
                      color: complete ? Color.primary : Color.orange).gridSpan(3)
            KeyFigure(title: "Plus-value latente", value: Formats.signedEuros(latent), note: rate,
                      color: latent < -0.004 ? Color.red : (latent > 0.004 ? Color.green : Color.primary)).gridSpan(3)
            KeyFigure(title: "Versé", value: Formats.euros(paid), note: "depuis l'ouverture des comptes").gridSpan(3)
            KeyFigure(title: "Liquidités", value: Formats.euros(cash), note: "non investies").gridSpan(3)
        }
    }

    fileprivate var quotesBar: some View {
        let last: String = refreshedOn.isEmpty ? "Cours jamais mis à jour" : "Cours mis à jour le " + Formats.day(refreshedOn)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Toggle("Mise à jour à l'ouverture, une fois par jour", isOn: $isAutomatic)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Spacer(minLength: 8)
                Text(isRefreshing ? "Mise à jour en cours…" : last).font(.caption).foregroundStyle(.secondary)
                Button("Mettre à jour les cours") {
                    Task { await refresh() }
                }
                .disabled(isRefreshing)
            }
            if let refreshReport {
                Text(refreshReport).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Un compte de placement : ses lignes en colonnes, ses liquidités, son bilan.
struct PortfolioCard: View {
    var portfolio: PortfolioAccount
    var onOpen: (String) -> Void
    var onCash: () -> Void
    /// Colonnes masquées du tableau, retenues d'une ouverture à l'autre.
    @AppStorage("prism.portfolio.columns") private var columnsText = ""

    private func columnBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { ColumnSet(columnsText).shows(id) }, set: { _ in columnsText = ColumnSet(columnsText).toggled(id).text })
    }

    private func fact(_ title: String, _ amount: Double, signed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(signed ? Formats.signedEuros(amount) : Formats.euros(amount))
                .monospacedDigit()
                .foregroundStyle(signed && amount < -0.004 ? Color.red : (signed && amount > 0.004 ? Color.green : Color.primary))
        }
    }

    var body: some View {
        let total: Double = portfolio.value
        let count: Int = portfolio.lines.count
        let columns = ColumnSet(columnsText)
        Card(title: portfolio.account.name) {
            HStack(spacing: 10) {
                Text((count == 1 ? "1 ligne" : "\(count) lignes") + " · " + Formats.euros(total))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Menu {
                    Toggle("Courbe sur un an", isOn: columnBinding("trend"))
                    Toggle("Poids", isOn: columnBinding("weight"))
                    Toggle("Plus-value", isOn: columnBinding("gain"))
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Choisir les colonnes affichées")
                .accessibilityLabel("Colonnes")
            }
        } content: {
            HStack(spacing: 12) {
                Text("Titre").frame(maxWidth: .infinity, alignment: .leading)
                if columns.shows("trend") { Text("Un an").frame(width: 96, alignment: .leading) }
                Text("Valeur").frame(width: 110, alignment: .trailing)
                if columns.shows("weight") { Text("Poids").frame(width: 90, alignment: .trailing) }
                if columns.shows("gain") { Text("Plus-value").frame(width: 110, alignment: .trailing) }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(portfolio.lines) { line in
                    Divider()
                    Button {
                        onOpen(line.id)
                    } label: {
                        PortfolioLineRow(line: line, total: total, columns: columns)
                    }
                    .buttonStyle(.plain)
                }
                Divider()
                HStack(spacing: 12) {
                    Text("Liquidités").frame(maxWidth: .infinity, alignment: .leading)
                    Button("Ajuster…", action: onCash).controlSize(.small)
                    Text(Formats.euros(portfolio.cash)).monospacedDigit().frame(width: 110, alignment: .trailing)
                    Color.clear.frame(width: 90 + 12 + 110, height: 1)
                }
                .padding(.vertical, 7)
            }
            HStack(alignment: .top, spacing: 28) {
                fact("Versé", portfolio.paid, signed: false)
                fact("Gain ou perte depuis l'ouverture", portfolio.value - portfolio.paid, signed: true)
                if abs(portfolio.dividends) > 0.004 { fact("Dividendes reçus", portfolio.dividends, signed: false) }
                if abs(portfolio.realized) > 0.004 { fact("Plus-values réalisées", portfolio.realized, signed: true) }
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            if !portfolio.isFullyPriced {
                Label("Un titre au moins n'a aucun cours relevé : la valeur affichée est incomplète.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}

struct PortfolioLineRow: View {
    var line: PortfolioLine
    /// Valeur du compte, pour le poids de la ligne.
    var total: Double
    /// Colonnes masquées par l'utilisateur.
    var columns = ColumnSet()

    private var detail: String {
        var parts: [String] = [line.holding.ticker, Formats.quantity(line.position.quantity) + " × " + (line.price.map { Formats.euros($0) } ?? "cours inconnu")]
        if let date = line.priceDate {
            parts.append("cours du " + Formats.day(date))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let held: Bool = line.position.quantity > 0
        let value: Double = held ? (line.value ?? 0) : 0
        let weight: Double = total > 0.004 ? value / total : 0
        let latent: Double? = held ? line.latent : nil
        let trail: [Double] = line.history.suffix(260).map { $0.price }
        let rising: Bool = (trail.last ?? 0) >= (trail.first ?? 0)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(line.holding.name).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if columns.shows("trend") {
                Group {
                    if trail.count > 1 {
                        Sparkline(values: trail, color: rising ? Color.green : Color.red)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 96, height: 26)
            }
            Text(line.value.map { Formats.euros($0) } ?? "—")
                .monospacedDigit()
                .frame(width: 110, alignment: .trailing)
            if columns.shows("weight") {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(Int((weight * 100).rounded())) %").font(.caption).foregroundStyle(.secondary)
                    ThinBar(ratio: weight)
                }
                .frame(width: 90)
            }
            if columns.shows("gain") {
                Text(latent.map { Formats.signedEuros($0) } ?? "—")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle((latent ?? 0) < -0.004 ? Color.red : ((latent ?? 0) > 0.004 ? Color.green : Color.secondary))
                    .frame(width: 110, alignment: .trailing)
            }
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}

/// Un point d'une courbe du graphique.
struct ChartPoint: Identifiable {
    var series: String
    var date: Date
    var value: Double
    var id: String { series + "|" + String(date.timeIntervalSince1970) }
}

/// Détail d'un titre : graphique, indicateurs, ordres.
struct HoldingDetailView: View {
    var store: DataStore
    var holdingID: String
    @State private var tradeRequest: TradeRequest?
    @State private var isAddingQuote = false
    @State private var isConfirmingDelete = false
    @Environment(\.dismiss) private var dismiss

    private var line: PortfolioLine? {
        store.ledger?.portfolios.flatMap { $0.lines }.first { $0.id == holdingID }
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return (value > 0 ? "+" : (value < 0 ? "−" : "")) + Formats.decimal(abs(value) * 100) + " %"
    }

    private func chartPoints(_ history: [QuotePoint]) -> [ChartPoint] {
        let values = history.map { $0.price }
        let short = QuoteStats.movingAverage(values, 20), long = QuoteStats.movingAverage(values, 50)
        var points: [ChartPoint] = []
        // Les moyennes se calculent sur tout l'historique ; la courbe montre les deux dernières années.
        let first = max(0, history.count - 504)
        for (index, quote) in history.enumerated() where index >= first {
            guard let date = Formats.date(fromISO: quote.date) else { continue }
            points.append(ChartPoint(series: "Cours", date: date, value: quote.price))
            if let value = short[index] { points.append(ChartPoint(series: "Moyenne 20 relevés", date: date, value: value)) }
            if let value = long[index] { points.append(ChartPoint(series: "Moyenne 50 relevés", date: date, value: value)) }
        }
        return points
    }

    var body: some View {
        NavigationStack {
            if let line {
                let stats = QuoteStats(line.history)
                List {
                    Section {
                        if line.history.count >= 2 {
                            Chart {
                                ForEach(chartPoints(line.history)) { point in
                                    LineMark(x: .value("Date", point.date), y: .value("Cours", point.value))
                                        .foregroundStyle(by: .value("Courbe", point.series))
                                        .lineStyle(StrokeStyle(lineWidth: point.series == "Cours" ? 2 : 1.5))
                                }
                                if line.position.quantity > 0 {
                                    RuleMark(y: .value("Prix de revient", line.position.averageCost))
                                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                        .foregroundStyle(Color.secondary)
                                        .annotation(position: .top, alignment: .leading) {
                                            Text("Prix de revient").font(.caption2).foregroundStyle(.secondary)
                                        }
                                }
                            }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .frame(height: 240)
                            .accessibilityLabel("Évolution du cours de " + line.holding.name)
                        } else {
                            Text("Pas encore assez de cours relevés pour tracer une courbe.")
                                .foregroundStyle(.secondary)
                        }
                        LabeledContent("Tendance", value: stats.trendLabel)
                        Text(stats.trendNote + ". Un constat sur les cours passés, pas un conseil.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text(line.holding.ticker)
                    }

                    Section("Position") {
                        LabeledContent("Quantité", value: Formats.quantity(line.position.quantity))
                        AmountRow(title: "Prix de revient unitaire", amount: line.position.averageCost)
                        if let price = line.price {
                            AmountRow(title: "Dernier cours" + (line.priceDate.map { " (" + Formats.day($0) + ")" } ?? ""), amount: price)
                        }
                        if let value = line.value {
                            AmountRow(title: "Valeur", amount: value, isEmphasized: true)
                        }
                        if let latent = line.latent, line.position.quantity > 0 {
                            AmountRow(title: "Plus ou moins-value latente", amount: latent)
                        }
                        Button("Saisir un cours…") { isAddingQuote = true }
                    }

                    Section("Indicateurs") {
                        LabeledContent("Sur 1 mois", value: percent(stats.oneMonth))
                        LabeledContent("Sur 3 mois", value: percent(stats.threeMonths))
                        LabeledContent("Sur 1 an", value: percent(stats.oneYear))
                        if stats.high > 0 {
                            LabeledContent("Plus haut sur 1 an", value: Formats.euros(stats.high) + (stats.highDate.map { " · " + Formats.day($0) } ?? ""))
                            LabeledContent("Repli depuis le plus haut", value: percent(stats.drawdown))
                        }
                        LabeledContent("Volatilité annualisée", value: stats.volatility.map { Formats.decimal($0 * 100) + " %" } ?? "—")
                        LabeledContent("Cours relevés", value: String(stats.count))
                    }

                    TechnicalSection(history: line.history)
                    AnalysisSection(store: store, name: line.holding.name, ticker: line.holding.ticker, history: line.history)

                    Section("Ordres") {
                        if line.trades.isEmpty {
                            Text("Aucun ordre.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(line.trades) { trade in
                            Button {
                                tradeRequest = TradeRequest(trade: trade, isNew: false)
                            } label: {
                                TradeRow(trade: trade)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Supprimer", role: .destructive) { store.update { $0.deleteRow(sheet: "InvTrades", id: trade.id) } }
                            }
                        }
                        Button("Ajouter un ordre…") {
                            tradeRequest = TradeRequest(trade: Trade(id: Identifiers.make("tr"), accountID: line.holding.accountID,
                                                                     ticker: line.holding.ticker, type: "buy", date: Formats.todayISO()), isNew: true)
                        }
                    }

                    Section {
                        Button("Retirer cette ligne et ses ordres…", role: .destructive) { isConfirmingDelete = true }
                    }
                }
                .navigationTitle(line.holding.name)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } }
                }
                .sheet(item: $tradeRequest) { request in
                    TradeEditor(store: store, request: request)
                }
                .sheet(isPresented: $isAddingQuote) {
                    QuoteEditor(store: store, ticker: line.holding.ticker, lastPrice: line.price)
                }
                .confirmationDialog("Retirer " + line.holding.name + " du portefeuille ?", isPresented: $isConfirmingDelete) {
                    Button("Retirer", role: .destructive) {
                        let holding = line.holding
                        store.update { $0.deleteHolding(holding) }
                        dismiss()
                    }
                    Button("Annuler", role: .cancel) { }
                } message: {
                    Text("Ses ordres sont supprimés ; les cours relevés sont conservés.")
                }
            } else {
                Text("Ligne introuvable.")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } }
                    }
            }
        }
        .frame(minWidth: 560, minHeight: 680)
    }
}

struct TradeRow: View {
    var trade: Trade

    private var title: String {
        switch trade.type {
        case "sell": return "Vente"
        case "div": return "Dividende"
        case "fee": return "Frais"
        default: return "Achat"
        }
    }

    private var isOrder: Bool { trade.type == "buy" || trade.type == "sell" }

    private var detail: String {
        var text: String = Formats.day(trade.date)
        if isOrder {
            text += " · " + Formats.quantity(trade.quantity) + " × " + Formats.euros(trade.price)
            if trade.fees > 0.004 {
                text += " · frais " + Formats.euros(trade.fees)
            }
        }
        return text
    }

    private var total: Double { isOrder ? trade.quantity * trade.price : trade.amount }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(Formats.euros(total))
                .monospacedDigit()
        }
    }
}

struct TradeRequest: Identifiable {
    let id = UUID()
    var trade: Trade
    var isNew: Bool
}

struct TradeEditor: View {
    var store: DataStore
    var isNew: Bool
    @State private var trade: Trade
    @State private var day: Date
    @State private var quantity: String
    @State private var price: String
    @State private var fees: String
    @State private var amount: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, request: TradeRequest) {
        self.store = store
        self.isNew = request.isNew
        let trade = request.trade
        _trade = State(initialValue: trade)
        _day = State(initialValue: Formats.date(fromISO: trade.date) ?? Date())
        _quantity = State(initialValue: trade.quantity > 0 ? Formats.quantity(trade.quantity) : "")
        _price = State(initialValue: trade.price > 0 ? Formats.editable(trade.price) : "")
        _fees = State(initialValue: trade.fees > 0 ? Formats.editable(trade.fees) : "")
        _amount = State(initialValue: trade.amount > 0 ? Formats.editable(trade.amount) : "")
    }

    private var isOrder: Bool { trade.type == "buy" || trade.type == "sell" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Nature", selection: $trade.type) {
                        Text("Achat").tag("buy")
                        Text("Vente").tag("sell")
                        Text("Dividende").tag("div")
                        Text("Frais").tag("fee")
                    }
                    DatePicker("Date", selection: $day, displayedComponents: .date)
                    if isOrder {
                        TextField("Quantité", text: $quantity, prompt: Text("0"))
                        TextField("Cours unitaire (€)", text: $price, prompt: Text("0,00"))
                        TextField("Frais (€)", text: $fees, prompt: Text("0,00"))
                    } else {
                        TextField("Montant (€)", text: $amount, prompt: Text("0,00"))
                    }
                } footer: {
                    Text("Un ordre modifie les liquidités du compte de placement, pas vos comptes bancaires.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "Nouvel ordre" : "Modifier l'ordre")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 420, minHeight: 380)
    }

    private func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        // Une quantité de crypto peut avoir plus de deux décimales : on ne passe pas par le format des montants.
        guard let value = Double(trimmed.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")), value >= 0 else { return nil }
        return value
    }

    private func save() {
        guard let count = number(quantity), let unit = number(price), let cost = number(fees), let total = number(amount) else {
            problem = "Une valeur n'est pas reconnue."
            return
        }
        var ready = trade
        ready.date = Formats.iso(from: day)
        if isOrder {
            guard count > 0, unit > 0 else {
                problem = "Indiquez la quantité et le cours."
                return
            }
            ready.quantity = count
            ready.price = unit
            ready.fees = cost
            ready.amount = 0
        } else {
            guard total > 0 else {
                problem = "Indiquez le montant."
                return
            }
            ready.quantity = 0
            ready.price = 0
            ready.fees = 0
            ready.amount = total
        }
        let quoteDate = ready.date, ticker = ready.ticker
        let hasQuote = store.database?.quoteSeries[ticker]?.contains { $0.date == quoteDate } ?? false
        if store.update({
            $0.saveTrade(ready)
            // Le cours d'un ordre est aussi un cours relevé ce jour-là, s'il n'y en a pas déjà un.
            if ready.type == "buy" || ready.type == "sell", !hasQuote { $0.setQuote(ticker: ticker, date: quoteDate, price: ready.price) }
        }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}

struct QuoteEditor: View {
    var store: DataStore
    var ticker: String
    @State private var day = Date()
    @State private var price: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, ticker: String, lastPrice: Double?) {
        self.store = store
        self.ticker = ticker
        _price = State(initialValue: lastPrice.map { Formats.editable($0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date", selection: $day, in: ...Date(), displayedComponents: .date)
                    TextField("Cours de clôture (€)", text: $price, prompt: Text("0,00"))
                } footer: {
                    Text("Le cours du même jour, s'il existe, est remplacé.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Saisir un cours")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        let text = price.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")
                        guard let value = Double(text), value > 0 else {
                            problem = "Cours non reconnu."
                            return
                        }
                        let date = Formats.iso(from: day), code = ticker
                        store.update { $0.setQuote(ticker: code, date: date, price: value) }
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 400, minHeight: 260)
    }
}

struct HoldingEditor: View {
    var store: DataStore
    var accounts: [Account]
    @State private var accountID: String
    @State private var name = ""
    @State private var ticker = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, accounts: [Account]) {
        self.store = store
        self.accounts = accounts
        _accountID = State(initialValue: accounts.first?.id ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Compte", selection: $accountID) {
                        ForEach(accounts) { Text($0.name).tag($0.id) }
                    }
                    TextField("Nom du titre", text: $name, prompt: Text("ex. Air Liquide"))
                    TextField("Code", text: $ticker, prompt: Text("ex. EPA:AI, ou CURRENCY:BTCEUR"))
                } footer: {
                    Text("Le code sert à rattacher les ordres et les cours : gardez celui de Balance pour un titre déjà suivi. Ajoutez ensuite un ordre d'achat dans le détail de la ligne.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Nouvelle ligne")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 440, minHeight: 320)
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespaces)
        // Comme dans Balance : sans place de cotation, c'est Paris.
        let code = SymbolSearch.normalized(ticker)
        guard !title.isEmpty, !code.isEmpty else {
            problem = "Indiquez le nom et le code du titre."
            return
        }
        if store.database?.holdings.contains(where: { $0.accountID == accountID && $0.ticker == code }) == true {
            problem = "Ce titre est déjà suivi sur ce compte."
            return
        }
        let account = accountID
        store.update { $0.saveHolding(id: Identifiers.make("ih"), accountID: account, ticker: code, name: title) }
        dismiss()
    }
}

struct CashAdjustmentEditor: View {
    var store: DataStore
    var portfolio: PortfolioAccount
    @State private var target: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, portfolio: PortfolioAccount) {
        self.store = store
        self.portfolio = portfolio
        _target = State(initialValue: Formats.editable(portfolio.cash))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Liquidités réelles du compte (€)", text: $target)
                } footer: {
                    Text("Les liquidités sont calculées : versements, moins achats, plus ventes et dividendes. Indiquez le montant affiché par votre courtier : l'écart est mémorisé comme ajustement.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Liquidités de " + portfolio.account.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        guard let real = Formats.amount(from: target.trimmingCharacters(in: .whitespaces)) else {
                            problem = "Montant non reconnu."
                            return
                        }
                        let account = portfolio.account.id
                        let adjustment = ((real - (portfolio.cash - portfolio.cashAdjustment)) * 100).rounded() / 100
                        store.update { $0.setCashAdjustment(accountID: account, amount: adjustment) }
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 440, minHeight: 260)
    }
}

/// Ajouter au suivi un titre que l'on ne détient pas.
struct WatchSheet: View {
    var store: DataStore
    /// Appelé une fois le titre ajouté : l'écran relève alors ses cours.
    var onAdded: () -> Void
    @State private var name = ""
    @State private var code = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private func add() {
        let ticker: String = code
        let label: String = name
        let saved: Bool = store.update { try $0.watch(ticker: ticker, name: label) }
        if saved {
            dismiss()
            onAdded()
        } else {
            problem = store.errorMessage ?? "Le titre n'a pas pu être ajouté."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Suivre un titre").font(.title3).fontWeight(.semibold)
            Text("Le titre entre dans « Marché et signaux » sans toucher à votre portefeuille. Ses cours sont relevés avec les autres.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Nom", text: $name, prompt: Text("Air Liquide"))
                TextField("Code", text: $code, prompt: Text("AI.PA"))
            }
            .formStyle(.grouped)
            Text("Le code est celui du titre sur sa place : AI.PA pour Paris, SAP.DE pour Francfort, AAPL pour New York.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Suivre", action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
