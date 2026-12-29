//
//  TradingScreens.swift
//  BOURSE
//
//  Alertes, plans de position, placement d'un versement. Aucun ordre n'est passé depuis ici.
//

import Foundation
import SwiftUI

/// Un titre que l'on peut choisir : détenu ou suivi.
struct StockChoice: Identifiable, Hashable {
    var ticker: String
    var name: String
    var price: Double?
    var id: String { ticker }

    static func all(_ store: DataStore) -> [StockChoice] {
        guard let database = store.database else { return [] }
        let quotes: [String: [QuotePoint]] = database.quoteSeries
        var names: [String: String] = [:]
        for stock in database.watchlist { names[stock.ticker] = stock.name }
        for holding in database.holdings { names[holding.ticker] = holding.name }
        return names.map { StockChoice(ticker: $0.key, name: $0.value, price: quotes[$0.key]?.last?.price) }.sorted { $0.name < $1.name }
    }
}

struct AlertsScreen: View {
    var store: DataStore
    @State private var isAdding = false
    @State private var refused = false
    @AppStorage(QuoteFeed.notifyKey) private var notifies = false

    private func price(_ ticker: String) -> Double? { store.database?.quoteSeries[ticker]?.last?.price }

    private func row(_ alert: PriceAlert) -> some View {
        let last: Double? = price(alert.ticker)
        let state: String = alert.fired.map { "Atteint le " + Formats.day($0) } ?? ("À " + Look.percent(alert.distance(from: last)) + " du dernier cours")
        let origin: String = alert.planID == nil ? "" : ", posé par un plan"
        return HStack(spacing: 12) {
            IconChip(symbol: alert.kind.isUpward ? "arrow.up.right" : "arrow.down.right", tone: alert.fired == nil ? .neutral : .warn)
            VStack(alignment: .leading, spacing: 1) {
                Text(alert.name).lineLimit(1)
                Text(state + origin).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(alert.kind.title + " " + Formats.euros(alert.level)).monospacedDigit()
            if alert.fired != nil {
                Button("Réarmer") {
                    var again: PriceAlert = alert
                    again.fired = nil
                    again.since = Formats.todayISO()
                    store.update { try $0.saveAlert(again) }
                }
                .controlSize(.small)
            }
            Button { let id: String = alert.id; store.update { $0.deleteAlert(id) } } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Supprimer cette alerte")
                .accessibilityLabel("Supprimer l'alerte sur " + alert.name)
        }
        .padding(.vertical, 5)
    }

    var body: some View {
        let alerts: [PriceAlert] = store.database?.priceAlerts ?? []
        let fired: [PriceAlert] = alerts.filter { $0.fired != nil }
        let waiting: [PriceAlert] = alerts.filter { $0.fired == nil }
        ScreenScroll {
            if !fired.isEmpty { Card(title: "Niveaux atteints") { ForEach(fired) { row($0) } } }
            Card(title: "En attente", trailing: { Button("Nouvelle alerte…") { isAdding = true } }) {
                if waiting.isEmpty { Text("Aucune alerte. Choisissez un titre et un cours : vous saurez quand une clôture l'atteint.").foregroundStyle(.secondary) }
                ForEach(waiting) { row($0) }
            }
            Card(title: "Notifications") {
                Toggle("Prévenir par une notification du Mac", isOn: Binding(get: { notifies }, set: { wanted in
                    if wanted { Task { let ok: Bool = await Notifier.requestPermission(); notifies = ok; refused = !ok } } else { notifies = false }
                }))
                if refused { Notice(text: "macOS a refusé. Autorisez PRISM Bourse dans Réglages Système, Notifications.") }
                Notice(text: "Les alertes sont vérifiées sur les cours de clôture, quand PRISM Bourse est ouverte et met les cours à jour. App fermée, rien n'est surveillé : un stop à respecter doit être posé chez votre courtier.")
            }
        }
        .navigationTitle("Alertes")
        .sheet(isPresented: $isAdding) { AlertEditor(store: store) }
    }
}

struct AlertEditor: View {
    var store: DataStore
    @State private var ticker = ""
    @State private var kind = PriceAlert.Kind.below
    @State private var level = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private func save(_ choices: [StockChoice]) {
        guard let choice = choices.first(where: { $0.ticker == ticker }) else { problem = "Choisissez un titre."; return }
        guard let value = Formats.amount(from: level), value > 0 else { problem = "Cours non reconnu."; return }
        let alert = PriceAlert(id: Identifiers.make("al"), ticker: choice.ticker, name: choice.name, kind: kind, level: value, since: Formats.todayISO())
        if store.update({ try $0.saveAlert(alert) }) { dismiss() } else { problem = store.errorMessage }
    }

