//
//  IncomeScreens.swift
//  BOURSE
//
//  Dividendes et plus-values.
//

import Charts
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct DividendsScreen: View {
    var store: DataStore
    var analysis: StockAnalysis
    @State private var recording: DividendDue?
    @State private var isRecordingAll = false

    private var years: [(String, Double)] {
        var sums: [String: Double] = [:]
        for point in analysis.received { sums[String(point.date.prefix(4)), default: 0] += point.price }
        return sums.keys.sorted().map { ($0, sums[$0] ?? 0) }
    }

    private var figures: some View {
        let today: String = analysis.today
        let year: Double = analysis.dividends(from: String(today.prefix(4)) + "-01-01", to: today)
        let trailing: Double = analysis.dividends(from: Dates.addDays(today, -364), to: today)
        let next: Double = analysis.forecast.reduce(0) { $0 + $1.price }
        let invested: Double = analysis.allocation.invested
        let cost: Double = analysis.allocation.held.reduce(0) { $0 + $1.cost }
        return SpanGrid(spacing: 12) {
            KeyFigure(title: "Reçus cette année", value: Formats.euros(year), note: "ordres enregistrés").gridSpan(3)
            KeyFigure(title: "Douze derniers mois", value: Formats.euros(trailing), note: "ordres enregistrés").gridSpan(3)
            KeyFigure(title: "Douze prochains mois", value: Formats.euros(next), note: "si rien ne change, avant impôt").gridSpan(3)
            KeyFigure(title: "Rendement attendu", value: Look.percent(invested > 0 ? next / invested : nil, signed: false),
                      note: Look.percent(cost > 0 ? next / cost : nil, signed: false) + " du prix de revient").gridSpan(3)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(years, id: \.0) { entry in
                BarMark(x: .value("Année", entry.0), y: .value("Dividendes", entry.1), width: .fixed(34))
                    .foregroundStyle(Color.accentColor)
                    .annotation(position: .top) { Text(Formats.euros(entry.1)).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .chartYAxis(.hidden)
        .frame(height: 190)
        .accessibilityLabel("Dividendes reçus par année")
    }

    private var missing: some View {
        Card(title: "Dividendes à enregistrer", trailing: { Button("Tout enregistrer…") { isRecordingAll = true }.controlSize(.small) }) {
            Notice(text: "Versés par des titres que vous déteniez au jour du détachement, et absents de vos ordres. Le montant est brut : corrigez-le d'après votre relevé.")
            ForEach(analysis.missingDividends.prefix(40)) { due in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(due.name).lineLimit(1)
                        Text(Formats.day(due.date) + ", " + Formats.quantity(due.quantity) + " titres").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(Formats.euros(due.amount)).monospacedDigit()
                    Button("Enregistrer…") { recording = due }.controlSize(.small)
                    Button("Ignorer") { let id: String = due.id; store.update { $0.ignoreDividend(id) } }.controlSize(.small)
                }
                .padding(.vertical, 3)
            }
            if analysis.missingDividends.count > 40 { Notice(text: "\(analysis.missingDividends.count - 40) autres, plus anciens.") }
        }
    }

    private func recordAll() {
        let trades: [Trade] = analysis.missingDividends.map { due in
            Trade(id: Identifiers.make("tr"), accountID: due.accountID, ticker: due.ticker, type: "div", date: due.date, amount: due.amount)
        }
        store.update { database in for trade in trades { database.saveTrade(trade) } }
    }

    private var payers: [TickerLine] { analysis.allocation.lines.filter { $0.dividends > 0.004 }.sorted { $0.dividends > $1.dividends } }

    var body: some View {
        ScreenScroll {
            figures
            if !analysis.missingDividends.isEmpty { missing }
            SpanGrid(spacing: 14) {
                Card(title: "Par année") {
                    if years.isEmpty { Text("Aucun dividende enregistré.").foregroundStyle(.secondary) } else { chart }
                }.gridSpan(6)
                Card(title: "Calendrier estimé") {
                    if analysis.forecast.isEmpty { Text("Aucun dividende versé ces douze derniers mois par les titres détenus.").foregroundStyle(.secondary) }
                    ForEach(analysis.forecast, id: \.date) { FactRow(title: Formats.monthLabel($0.date), value: Formats.euros($0.price)) }
                    Notice(text: "Reprend les détachements des douze derniers mois pour les quantités d'aujourd'hui. Un dividende n'est jamais garanti.")
                }.gridSpan(6)
            }
            if !payers.isEmpty {
                Card(title: "Par titre, depuis le début") {
                    ForEach(payers) { FactRow(title: $0.name, value: Formats.euros($0.dividends)) }
                }
            }
        }
        .navigationTitle("Dividendes")
        .sheet(item: $recording) { DividendEditor(store: store, due: $0) }
        .confirmationDialog("Enregistrer \(analysis.missingDividends.count) dividendes ?", isPresented: $isRecordingAll) {
            Button("Tout enregistrer") { recordAll() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Chacun est enregistré à son montant brut, au jour du détachement. Vos liquidités augmentent d'autant. ⌘Z annule tout.")
        }
    }
}

struct DividendEditor: View {
    var store: DataStore
    var due: DividendDue
    @State private var day = Date()
    @State private var amount = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private func save() {
        guard let value = Formats.amount(from: amount), value > 0 else { problem = "Montant non reconnu."; return }
        let trade = Trade(id: Identifiers.make("tr"), accountID: due.accountID, ticker: due.ticker, type: "div", date: Formats.iso(from: day), amount: value)
        if store.update({ $0.saveTrade(trade) }) { dismiss() } else { problem = store.errorMessage }
    }

    var body: some View {
        Form {
            Section(due.name) {
                DatePicker("Reçu le", selection: $day, displayedComponents: .date)
                TextField("Montant (€)", text: $amount)
                Notice(text: Formats.quantity(due.quantity) + " titres, détachement du " + Formats.day(due.date) + ".")
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            HStack {
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Enregistrer", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 270)
        .onAppear {
            day = Formats.date(fromISO: due.date) ?? Date()
            amount = Formats.editable(due.amount)
        }
    }
}

/// Un fichier texte à enregistrer.
struct GainsFile: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        // La marque d'ouverture fait lire les accents correctement par Excel.
        FileWrapper(regularFileWithContents: Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8))
    }
}

struct GainsScreen: View {
    var store: DataStore
    var analysis: StockAnalysis
    @State private var chosen = 0
    @State private var file: GainsFile?
    @State private var isSaving = false

    private var available: [Int] { Array(Set(analysis.years.map { $0.year })).sorted(by: >) }
    private var year: Int { available.contains(chosen) ? chosen : (available.first ?? 0) }

    private func envelopeCard(_ entry: YearGains) -> some View {
        let tax: FlatTax = FlatTax(year: entry.year)
        let rate: String = Look.percent(tax.total, signed: false)
        let note: String
        switch entry.envelope {
        case .pea: note = "Rien à payer tant que rien ne sort du PEA. Un retrait peut entraîner des prélèvements sociaux, et l'impôt avant cinq ans."
        case .securities: note = "Prélèvement forfaitaire de " + rate + " sur les gains nets et les dividendes. L'option pour le barème peut changer ce montant."
        case .crypto: note = "Prélèvement forfaitaire de " + rate + ", gain calculé sur l'ensemble du portefeuille ; rien à payer jusqu'à 305 € de ventes dans l'année."
        case .insurance: note = "L'impôt n'est dû qu'au rachat et dépend de l'ancienneté du contrat : il n'est pas estimé ici."
        case .other: note = "Compte non reconnu : l'impôt n'est pas estimé."
        }
        return Card(title: entry.envelope.title) {
            FactRow(title: "Ventes", value: Formats.euros(entry.sales))
            FactRow(title: "Plus-values", value: Formats.euros(entry.gains))
            FactRow(title: "Moins-values", value: Formats.euros(entry.losses))
            FactRow(title: "Résultat net", value: Formats.signedEuros(entry.net), color: Look.color(entry.net))
            FactRow(title: "Dividendes", value: Formats.euros(entry.dividends))
            FactRow(title: "Frais", value: Formats.euros(entry.fees))
            if entry.carried > 0.004 { FactRow(title: "Moins-values antérieures utilisées", value: Formats.euros(entry.carried)) }
            FactRow(title: "Impôt estimé", value: entry.estimate.map { Formats.euros($0) } ?? "non estimé", help: note)
        }
    }

    private func saleRow(date: String, name: String, detail: String, gain: Double) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                Text(Formats.day(date) + ", " + detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(Formats.signedEuros(gain)).monospacedDigit().foregroundStyle(Look.color(gain))
        }
        .padding(.vertical, 4)
    }

    private var salesCard: some View {
        let prefix: String = String(year)
        let sales: [SaleRecord] = analysis.sales.filter { $0.date.hasPrefix(prefix) }.reversed()
        let coins: [CryptoSale] = analysis.cryptoSales.filter { $0.date.hasPrefix(prefix) }.reversed()
        return Card(title: "Ventes de \(prefix)") {
            if sales.isEmpty && coins.isEmpty { Text("Aucune vente cette année-là.").foregroundStyle(.secondary) }
            ForEach(sales) { sale in
                saleRow(date: sale.date, name: analysis.names[sale.ticker] ?? sale.ticker, detail: Formats.quantity(sale.quantity) + " titres, encaissé " + Formats.euros(sale.proceeds), gain: sale.gain)
            }
            ForEach(coins) { sale in
                saleRow(date: sale.date, name: "Vente de cryptomonnaie", detail: "portefeuille à " + Formats.euros(sale.portfolio) + ", cédé " + Formats.euros(sale.price), gain: sale.gain)
            }
        }
    }

    private func export() {
        let accounts: [Account] = analysis.portfolios.map { $0.account }
        file = GainsFile(text: GainsReport.csv(year: year, trades: analysis.trades, accounts: accounts, names: analysis.names))
        isSaving = true
    }

    var body: some View {
        ScreenScroll {
            if available.isEmpty {
                Card(title: "Aucune vente ni dividende") { Text("Les plus-values apparaîtront ici dès la première vente enregistrée.").foregroundStyle(.secondary) }
            } else {
                HStack {
                    Picker("Année", selection: Binding(get: { year }, set: { chosen = $0 })) { ForEach(available, id: \.self) { Text(String($0)).tag($0) } }.frame(maxWidth: 180)
                    Spacer()
                    Button("Exporter le détail…", action: export)
                }
                SpanGrid(spacing: 14) {
                    ForEach(analysis.years.filter { $0.year == year }) { envelopeCard($0).gridSpan(6) }
                }
                salesCard
                if year > FlatTax.checked { Notice(text: "Les taux de \(String(year)) n'ont pas été vérifiés : ceux de \(String(FlatTax.checked)) sont repris.") }
                Notice(text: "Estimation pour préparer et vérifier, pas une déclaration. Le relevé fiscal annuel de votre courtier (IFU) fait foi, et le calcul officiel peut différer : titres étrangers, retenue à la source, option pour le barème, opérations sur titres.")
            }
        }
        .navigationTitle("Plus-values")
        .fileExporter(isPresented: $isSaving, document: file, contentType: .commaSeparatedText, defaultFilename: "Bourse \(year)") { result in
            file = nil
            if case .failure(let error) = result { store.errorMessage = error.localizedDescription }
        }
    }
}
