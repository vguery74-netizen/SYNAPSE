//
//  OperationsView.swift
//  PRISM
//
//  Les opérations, jour par jour : chiffres de ce qui est affiché, filtres
//  (nature, compte, à pointer, sans catégorie), recherche, saisie et modification.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct OperationsView: View {
    var store: DataStore
    var ledger: Ledger
    @State private var query = ""
    /// Les filtres sont gardés d'une visite à l'autre, et d'un lancement à l'autre.
    @AppStorage("prism.ops.kind") private var kind: OperationFilter.Kind = .all
    /// Compte filtré ; partagé pour qu'un autre écran puisse ouvrir « les opérations de ce compte ».
    @Binding var accountFilter: String?
    @AppStorage("prism.ops.uncleared") private var onlyUncleared = false
    @AppStorage("prism.ops.uncategorized") private var onlyUncategorized = false
    @AppStorage("prism.ops.everything") private var showsEverything = false
    /// Période affichée, la même que sur l'Accueil et le Budget.
    @Binding var periodReference: String?
    /// Opérations demandées par un autre écran : celles d'une enveloppe, d'une charge fixe.
    @Binding var focus: OperationFocus?
    @State private var request: EditorRequest?
    /// Mois dont on crée l'opération du versement au compte commun.
    @State private var paymentRequest: JointPaymentRequest?
    @State private var refusal: String?
    /// Sélection multiple : on coche des lignes pour les supprimer ensemble.
    @State private var isSelecting = false
    @State private var selection: Set<String> = []
    @State private var isConfirmingDelete = false
    @State private var isExporting = false
    @State private var isAttaching = false
    @State private var attachTarget: String?
    /// Ce que chaque ligne affiche, retenu d'une ouverture à l'autre.
    @AppStorage("prism.ops.columns") private var columnsText = ""
    @State private var exportFile: TextFile?
    /// Charge fixe que l'on crée à partir d'une opération.
    @State private var recurrenceRequest: RecurrenceRequest?
    /// Ce qui vient d'être fait, à dire en une phrase.
    @State private var notice: String?

    /// Applique une modification ; si elle est refusée (période clôturée), le dit.
    private func attempt(_ change: (inout Database) throws -> Void) {
        if !store.update(change) {
            refusal = store.errorMessage ?? "Action impossible."
        }
    }

    private func columnBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { ColumnSet(columnsText).shows(id) }, set: { _ in columnsText = ColumnSet(columnsText).toggled(id).text })
    }

    /// Copie le fichier dans le dossier de PRISM, puis le note sur l'opération.
    private func attach(_ url: URL, to flowID: String) {
        let existing: [String] = store.database?.flows.first { $0.id == flowID }?.attachments ?? []
        do {
            let name: String = try AttachmentStore.add(url, flowID: flowID, existing: existing)
            attempt { _ = $0.attach(name, to: flowID) }
        } catch {
            refusal = "Le fichier n'a pas pu être joint : " + error.localizedDescription
        }
    }

    private func openAttachment(_ flowID: String, _ name: String) {
        if !AttachmentStore.open(flowID: flowID, name: name) {
            refusal = "« " + name + " » est introuvable dans le dossier de PRISM. Vous pouvez la retirer de l'opération."
        }
    }

    private func removeAttachment(_ flowID: String, _ name: String) {
        attempt { $0.detach(name, from: flowID) }
        AttachmentStore.remove(flowID: flowID, name: name)
    }

    @ViewBuilder
    private func attachmentItems(_ flow: Flow) -> some View {
        let names: [String] = flow.attachments
        Button("Joindre un fichier…") {
            attachTarget = flow.id
            isAttaching = true
        }
        if !names.isEmpty {
            Menu(names.count == 1 ? "Pièce jointe" : "Pièces jointes (\(names.count))") {
                ForEach(names, id: \.self) { name in
                    Button(name) { openAttachment(flow.id, name) }
                }
                Divider()
                Menu("Retirer") {
                    ForEach(names, id: \.self) { name in
                        Button(name, role: .destructive) { removeAttachment(flow.id, name) }
                    }
                }
            }
        }
    }

    private func newOperation() {
        let preferred = accountFilter ?? ledger.cashAccounts.first?.id ?? ledger.accounts.first?.id
        guard let preferred else { return }
        request = EditorRequest(draft: OperationDraft(date: ledger.today, accountID: preferred))
    }

    private func edit(_ flow: Flow) {
        guard let database = store.database else { return }
        request = EditorRequest(draft: OperationDraft(flow: flow, in: database))
    }

    private func toggleCleared(_ flow: Flow) {
        attempt { try $0.requireUnlocked([flow.date]); $0.toggleCleared(flowID: flow.id) }
    }

    private func duplicate(_ flow: Flow) {
        guard let database = store.database else { return }
        request = EditorRequest(draft: OperationDraft(flow: flow, in: database).duplicated(on: ledger.today))
    }

    private func addFavourite(_ flow: Flow) {
        guard let database = store.database else { return }
        let template = OperationTemplate(id: Identifiers.make("tp"), draft: OperationDraft(flow: flow, in: database))
        if store.update({ $0.saveTemplate(template) }) {
            notice = "« " + template.name + " » est dans vos favoris : bouton étoile de la barre d'outils."
        }
    }

    private func addRule(_ flow: Flow) {
        guard let rule = store.database?.ruleProposal(for: flow, id: Identifiers.make("ru")) else { return }
        if store.update({ $0.saveRule(rule) }) {
            let target: String = rule.subcategory.map { rule.category + " › " + $0 } ?? rule.category
            notice = "Règle créée : un libellé contenant « " + rule.match + " » sera classé en " + target + ". Elle se modifie dans Réglages."
        }
    }

    private func makeRecurrence(_ flow: Flow) {
        let destination: String? = flow.transferID.flatMap { store.database?.transferPair($0).into?.accountID }
        let source: Flow = flow.transferID.flatMap { store.database?.transferPair($0).out } ?? flow
        recurrenceRequest = RecurrenceRequest(recurrence: Recurrence(id: Identifiers.make("rc"), from: source, destinationID: destination), isNew: true)
    }

    /// Applique un changement aux lignes cochées encore affichées.
    private func changeSelection(_ visible: Set<String>, _ change: Database.BulkChange) {
        let ids: Set<String> = selection.intersection(visible)
        guard !ids.isEmpty else { return }
        var changed = 0
        if store.update({ changed = try $0.updateFlows(ids, change: change) }) {
            notice = changed == 0 ? "Aucune opération n'avait besoin de ce changement."
                                  : (changed == 1 ? "1 opération modifiée." : "\(changed) opérations modifiées.")
        } else {
            refusal = store.errorMessage ?? "Modification impossible."
        }
    }

    private func toggleSelection(_ flow: Flow) {
        if selection.contains(flow.id) { selection.remove(flow.id) } else { selection.insert(flow.id) }
    }

    private func stopSelecting() {
        isSelecting = false
        selection = []
    }

    /// Supprime les lignes cochées encore affichées. Tout ou rien : un refus (période clôturée) ne supprime rien.
    private func removeSelection(_ visible: Set<String>) {
        let ids: Set<String> = selection.intersection(visible)
        guard !ids.isEmpty else { return }
        if store.update({ _ = try $0.deleteFlows(ids) }) {
            stopSelecting()
        } else {
            refusal = store.errorMessage ?? "Suppression impossible."
        }
    }

    private func selectionBar(_ visible: [Flow]) -> some View {
        let ids: Set<String> = Set(visible.map { $0.id })
        let count: Int = selection.intersection(ids).count
        let title: String = count == 0 ? "Cochez les opérations à supprimer" : (count == 1 ? "1 opération cochée" : "\(count) opérations cochées")
        return HStack(spacing: 10) {
            Image(systemName: "checkmark.circle").foregroundStyle(.tint).accessibilityHidden(true)
            Text(title).fontWeight(.semibold)
            Spacer(minLength: 8)
            Button(count == ids.count && count > 0 ? "Tout décocher" : "Tout cocher") {
                selection = count == ids.count ? [] : ids
            }
            .disabled(ids.isEmpty)
            Menu("Modifier") {
                Button("Pointer") { changeSelection(ids, Database.BulkChange(cleared: true)) }
                Button("Dépointer") { changeSelection(ids, Database.BulkChange(cleared: false)) }
                Menu("Changer la catégorie des dépenses") {
                    ForEach(store.database?.categoryNames(isIncome: false) ?? [], id: \.self) { name in
                        Button(name) { changeSelection(ids, Database.BulkChange(category: name)) }
                    }
                }
                Menu("Changer le compte") {
                    ForEach(ledger.accounts) { account in
                        Button(account.name) { changeSelection(ids, Database.BulkChange(accountID: account.id)) }
                    }
                }
            }
            .fixedSize()
            .disabled(count == 0)
            Button("Supprimer…", role: .destructive) { isConfirmingDelete = true }
                .disabled(count == 0)
            Button("Terminer") { stopSelecting() }
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    private func remove(_ flow: Flow) {
        attempt { try $0.requireUnlocked([flow.date]); try $0.requireCountedUnlocked(flow); $0.delete(flow) }
    }

    private func filter(for period: Period) -> OperationFilter {
        var filter = OperationFilter()
        filter.kind = kind
        filter.accountID = accountFilter
        filter.onlyUncleared = onlyUncleared
        filter.onlyUncategorized = onlyUncategorized
        filter.query = query
        filter.flowIDs = focus?.flowIDs
        if !showsEverything && focus?.keepsPeriod != false {
            filter.start = period.start
            filter.end = period.end
        }
        return filter
    }

    private func dayTitle(_ date: String) -> String {
        if date == ledger.today { return "Aujourd'hui" }
        if date == Dates.addDays(ledger.today, -1) { return "Hier" }
        let text = Formats.longDay(date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Ce que la vue choisie ne montre pas.
    private func asideNote(_ count: Int) -> String {
        let names: String = ledger.hiddenAccounts.map { $0.name }.joined(separator: ", ")
        return "\(countLabel(count)) hors de cette vue (\(names)). Changez de vue en haut de la fenêtre pour tout voir."
    }

    private func apartNote(isAside: Bool) -> String {
        if isAside { return "Ce compte est hors de la vue « Mes comptes » : ces totaux ne concernent que lui." }
        return "Compte suivi à part : ces totaux ne concernent que lui et n'entrent dans aucun calcul du foyer."
    }

    private func countLabel(_ count: Int) -> String {
        count == 1 ? "1 opération" : "\(count) opérations"
    }

    var body: some View {
        let period = ledger.periods.period(containing: periodReference ?? ledger.today)
        let filter = filter(for: period)
        // La liste suit la vue choisie, sauf quand on demande un compte précis ou les paiements d'une charge.
        let aside = ledger.hiddenAccountIDs
        let asksAside: Bool = accountFilter.map { aside.contains($0) } ?? false
        let showsAside: Bool = aside.isEmpty || focus != nil || asksAside
        let found: [Flow] = filter.apply(to: ledger.flows) { ledger.accountName($0) }
        let shown: [Flow] = showsAside ? found : found.filter { !aside.contains($0.accountID) }
        let leftAside = found.count - shown.count
        // Les comptes suivis à part (enfant, proche) restent hors des totaux, sauf quand on regarde l'un d'eux.
        let apart = ledger.separateAccountIDs
        let countsApart = accountFilter.map { apart.contains($0) } ?? false
        let counted = apart.isEmpty || countsApart ? shown : shown.filter { !apart.contains($0.accountID) }
        let totals = OperationTotals(counted)
        let hiddenFromTotals = shown.count - counted.count
        let groups = Ledger.groupByDay(shown)
        let columns = ColumnSet(columnsText)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                scopeBar(period)
                if let focus {
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal.decrease.circle.fill").foregroundStyle(.tint).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(focus.title).fontWeight(.semibold)
                            Text(focus.keepsPeriod ? "Seules ses opérations de la période sont affichées." : "Tous ses paiements reconnus, sur tout l'historique.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("Tout afficher") { self.focus = nil }
                    }
                    .padding(12)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                figures(totals)
                if hiddenFromTotals > 0 {
                    Text("\(hiddenFromTotals) opération\(hiddenFromTotals > 1 ? "s" : "") de comptes hors de vos totaux : affichée\(hiddenFromTotals > 1 ? "s" : ""), mais hors des totaux ci-dessus.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if countsApart {
                    Text(apartNote(isAside: showsAside && !aside.isEmpty))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if leftAside > 0 {
                    Text(asideNote(leftAside))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                filterBar(count: shown.count)
                if isSelecting {
                    selectionBar(shown)
                }
                if groups.isEmpty {
                    emptyState(filter)
                }
                ForEach(groups) { group in
                    DayCard(title: dayTitle(group.date), count: countLabel(group.flows.count), net: group.net) {
                        ForEach(group.flows) { flow in
                            if flow.id != group.flows.first?.id {
                                Divider().padding(.leading, 58)
                            }
                            if isSelecting {
                                // En sélection, un clic coche ou décoche la ligne : il n'ouvre ni ne pointe rien.
                                let isOn: Bool = selection.contains(flow.id)
                                HStack(spacing: 0) {
                                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                                        .padding(.leading, 14)
                                        .accessibilityLabel(isOn ? "Cochée" : "Non cochée")
                                    OperationRow(flow: flow, accountName: ledger.accountName(flow.accountID),
                                                 isApart: apart.contains(flow.accountID), columns: columns,
                                                 onOpen: { toggleSelection(flow) }, onToggleCleared: { toggleSelection(flow) })
                                }
                                .background(isOn ? Color.accentColor.opacity(0.08) : Color.clear)
                                .contentShape(Rectangle())
                                .onTapGesture { toggleSelection(flow) }
                            } else {
                                OperationRow(flow: flow, accountName: ledger.accountName(flow.accountID),
                                             isApart: apart.contains(flow.accountID), columns: columns,
                                             onOpen: { edit(flow) }, onToggleCleared: { toggleCleared(flow) })
                                    .contextMenu {
                                        Button("Modifier…") { edit(flow) }
                                        Button("Dupliquer…") { duplicate(flow) }
                                        Button(flow.cleared ? "Dépointer" : "Pointer") { toggleCleared(flow) }
                                        Divider()
                                        attachmentItems(flow)
                                        Divider()
                                        Button("Ajouter aux favoris") { addFavourite(flow) }
                                        Button("En faire une charge fixe…") { makeRecurrence(flow) }
                                        if !flow.isTransfer && flow.category != nil {
                                            Button("Toujours classer ce libellé ainsi") { addRule(flow) }
                                        }
                                        Divider()
                                        Button("Sélectionner…") {
                                            isSelecting = true
                                            selection = [flow.id]
                                        }
                                        Divider()
                                        Button("Supprimer", role: .destructive) { remove(flow) }
                                    }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .modifier(CanvasBackground())
        .searchable(text: $query, prompt: "Libellé, catégorie, compte, montant")
        .navigationTitle("Opérations")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    newOperation()
                } label: {
                    Label("Nouvelle opération", systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            ToolbarItem {
                Menu {
                    let favourites: [OperationTemplate] = store.database?.templates ?? []
                    if favourites.isEmpty {
                        Text("Aucun favori : clic droit sur une opération, « Ajouter aux favoris »")
                    }
                    ForEach(favourites) { template in
                        Button(template.name + " · " + Formats.euros(template.amount)) {
                            request = EditorRequest(draft: template.draft(date: ledger.today))
                        }
                    }
                    if !favourites.isEmpty {
                        Divider()
                        Menu("Retirer un favori") {
                            ForEach(favourites) { template in
                                Button(template.name, role: .destructive) { store.update { $0.deleteTemplate(id: template.id) } }
                            }
                        }
                    }
                } label: {
                    Label("Favoris", systemImage: "star")
                }
                .help("Saisir une opération favorite")
            }
            ToolbarItem {
                Button {
                    if isSelecting { stopSelecting() } else { isSelecting = true }
                } label: {
                    Label(isSelecting ? "Terminer la sélection" : "Sélectionner", systemImage: isSelecting ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .help("Cocher plusieurs opérations pour les supprimer ensemble")
            }
            ToolbarItem {
                Menu {
                    Toggle("Catégorie", isOn: columnBinding("category"))
                    Toggle("Compte", isOn: columnBinding("account"))
                } label: {
                    Label("Colonnes", systemImage: "slider.horizontal.3")
                }
                .help("Choisir ce que chaque ligne affiche")
            }
            ToolbarItem {
                Button {
                    exportFile = TextFile(text: CSVExport.operations(shown) { ledger.accountName($0) })
                    isExporting = true
                } label: {
                    Label("Exporter en CSV", systemImage: "square.and.arrow.up")
                }
                .help("Enregistrer la liste affichée dans un fichier CSV, lisible par un tableur")
                .disabled(shown.isEmpty)
            }
            ToolbarItem {
                Button {
                    paymentRequest = JointPaymentRequest(month: ledger.currentMonth)
                } label: {
                    Label("Versement au compte commun", systemImage: "person.2")
                }
                .help("Créer l'opération du versement au compte commun, ventilée d'après la répartition du couple")
            }
        }
        .background {
            // Sur une vue à part : deux fenêtres de fichier sur la même vue se gênent.
            Color.clear.fileImporter(isPresented: $isAttaching, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result, let target = attachTarget {
                    for url in urls { attach(url, to: target) }
                }
            }
        }
        .fileExporter(isPresented: $isExporting, document: exportFile, contentType: .commaSeparatedText,
                      defaultFilename: CSVExport.fileName(title: showsEverything ? "tout" : period.label, today: ledger.today)) { _ in }
        .confirmationDialog("Supprimer les opérations cochées ?", isPresented: $isConfirmingDelete) {
            Button("Supprimer", role: .destructive) { removeSelection(Set(shown.map { $0.id })) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Cette suppression est définitive. Un virement coché part avec ses deux écritures. Si l'une des opérations est dans une période clôturée, aucune n'est supprimée.")
        }
        .onChange(of: focus, initial: true) { _, new in
            // Un autre écran demande des opérations précises : les filtres mémorisés ne doivent pas en cacher.
            if new != nil {
                kind = .all
                onlyUncleared = false
                onlyUncategorized = false
                query = ""
            }
        }
        .sheet(item: $recurrenceRequest) { request in
            RecurrenceEditor(store: store, request: request)
        }
        .alert("C'est fait", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") { notice = nil }
        } message: {
            Text(notice ?? "")
        }
        .sheet(item: $paymentRequest) { request in
            JointPaymentSheet(store: store, ledger: ledger, month: request.month)
        }
        .sheet(item: $request) { request in
            OperationEditor(store: store, draft: request.draft)
        }
        .alert("Action impossible", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(refusal ?? "")
        }
    }

    /// Période affichée, ou tout l'historique.
    private func scopeBar(_ period: Period) -> some View {
        HStack(spacing: 12) {
            if showsEverything || focus?.keepsPeriod == false {
                Text("Tout l'historique")
                    .font(.headline)
                Spacer()
            } else {
                PeriodHeader(period: period, isCurrent: period.contains(ledger.today),
                             onPrevious: { periodReference = ledger.periods.previous(of: period).start },
                             onNext: { periodReference = ledger.periods.next(of: period).start },
                             onToday: { periodReference = nil })
                    .foregroundStyle(.secondary)
            }
            Picker("Étendue", selection: $showsEverything) {
                Text("Période").tag(false)
                Text("Tout").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    private func figures(_ totals: OperationTotals) -> some View {
        let pendingNote: String = totals.unclearedCount == 0
            ? "tout est pointé"
            : Formats.signedEuros(totals.unclearedAmount) + " en attente"
        return SpanGrid(spacing: 12) {
            KeyFigure(title: "Entrées", value: Formats.euros(totals.income), note: "hors virements", color: .green).gridSpan(3)
            KeyFigure(title: "Sorties", value: Formats.euros(totals.spent), note: "remboursements déduits").gridSpan(3)
            KeyFigure(title: "Solde", value: Formats.signedEuros(totals.net), note: "entrées moins sorties",
                      color: totals.net < -0.004 ? Color.red : Color.primary).gridSpan(3)
            KeyFigure(title: "À pointer", value: String(totals.unclearedCount), note: pendingNote).gridSpan(3)
        }
    }

    private var accountTitle: String {
        guard let accountFilter else { return "Tous les comptes" }
        return ledger.accountName(accountFilter) ?? "Compte"
    }

    private func filterBar(count: Int) -> some View {
        HStack(spacing: 10) {
            Picker("Nature", selection: $kind) {
                ForEach(OperationFilter.Kind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Picker("Compte", selection: $accountFilter) {
                Text("Tous les comptes").tag(String?.none)
                Divider()
                ForEach(ledger.accounts) { account in
                    Text(account.name).tag(String?.some(account.id))
                }
            }
            .labelsHidden()
            .fixedSize()

            Toggle("À pointer", isOn: $onlyUncleared)
                .toggleStyle(.button)
            Toggle("Sans catégorie", isOn: $onlyUncategorized)
                .toggleStyle(.button)

            Spacer(minLength: 8)
            Text(countLabel(count))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func resetFilters() {
        kind = .all
        accountFilter = nil
        onlyUncleared = false
        onlyUncategorized = false
        query = ""
    }

    @ViewBuilder
    private func emptyState(_ filter: OperationFilter) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(filter.isNarrowed ? "Aucune opération ne correspond" : "Aucune opération sur cette période")
                .font(.headline)
            HStack(spacing: 10) {
                if filter.isNarrowed {
                    Button("Retirer les filtres") { resetFilters() }
                }
                if !showsEverything {
                    Button("Chercher dans tout l'historique") { showsEverything = true }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

/// Les opérations d'une journée, dans une carte : le jour, le solde du jour, puis les lignes.
private struct DayCard<Content: View>: View {
    var title: String
    var count: String
    var net: Double
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(count)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if abs(net) > 0.004 {
                    Text(Formats.signedEuros(net))
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

/// Une opération : pastille de nature, intitulé, catégorie et compte, montant, pointage.
private struct OperationRow: View {
    var flow: Flow
    var accountName: String?
    var isApart = false
    /// Ce que l'on a choisi de masquer.
    var columns = ColumnSet()
    var onOpen: () -> Void
    var onToggleCleared: () -> Void
    @State private var isHovered = false

    private var isRefund: Bool { PeriodSummary.isRefund(flow) }
    private var isUncategorized: Bool { !flow.isTransfer && flow.category == nil }

    private var tint: Color {
        if flow.isTransfer { return .gray }
        if flow.isIncome { return .green }
        guard let category = flow.category else { return .orange }
        return CategoryTint.color(for: category)
    }

    private var symbol: String? {
        if flow.isTransfer { return "arrow.left.arrow.right" }
        if isRefund { return "arrow.uturn.backward" }
        if flow.isIncome { return "arrow.down.left" }
        if flow.category == nil { return "questionmark" }
        return nil
    }

    private var categoryText: String {
        if flow.isTransfer {
            let direction = flow.isIncome ? "Virement reçu" : "Virement émis"
            guard let category = flow.category, category != "Virement" else { return direction }
            return direction + " · " + category
        }
        guard let category = flow.category else { return "Sans catégorie" }
        guard let subcategory = flow.subcategory else { return category }
        return category + " › " + subcategory
    }

    private var amountColor: Color {
        if flow.isTransfer { return .secondary }
        return flow.isIncome ? .green : .primary
    }

    private var badge: some View {
        ZStack {
            Circle().fill(tint.opacity(0.16))
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
            } else {
                Text(String((flow.category ?? "?").prefix(1)).uppercased())
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }

    private var main: some View {
        HStack(spacing: 12) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                Text(flow.title)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    // Une opération sans catégorie le dit toujours : c'est un signal, pas une colonne.
                    let showsCategory: Bool = columns.shows("category") || isUncategorized
                    if showsCategory {
                        Text(categoryText)
                            .foregroundStyle(isUncategorized ? Color.orange : Color.secondary)
                    }
                    if let accountName, columns.shows("account") {
                        if showsCategory { Text("·").foregroundStyle(.tertiary) }
                        Text(accountName).foregroundStyle(.secondary)
                    }
                    if isApart {
                        Text("· suivi à part").foregroundStyle(.tertiary)
                    }
                }
                .font(.caption)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if flow.extra["split"]?.text != nil {
                Image(systemName: "square.split.2x1")
                    .foregroundStyle(.secondary)
                    .help("Part d'une ventilation")
                    .accessibilityLabel("Part d'une ventilation")
            }
            if !flow.attachments.isEmpty {
                Image(systemName: "paperclip")
                    .foregroundStyle(.secondary)
                    .help(flow.attachments.joined(separator: ", "))
                    .accessibilityLabel("Pièces jointes : " + flow.attachments.joined(separator: ", "))
            }
            if let note = flow.note, !note.isEmpty {
                Image(systemName: "text.bubble")
                    .foregroundStyle(.secondary)
                    .help(note)
                    .accessibilityLabel("Note : " + note)
            }
            Text(Formats.signedEuros(flow.signedAmount))
                .monospacedDigit()
                .fontWeight(.medium)
                .foregroundStyle(amountColor)
        }
        .contentShape(Rectangle())
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) { main }
                .buttonStyle(.plain)
            Button(action: onToggleCleared) {
                Image(systemName: flow.cleared ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(flow.cleared ? Color.accentColor : Color.primary.opacity(0.25))
            }
            .buttonStyle(.plain)
            .help(flow.cleared ? "Pointée : cliquer pour dépointer" : "Cliquer pour pointer")
            .accessibilityLabel(flow.cleared ? "Pointée" : "À pointer")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(isHovered ? Color.primary.opacity(0.05) : Color.clear)
        .onHover { isHovered = $0 }
    }
}
