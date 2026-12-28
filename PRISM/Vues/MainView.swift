//
//  MainView.swift
//  PRISM
//
//  Fenêtre principale : les rubriques à gauche, le contenu à droite.
//

import Foundation
import AppKit
import SwiftUI

/// Rubriques de la barre latérale.
nonisolated enum AppSection: String, CaseIterable, Identifiable, Hashable {
    /// Les rubriques ouvertes à un adulte qui n'est pas administrateur : celles qui portent sur ses comptes.
    /// Le reste (patrimoine, prêts, impôt, répartition, emploi à domicile, réglages, données) concerne tout le foyer.
    static let forEveryAdult: Set<AppSection> = [.overview, .accounts, .operations, .budget, .calendar, .analysis, .recurring, .portfolio, .contracts]

    case overview
    case accounts
    case operations
    case budget
    case calendar
    case analysis
    case recurring
    case wealth
    case loans
    case portfolio
    case contracts
    case tax
    case sharing
    case homeHelp
    case settings
    case data

    var id: AppSection { self }

    var title: String {
        switch self {
        case .overview: return "Accueil"
        case .accounts: return "Comptes"
        case .operations: return "Opérations"
        case .budget: return "Budget"
        case .calendar: return "Calendrier"
        case .analysis: return "Analyse"
        case .recurring: return "Charges fixes"
        case .wealth: return "Patrimoine"
        case .loans: return "Prêts"
        case .portfolio: return "Portefeuille"
        case .contracts: return "Contrats"
        case .tax: return "Paie et impôt"
        case .sharing: return "Répartition du couple"
        case .homeHelp: return "Emploi à domicile"
        case .settings: return "Réglages"
        case .data: return "Données"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .accounts: return "creditcard"
        case .operations: return "list.bullet"
        case .budget: return "envelope"
        case .calendar: return "calendar"
        case .analysis: return "chart.bar"
        case .recurring: return "arrow.triangle.2.circlepath"
        case .wealth: return "building.columns"
        case .loans: return "banknote"
        case .portfolio: return "chart.line.uptrend.xyaxis"
        case .contracts: return "doc.text"
        case .tax: return "eurosign.circle"
        case .sharing: return "person.2"
        case .homeHelp: return "house"
        case .settings: return "gearshape"
        case .data: return "externaldrive"
        }
    }
}

nonisolated struct SidebarGroup: Identifiable, Sendable {
    var title: String
    var sections: [AppSection]
    var id: String { title }
}

extension AppSection {
    /// Les groupes de la barre latérale, dans l'ordre.
    static let groups: [SidebarGroup] = [
        SidebarGroup(title: "Quotidien", sections: [.overview, .operations, .budget, .calendar, .analysis, .recurring]),
        SidebarGroup(title: "Patrimoine", sections: [.accounts, .wealth, .loans, .portfolio, .contracts]),
        SidebarGroup(title: "Foyer", sections: [.tax, .sharing, .homeHelp])
    ]

    /// Rubriques que l'on peut mettre en favori ou masquer (Réglages et Données restent toujours visibles).
    static let adjustable: [AppSection] = groups.flatMap { $0.sections }
}

struct MainView: View {
    var store: DataStore
    var ledger: Ledger
    /// Lance le circuit découverte à l'ouverture (fin du premier démarrage).
    @Binding var startsTour: Bool
    @State private var selection: AppSection? = .overview
    @State private var showsHelp = false
    @State private var showsSearch = false
    /// Dernière rubrique ouverte, pour y revenir au prochain lancement.
    @AppStorage("prism.lastSection") private var lastSection = AppSection.overview.rawValue
    @Environment(\.undoManager) private var undoManager
    /// Le dossier de dépôt de l'iPhone, et la fenêtre de ses opérations en attente.
    private var inbox: InboxFolder { InboxFolder.shared }
    @State private var showsInbox = false
    @AppStorage(InboxFolder.listsKey) private var depositsLists = false
    @AppStorage(InboxFolder.snapshotKey) private var depositsData = false
    /// Étape du circuit découverte en cours ; −1 quand il n'est pas lancé.
    @State private var tourIndex = -1
    /// Dernière étape atteinte, pour proposer de reprendre.
    @AppStorage("prism.tourStep") private var tourResume = 0
    /// Période affichée dans l'Accueil et le Budget ; nil = la période en cours.
    @State private var periodReference: String?
    /// Compte filtré dans Opérations.
    @State private var operationsAccount: String?
    /// Opérations qu'un autre écran demande de montrer.
    @State private var operationsFocus: OperationFocus?
    @State private var isEditingSidebar = false
    @AppStorage(Appearance.hideKey) private var hidesAmounts = false
    @AppStorage("prism.sidebarLayout") private var sidebarText = ""

