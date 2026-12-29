//
//  BourseApp.swift
//  BOURSE
//
//  La bourse, dans son app à part. Elle partage le code de PRISM (mêmes écrans, mêmes calculs)
//  mais a ses propres données, dans son propre dossier privé.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

@main
struct BourseApp: App {
    @State private var store = DataStore()

    var body: some Scene {
        WindowGroup {
            BourseView(store: store)
        }
        Settings {
            BourseSettings(store: store)
        }
    }
}

struct BourseView: View {
    var store: DataStore
    @Environment(\.undoManager) private var undoManager
    @Environment(\.scenePhase) private var phase
    @AppStorage(Appearance.hideKey) private var hidesAmounts = false
    @AppStorage(QuoteFeed.dayKey) private var refreshedOn = ""
    @AppStorage(QuoteFeed.automaticKey) private var isAutomatic = true
    /// La rubrique ouverte, retrouvée au prochain démarrage.
    @AppStorage("bourse.section") private var sectionCode = BourseSection.summary.rawValue
    private var section: BourseSection { BourseSection(rawValue: sectionCode) ?? .summary }
    private var selection: Binding<BourseSection?> { Binding(get: { section }, set: { if let wanted = $0 { sectionCode = wanted.rawValue } }) }
    /// Le compte regardé ; vide pour tous.
    @State private var accountID = ""
    @State private var feed = QuoteFeed()
    @State private var analysis: StockAnalysis?
    @State private var isPicking = false
    @State private var isCreating = false
    @State private var incoming: Incoming?

    struct Incoming: Identifiable {
        var id = UUID()
        var file: StockTransfer
    }

    private struct Key: Hashable {
        var revision: Int
        var account: String
    }

