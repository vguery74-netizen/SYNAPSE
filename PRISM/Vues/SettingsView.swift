//
//  SettingsView.swift
//  PRISM
//
//  Réglages : périodes et clôture, apparence, réserve de sécurité, règles de
//  catégorisation, catégories, et import d'un relevé bancaire.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Réglages d'affichage, propres à cet appareil.
enum Appearance {
    static let schemeKey = "prism.scheme"
    static let accentKey = "prism.accent"
    static let hideKey = "prism.hideAmounts"

    struct Accent: Identifiable {
        var key: String
        var name: String
        var color: Color
        var id: String { key }
    }

    static let accents: [Accent] = [
        Accent(key: "blue", name: "Bleu", color: .blue), Accent(key: "indigo", name: "Indigo", color: .indigo),
        Accent(key: "purple", name: "Violet", color: .purple), Accent(key: "pink", name: "Rose", color: .pink),
        Accent(key: "red", name: "Rouge", color: .red), Accent(key: "orange", name: "Orange", color: .orange),
        Accent(key: "green", name: "Vert", color: .green), Accent(key: "teal", name: "Turquoise", color: .teal),
        Accent(key: "gray", name: "Graphite", color: .gray)
    ]

    static func color(_ key: String) -> Color {
        accents.first { $0.key == key }?.color ?? .blue
    }

    static func scheme(_ key: String) -> ColorScheme? {
        key == "light" ? .light : (key == "dark" ? .dark : nil)
    }
}

struct SettingsView: View {
    var store: DataStore
    var ledger: Ledger
    @AppStorage(Appearance.schemeKey) private var scheme = "system"
    @AppStorage(Appearance.accentKey) private var accent = "blue"
    @AppStorage(Appearance.hideKey) private var hidesAmounts = false
    @State private var isAddingRule = false
    @State private var isAddingCategory = false
    @State private var renaming: CategoryRename?
    @State private var isImporting = false

    private var now: String { ISO8601DateFormatter().string(from: Date()) }

    private var modeBinding: Binding<PeriodConfig.Mode> {
        Binding(get: { ledger.periods.config.mode }, set: { mode in
            savePeriods(PeriodConfig(mode: mode, anchorDay: ledger.periods.config.anchorDay))
        })
    }

    /// Choix du découpage. Venir de l'ancien « arrivée du salaire » vers le salaire calendaire est une conversion :
    /// une copie des données est gardée avant, chaque salaire reçoit son mois, les clôtures gardent leurs bornes.
    private func choose(_ mode: PeriodConfig.Mode) {
        guard mode != ledger.periods.config.mode else { return }
        if mode == .payMonth && ledger.periods.config.mode == .salary {
            _ = store.backup(force: true)
            let today: String = ledger.today
            store.update { $0.adoptPayMonths(today: today) }
        } else {
            modeBinding.wrappedValue = mode
        }
    }

    private func monthOptions(around month: String) -> [String] {
        (-3...3).map { Dates.addMonths(month, $0) }
    }

    @ViewBuilder
    private func salaryRow(_ choice: PayMonthChoice) -> some View {
        let flowID: String = choice.flowID
        let binding: Binding<String> = Binding(get: { choice.month }, set: { month in store.update { try $0.setPayMonth(month, for: flowID) } })
        SettingRow(title: choice.label, detail: Formats.day(choice.date) + " · " + Formats.euros(choice.amount)) {
            if !choice.isConfirmed {
                Pill(text: "à confirmer", tone: .warn)
            }
            Picker("Finance", selection: binding) {
                ForEach(monthOptions(around: choice.month), id: \.self) { month in
                    Text(Formats.monthLabel(month)).tag(month)
                }
            }
            .labelsHidden()
            .frame(width: 170)
            if !choice.isConfirmed {
                Button("Confirmer") {
                    let month: String = choice.month
                    store.update { try $0.setPayMonth(month, for: flowID) }
                }
            }
        }
    }

    private var dayBinding: Binding<Int> {
        Binding(get: { ledger.periods.config.anchorDay }, set: { day in
            savePeriods(PeriodConfig(mode: ledger.periods.config.mode, anchorDay: day))
        })
    }

    private func savePeriods(_ config: PeriodConfig) {
        store.update {
            $0.setMeta("periodCfg", .object(["mode": .string(config.mode.rawValue), "anchorDay": .number(Double(config.anchorDay))]))
        }
    }

    private func reserveBinding<Value>(_ keyPath: WritableKeyPath<ReserveConfig, Value>) -> Binding<Value> {
        Binding(get: { ledger.reserveConfig[keyPath: keyPath] }, set: { value in
            var config = ledger.reserveConfig
            config[keyPath: keyPath] = value
            let stamp = now
            store.update { $0.saveReserveConfig(config, now: stamp) }
        })
    }