    private var sidebar: SidebarLayout {
        sidebarText.isEmpty ? .standard : SidebarLayout.decode(sidebarText)
    }

    /// Les rubriques ouvertes au profil entré : toutes pour un administrateur (ou sans profils).
    private func isAllowed(_ section: AppSection) -> Bool {
        store.isAdmin || AppSection.forEveryAdult.contains(section)
    }

    var body: some View {
        let sidebar = self.sidebar
        let favorites = sidebar.favorites.compactMap { AppSection(rawValue: $0) }.filter { !sidebar.isHidden($0.rawValue) && isAllowed($0) }

        NavigationSplitView {
            List(selection: $selection) {
                if !favorites.isEmpty {
                    Section("Favoris") {
                        ForEach(favorites) { section in
                            Label(section.title, systemImage: section.symbol).tag(section)
                        }
                    }
                }
                ForEach(AppSection.groups) { group in
                    let visible = group.sections.filter { !sidebar.isFavorite($0.rawValue) && !sidebar.isHidden($0.rawValue) && isAllowed($0) }
                    if !visible.isEmpty {
                        Section(group.title) {
                            ForEach(visible) { section in
                                Label(section.title, systemImage: section.symbol).tag(section)
                            }
                        }
                    }
                }
                if store.isAdmin {
                    Section("Application") {
                        Label(AppSection.settings.title, systemImage: AppSection.settings.symbol).tag(AppSection.settings)
                        Label(AppSection.data.title, systemImage: AppSection.data.symbol).tag(AppSection.data)
                    }
                }
            }
            .navigationTitle("PRISM")
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
            .toolbar {
                ToolbarItem {
                    Button {
                        hidesAmounts.toggle()
                    } label: {
                        Label(hidesAmounts ? "Afficher les montants" : "Masquer les montants",
                              systemImage: hidesAmounts ? "eye.slash" : "eye")
                    }
                    .help(hidesAmounts ? "Afficher les montants" : "Masquer les montants")
                }
                if let profile = store.session {
                    ToolbarItem {
                        Button {
                            store.leave()
                        } label: {
                            Label("Changer de profil (" + profile.name + ")", systemImage: "person.crop.circle")
                        }
                        .help("Quitter le profil de " + profile.name + " et revenir à l'écran de choix")
                    }
                }
                ToolbarItem {
                    Button {
                        isEditingSidebar = true
                    } label: {
                        Label("Personnaliser la barre latérale", systemImage: "sidebar.left")
                    }
                    .help("Personnaliser la barre latérale")
                }
            }
            .sheet(isPresented: $isEditingSidebar) {
                SidebarEditor(text: $sidebarText)
            }
        } detail: {
            detail
                .overlay(alignment: .bottomTrailing) {
                    if tourIndex >= 0 && tourIndex < Tour.steps.count {
                        TourCard(step: Tour.steps[tourIndex], count: Tour.steps.count,
                                 onPrevious: { showStep(tourIndex - 1) }, onNext: { showStep(tourIndex + 1) }, onQuit: { tourIndex = -1 })
                            .padding(20)
                    }
                }
                .inspector(isPresented: $showsHelp) {
                    HelpPanel(screen: selection ?? .overview, resumeStep: tourResume,
                              onOpen: { selection = $0 }, onTour: { showStep($0) }, onClose: { showsHelp = false })
                        .inspectorColumnWidth(min: 300, ideal: 340, max: 420)
                }
                .toolbar {
                    if !inbox.items.isEmpty || !inbox.unreadable.isEmpty {
                        ToolbarItem {
                            Button {
                                showsInbox = true
                            } label: {
                                Label("iPhone : \(inbox.items.count + inbox.unreadable.count)", systemImage: "iphone")
                                    .labelStyle(.titleAndIcon)
                            }
                            .help("Opérations reçues de l'iPhone, à vérifier")
                        }
                    }
                    if store.scopes.count > 1 {
                        ToolbarItem {
                            Picker("Vue", selection: Binding(get: { store.scope }, set: { store.show($0) })) {
                                ForEach(store.scopes) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.menu)
                            .help("Les comptes pris en compte dans tous les écrans")
                        }
                    }
                    ToolbarItem {
                        Button {
                            showsSearch = true
                        } label: {
                            Label("Rechercher", systemImage: "magnifyingglass")
                        }
                        .help("Rechercher partout (⌘K)")
                        .keyboardShortcut("k", modifiers: .command)
                    }
                    ToolbarItem {
                        Button {
                            showsHelp.toggle()
                        } label: {
                            Label("Aide", systemImage: "questionmark.circle")
                        }
                        .help("Aide : réponses et circuit découverte")
                        .keyboardShortcut("?", modifiers: .command)
                    }
                }
        }
        .onChange(of: selection) { old, new in
            // Quitter Opérations rend la liste entière à la prochaine visite.
            if old == .operations && new != .operations { operationsFocus = nil }
            if let new { lastSection = new.rawValue }
        }
        .sheet(isPresented: $showsSearch) {
            SearchPalette(ledger: ledger) { hit in open(hit) }
        }
        .background { shortcuts }
        .sheet(isPresented: $showsInbox) {
            InboxSheet(store: store, ledger: ledger, inbox: inbox)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // L'app est peut-être restée ouverte depuis la veille : on se remet à la date du jour avant tout.
            store.refreshDay()
            checkInbox(opens: false)
            checkAlerts()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            store.refreshDay()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            // En quittant le Mac, l'iPhone doit trouver les données telles qu'on les laisse.
            if inbox.isConfigured && depositsData { inbox.writeSnapshot(store.snapshotData) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .prismOpenSection)) { note in
            // Une notification cliquée ouvre sa rubrique.
            if let raw = note.object as? String, let section = AppSection(rawValue: raw) { selection = section }
        }
        .onChange(of: inbox.items.count) { _, count in
            Notifier.setBadge(count)
        }
        .onAppear {
            // On revient à la rubrique où l'on était, sauf si le circuit découverte démarre.
            if !startsTour, let saved = AppSection(rawValue: lastSection), selection == .overview { selection = saved }
            // Chaque modification devient annulable par Édition › Annuler (⌘Z).
            store.undoManager = undoManager
            checkInbox(opens: true)
            checkAlerts()
            if startsTour {
                startsTour = false
                showStep(0)
            }
        }
    }