    private func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            incoming = Incoming(file: try StockTransfer.read(Data(contentsOf: url)))
            store.errorMessage = nil
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }

    private func refreshQuotes() { Task { await feed.run(store: store) } }

    private func recompute() {
        guard let ledger = store.ledger, let database = store.database else { analysis = nil; return }
        let chosen: String? = ledger.portfolios.contains { $0.id == accountID } ? accountID : nil
        analysis = StockAnalysis(ledger: ledger, database: database, accountID: chosen)
    }

    private var refresher: QuoteRefresher {
        QuoteRefresher(isRunning: feed.isRunning, report: feed.report, run: { await feed.run(store: store) })
    }

    private func label(_ item: BourseSection) -> some View {
        let fired: Int = item == .alerts ? (store.database?.priceAlerts ?? []).filter { $0.fired != nil }.count : 0
        return Label(item.title, systemImage: item.symbol).badge(fired).tag(item)
    }

    private var sidebar: some View {
        List(selection: selection) {
            Section("Patrimoine") { ForEach(BourseSection.wealth) { label($0) } }
            Section("Décider") { ForEach(BourseSection.trading) { label($0) } }
            Section("Données") { ForEach(BourseSection.data) { label($0) } }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
    }

    @ViewBuilder
    private func screen(_ ledger: Ledger, _ analysis: StockAnalysis) -> some View {
        switch section {
        case .summary: SummaryScreen(store: store, analysis: analysis, refreshedOn: refreshedOn, onOpen: { sectionCode = $0.rawValue })
        case .portfolio: PortfolioView(store: store, ledger: ledger, fixedTab: 0, refresher: refresher).id("portfolio")
        case .performance: PerformanceScreen(store: store, analysis: analysis)
        case .allocation: AllocationScreen(store: store, analysis: analysis)
        case .dividends: DividendsScreen(store: store, analysis: analysis)
        case .gains: GainsScreen(store: store, analysis: analysis)
        case .markets: PortfolioView(store: store, ledger: ledger, fixedTab: 1, refresher: refresher).id("markets")
        case .alerts: AlertsScreen(store: store)
        case .plans: PlansScreen(store: store, analysis: analysis)
        case .reinforce: ReinforceScreen(store: store, analysis: analysis)
        case .importer: ImportScreen(store: store, ledger: ledger, onImported: refreshQuotes)
        case .accounts: AccountsScreen(store: store, ledger: ledger, analysis: analysis)
        }
    }

    private var accountPicker: some View {
        Picker("Compte", selection: $accountID) {
            Text("Tous les comptes").tag("")
            ForEach(store.ledger?.portfolios ?? []) { Text($0.account.name).tag($0.id) }
        }
        .help("Ne regarder qu'un compte")
    }

    private var isScoped: Bool { section.isScoped && (store.ledger?.portfolios.count ?? 0) > 1 }

    private func workspace(_ ledger: Ledger) -> some View {
        NavigationSplitView {
            sidebar
        } detail: {
            Group {
                if let analysis { screen(ledger, analysis) } else { ProgressView() }
            }
            .id(hidesAmounts)
            .toolbar {
                ToolbarItem { if isScoped { accountPicker } }
                ToolbarItem {
                    Button { hidesAmounts.toggle() } label: {
                        Label(hidesAmounts ? "Afficher les montants" : "Masquer les montants", systemImage: hidesAmounts ? "eye.slash" : "eye")
                    }
                    .help(hidesAmounts ? "Afficher les montants" : "Masquer les montants")
                }
                ToolbarItem {
                    // Portefeuille et Marchés ont déjà ce bouton.
                    if section != .portfolio, section != .markets {
                        Button(action: refreshQuotes) { Label("Mettre à jour les cours", systemImage: "arrow.clockwise") }
                            .disabled(feed.isRunning)
                            .help("Mettre à jour les cours")
                    }
                }
                ToolbarItem {
                    Button { isPicking = true } label: { Label("Reprendre un fichier de PRISM…", systemImage: "tray.and.arrow.down") }
                        .help("Mettre à jour les versements depuis PRISM")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if feed.isRunning, feed.total > 0 {
                ProgressView(value: Double(feed.done), total: Double(feed.total)) { Text("Mise à jour des cours, \(feed.done) sur \(feed.total)").font(.caption) }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
        }
        .task {
            if isAutomatic, refreshedOn != Formats.todayISO() { await feed.run(store: store) }
        }
        .task(id: Key(revision: store.revision, account: accountID)) { recompute() }
        .onReceive(NotificationCenter.default.publisher(for: .prismOpenSection)) { note in
            if let name = note.object as? String, let wanted = BourseSection(rawValue: name) { sectionCode = wanted.rawValue }
        }
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label("Votre portefeuille", systemImage: "chart.line.uptrend.xyaxis")
        } description: {
            Text("Reprenez ce que PRISM contient déjà : dans PRISM, ouvrez Données, puis « Préparer le fichier pour l'app Bourse ». Les valeurs seront comparées avant la reprise. Vous pouvez aussi partir d'un portefeuille vide.")
        } actions: {
            Button("Choisir le fichier de PRISM…") { isPicking = true }.buttonStyle(.borderedProminent)
            Button("Partir d'un portefeuille vide…") { isCreating = true }
        }
    }

    var body: some View {
        let _ = (Formats.hidesAmounts = hidesAmounts)
        Group {
            if let ledger = store.ledger { workspace(ledger) } else { welcome }
        }
        .frame(minWidth: 980, minHeight: 640)
        .onAppear { store.undoManager = undoManager }
        .onChange(of: phase) { if phase == .active { store.refreshDay() } }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): open(url)
            case .failure(let error): store.errorMessage = error.localizedDescription
            }
        }
        .sheet(item: $incoming) { TransferReview(store: store, file: $0.file) }
        .sheet(isPresented: $isCreating) { StockAccountEditor(store: store, account: nil) }
        .alert("Action impossible", isPresented: Binding(get: { store.errorMessage != nil && incoming == nil && !isCreating }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }
}

/// Les valeurs de PRISM et celles recalculées ici, côte à côte, avant toute reprise.
struct TransferReview: View {
    var store: DataStore
    var file: StockTransfer
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirming = false

    private func finish(_ done: Bool) { if done { dismiss() } }

    var body: some View {
        let rows: [StockTransfer.Comparison] = file.comparisons
        let isExact: Bool = !rows.contains { !$0.isExact }
        let isFirst: Bool = store.database == nil
        VStack(alignment: .leading, spacing: 16) {
            Text("Comparaison avec PRISM").font(.title2.weight(.semibold))
            Text("Fichier du " + Formats.day(file.day) + ", " + "\(file.database.holdings.count) titres, \(file.database.trades.count) ordres.").foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 9) {
                GridRow {
                    Text("Compte"); Text("PRISM").gridColumnAlignment(.trailing); Text("Bourse").gridColumnAlignment(.trailing); Text("")
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(rows) { row in
                    GridRow {
                        Text(row.name)
                        Text(row.expected.map { Formats.euros($0) } ?? "absent").monospacedDigit()
                        Text(row.found.map { Formats.euros($0) } ?? "absent").monospacedDigit()
                        Label(row.isExact ? "identique" : "écart", systemImage: row.isExact ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(row.isExact ? Color.green : Color.orange)
                    }
                }
            }
            if rows.isEmpty { Text("Aucun compte de ce fichier n'est suivi titre par titre.").foregroundStyle(.secondary) }
            if !isExact {
                Text("Les valeurs diffèrent : la reprise est bloquée. Rien n'a été modifié.").foregroundStyle(.orange)
            } else if !isFirst {
                Text("« Mettre à jour les versements » garde vos titres, vos ordres et vos cours d'ici.").font(.callout).foregroundStyle(.secondary)
            }
            if let message = store.errorMessage { Text(message).foregroundStyle(.red) }
            HStack {
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if isFirst {
                    Button("Reprendre ces données") { finish(store.adopt(file.database)) }.keyboardShortcut(.defaultAction).disabled(!isExact)
                } else {
                    Button("Tout remplacer…", role: .destructive) { isConfirming = true }.disabled(!isExact)
                    Button("Mettre à jour les versements") { finish(store.update { $0.refreshDeposits(from: file.database) }) }
                        .keyboardShortcut(.defaultAction).disabled(!isExact)
                }
            }
        }
        .padding(24)
        .frame(minWidth: 520)
        .confirmationDialog("Remplacer toutes les données de Bourse ?", isPresented: $isConfirming) {
            Button("Tout remplacer", role: .destructive) { store.backup(force: true); finish(store.update { $0.replaceStocks(with: file.database) }) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les ordres saisis ici sur les comptes venus de PRISM disparaissent. Vos comptes créés ici, alertes, plans et poids voulus sont gardés. Une sauvegarde est faite avant.")
        }
    }
}

struct BourseSettings: View {
    var store: DataStore
    @State private var key = ""
    @State private var hasKey = Keychain.read(AIAnalysis.keyAccount) != nil
    @State private var problem: String?
    @State private var restoring: String?
    @State private var backups: [DataStore.BackupFile] = []
    @AppStorage("prism.aiModel") private var model = AIAnalysis.defaultModel

    var body: some View {
        Form {
            Section {
                SecureField(hasKey ? "Remplacer la clé" : "Clé API Anthropic", text: $key)
                HStack {
                    Button("Enregistrer") {
                        if Keychain.save(key, account: AIAnalysis.keyAccount) { hasKey = true; key = ""; problem = nil } else { problem = "Le trousseau a refusé d'enregistrer la clé." }
                    }
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    if hasKey { Button("Supprimer la clé", role: .destructive) { Keychain.save("", account: AIAnalysis.keyAccount); hasKey = false } }
                }
                if let problem { Text(problem).foregroundStyle(.orange) }
                TextField("Modèle", text: $model)
            } header: {
                Text("Analyse par l'IA")
            } footer: {
                Text("Rien ne part sans votre geste. Seuls le nom du titre, son code et des indicateurs publics sont envoyés, jamais vos quantités ni vos montants. Le texte est produit par une IA et peut contenir des erreurs ; ce n'est pas un conseil d'investissement.")
            }
            Section {
                if backups.isEmpty { Text("Aucune sauvegarde pour l'instant.").foregroundStyle(.secondary) }
                ForEach(backups) { file in
                    HStack {
                        Text(Formats.longDay(file.day).capitalized)
                        Spacer()
                        Button("Restaurer…") { restoring = file.name }
                    }
                }
                Button("Sauvegarder maintenant") { store.backup(force: true); backups = store.backups }.disabled(store.database == nil)
            } header: {
                Text("Sauvegardes")
            } footer: {
                Text("Une copie par jour d'ouverture, les \(BackupPlan.kept) dernières sont gardées.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 560)
        .onAppear { backups = store.backups }
        .confirmationDialog("Revenir à cette sauvegarde ?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })) {
            Button("Restaurer", role: .destructive) { if let restoring { store.restoreBackup(named: restoring) }; restoring = nil }
            Button("Annuler", role: .cancel) { restoring = nil }
        } message: {
            Text("Ce qui a été saisi depuis ce jour-là disparaît.")
        }
    }
}
