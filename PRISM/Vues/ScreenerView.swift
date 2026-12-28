//
//  ScreenerView.swift
//  PRISM
//
//  Chercher dans un indice les actions bien orientées : assez de critères
//  haussiers, et la règle la plus performante sur leur historique à l'achat.
//

import Foundation
import SwiftUI

struct ScreenerSheet: View {
    var store: DataStore
    @AppStorage("prism.screener.index") private var indexID = "cac40"
    @AppStorage("prism.screener.pea") private var onlyPEA = false
    @AppStorage("prism.screener.score") private var minimumScore = 3
    @State private var results: [ScreenResult] = []
    @State private var unread: [String] = []
    @State private var scanned = ""
    @State private var progress = 0
    @State private var total = 0
    @State private var isRunning = false
    @State private var isEditing = false
    @State private var draft = ""
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    private var universe: IndexUniverse? {
        store.database?.universe(indexID)
    }

    /// Cours déjà relevés pendant cette séance : changer d'indice ne retélécharge pas les actions communes.
    @State private var cache: [String: [QuotePoint]] = [:]

    /// Relève un titre. Aucun cours si la source échoue ou si le titre n'est pas coté en euros.
    private nonisolated static func load(_ ticker: String) async -> [QuotePoint] {
        guard let fetched = try? await QuoteFetcher.fetch(ticker: ticker, deep: true) else { return [] }
        if let currency = fetched.currency, currency != "EUR" { return [] }
        return fetched.points
    }

    /// Relève les cours de chaque action de l'indice, six à la fois (ceux déjà à jour dans PRISM ou déjà relevés
    /// pendant la séance sont repris), puis les lit.
    private func run() async {
        guard !isRunning, let universe else { return }
        let members: [WatchedStock] = universe.members
        let known: [String: [QuotePoint]] = store.database?.quoteSeries ?? [:]
        let recent: String = Dates.addDays(Formats.todayISO(), -4)
        isRunning = true
        message = nil
        results = []
        unread = []
        progress = 0
        total = members.count
        var series: [String: [QuotePoint]] = [:]
        var wanted: [String] = []
        for stock in members {
            let saved: [QuotePoint] = known[stock.ticker] ?? []
            if saved.count > 300 && (saved.last?.date ?? "") >= recent {
                series[stock.ticker] = saved
            } else if let held = cache[stock.ticker] {
                series[stock.ticker] = held
            } else {
                wanted.append(stock.ticker)
            }
        }
        progress = members.count - wanted.count
        var start = 0
        while start < wanted.count && !Task.isCancelled {
            let batch: [String] = Array(wanted[start..<min(start + 6, wanted.count)])
            let loaded: [(String, [QuotePoint])] = await withTaskGroup(of: (String, [QuotePoint]).self) { group in
                for ticker in batch {
                    group.addTask { (ticker, await ScreenerSheet.load(ticker)) }
                }
                var rows: [(String, [QuotePoint])] = []
                for await row in group { rows.append(row) }
                return rows
            }
            for (ticker, points) in loaded {
                series[ticker] = points
                if !points.isEmpty { cache[ticker] = points }
            }
            start += batch.count
            progress += batch.count
        }
        var found: [ScreenResult] = []
        var missing: [String] = []
        for stock in members {
            if let result = Screener.evaluate(stock, points: series[stock.ticker] ?? []) {
                found.append(result)
            } else {
                missing.append(stock.name)
            }
        }
        results = found
        unread = missing
        scanned = universe.name
        isRunning = false
    }

    private func follow(_ result: ScreenResult) {
        let ticker: String = result.ticker
        let name: String = result.name
        let saved: Bool = store.update { try $0.watch(ticker: ticker, name: name) }
        message = saved ? name + " est maintenant suivi dans « Marché et signaux »." : (store.errorMessage ?? "Le titre n'a pas pu être ajouté.")
    }

    private func ruleText(_ result: ScreenResult) -> String {
        guard let alert = result.alert else { return "" }
        let state: String = alert.kind == .buy ? "achat validé " + alert.when : "investie, entrée " + alert.when
        return alert.strategy.title + " : " + state
    }