    private enum Pane: String, CaseIterable, Identifiable {
        case periods, profiles, categories, importing, inbox, alerts, analysis, appearance, reserve

        var id: String { rawValue }

        var title: String {
            switch self {
            case .periods: return "Périodes et clôture"
            case .profiles: return "Profils"
            case .categories: return "Catégories et règles"
            case .importing: return "Import bancaire"
            case .inbox: return "Saisie depuis l'iPhone"
            case .alerts: return "Alertes"
            case .analysis: return "Analyse par l'IA"
            case .appearance: return "Apparence"
            case .reserve: return "Réserve de sécurité"
            }
        }

        var symbol: String {
            switch self {
            case .periods: return "calendar"
            case .profiles: return "person.2"
            case .categories: return "tag"
            case .importing: return "square.and.arrow.down"
            case .inbox: return "iphone"
            case .alerts: return "bell"
            case .analysis: return "sparkles"
            case .appearance: return "eye"
            case .reserve: return "banknote"
            }
        }
    }

    @State private var pane: Pane = .periods
    private var inbox: InboxFolder { InboxFolder.shared }
    @State private var isChoosingInbox = false
    @State private var closing: ClosingRequest?
    @AppStorage(Notifier.enabledKey) private var alertsOn = false
    @AppStorage(Notifier.badgeKey) private var badgeOn = true
    @AppStorage("prism.alerts.envelope") private var alertsEnvelope = true
    @AppStorage("prism.alerts.fixed") private var alertsFixed = true
    @AppStorage("prism.alerts.contract") private var alertsContract = true
    @State private var alertsProblem: String?
    @State private var apiKey = ""
    @State private var hasKey = Keychain.read(AIAnalysis.keyAccount) != nil
    @State private var keyProblem: String?
    @AppStorage("prism.aiModel") private var aiModel = AIAnalysis.defaultModel
    @AppStorage(InboxFolder.listsKey) private var depositsLists = false
    @AppStorage(InboxFolder.snapshotKey) private var depositsData = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Pane.allCases) { entry in
                    Button {
                        pane = entry
                    } label: {
                        Label(entry.title, systemImage: entry.symbol)
                            .fontWeight(pane == entry ? .semibold : .regular)
                            .foregroundStyle(pane == entry ? Color.accentColor : Color.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(pane == entry ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(pane == entry ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 20)
            .padding(.leading, 20)
            .frame(width: 230)
            ScreenScroll {
                switch pane {
                case .periods: periodsPane
                case .profiles: ProfilesPane(store: store)
                case .categories: categoriesPane
                case .importing: importPane
                case .inbox: inboxPane
                case .alerts: alertsPane
                case .analysis: analysisPane
                case .appearance: appearancePane
                case .reserve: reservePane
                }
            }
        }
        .modifier(CanvasBackground())
        .navigationTitle("Réglages")
        .sheet(isPresented: $isAddingRule) { RuleEditor(store: store) }
        .fileImporter(isPresented: $isChoosingInbox, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                inbox.choose(url)
                refreshInbox()
            }
        }
        .sheet(isPresented: $isAddingCategory) { CategoryEditor(store: store) }
        .sheet(item: $renaming) { request in CategoryRenameEditor(store: store, request: request) }
        .sheet(isPresented: $isImporting) { StatementImportView(store: store, ledger: ledger) }
        .sheet(item: $closing) { request in ClosingSheet(store: store, ledger: ledger, period: request.period) }
    }

    @ViewBuilder
    private var periodsPane: some View {
        let config = ledger.periods.config
        let current = ledger.periods.current
        let previous = ledger.periods.previous(of: current)
        let older: [ClosedSpan] = ledger.closures.spans.filter { $0.start != current.start && $0.start != previous.start }.reversed()
        Card(title: "Comment découper le temps") {
            Text("s'applique à l'Accueil, au Budget et aux Opérations").font(.caption).foregroundStyle(.secondary)
        } content: {
            HStack(alignment: .top, spacing: 10) {
                ChoiceCard(title: "Mois civil", detail: "du 1er au dernier jour", isOn: config.mode == .calendar) { choose(.calendar) }
                ChoiceCard(title: "Jour fixe", detail: "le même jour chaque mois", isOn: config.mode == .fixed) { choose(.fixed) }
                ChoiceCard(title: "Salaire calendaire", detail: "chaque paie ouvre le mois qu'elle finance", isOn: config.mode == .payMonth) { choose(.payMonth) }
            }
            if config.mode == .salary {
                Text("Votre découpage actuel, « arrivée du salaire » (d'une paie à la veille de la suivante), n'est plus proposé : il reste en service tant que vous ne changez rien. Choisir « Salaire calendaire » le convertit. Chaque salaire reçoit le mois de la période qu'il ouvrait, les périodes clôturées gardent leurs bornes et leurs chiffres, et une copie des données est gardée avant (écran Données).")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if config.mode == .fixed {
                Stepper("Commence le \(config.anchorDay) de chaque mois", value: dayBinding, in: 1...31)
                    .frame(maxWidth: 320, alignment: .leading)
            }
            Text("Période en cours : " + current.label + ".")
                .font(.callout)
            Text("Changer le découpage déplace les bornes des périodes ouvertes. Les périodes clôturées gardent les leurs ; les budgets enregistrés restent attachés à leur date de début, ou à leur mois en salaire calendaire.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if config.mode == .payMonth {
            let choices: [PayMonthChoice] = store.database?.payMonthChoices ?? []
            let recent: [PayMonthChoice] = Array(choices.suffix(8).reversed())
            let pending: Int = choices.filter { !$0.isConfirmed }.count
            Card(title: "Salaires et mois financés") {
                if pending > 0 {
                    Button("Confirmer les \(pending) mois proposés") { store.update { $0.confirmPayMonths() } }
                        .controlSize(.small)
                }
            } content: {
                if recent.isEmpty {
                    Text("Aucun salaire encore. PRISM reconnaît un salaire à sa sous-catégorie « Salaire », ou à un libellé qui contient ce mot. En attendant, les périodes suivent le mois civil.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 0) {
                    ForEach(recent) { choice in
                        if choice.id != recent.first?.id { Divider() }
                        salaryRow(choice)
                    }
                }
                Text("Chaque salaire finance un mois, quelle que soit sa date : celui de fin novembre finance décembre. Le premier salaire rattaché à un mois ouvre la période de ce mois ; les autres salaires du même mois s'y ajoutent. Le mois proposé est celui qui suit le dernier salaire de la même paie (même compte, même libellé) ; il sert tout de suite, et reste « à confirmer » tant que vous ne l'avez pas validé ou corrigé. Il se choisit aussi dans la fenêtre du salaire, « Finance le mois ».")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Card(title: "Clôture") {
            Text("une période clôturée est verrouillée").font(.caption).foregroundStyle(.secondary)
        } content: {
            VStack(spacing: 0) {
                closingRow(current, title: "Période en cours")
                Divider()
                closingRow(previous, title: "Période précédente")
                ForEach(older) { span in
                    Divider()
                    SettingRow(title: span.end.map { "Du " + Formats.day(span.start) + " au " + Formats.day($0) } ?? "Période du " + Formats.day(span.start),
                               detail: span.end == nil ? "clôture reprise de Balance : elle suit le découpage en vigueur" : "") {
                        Pill(text: "clôturée", tone: .good)
                        if canConvert(span) {
                            Button("Convertir") { convert(span.start) }
                                .help("Recalculer cette période selon le salaire calendaire, puis la clôturer de nouveau")
                        }
                        Button("Rouvrir") { store.update { $0.reopen(span.start) } }
                    }
                }
            }
            Text("Les opérations et le budget d'une période clôturée ne peuvent plus être modifiés tant qu'elle n'est pas rouverte. Une clôture garde ses deux dates : changer le découpage ne la déplace pas.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Une clôture de l'ancien découpage, qui peut passer au format du salaire calendaire.
    private func canConvert(_ span: ClosedSpan) -> Bool {
        ledger.periods.config.mode == .payMonth && span.end != nil && store.database?.closedMonths[span.start] == nil
    }

    private func convert(_ start: String) {
        let today: String = ledger.today
        store.update { $0.convertClosedPeriod(start: start, today: today) }
    }

    private func closingRow(_ period: Period, title: String) -> some View {
        let isClosed: Bool = ledger.isClosed(period)
        let isOldFormat: Bool = isClosed && period.month == nil && ledger.periods.config.mode == .payMonth
        return SettingRow(title: title, detail: period.label + (isOldFormat ? " · ancien découpage" : "")) {
            Pill(text: isClosed ? "clôturée" : "ouverte", tone: isClosed ? .good : .neutral)
            if isOldFormat {
                Button("Convertir") { convert(period.start) }
                    .help("Recalculer cette période selon le salaire calendaire, puis la clôturer de nouveau")
            }
            Button(isClosed ? "Rouvrir" : "Clôturer…") {
                if isClosed {
                    store.update { $0.setClosed(period, false) }
                } else {
                    closing = ClosingRequest(period: period)
                }
            }
        }
    }

    @ViewBuilder
    private var categoriesPane: some View {
        let count: Int = ledger.rules.count
        Card(title: "Règles de catégorisation") {
            Button("Ajouter une règle…") { isAddingRule = true }.buttonStyle(.link)
        } content: {
            if count == 0 {
                Text("Aucune règle. Une règle donne d'office sa catégorie à toute opération dont le libellé contient un texte.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(ledger.rules) { rule in
                    if rule.id != ledger.rules.first?.id { Divider() }
                    SettingRow(title: "« " + rule.match + " »", detail: rule.subcategory.map { rule.category + " › " + $0 } ?? rule.category) {
                        Button("Supprimer", role: .destructive) { store.update { $0.deleteRow(sheet: "Rules", id: rule.id) } }
                            .buttonStyle(.borderless)
                    }
                }
            }
            Text("À la saisie comme à l'import d'un relevé, une opération dont le libellé contient le texte d'une règle reçoit sa catégorie.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Card(title: "Catégories") {
            Button("Ajouter…") { isAddingCategory = true }.buttonStyle(.link)
        } content: {
            categoryList(isIncome: false, title: "Dépenses")
            categoryList(isIncome: true, title: "Revenus")
            Text("Renommer une catégorie la change partout : opérations, charges fixes, règles et enveloppes. Renommer vers un nom existant fusionne les deux.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func categoryList(isIncome: Bool, title: String) -> some View {
        let names: [String] = store.database?.categoryNames(isIncome: isIncome) ?? []
        if !names.isEmpty {
            PaneHeading(text: title)
            ForEach(names, id: \.self) { name in
                let subs: [String] = (store.database?.categories ?? []).filter { $0.isIncome == isIncome && $0.name == name }.compactMap { $0.sub }
                HStack(spacing: 8) {
                    Circle().fill(CategoryTint.color(for: name)).frame(width: 9, height: 9).accessibilityHidden(true)
                    Text(name)
                    Spacer(minLength: 8)
                    Button("Renommer…") { renaming = CategoryRename(isIncome: isIncome, name: name, sub: nil) }
                        .buttonStyle(.borderless)
                }
                ForEach(subs, id: \.self) { sub in
                    HStack(spacing: 8) {
                        Text(sub).foregroundStyle(.secondary).padding(.leading, 17)
                        Spacer(minLength: 8)
                        Button("Renommer…") { renaming = CategoryRename(isIncome: isIncome, name: name, sub: sub) }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var importPane: some View {
        Card(title: "Relevé bancaire") {
            SettingRow(title: "Importer un fichier CSV de votre banque",
                       detail: "Vous indiquez les colonnes (date, libellé, montant). PRISM écarte les opérations déjà présentes et applique vos règles de catégorisation.") {
                Button("Importer…") { isImporting = true }
            }
        }
    }

    private func refreshInbox() {
        guard let database = store.database else { return }
        inbox.scan(seen: database.inboxSeen, today: ledger.today, tokens: database.inboxTokens)
        inbox.writeReference(depositsLists ? database.inboxReference : nil)
        inbox.writeSnapshot(depositsData ? store.snapshotData : nil)
    }

    @ViewBuilder
    private var inboxPane: some View {
        let waiting: Int = inbox.items.count
        Card(title: "Dossier de dépôt") {
            Pill(text: inbox.isConfigured ? "actif" : "non réglé", tone: inbox.isConfigured ? .good : .neutral)
        } content: {
            SettingRow(title: inbox.folderName ?? "Aucun dossier désigné",
                       detail: inbox.isConfigured ? (waiting == 0 ? "Aucune opération en attente." : "\(waiting) en attente : bouton « iPhone » de la barre d'outils.")
                                                  : "Désignez le dossier iCloud Drive où le raccourci de l'iPhone dépose ses fichiers, par exemple « PRISM-Depot ».") {
                if inbox.isConfigured {
                    Button("Relire") { refreshInbox() }
                    Button("Oublier") { inbox.forget() }
                }
                Button(inbox.isConfigured ? "Changer…" : "Choisir le dossier…") { isChoosingInbox = true }
            }
            if let message = inbox.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            Divider()
            SettingRow(title: "Y déposer la liste des comptes et des catégories",
                       detail: "Facultatif : utile seulement si votre raccourci sait lire ce fichier pour proposer une liste. Le fichier « " + InboxParser.referenceName + " » ne contient que des noms, aucun montant.") {
                Toggle("Déposer la liste", isOn: $depositsLists).labelsHidden().toggleStyle(.switch)
                    .disabled(!inbox.isConfigured)
                    .onChange(of: depositsLists) { _, _ in refreshInbox() }
            }
            Divider()
            SettingRow(title: "Y déposer une copie des données pour l'app de l'iPhone",
                       detail: "Le fichier « " + InboxParser.snapshotName + " » contient toutes vos données, montants compris. Il est stocké dans iCloud Drive, donc sur les serveurs d'Apple. Désactivé, le fichier est retiré du dossier.") {
                Toggle("Déposer une copie des données", isOn: $depositsData).labelsHidden().toggleStyle(.switch)
                    .disabled(!inbox.isConfigured)
                    .onChange(of: depositsData) { _, _ in refreshInbox() }
            }
            Text("Le dossier est relu à l'ouverture de PRISM et chaque fois que l'application revient au premier plan. Chaque fichier est effacé une fois son opération enregistrée ou écartée. Ne verrouillez pas le dossier dans le Finder : plus rien ne pourrait y être déposé ni effacé.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Card(title: "Ce que le raccourci doit écrire") {
            Text("Un fichier par opération, en .txt ou .json, avec un nom unique (la date et l'heure conviennent). Une ligne par champ :")
                .font(.callout)
            Text("type : dépense\nmontant : 12,50\nlibellé : Boulangerie")
                .font(.system(.callout, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .textSelection(.enabled)
            Text("Seul le montant est obligatoire. « type » vaut dépense, revenu ou virement (dépense par défaut). Le compte n'a pas à être saisi sur l'iPhone : PRISM le demande à la validation, pour une opération ou pour toutes d'un coup. Champs facultatifs : date (sinon celle du fichier), compte et vers (reconnus par leur nom), catégorie, note.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var analysisPane: some View {
        Card(title: "Clé de l'API") {
            Pill(text: hasKey ? "enregistrée" : "absente", tone: hasKey ? .good : .neutral)
        } content: {
            SettingRow(title: hasKey ? "Remplacer la clé" : "Clé API Anthropic",
                       detail: "Elle se crée sur la console Anthropic. PRISM la range dans le trousseau du Mac, jamais dans le fichier de données.") {
                SecureField("sk-ant-…", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
                Button("Enregistrer") {
                    if Keychain.save(apiKey, account: AIAnalysis.keyAccount) {
                        hasKey = Keychain.read(AIAnalysis.keyAccount) != nil
                        apiKey = ""
                        keyProblem = nil
                    } else {
                        keyProblem = "Le trousseau a refusé d'enregistrer la clé."
                    }
                }
                .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                if hasKey {
                    Button("Supprimer", role: .destructive) {
                        Keychain.save("", account: AIAnalysis.keyAccount)
                        hasKey = false
                    }
                }
            }
            if let keyProblem {
                Label(keyProblem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            Divider()
            SettingRow(title: "Modèle", detail: "Identifiant du modèle appelé. Laissez la valeur proposée si vous n'avez pas de raison d'en changer.") {
                TextField("Modèle", text: $aiModel)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
            }
        }
        Card(title: "Ce que fait l'analyse") {
            Text("Dans le détail d'un titre, « Lancer l'analyse… » envoie à l'API le nom du titre, son code et ses indicateurs techniques, tirés de cours publics. L'IA cherche sur le web l'actualité de la société, ses comptes et les avis d'analystes, puis rédige une synthèse avec ses sources.")
                .font(.callout)
            Text("Rien ne part sans votre geste : aucune analyse n'est lancée d'office, et aucune donnée de votre portefeuille (quantités, montants, comptes) n'est envoyée. Chaque analyse consomme des tokens et des recherches, facturés sur votre compte API ; la recherche sur le web doit y être activée. Sans clé, « Copier le dossier » prépare la même demande, à coller dans Claude.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var appearancePane: some View {
        Card(title: "Apparence") {
            VStack(spacing: 0) {
                SettingRow(title: "Thème") {
                    Picker("Thème", selection: $scheme) {
                        Text("Comme le système").tag("system")
                        Text("Clair").tag("light")
                        Text("Sombre").tag("dark")
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }
                Divider()
                SettingRow(title: "Couleur d'accent", detail: "Boutons, sélection, jauges et courbes.") {
                    Picker("Couleur d'accent", selection: $accent) {
                        ForEach(Appearance.accents) { entry in
                            Text(entry.name).tag(entry.key)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }
                Divider()
                SettingRow(title: "Masquer les montants", detail: "Comme l'œil en haut de la barre latérale.") {
                    Toggle("Masquer les montants", isOn: $hidesAmounts).labelsHidden().toggleStyle(.switch)
                }
            }
        }
    }

    /// Activer les alertes demande d'abord l'autorisation de macOS ; refusée, le réglage revient à « non ».
    private var alertsBinding: Binding<Bool> {
        Binding(get: { alertsOn }, set: { wanted in
            guard wanted else {
                alertsOn = false
                alertsProblem = nil
                return
            }
            Task {
                let granted: Bool = await Notifier.requestPermission()
                alertsOn = granted
                alertsProblem = granted ? nil : "macOS n'autorise pas PRISM à afficher des notifications : Réglages Système › Notifications › PRISM."
                if granted { Notifier.deliver(ledger: ledger, discreet: hidesAmounts) }
            }
        })
    }

    @ViewBuilder
    private var alertsPane: some View {
        let pending: Int = AlertPlan.items(ledger: ledger, kinds: Set(AlertItem.Kind.allCases)).count
        let status: String = pending == 0 ? "Rien à signaler aujourd'hui." : (pending == 1 ? "1 situation à signaler aujourd'hui." : "\(pending) situations à signaler aujourd'hui.")
        Card(title: "Notifications du Mac") {
            Pill(text: alertsOn ? "actives" : "inactives", tone: alertsOn ? .good : .neutral)
        } content: {
            VStack(spacing: 0) {
                SettingRow(title: "Envoyer des notifications", detail: "Calculées quand PRISM s'ouvre ou revient au premier plan. Chacune n'est envoyée qu'une fois.") {
                    Toggle("Envoyer des notifications", isOn: alertsBinding).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                SettingRow(title: "Enveloppe dépassée", detail: "Les dépenses de la période en cours dépassent le montant prévu.") {
                    Toggle("Enveloppe dépassée", isOn: $alertsEnvelope).labelsHidden().toggleStyle(.switch).disabled(!alertsOn)
                }
                Divider()
                SettingRow(title: "Charge fixe en attente", detail: "Échéance passée depuis cinq jours sans opération reconnue.") {
                    Toggle("Charge fixe en attente", isOn: $alertsFixed).labelsHidden().toggleStyle(.switch).disabled(!alertsOn)
                }
                Divider()
                SettingRow(title: "Date limite d'un contrat", detail: "À l'approche de la date limite de résiliation, puis la dernière semaine ; fin d'une garantie.") {
                    Toggle("Date limite d'un contrat", isOn: $alertsContract).labelsHidden().toggleStyle(.switch).disabled(!alertsOn)
                }
                Divider()
                SettingRow(title: status, detail: "Renvoyer : les alertes encore valables repartent, même déjà envoyées.") {
                    Button("Renvoyer") {
                        Notifier.forgetSent()
                        Notifier.deliver(ledger: ledger, discreet: hidesAmounts)
                    }
                    .disabled(!alertsOn || pending == 0)
                }
            }
            if let alertsProblem {
                Text(alertsProblem).font(.caption).foregroundStyle(.red)
            }
            Text("Quand les montants sont masqués (l'œil de la barre latérale), les notifications n'en contiennent aucun.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Card(title: "Pastille du Dock") {
            SettingRow(title: "Opérations reçues de l'iPhone", detail: "L'icône de PRISM porte le nombre d'opérations en attente de validation.") {
                Toggle("Pastille du Dock", isOn: $badgeOn).labelsHidden().toggleStyle(.switch)
            }
        }
        .onChange(of: badgeOn) { _, _ in Notifier.setBadge(inbox.items.count) }
    }

    @ViewBuilder
    private var reservePane: some View {
        Card(title: "Réserve de sécurité") {
            Text("affichée dans Patrimoine").font(.caption).foregroundStyle(.secondary)
        } content: {
            VStack(spacing: 0) {
                SettingRow(title: "Moyenne des dépenses", detail: "Nombre de mois sur lesquels vos dépenses mensuelles sont moyennées.") {
                    Picker("Moyenne des dépenses", selection: reserveBinding(\.months)) {
                        Text("3 mois").tag(3)
                        Text("6 mois").tag(6)
                        Text("12 mois").tag(12)
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                Divider()
                SettingRow(title: "Cible", detail: "Nombre de mois de dépenses que la réserve doit couvrir.") {
                    Stepper("\(ledger.reserveConfig.target) mois", value: reserveBinding(\.target), in: 1...24)
                }
                Divider()
                SettingRow(title: "Compter aussi les comptes courants", detail: "Par défaut, seule l'épargne disponible compte.") {
                    Toggle("Compter les comptes courants", isOn: reserveBinding(\.includesCash)).labelsHidden().toggleStyle(.switch)
                }
            }
        }
    }
}

/// Une catégorie, ou l'une de ses sous-catégories, à renommer.
struct CategoryRename: Identifiable {
    let id = UUID()
    var isIncome: Bool
    var name: String
    var sub: String?
}

struct CategoryRenameEditor: View {
    var store: DataStore
    var request: CategoryRename
    @State private var newName: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, request: CategoryRename) {
        self.store = store
        self.request = request
        _newName = State(initialValue: request.sub ?? request.name)
    }

    private func save() {
        if store.update({ try $0.renameCategory(isIncome: request.isIncome, name: request.name, sub: request.sub, to: newName) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Renommage impossible."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nouveau nom", text: $newName)
                } footer: {
                    Text(request.sub == nil ? "Toutes les opérations, charges fixes, règles et enveloppes de « " + request.name + " » suivront."
                         : "Sous-catégorie de « " + request.name + " ». Tout ce qui la porte suivra.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Renommer « " + (request.sub ?? request.name) + " »")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Renommer") { save() }
                }
            }
        }
        .frame(minWidth: 420, minHeight: 240)
    }
}

struct RuleEditor: View {
    var store: DataStore
    @State private var match = ""
    @State private var isIncome = false
    @State private var category: String?
    @State private var subcategory: String?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private var categoryNames: [String] { store.database?.categoryNames(isIncome: isIncome) ?? [] }
    private var subcategoryNames: [String] {
        category.map { store.database?.subcategories(of: $0, isIncome: isIncome) ?? [] } ?? []
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Le libellé contient", text: $match, prompt: Text("ex. lidl"))
                    Picker("Sens", selection: $isIncome) {
                        Text("Dépense").tag(false)
                        Text("Revenu").tag(true)
                    }
                    Picker("Catégorie", selection: $category) {
                        Text("Choisir…").tag(String?.none)
                        ForEach(categoryNames, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    if !subcategoryNames.isEmpty {
                        Picker("Sous-catégorie", selection: $subcategory) {
                            Text("Aucune").tag(String?.none)
                            ForEach(subcategoryNames, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                    }
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Nouvelle règle")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
            .onChange(of: isIncome) {
                category = nil
                subcategory = nil
            }
            .onChange(of: category) { subcategory = nil }
        }
        .frame(minWidth: 420, minHeight: 320)
    }

    private func save() {
        let text = match.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let category else {
            problem = "Indiquez le texte à reconnaître et la catégorie."
            return
        }
        let rule = Rule(id: Identifiers.make("ru"), match: text, category: category, subcategory: subcategory)
        if store.update({ $0.saveRule(rule) }) { dismiss() } else { problem = store.errorMessage ?? "Enregistrement impossible." }
    }
}

struct CategoryEditor: View {
    var store: DataStore
    @State private var isIncome = false
    @State private var name = ""
    @State private var sub = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Sens", selection: $isIncome) {
                        Text("Dépense").tag(false)
                        Text("Revenu").tag(true)
                    }
                    TextField("Catégorie", text: $name, prompt: Text("nouvelle ou existante"))
                    TextField("Sous-catégorie", text: $sub, prompt: Text("Facultatif"))
                } footer: {
                    Text("Existantes : " + (store.database?.categoryNames(isIncome: isIncome) ?? []).joined(separator: ", "))
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Nouvelle catégorie")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 420, minHeight: 300)
    }

    private func save() {
        let category = name.trimmingCharacters(in: .whitespaces), detail = sub.trimmingCharacters(in: .whitespaces)
        guard !category.isEmpty, category != "Virement" else {
            problem = "Indiquez le nom de la catégorie."
            return
        }
        let income = isIncome
        store.update {
            // La catégorie existe d'abord seule, puis avec sa sous-catégorie.
            $0.addCategory(name: category, sub: nil, isIncome: income)
            if !detail.isEmpty { $0.addCategory(name: category, sub: detail, isIncome: income) }
        }
        dismiss()
    }
}

/// Import d'un relevé : choisir le fichier, vérifier ce qui a été compris, importer.
struct StatementImportView: View {
    var store: DataStore
    var ledger: Ledger
    @State private var isPickingFile = false
    @State private var text: String?
    @State private var fileName = ""
    @State private var accountID: String
    @State private var problem: String?
    @State private var imported: Int?
    /// Correspondance des colonnes choisie ou retenue ; nil : devinée d'après les en-têtes.
    @State private var mapping: CSVImport.Mapping?
    @State private var headers: [String] = []
    @State private var recognized = false
    @Environment(\.dismiss) private var dismiss

    private func column(_ keyPath: WritableKeyPath<CSVImport.Mapping, Int?>, _ current: CSVImport.Mapping) -> Binding<Int?> {
        Binding(get: { current[keyPath: keyPath] }, set: { value in
            var copy: CSVImport.Mapping = current
            copy[keyPath: keyPath] = value
            mapping = copy
            recognized = false
        })
    }

    init(store: DataStore, ledger: Ledger) {
        self.store = store
        self.ledger = ledger
        _accountID = State(initialValue: ledger.cashAccounts.first?.id ?? ledger.accounts.first?.id ?? "")
    }

    private var preview: CSVImport.Preview? {
        guard let text, let database = store.database else { return nil }
        return CSVImport.preview(text: text, database: database, accountID: accountID, today: ledger.today, mapping: mapping)
    }

    var body: some View {
        let preview = self.preview
        NavigationStack {
            Form {
                Section {
                    Picker("Compte du relevé", selection: $accountID) {
                        ForEach(ledger.accounts.filter { !$0.isInvestment }) { account in
                            Text(account.name).tag(account.id)
                        }
                    }
                    Button(text == nil ? "Choisir le fichier CSV…" : "Choisir un autre fichier…") { isPickingFile = true }
                    if !fileName.isEmpty {
                        LabeledContent("Fichier", value: fileName)
                    }
                } footer: {
                    Text("Le fichier est lu sur ce Mac et n'est envoyé nulle part. Colonnes reconnues à leur en-tête : date, libellé, montant (ou débit et crédit), catégorie, compte.")
                }
                if let imported {
                    Section {
                        Label("\(imported) opération\(imported > 1 ? "s importées" : " importée").", systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                    }
                } else if let preview {
                    Section("Ce qui a été compris") {
                        LabeledContent("Opérations à importer", value: "\(preview.fresh.count)")
                        if preview.duplicates > 0 {
                            LabeledContent("Déjà présentes (ignorées)", value: "\(preview.duplicates)")
                        }
                        if preview.locked > 0 {
                            LabeledContent("En période clôturée (ignorées)", value: "\(preview.locked)")
                        }
                        if preview.unreadable > 0 {
                            LabeledContent("Lignes illisibles", value: "\(preview.unreadable)")
                        }
                        if preview.mapping.date == nil {
                            Label("Aucune colonne de date reconnue : la date du jour serait utilisée.", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                    Section {
                        ColumnPicker(title: "Date", headers: headers, column: column(\.date, preview.mapping))
                        ColumnPicker(title: "Libellé", headers: headers, column: column(\.label, preview.mapping))
                        ColumnPicker(title: "Montant (signé)", headers: headers, column: column(\.amount, preview.mapping))
                        ColumnPicker(title: "Débit", headers: headers, column: column(\.debit, preview.mapping))
                        ColumnPicker(title: "Crédit", headers: headers, column: column(\.credit, preview.mapping))
                        ColumnPicker(title: "Catégorie", headers: headers, column: column(\.category, preview.mapping))
                        ColumnPicker(title: "Compte", headers: headers, column: column(\.account, preview.mapping))
                    } header: {
                        Text("Colonnes du fichier")
                    } footer: {
                        Text(recognized
                             ? "Format reconnu : ce relevé a les mêmes colonnes qu'un précédent, lu de la même façon."
                             : "Corrigez si une colonne est mal reconnue. À l'import, ce format est retenu : le prochain fichier aux mêmes colonnes sera lu de la même façon. Une colonne « Montant » l'emporte sur « Débit » et « Crédit ».")
                    }
                    Section("Aperçu") {
                        ForEach(preview.fresh.prefix(12)) { row in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.label).lineLimit(1)
                                    Text(Formats.day(row.date) + " · " + (row.category ?? "Sans catégorie"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(Formats.signedEuros(row.isIncome ? row.amount : -row.amount))
                                    .monospacedDigit()
                            }
                        }
                        if preview.fresh.count > 12 {
                            Text("… et \(preview.fresh.count - 12) autres.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Importer un relevé")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(imported == nil ? "Annuler" : "Fermer") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Importer") { run(preview) }
                        .disabled(imported != nil || (preview?.fresh.isEmpty ?? true))
                }
            }
            .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { result in
                switch result {
                case .success(let url): load(url)
                case .failure(let error): problem = error.localizedDescription
                }
            }
        }
        .frame(minWidth: 520, minHeight: 560)
    }

    private func load(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? Data(contentsOf: url) else {
            problem = "Lecture du fichier impossible."
            return
        }
        // Les relevés bancaires français sont souvent en Latin-1 plutôt qu'en UTF-8.
        guard let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
                ?? String(data: data, encoding: .isoLatin1) else {
            problem = "Encodage du fichier non reconnu."
            return
        }
        text = content
        fileName = url.lastPathComponent
        problem = nil
        imported = nil
        // Un relevé aux mêmes colonnes qu'un précédent reprend sa lecture et son compte.
        headers = CSVImport.headers(of: content)
        let known: CSVFormat? = store.database?.csvFormat(for: headers)
        mapping = known?.mapping
        recognized = known != nil
        if let account = known?.accountID, ledger.accounts.contains(where: { $0.id == account }) { accountID = account }
    }

    private func run(_ preview: CSVImport.Preview?) {
        guard let rows = preview?.fresh, !rows.isEmpty else { return }
        let now = ISO8601DateFormatter().string(from: Date())
        let used: CSVImport.Mapping? = preview?.mapping
        let columns: [String] = headers
        let account: String = accountID
        let saved: Bool = store.update { database in
            database.importRows(rows, now: now)
            if let used { database.saveCSVFormat(headers: columns, mapping: used, accountID: account, now: now) }
        }
        if saved {
            imported = rows.count
            text = nil
        } else {
            problem = store.errorMessage ?? "Import impossible."
        }
    }
}
