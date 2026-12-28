//
//  OperationEditor.swift
//  PRISM
//
//  La fiche d'une opération : création ou modification d'une dépense, d'un
//  revenu ou d'un virement entre deux comptes.
//

import Foundation
import SwiftUI

/// Ce que la fiche doit ouvrir. Un identifiant propre à chaque ouverture
/// garantit une fiche neuve à chaque fois.
struct EditorRequest: Identifiable {
    let id = UUID()
    var draft: OperationDraft
}

struct OperationEditor: View {
    var store: DataStore
    @State private var draft: OperationDraft
    @State private var amountText: String
    @State private var day: Date
    @State private var problem: String?
    @State private var isConfirmingDelete = false
    @State private var isSplitting = false
    /// Appelé une fois l'opération enregistrée (pas à l'annulation ni à la suppression).
    private let onSaved: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, draft: OperationDraft, onSaved: (() -> Void)? = nil) {
        self.store = store
        self.onSaved = onSaved
        _draft = State(initialValue: draft)
        _amountText = State(initialValue: Formats.editable(draft.amount))
        _day = State(initialValue: Formats.date(fromISO: draft.date) ?? Date())
    }

    private var accounts: [Account] { store.database?.accounts ?? [] }

    private var categoryNames: [String] {
        var names = store.database?.categoryNames(isIncome: draft.kind == .income) ?? []
        // Une catégorie absente du référentiel reste proposée tant que l'opération la porte.
        if let current = draft.category, !names.contains(current) {
            names.insert(current, at: 0)
        }
        return names
    }

    /// Objectifs rattachés au compte d'arrivée d'un virement.
    private var destinationGoals: [Goal] {
        guard draft.kind == .transfer, let destination = draft.destinationID else { return [] }
        return (store.database?.goals ?? []).filter { $0.accountID == destination }
    }

    private var isFromSpendingAccount: Bool { store.database?.isSpendingAccount(draft.accountID) ?? false }

    /// Les charges fixes que cette opération peut régler : les revenus attendus pour un revenu, les dépenses et
    /// virements programmés sinon. Les charges inactives ne sont proposées que si l'opération en règle déjà une.
    private var fixedCharges: [Recurrence] {
        let wantsIncome: Bool = draft.kind == .income
        let chosen: String? = draft.recurrenceID
        let all: [Recurrence] = store.ledger?.recurrences ?? []
        return all.filter { ($0.kind == .income) == wantsIncome && ($0.isActive || $0.id == chosen) }
            .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    /// Les périodes où l'opération peut compter : celle de sa date (ou de sa charge fixe), la précédente, la suivante.
    private var periodChoices: [(shift: Int?, title: String)] {
        guard let plan = store.database?.duePlan(today: Formats.todayISO()) else { return [(nil, "Celle de sa date")] }
        let own: Period = plan.engine.period(containing: Formats.iso(from: day))
        var shifts: [Int] = [-1, 1]
        if let chosen = draft.periodShift, chosen != 0, !shifts.contains(chosen) { shifts.append(chosen) }
        var choices: [(shift: Int?, title: String)] = [
            (nil, draft.recurrenceID == nil ? "Celle de sa date : " + own.label : "Celle de sa charge fixe")
        ]
        for shift in shifts.sorted() {
            let name: String = shift == -1 ? "La précédente" : (shift == 1 ? "La suivante" : (shift < 0 ? "\(-shift) périodes avant" : "\(shift) périodes après"))
            choices.append((shift, name + " : " + plan.period(own, movedBy: shift).label))
        }
        return choices
    }

    /// Le mois proposé pour ce salaire, en salaire calendaire ; nil si l'opération n'est pas un salaire.
    private var proposedPayMonth: String? {
        var probe = draft
        probe.payMonth = nil
        probe.date = Formats.iso(from: day)
        return store.database?.proposedPayMonth(for: probe)
    }

    private func payMonthBinding(_ proposed: String) -> Binding<String> {
        Binding(get: { draft.payMonth ?? proposed }, set: { draft.payMonth = $0 })
    }

    /// Le mois proposé, les trois précédents et les trois suivants (et le mois déjà choisi, s'il est plus loin).
    private func payMonthOptions(around proposed: String) -> [String] {
        var months: [String] = (-3...3).map { Dates.addMonths(proposed, $0) }
        if let chosen = draft.payMonth, !months.contains(chosen) { months.append(chosen) }
        return months.sorted()
    }

    private func monthTitle(_ month: String) -> String {
        Formats.monthLabel(month)
    }

    private func chargeTitle(_ recurrence: Recurrence) -> String {
        let name: String = recurrence.label.isEmpty ? (recurrence.category ?? "Charge fixe") : recurrence.label
        return name + " · " + Formats.euros(recurrence.amount)
    }

    /// Catégorie proposée d'après le libellé saisi.
    private var suggestion: CategorySuggestion? {
        store.database?.suggestion(label: draft.label, kind: draft.kind)
    }

    /// La proposition, tant qu'elle n'est pas déjà celle de l'opération.
    private var pendingSuggestion: CategorySuggestion? {
        guard let suggestion, suggestion.category != draft.category || suggestion.subcategory != draft.subcategory else { return nil }
        return suggestion
    }

    private func apply(_ suggestion: CategorySuggestion) {
        draft.category = suggestion.category
        draft.subcategory = suggestion.subcategory
    }

    private func suggestionNote(_ suggestion: CategorySuggestion) -> String {
        if suggestion.isRule { return "D'après une de vos règles de catégorisation." }
        return "D'après " + String(suggestion.count) + (suggestion.count > 1 ? " opérations au libellé proche." : " opération au libellé proche.")
    }

    private var taxCodes: [String] {
        var codes = TaxCase.all.map { $0.code }
        if let current = draft.taxCode, !codes.contains(current) { codes.insert(current, at: 0) }
        return codes
    }

    /// Dépenses des six mois précédents, sur lesquelles un remboursement peut porter.
    private var refundCandidates: [Flow] {
        let date = Formats.iso(from: day), limit = Dates.addDays(date, -183)
        let flows = (store.database?.flows ?? []).filter {
            !$0.isIncome && !$0.isTransfer && (($0.date >= limit && $0.date <= date) || $0.id == draft.refundOf)
        }
        return Array(flows.sorted { $0.date > $1.date }.prefix(80))
    }

    private var subcategoryNames: [String] {
        guard let category = draft.category else { return [] }
        var names = store.database?.subcategories(of: category, isIncome: draft.kind == .income) ?? []
        if let current = draft.subcategory, !names.contains(current) {
            names.insert(current, at: 0)
        }
        return names
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Nature", selection: $draft.kind) {
                        ForEach(OperationKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    // Changer la nature d'un virement existant reviendrait à le supprimer.
                    .disabled(draft.editingTransferID != nil)

                    TextField("Montant (€)", text: $amountText, prompt: Text("0,00"))
                    DatePicker("Date", selection: $day, displayedComponents: .date)
                    // Le libellé vient avant la catégorie : c'est lui qui permet de la proposer.
                    TextField("Libellé", text: $draft.label, prompt: Text(draft.kind == .transfer ? "Virement" : "ex. Lidl"))
                }

                Section {
                    Picker(draft.kind == .transfer ? "Depuis le compte" : "Compte", selection: $draft.accountID) {
                        if draft.accountID.isEmpty {
                            // Opération reçue de l'iPhone sans compte : il reste à le choisir.
                            Text("À choisir").tag("")
                        }
                        ForEach(accounts) { account in
                            Text(account.name).tag(account.id)
                        }
                    }
                    if draft.kind == .transfer {
                        Picker("Vers le compte", selection: $draft.destinationID) {
                            Text("Choisir…").tag(String?.none)
                            ForEach(accounts.filter { $0.id != draft.accountID }) { account in
                                Text(account.name).tag(String?.some(account.id))
                            }
                        }
                    }
                    if !destinationGoals.isEmpty {
                        Picker("Fait avancer l'objectif", selection: $draft.goalID) {
                            Text("Aucun").tag(String?.none)
                            ForEach(destinationGoals) { goal in
                                Text(goal.name).tag(String?.some(goal.id))
                            }
                        }
                    }
                } footer: {
                    if draft.kind == .transfer {
                        Text(isFromSpendingAccount ? "La catégorie est facultative. Si vous en choisissez une, la sortie du compte courant compte dans le budget comme une dépense ; l'arrivée sur l'autre compte reste neutre."
                             : "Virement depuis un compte d'épargne ou de placement : il n'entre pas dans le budget.")
                    }
                }

                if draft.kind != .transfer || isFromSpendingAccount {
                    Section {
                        if let suggestion = pendingSuggestion {
                            Button {
                                apply(suggestion)
                            } label: {
                                Label("Proposition : " + suggestion.title, systemImage: "wand.and.stars")
                            }
                            .help(suggestionNote(suggestion))
                        }
                        Picker(draft.kind == .transfer ? "Catégorie de budget" : "Catégorie", selection: $draft.category) {
                            Text(draft.kind == .transfer ? "Aucune : hors budget" : "Sans catégorie").tag(String?.none)
                            ForEach(categoryNames, id: \.self) { name in
                                Text(name).tag(String?.some(name))
                            }
                        }
                        if !subcategoryNames.isEmpty {
                            Picker("Sous-catégorie", selection: $draft.subcategory) {
                                Text("Aucune").tag(String?.none)
                                ForEach(subcategoryNames, id: \.self) { name in
                                    Text(name).tag(String?.some(name))
                                }
                            }
                        }
                    } footer: {
                        if let suggestion = pendingSuggestion {
                            Text(suggestionNote(suggestion))
                        }
                    }
                }

                if !fixedCharges.isEmpty || draft.recurrenceID != nil {
                    Section {
                        Picker("Règle la charge fixe", selection: $draft.recurrenceID) {
                            Text("Aucune").tag(String?.none)
                            ForEach(fixedCharges) { recurrence in
                                Text(chargeTitle(recurrence)).tag(Optional(recurrence.id))
                            }
                        }
                    } footer: {
                        Text("L'opération réglera l'échéance la plus proche de sa date, même si son montant ou son libellé diffèrent, et sortira des dépenses libres du budget. Son libellé est retenu : la prochaine opération au même libellé, sur le même compte, sera rattachée toute seule.")
                    }
                }

                Section {
                    TextField("Note", text: $draft.note, prompt: Text("Facultatif"))
                    Toggle("Pointée (vue sur le relevé)", isOn: $draft.cleared)
                }

                if draft.kind != .transfer {
                    Section {
                        Picker("Case de la déclaration", selection: $draft.taxCode) {
                            Text("Aucune").tag(String?.none)
                            ForEach(taxCodes, id: \.self) { code in
                                Text(TaxCase.find(code).map { code + " · " + $0.label } ?? code).tag(String?.some(code))
                            }
                        }
                        if draft.kind == .income, let proposed = proposedPayMonth {
                            Picker("Finance le mois", selection: payMonthBinding(proposed)) {
                                ForEach(payMonthOptions(around: proposed), id: \.self) { month in
                                    Text(monthTitle(month) + (month == proposed && draft.payMonth == nil ? " (proposé)" : "")).tag(month)
                                }
                            }
                        }
                        if proposedPayMonth == nil {
                            Picker("Compte dans la période", selection: $draft.periodShift) {
                                ForEach(periodChoices, id: \.shift) { choice in
                                    Text(choice.title).tag(choice.shift)
                                }
                            }
                            .help("Une opération compte dans la période de sa date. Vous pouvez la ranger dans la période voisine : sa date, elle, ne change pas.")
                        }
                        if draft.kind == .income {
                            Picker("Rembourse la dépense", selection: $draft.refundOf) {
                                Text("Aucune").tag(String?.none)
                                ForEach(refundCandidates) { flow in
                                    Text(Formats.day(flow.date) + " · " + flow.title + " · " + Formats.euros(flow.amount)).tag(String?.some(flow.id))
                                }
                            }
                        }
                        if draft.kind == .expense, draft.editingFlowID != nil {
                            Button("Ventiler en plusieurs postes…") { isSplitting = true }
                        }
                    } header: {
                        Text("Période, impôt et remboursement")
                    } footer: {
                        Text(draft.kind == .income ? "Un remboursement lié diminue la dépense d'origine dans le budget, au lieu de compter comme un revenu."
                             : "L'étiquette alimente le tableau des dépenses déclarables.")
                    }
                }

                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }

                if draft.isEditing {
                    Section {
                        Button("Supprimer l'opération…", role: .destructive) {
                            isConfirmingDelete = true
                        }
                    }
                }
            }
            .sheet(isPresented: $isSplitting) {
                if let flowID = draft.editingFlowID, let flow = store.database?.flow(id: flowID) {
                    SplitEditor(store: store, flow: flow) { dismiss() }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(draft.isEditing ? "Modifier l'opération" : "Nouvelle opération")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
            .onChange(of: draft.kind) {
                // Les catégories de revenu et de dépense ne sont pas les mêmes.
                if !categoryNames.contains(draft.category ?? "") {
                    draft.category = nil
                    draft.subcategory = nil
                }
                // Une charge fixe choisie pour une dépense ne vaut pas pour un revenu, et inversement.
                if let chosen = draft.recurrenceID, !fixedCharges.contains(where: { $0.id == chosen }) {
                    draft.recurrenceID = nil
                }
            }
            .onChange(of: draft.label) {
                // Une règle de catégorisation s'applique d'elle-même tant qu'aucune catégorie n'est choisie.
                if draft.category == nil, let suggestion, suggestion.isRule { apply(suggestion) }
            }
            .onChange(of: draft.category) {
                if let sub = draft.subcategory, !subcategoryNames.contains(sub) {
                    draft.subcategory = nil
                }
            }
            .onChange(of: draft.accountID) {
                if draft.destinationID == draft.accountID {
                    draft.destinationID = nil
                }
            }
            .confirmationDialog("Supprimer cette opération ?", isPresented: $isConfirmingDelete) {
                Button("Supprimer", role: .destructive) { delete() }
                Button("Annuler", role: .cancel) { }
            } message: {
                Text(draft.kind == .transfer ? "Les deux écritures du virement seront supprimées." : "Cette action est définitive.")
            }
        }
        .frame(minWidth: 460, minHeight: 520)
    }

    private func save() {
        guard let amount = Formats.amount(from: amountText), amount > 0 else {
            problem = "Indiquez un montant supérieur à zéro."
            return
        }
        var ready = draft
        ready.amount = amount
        ready.date = Formats.iso(from: day)
        if let database = store.database, let message = ready.validationError(in: database) {
            problem = message
            return
        }
        let now = ISO8601DateFormatter().string(from: Date())
        // Un objectif qui n'est pas celui du compte d'arrivée n'est pas retenu.
        if !destinationGoals.contains(where: { $0.id == ready.goalID }) { ready.goalID = nil }
        // Un salaire enregistré depuis cette fenêtre a son mois sous les yeux : le mois affiché est confirmé.
        if ready.kind == .income, ready.payMonth == nil { ready.payMonth = store.database?.proposedPayMonth(for: ready) }
        if store.update({ try $0.save(ready, now: now) }) {
            onSaved?()
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }

    private func delete() {
        guard let database = store.database else { return }
        let target: Flow?
        if let transferID = draft.editingTransferID {
            let pair = database.transferPair(transferID)
            target = pair.out ?? pair.into
        } else if let flowID = draft.editingFlowID {
            target = database.flow(id: flowID)
        } else {
            target = nil
        }
        guard let target else {
            dismiss()
            return
        }
        if store.update({ try $0.requireUnlocked([target.date]); try $0.requireCountedUnlocked(target); $0.delete(target) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Suppression impossible."
        }
    }
}

/// Ventilation d'une dépense en plusieurs postes.
struct SplitEditor: View {
    var store: DataStore
    var flow: Flow
    var onDone: () -> Void
    @State private var parts: [SplitPart]
    @State private var amounts: [String]
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, flow: Flow, onDone: @escaping () -> Void) {
        self.store = store
        self.flow = flow
        self.onDone = onDone
        _parts = State(initialValue: [SplitPart(id: 0, category: flow.category, subcategory: flow.subcategory, amount: 0),
                                      SplitPart(id: 1, category: nil, subcategory: nil, amount: 0)])
        _amounts = State(initialValue: ["", ""])
    }

    private var categoryNames: [String] { store.database?.categoryNames(isIncome: flow.isIncome) ?? [] }

    private var assigned: Double {
        amounts.reduce(0) { $0 + (Formats.amount(from: $1.trimmingCharacters(in: .whitespaces)) ?? 0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(flow.title, value: Formats.euros(flow.amount))
                    LabeledContent("Reste à répartir", value: Formats.euros(flow.amount - assigned))
                }
                ForEach(parts.indices, id: \.self) { index in
                    Section("Part \(index + 1)") {
                        Picker("Catégorie", selection: $parts[index].category) {
                            Text("Sans catégorie").tag(String?.none)
                            ForEach(categoryNames, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                        let subs = parts[index].category.map { store.database?.subcategories(of: $0, isIncome: flow.isIncome) ?? [] } ?? []
                        if !subs.isEmpty {
                            Picker("Sous-catégorie", selection: $parts[index].subcategory) {
                                Text("Aucune").tag(String?.none)
                                ForEach(subs, id: \.self) { Text($0).tag(String?.some($0)) }
                            }
                        }
                        TextField("Montant (€)", text: $amounts[index], prompt: Text("0,00"))
                    }
                }
                Section {
                    Button("Ajouter une part") {
                        parts.append(SplitPart(id: parts.count, category: nil, subcategory: nil, amount: 0))
                        amounts.append("")
                    }
                    Button("Mettre le reste sur la dernière part") {
                        let others = amounts.dropLast().reduce(0) { $0 + (Formats.amount(from: $1.trimmingCharacters(in: .whitespaces)) ?? 0) }
                        amounts[amounts.count - 1] = Formats.editable(max(0, flow.amount - others))
                    }
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Ventiler l'opération")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Ventiler") { save() } }
            }
        }
        .frame(minWidth: 460, minHeight: 560)
    }

    private func save() {
        var ready: [SplitPart] = []
        for (index, part) in parts.enumerated() {
            let text = amounts[index].trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            guard let amount = Formats.amount(from: text), amount > 0 else {
                problem = "Montant non reconnu : « " + text + " »."
                return
            }
            var copy = part
            copy.amount = amount
            if let category = copy.category, let sub = copy.subcategory,
               !(store.database?.subcategories(of: category, isIncome: flow.isIncome) ?? []).contains(sub) {
                copy.subcategory = nil
            }
            if copy.category == nil { copy.subcategory = nil }
            ready.append(copy)
        }
        let now = ISO8601DateFormatter().string(from: Date()), id = flow.id
        if store.update({ try $0.split(flowID: id, parts: ready, now: now) }) {
            dismiss()
            onDone()
        } else {
            problem = store.errorMessage ?? "Ventilation impossible."
        }
    }
}