    /// Les rubriques dans l'ordre de la barre latérale : favoris, groupes, puis Réglages et Données.
    private var orderedSections: [AppSection] {
        let layout = sidebar
        var list: [AppSection] = layout.favorites.compactMap { AppSection(rawValue: $0) }.filter { !layout.isHidden($0.rawValue) }
        for group in AppSection.groups {
            list.append(contentsOf: group.sections.filter { !layout.isFavorite($0.rawValue) && !layout.isHidden($0.rawValue) })
        }
        list.append(contentsOf: [.settings, .data])
        return list
    }

    /// Recule ou avance d'une période sur l'Accueil, le Budget et les Opérations. On ne va pas au-delà de la période en cours.
    private func stepPeriod(_ offset: Int) {
        let engine = ledger.periods
        let current = engine.period(containing: periodReference ?? ledger.today)
        let target = offset < 0 ? engine.previous(of: current) : engine.next(of: current)
        if target.start > ledger.today { return }
        periodReference = (target.start <= ledger.today && target.end >= ledger.today) ? nil : target.start
    }

    /// Raccourcis clavier : ⌘1 à ⌘9 pour les rubriques, ⌥⌘← et ⌥⌘→ pour les périodes. Des boutons invisibles les portent.
    private var shortcuts: some View {
        let sections: [AppSection] = Array(orderedSections.prefix(9))
        return VStack {
            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                Button(section.title) { selection = section }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
            Button("Période précédente") { stepPeriod(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Période suivante") { stepPeriod(1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    /// Ouvre ce que la recherche a trouvé.
    private func open(_ hit: SearchHit) {
        guard let section = AppSection(rawValue: hit.section) else { return }
        switch hit.kind {
        case .operation:
            operationsAccount = nil
            operationsFocus = OperationFocus(title: "Recherche : " + hit.title, flowIDs: [hit.key], keepsPeriod: false)
            selection = .operations
        case .help:
            selection = section
            showsHelp = true
        default:
            selection = section
        }
    }

    /// Ouvre Opérations sur les opérations d'une enveloppe ou d'une charge fixe.
    private func showOperations(_ focus: OperationFocus) {
        operationsAccount = nil
        operationsFocus = focus
        selection = .operations
    }

    /// Relit le dossier de dépôt ; à l'ouverture, montre ce qui attend.
    private func checkInbox(opens: Bool) {
        guard inbox.isConfigured, let database = store.database else { return }
        inbox.scan(seen: database.inboxSeen, today: ledger.today, tokens: database.inboxTokens)
        inbox.writeReference(depositsLists ? database.inboxReference : nil)
        inbox.writeSnapshot(depositsData ? store.snapshotData : nil)
        if opens && !inbox.items.isEmpty && !startsTour { showsInbox = true }
    }

    /// Met à jour la pastille du Dock et envoie les alertes du jour qui ne l'ont pas encore été.
    private func checkAlerts() {
        Notifier.setBadge(inbox.items.count)
        guard store.database != nil else { return }
        Notifier.deliver(ledger: ledger, discreet: hidesAmounts)
    }

    /// Affiche une étape du circuit : ouvre son écran, retient où l'on en est. Au-delà de la dernière, le circuit se termine.
    private func showStep(_ index: Int) {
        guard index >= 0, index < Tour.steps.count else {
            tourIndex = -1
            if index >= Tour.steps.count { tourResume = 0 }
            return
        }
        tourIndex = index
        tourResume = index
        showsHelp = false
        if let section = AppSection(rawValue: Tour.steps[index].screen) { selection = section }
    }

    @ViewBuilder
    private var detail: some View {
        if isAllowed(selection ?? .overview) {
            allowedDetail
        } else {
            ContentUnavailableView("Réservé aux administrateurs", systemImage: "lock",
                                   description: Text("Cette rubrique concerne tout le foyer. Choisissez-en une autre dans la barre latérale."))
        }
    }

    @ViewBuilder
    private var allowedDetail: some View {
            switch selection ?? .overview {
            case .overview:
                HomeView(store: store, ledger: ledger, periodReference: $periodReference, open: { selection = $0 })
            case .accounts:
                AccountsView(store: store, ledger: ledger, openOperations: { account in
                    operationsFocus = nil
                    operationsAccount = account
                    selection = .operations
                })
            case .operations:
                OperationsView(store: store, ledger: ledger, accountFilter: $operationsAccount, periodReference: $periodReference, focus: $operationsFocus)
            case .budget:
                BudgetView(store: store, ledger: ledger, periodReference: $periodReference, openOperations: showOperations)
            case .calendar:
                CalendarView(ledger: ledger)
            case .analysis:
                AnalysisView(ledger: ledger)
            case .recurring:
                RecurringView(store: store, ledger: ledger, openOperations: showOperations)
            case .wealth:
                WealthView(store: store, ledger: ledger)
            case .loans:
                LoansView(store: store, ledger: ledger)
            case .portfolio:
                PortfolioView(store: store, ledger: ledger)
            case .contracts:
                ContractsView(store: store, ledger: ledger)
            case .tax:
                TaxView(store: store, ledger: ledger)
            case .sharing:
                SharingView(store: store, ledger: ledger)
            case .homeHelp:
                HomeHelpView(store: store, ledger: ledger)
            case .settings:
                SettingsView(store: store, ledger: ledger)
            case .data:
                DataView(store: store, ledger: ledger)
            }
    }
}

/// Choix des favoris et des rubriques masquées.
struct SidebarEditor: View {
    @Binding var text: String
    @Environment(\.dismiss) private var dismiss

    private var layout: SidebarLayout { text.isEmpty ? .standard : SidebarLayout.decode(text) }

    private func change(_ edit: (inout SidebarLayout) -> Void) {
        var copy = layout
        edit(&copy)
        text = copy.encoded
    }

    var body: some View {
        let layout = self.layout
        let favorites = layout.favorites.compactMap { AppSection(rawValue: $0) }
        NavigationStack {
            List {
                Section {
                    if favorites.isEmpty {
                        Text("Aucun favori. Cliquez sur l'étoile d'une rubrique ci-dessous.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(favorites) { section in
                        Label(section.title, systemImage: section.symbol)
                    }
                    .onMove { source, destination in
                        change { $0.favorites.move(fromOffsets: source, toOffset: destination) }
                    }
                } header: {
                    Text("Favoris")
                } footer: {
                    Text("Les favoris s'affichent en tête de la barre latérale. Faites-les glisser pour les ordonner.")
                }
                Section("Toutes les rubriques") {
                    ForEach(AppSection.adjustable) { section in
                        let isHidden = layout.isHidden(section.rawValue), isFavorite = layout.isFavorite(section.rawValue)
                        HStack {
                            Label(section.title, systemImage: section.symbol)
                                .foregroundStyle(isHidden ? Color.secondary : Color.primary)
                            Spacer()
                            Button { change { $0.toggleFavorite(section.rawValue) } } label: {
                                Image(systemName: isFavorite ? "star.fill" : "star")
                            }
                            .disabled(isHidden)
                            .accessibilityLabel(isFavorite ? "Retirer " + section.title + " des favoris" : "Mettre " + section.title + " en favori")
                            Button { change { $0.toggleHidden(section.rawValue) } } label: {
                                Image(systemName: isHidden ? "eye.slash" : "eye")
                            }
                            .accessibilityLabel(isHidden ? "Afficher " + section.title : "Masquer " + section.title)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Section {
                    Button("Rétablir la barre latérale d'origine") { text = "" }
                }
            }
            .navigationTitle("Barre latérale")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Terminé") { dismiss() } }
            }
        }
        .frame(minWidth: 440, minHeight: 620)
    }
}