    var body: some View {
        let choices: [StockChoice] = StockChoice.all(store)
        let last: Double? = choices.first { $0.ticker == ticker }?.price
        Form {
            Section("Nouvelle alerte") {
                Picker("Titre", selection: $ticker) {
                    Text("Choisir…").tag("")
                    ForEach(choices) { Text($0.name).tag($0.ticker) }
                }
                Picker("Quand la clôture passe", selection: $kind) {
                    Text("en dessous de").tag(PriceAlert.Kind.below)
                    Text("au-dessus de").tag(PriceAlert.Kind.above)
                }
                TextField("Cours (€)", text: $level)
                if let last { Notice(text: "Dernier cours : " + Formats.euros(last) + ".") }
                if choices.isEmpty { Notice(text: "Ajoutez d'abord un titre au portefeuille ou au suivi.") }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            HStack {
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Enregistrer") { save(choices) }.keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 320)
    }
}

struct PlansScreen: View {
    var store: DataStore
    var analysis: StockAnalysis
    @State private var ticker = ""
    @State private var entry = ""
    @State private var stop = ""
    @State private var target = ""
    @State private var reason = ""
    @State private var fees = ""
    @State private var problem: String?
    @State private var closing: TradePlan?
    @AppStorage("bourse.riskShare") private var riskPercent = 1.0
    @AppStorage("bourse.maxWeight") private var weightPercent = 20.0

    private func number(_ text: String) -> Double? { Formats.amount(from: text) }

    private var size: PositionSize? {
        guard let price = number(entry), let floor = number(stop) else { return nil }
        return PositionSize(capital: analysis.value, cash: analysis.cash, riskShare: riskPercent / 100, maxWeight: weightPercent / 100, entry: price, stop: floor,
                            target: number(target), fees: number(fees) ?? 0, isFractional: AssetClass.isCrypto(ticker))
    }

    private func save(_ choices: [StockChoice]) {
        guard let choice = choices.first(where: { $0.ticker == ticker }), let price = number(entry), let floor = number(stop), let size else { problem = "Complétez le titre, l'entrée et le stop."; return }
        let plan = TradePlan(id: Identifiers.make("pl"), ticker: choice.ticker, name: choice.name, created: Formats.todayISO(), entry: price, stop: floor, target: number(target), quantity: size.quantity, reason: reason)
        if store.update({ try $0.savePlan(plan, today: Formats.todayISO()) }) {
            entry = ""; stop = ""; target = ""; reason = ""; problem = nil
        } else {
            problem = store.errorMessage
        }
    }

    private func calculator(_ choices: [StockChoice]) -> some View {
        Card(title: "Préparer une position") {
            Form {
                Picker("Titre", selection: $ticker) {
                    Text("Choisir…").tag("")
                    ForEach(choices) { Text($0.name).tag($0.ticker) }
                }
                .onChange(of: ticker) { if let price = choices.first(where: { $0.ticker == ticker })?.price { entry = Formats.editable(price) } }
                TextField("Cours d'entrée (€)", text: $entry)
                TextField("Stop (€)", text: $stop, prompt: Text("cours auquel vous reconnaissez l'erreur"))
                TextField("Objectif (€)", text: $target, prompt: Text("facultatif"))
                TextField("Frais par ordre (€)", text: $fees, prompt: Text("0"))
                Stepper("Risque accepté : " + Formats.decimal(riskPercent) + " % du portefeuille", value: $riskPercent, in: 0.25...5, step: 0.25)
                Stepper("Poids maximal : " + Formats.decimal(weightPercent) + " %", value: $weightPercent, in: 5...100, step: 5)
                TextField("Pourquoi cette position", text: $reason, axis: .vertical).lineLimit(2...4)
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            Button("Enregistrer le plan") { save(choices) }.disabled(size == nil || ticker.isEmpty)
        }
    }

    private var result: some View {
        Card(title: "Taille de la position") {
            if let size {
                let limit: String = size.limit == .risk ? "limitée par le risque accepté" : (size.limit == .weight ? "limitée par le poids maximal" : "limitée par vos liquidités")
                FactRow(title: "Quantité", value: Formats.quantity(size.quantity), help: limit)
                FactRow(title: "Montant", value: Formats.euros(size.amount))
                FactRow(title: "Perte si le stop est touché", value: Formats.euros(size.risk))
                if let reward = size.reward { FactRow(title: "Gain à l'objectif", value: Formats.euros(reward)) }
                if let ratio = size.ratio { FactRow(title: "Gain pour 1 € risqué", value: Formats.decimal(ratio) + " €") }
                if let even = size.breakEven { FactRow(title: "Réussite nécessaire", value: Look.percent(even, signed: false), help: "Part des positions à réussir pour ne pas perdre d'argent avec ce rapport.") }
                Notice(text: "Un cours peut ouvrir sous le stop : la perte réelle peut dépasser ce montant.")
            } else {
                Text("Indiquez l'entrée et un stop plus bas ; l'objectif, s'il est donné, doit être plus haut.").foregroundStyle(.secondary)
            }
        }
    }

    private func planRow(_ plan: TradePlan) -> some View {
        let levels: [String] = ["entrée " + Formats.euros(plan.entry), "stop " + Formats.euros(plan.stop)] + (plan.target.map { ["objectif " + Formats.euros($0)] } ?? [])
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(plan.name).fontWeight(.medium).lineLimit(1)
                Pill(text: plan.state.title, tone: plan.state == .open ? .accent : .neutral)
                Spacer(minLength: 8)
                if let outcome = plan.outcome { Text((outcome > 0 ? "+" : "") + Formats.decimal(outcome) + " fois le risque").monospacedDigit().foregroundStyle(Look.color(outcome)) }
                if plan.state == .planned {
                    Button("Position prise") { var open: TradePlan = plan; open.state = .open; store.update { try $0.savePlan(open, today: Formats.todayISO()) } }.controlSize(.small)
                }
                if plan.state == .open { Button("Clore…") { closing = plan }.controlSize(.small) }
                Button { let id: String = plan.id; store.update { $0.deletePlan(id) } } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Supprimer ce plan")
                    .accessibilityLabel("Supprimer le plan sur " + plan.name)
            }
            Text(Formats.day(plan.created) + ", " + Formats.quantity(plan.quantity) + " titres, " + levels.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
            if !plan.reason.isEmpty { Text(plan.reason).font(.callout) }
            if !plan.lesson.isEmpty { Text("Bilan : " + plan.lesson).font(.callout).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 6)
    }

    var body: some View {
        let choices: [StockChoice] = StockChoice.all(store)
        let plans: [TradePlan] = store.database?.tradePlans ?? []
        ScreenScroll {
            SpanGrid(spacing: 14) {
                calculator(choices).gridSpan(7)
                result.gridSpan(5)
            }
            Card(title: "Vos plans") {
                if plans.isEmpty { Text("Aucun plan. Écrire l'entrée, le stop et la raison avant d'acheter permet de juger la décision après coup.").foregroundStyle(.secondary) }
                if let stats = PlanStats(plans) {
                    Text("\(stats.count) plans terminés, " + Look.percent(stats.winRate, signed: false) + " gagnants, en moyenne " + Formats.decimal(stats.average) + " fois le risque.").foregroundStyle(.secondary)
                }
                ForEach(plans) { planRow($0) }
            }
            Notice(text: "« Position prise » pose deux alertes, au stop et à l'objectif. Aucun ordre n'est passé : enregistrez votre achat dans Portefeuille.")
        }
        .navigationTitle("Plans de position")
        .sheet(item: $closing) { PlanCloser(store: store, plan: $0) }
    }
}

struct PlanCloser: View {
    var store: DataStore
    var plan: TradePlan
    @State private var exit = ""
    @State private var lesson = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private func save() {
        var closed: TradePlan = plan
        closed.state = .closed
        closed.exit = Formats.amount(from: exit)
        closed.exitDate = Formats.todayISO()
        closed.lesson = lesson
        if store.update({ try $0.savePlan(closed, today: Formats.todayISO()) }) { dismiss() } else { problem = store.errorMessage }
    }

    var body: some View {
        Form {
            Section("Clore le plan sur " + plan.name) {
                TextField("Cours de sortie (€)", text: $exit)
                TextField("Ce que vous en retenez", text: $lesson, axis: .vertical).lineLimit(2...5)
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            HStack {
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Clore", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 270)
    }
}

struct ReinforceScreen: View {
    var store: DataStore
    var analysis: StockAnalysis
    @State private var amount = ""
    @State private var weights: [String: String] = [:]

    private var targets: [String: Double] { store.database?.targetWeights ?? [:] }

    private func binding(_ ticker: String) -> Binding<String> {
        Binding(get: { weights[ticker] ?? targets[ticker].map { Formats.editable($0 * 100) } ?? "" }, set: { weights[ticker] = $0 })
    }

    private func saveWeights() {
        let changes: [String: String] = weights
        let done: Bool = store.update { database in
            for (ticker, text) in changes { database.setTarget(ticker: ticker, weight: min(100, max(0, Formats.amount(from: text) ?? 0)) / 100) }
        }
        if done { weights = [:] }
    }

    private func planRow(_ row: Rebalance.Row) -> some View {
        GridRow {
            Text(row.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(Look.percent(row.current, signed: false)).monospacedDigit()
            Text(Look.percent(row.target, signed: false)).monospacedDigit()
            Text(row.quantity > 0 ? Formats.quantity(row.quantity) : "—").monospacedDigit().fontWeight(.medium)
            Text(row.amount > 0 ? Formats.euros(row.amount) : "—").monospacedDigit()
            Text(Look.percent(row.after, signed: false)).monospacedDigit()
        }
    }

    private var weightCard: some View {
        let lines: [TickerLine] = analysis.allocation.lines
        let sum: Double = lines.reduce(0) { $0 + (Formats.amount(from: binding($1.ticker).wrappedValue) ?? 0) }
        return Card(title: "Poids voulus", trailing: { Button("Enregistrer", action: saveWeights).disabled(weights.isEmpty) }) {
            Notice(text: "Laissez vide un titre que vous ne voulez pas renforcer. Les poids sont ramenés à 100 % entre eux.")
            ForEach(lines) { line in
                HStack {
                    Text(line.name).lineLimit(1)
                    Spacer(minLength: 8)
                    TextField("%", text: binding(line.ticker)).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 74)
                    Text("%").foregroundStyle(.secondary)
                }
            }
            FactRow(title: "Total", value: Formats.decimal(sum) + " %")
        }
    }

    private var planCard: some View {
        let budget: Double = Formats.amount(from: amount) ?? 0
        let plan = Rebalance(lines: analysis.allocation.lines, targets: targets, amount: budget)
        return Card(title: "Achats pour s'en rapprocher") {
            HStack {
                TextField("Somme à placer (€)", text: $amount).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                Text("Liquidités : " + Formats.euros(analysis.cash)).font(.callout).foregroundStyle(.secondary)
            }
            if targets.isEmpty {
                Text("Indiquez d'abord le poids voulu d'au moins un titre.").foregroundStyle(.secondary)
            } else if budget > 0 {
                Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("Titre").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Actuel"); Text("Voulu"); Text("Quantité"); Text("Montant"); Text("Après")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    ForEach(plan.rows) { planRow($0) }
                }
                FactRow(title: "Non placé", value: Formats.euros(plan.left), help: "Les titres s'achètent à l'unité, et rien n'est acheté au-delà du poids voulu.")
            }
            Notice(text: "Calcul au dernier cours, hors frais, sans aucune vente. C'est votre répartition qui est appliquée, pas une recommandation.")
        }
    }

    var body: some View {
        ScreenScroll {
            if analysis.allocation.lines.isEmpty {
                Card(title: "Aucun titre") { Text("Ajoutez d'abord des titres au portefeuille.").foregroundStyle(.secondary) }
            } else {
                SpanGrid(spacing: 14) {
                    weightCard.gridSpan(5)
                    planCard.gridSpan(7)
                }
            }
        }
        .navigationTitle("Placer un versement")
    }
}