    private var options: some View {
        HStack(spacing: 14) {
            Picker("Indice", selection: $indexID) {
                ForEach(IndexUniverse.builtIn) { entry in
                    Text(entry.name).tag(entry.id)
                }
            }
            .frame(width: 250)
            Picker("Critères haussiers", selection: $minimumScore) {
                Text("3 sur 5 ou plus").tag(3)
                Text("4 sur 5 ou plus").tag(4)
                Text("5 sur 5").tag(5)
            }
            .frame(width: 250)
            Toggle("Éligibles au PEA", isOn: $onlyPEA)
                .help("Indication d'après la place de cotation : à vérifier auprès de votre banque")
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func resultRow(_ result: ScreenResult, isFollowed: Bool) -> some View {
        let isBuy: Bool = result.alert?.kind == .buy
        HStack(spacing: 10) {
            Image(systemName: isBuy ? "arrow.up.circle.fill" : "checkmark.circle")
                .foregroundStyle(isBuy ? Color.green : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(result.name).fontWeight(.medium)
                    Text(result.ticker).font(.caption).foregroundStyle(.secondary)
                    if result.isLikelyPEA {
                        Pill(text: "PEA", tone: .accent)
                    }
                }
                Text(ruleText(result)).font(.caption).foregroundStyle(isBuy ? Color.green : Color.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text("\(result.score) sur 5").font(.callout).monospacedDigit().frame(width: 62, alignment: .trailing)
            Text(MarketFormat.level(result.last)).monospacedDigit().frame(width: 84, alignment: .trailing)
            Text(MarketFormat.percent(result.alert?.result.total, digits: 0)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 70, alignment: .trailing)
            Button(isFollowed ? "Suivi" : "Suivre") { follow(result) }
                .controlSize(.small)
                .disabled(isFollowed)
        }
        .padding(.vertical, 5)
    }

    var body: some View {
        let kept: [ScreenResult] = Screener.select(results, minimumScore: minimumScore, onlyPEA: onlyPEA)
        let followed: Set<String> = Set((store.database?.quotedTickers ?? []))
        let source: String = universe.map { $0.name + " : " + String($0.members.count) + " actions, " + $0.source + "." } ?? ""
        let summary: String = String(kept.count) + " action" + (kept.count > 1 ? "s" : "") + " sur " + String(results.count) + " lue" + (results.count > 1 ? "s" : "")
            + " dans " + scanned
        VStack(alignment: .leading, spacing: 12) {
            Text("Rechercher dans un indice").font(.title3).fontWeight(.semibold)
            Text("PRISM lit chaque action de l'indice et garde celles qui réunissent assez de critères haussiers et dont la règle la plus performante sur leur historique est aujourd'hui à l'achat.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            options
            HStack(spacing: 10) {
                Button(isRunning ? "Recherche en cours…" : "Lancer la recherche") {
                    Task { await run() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
                if isRunning {
                    ProgressView(value: Double(progress), total: Double(max(total, 1))).frame(width: 180)
                    Text("\(progress) sur \(total)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 8)
                Button("Corriger la composition…") {
                    draft = IndexUniverse.text(universe?.members ?? [])
                    isEditing = true
                }
                .disabled(isRunning)
            }
            Text(source).font(.caption).foregroundStyle(.secondary)
            if isEditing {
                Text("Une action par ligne, sous la forme CODE|Nom. Videz tout pour revenir à la composition fournie avec PRISM.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $draft)
                    .font(.system(.callout, design: .monospaced))
                    .frame(height: 160)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15), lineWidth: 1))
                HStack {
                    Spacer()
                    Button("Annuler") { isEditing = false }
                    Button("Enregistrer la composition") {
                        let text: String = draft
                        let id: String = indexID
                        store.update { $0.setUniverse(id, text: text) }
                        isEditing = false
                        results = []
                        scanned = ""
                    }
                }
            } else if !scanned.isEmpty {
                Divider()
                Text(summary).fontWeight(.semibold)
                if kept.isEmpty {
                    Text("Aucune action ne remplit les conditions aujourd'hui. Essayez « 3 sur 5 ou plus », ou un autre indice.")
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 10) {
                        Text("Action").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Critères").frame(width: 62, alignment: .trailing)
                        Text("Cours").frame(width: 84, alignment: .trailing)
                        Text("Règle").frame(width: 70, alignment: .trailing)
                        Text("").frame(width: 62)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(kept) { result in
                                if result.id != kept.first?.id { Divider() }
                                resultRow(result, isFollowed: followed.contains(result.ticker))
                            }
                        }
                    }
                    .frame(maxHeight: 320)
                }
                if !unread.isEmpty {
                    Text("Non lues, faute de cours suffisants ou parce que cotées hors euro : " + unread.joined(separator: ", ") + ".")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            Text("« PEA » est une indication tirée de la place de cotation, à vérifier auprès de votre banque. Ces lectures décrivent le passé des cours : ce n'est pas un conseil d'achat ou de vente.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Fermer") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 760)
        .onChange(of: indexID) { _, _ in
            results = []
            unread = []
            scanned = ""
            isEditing = false
        }
    }
}
