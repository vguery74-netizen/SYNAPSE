//
//  SharingView.swift
//  PRISM
//
//  Répartition des charges du couple pour un mois : qui doit combien, bloc par
//  bloc, ce que chacun verse au compte commun et ce qu'il lui reste.
//

import Foundation
import SwiftUI

struct SharingLineRequest: Identifiable {
    let id = UUID()
    var blockID: String
    var line: SharingData.Line
    var isNew: Bool
}

struct SharingBlockRequest: Identifiable {
    let id = UUID()
    var block: SharingData.Block
    var isNew: Bool
}

struct SharingView: View {
    var store: DataStore
    var ledger: Ledger
    @State private var month: String?
    @State private var lineRequest: SharingLineRequest?
    @State private var blockRequest: SharingBlockRequest?
    @State private var isEditingPeople = false
    /// Mois dont on crée l'opération du versement au compte commun.
    @State private var paymentRequest: JointPaymentRequest?

    var body: some View {
        let shown = month ?? ledger.currentMonth
        let version = ledger.sharing(month: shown)
        let data = version.data
        let result = SharingResult(data)
        let proposal = ledger.sharingIncomeProposal(month: shown)

        ScreenScroll {
            if let proposal {
                IncomeProposalBanner(proposal: proposal, name: data.first.name, month: shown,
                                     onAccept: { change(shown, data) { $0.first.income = proposal.amount } },
                                     onDecline: { store.update { $0.setMeta(SharingIncomeProposal.metaKey, .string(proposal.key)) } })
                    .padding(14)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            Card(title: Formats.monthLabel(shown).capitalized) {
                HStack(spacing: 8) {
                    Button { month = Dates.addMonths(shown, -1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Mois précédent")
                    Button { month = Dates.addMonths(shown, 1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Mois suivant")
                    if month != nil {
                        Button("Ce mois-ci") { month = nil }
                    }
                    Button("Prénoms et revenus…") { isEditingPeople = true }
                }
                .buttonStyle(.borderless)
            } content: {
                HStack(alignment: .top, spacing: 12) {
                    PersonTile(name: data.first.name, income: data.first.income, share: result.first, left: result.firstLeft,
                               toJoint: result.firstToJoint, tone: .accent)
                    PersonTile(name: data.second.name, income: data.second.income, share: result.second, left: result.secondLeft,
                               toJoint: result.secondToJoint, tone: .neutral)
                }
                KeyBar(firstName: data.first.name, secondName: data.second.name, key: result.firstKey)
                JointPaymentBar(name: data.first.name, amount: result.firstToJoint,
                                existing: store.database?.jointPaymentFlows(month: shown) ?? [],
                                onCreate: { paymentRequest = JointPaymentRequest(month: shown) })
                if result.isDegraded {
                    Label("Revenus non renseignés : le prorata est remplacé par un partage à 50 / 50.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                if abs(result.betweenPartners) > 0.004 {
                    let who: String = result.betweenPartners > 0 ? data.first.name + " rembourse " + data.second.name
                                                                 : data.second.name + " rembourse " + data.first.name
                    CompactRow(title: who, detail: "pour ce que l'un a payé à la place de l'autre", amount: Formats.euros(abs(result.betweenPartners)))
                }
                if !version.isOwn {
                    Text(version.source.map { "Répartition reconduite depuis " + Formats.monthLabel($0) + ". Une modification ne vaudra qu'à partir du mois affiché." }
                         ?? "Aucune répartition enregistrée : commencez par les revenus, puis ajoutez un bloc de charges.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(result.blocks) { share in
                Card(title: share.block.name) {
                    HStack(spacing: 8) {
                        Pill(text: data.modeLabel(share.block.mode), tone: .accent)
                        Button("Ajouter une ligne…") {
                            lineRequest = SharingLineRequest(blockID: share.block.id,
                                line: SharingData.Line(id: Identifiers.make("sl"), label: "", amount: 0, first: 0, second: 0, account: "joint"), isNew: true)
                        }
                        Button("Modifier le bloc…") { blockRequest = SharingBlockRequest(block: share.block, isNew: false) }
                    }
                    .buttonStyle(.borderless)
                } content: {
                    HStack {
                        Spacer()
                        Text(data.first.name).frame(width: 110, alignment: .trailing)
                        Text(data.second.name).frame(width: 110, alignment: .trailing)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    ForEach(share.lines) { line in
                        Divider()
                        Button {
                            lineRequest = SharingLineRequest(blockID: share.block.id, line: line.line, isNew: false)
                        } label: {
                            PairRow(title: line.line.label.isEmpty ? "Sans libellé" : line.line.label,
                                    detail: Formats.euros(line.amount) + " · payé par : " + data.accountLabel(line.line.account),
                                    first: line.first, second: line.second)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Supprimer la ligne", role: .destructive) {
                                change(shown, data) { copy in
                                    if let index = copy.blocks.firstIndex(where: { $0.id == share.block.id }) {
                                        copy.blocks[index].lines.removeAll { $0.id == line.line.id }
                                    }
                                }
                            }
                        }
                    }
                    Divider()
                    PairRow(title: "Total du bloc", detail: Formats.euros(share.total), first: share.first, second: share.second, isEmphasized: true)
                    if share.isCapped {
                        Text("L'écart de revenus dépasse le montant du bloc : les restes à vivre se rapprochent sans se rejoindre.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if result.blocks.isEmpty {
                Card(title: "Aucun bloc de charges") {
                    Text("Un bloc regroupe des charges partagées selon la même règle : au prorata des revenus, moitié chacun, ou autrement. Ajoutez-en un avec le bouton +.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    blockRequest = SharingBlockRequest(
                        block: SharingData.Block(id: Identifiers.make("sb"), name: "", mode: "prorata", usesGrossIncome: false, lines: []),
                        isNew: true)
                } label: {
                    Label("Nouveau bloc de charges", systemImage: "plus")
                }
            }
        }
        .navigationTitle("Répartition du couple")
        .sheet(item: $paymentRequest) { request in
            JointPaymentSheet(store: store, ledger: ledger, month: request.month)
        }
        .sheet(item: $lineRequest) { request in
            SharingLineEditor(request: request, data: data, categories: store.database?.categoryNames(isIncome: false) ?? []) { line in
                change(shown, data) { copy in
                    guard let index = copy.blocks.firstIndex(where: { $0.id == request.blockID }) else { return }
                    if let position = copy.blocks[index].lines.firstIndex(where: { $0.id == line.id }) {
                        copy.blocks[index].lines[position] = line
                    } else {
                        copy.blocks[index].lines.append(line)
                    }
                }
            }
        }
        .sheet(item: $blockRequest) { request in
            SharingBlockEditor(request: request, data: data) { block in
                change(shown, data) { copy in
                    if let block {
                        if let index = copy.blocks.firstIndex(where: { $0.id == block.id }) {
                            copy.blocks[index] = block
                        } else {
                            copy.blocks.append(block)
                        }
                    } else {
                        copy.blocks.removeAll { $0.id == request.block.id }
                    }
                }
            }
        }
        .sheet(isPresented: $isEditingPeople) {
            SharingPeopleEditor(data: data) { first, second in
                change(shown, data) { copy in
                    copy.first = first
                    copy.second = second
                }
            }
        }
    }

    /// Modifie la répartition du mois affiché. Un mois hérité devient une copie : le passé ne change pas.
    private func change(_ month: String, _ data: SharingData, _ edit: (inout SharingData) -> Void) {
        var copy = data
        edit(&copy)
        let now = ISO8601DateFormatter().string(from: Date())
        store.update { $0.saveSharing(month: month, data: copy, now: now) }
    }
}

/// Une ligne à deux montants : un par personne.
struct PairRow: View {
    var title: String
    var detail: String?
    var first: Double
    var second: Double
    var isEmphasized = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .fontWeight(isEmphasized ? .semibold : .regular)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Text(Formats.euros(first))
                .frame(width: 110, alignment: .trailing)
            Text(Formats.euros(second))
                .frame(width: 110, alignment: .trailing)
        }
        .monospacedDigit()
        .fontWeight(isEmphasized ? .semibold : .regular)
    }
}

/// Une personne du couple : ses revenus, sa part des charges, ce qui lui reste, ce qu'elle verse.
struct PersonTile: View {
    var name: String
    var income: Double
    var share: Double
    var left: Double
    var toJoint: Double
    var tone: Tone

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                IconChip(symbol: "person", tone: tone)
                Text(name).font(.headline)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Formats.euros(left)).font(.title2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(left < -0.004 ? Color.red : Color.primary)
                Text("de reste à vivre").font(.callout).foregroundStyle(.secondary)
            }
            CompactRow(title: "Revenus du mois", detail: "", amount: Formats.euros(income))
            CompactRow(title: "Part des charges", detail: "", amount: Formats.euros(share))
            CompactRow(title: "Verse au compte commun", detail: "", amount: Formats.euros(toJoint))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }
}

/// Le versement au compte commun du mois : son montant, s'il est déjà saisi, et le bouton qui crée l'opération.
struct JointPaymentBar: View {
    var name: String
    var amount: Double
    /// Opérations déjà créées pour ce mois.
    var existing: [Flow]
    var onCreate: () -> Void

    var body: some View {
        let done: Double = existing.reduce(0) { $0 + $1.amount }
        let isDone: Bool = !existing.isEmpty
        let isCurrent: Bool = isDone && abs(done - amount) < 0.005
        let when: String = existing.first.map { Formats.day($0.date) } ?? ""
        let created: String = "Opération de " + Formats.euros(done) + " créée, datée du " + when
        let ending: String = isCurrent ? "." : " : le montant a changé depuis."
        let todo: String = "Crée la dépense de " + name + ", avec une sous-ligne par charge ci-dessous."
        let detail: String = isDone ? created + ending : todo
        HStack(spacing: 10) {
            IconChip(symbol: isDone ? "checkmark" : "arrow.up.right", tone: isDone ? (isCurrent ? .good : .warn) : .accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Versement au compte commun : " + Formats.euros(amount)).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(isDone ? "Mettre à jour l'opération…" : "Créer l'opération…", action: onCreate)
                .disabled(amount < 0.005)
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// La clé de prorata : une barre partagée entre les deux.
struct KeyBar: View {
    var firstName: String
    var secondName: String
    /// Part de la première personne, de 0 à 1.
    var key: Double

    var body: some View {
        let first: Int = Int((key * 100).rounded())
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(firstName + " \(first) %").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("clé de prorata").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(secondName + " \(100 - first) %").font(.caption).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    Capsule().fill(Color.accentColor).frame(width: max(0, proxy.size.width * max(0, min(1, key)) - 1))
                    Capsule().fill(Color.secondary.opacity(0.45))
                }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
    }
}

struct SharingPeopleEditor: View {
    var onSave: (SharingData.Person, SharingData.Person) -> Void
    @State private var firstName: String
    @State private var secondName: String
    @State private var firstIncome: String
    @State private var secondIncome: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(data: SharingData, onSave: @escaping (SharingData.Person, SharingData.Person) -> Void) {
        self.onSave = onSave
        _firstName = State(initialValue: data.first.name)
        _secondName = State(initialValue: data.second.name)
        _firstIncome = State(initialValue: data.first.income > 0 ? Formats.editable(data.first.income) : "")
        _secondIncome = State(initialValue: data.second.income > 0 ? Formats.editable(data.second.income) : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Personne 1") {
                    TextField("Prénom", text: $firstName)
                    TextField("Revenu du mois (€)", text: $firstIncome, prompt: Text("0,00"))
                }
                Section("Personne 2") {
                    TextField("Prénom", text: $secondName)
                    TextField("Revenu du mois (€)", text: $secondIncome, prompt: Text("0,00"))
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Prénoms et revenus")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
        }
        .frame(minWidth: 400, minHeight: 360)
    }

    private func save() {
        let one = firstIncome.trimmingCharacters(in: .whitespaces), two = secondIncome.trimmingCharacters(in: .whitespaces)
        guard let income1 = one.isEmpty ? 0 : Formats.amount(from: one), let income2 = two.isEmpty ? 0 : Formats.amount(from: two),
              income1 >= 0, income2 >= 0 else {
            problem = "Revenu non reconnu."
            return
        }
        let name1 = firstName.trimmingCharacters(in: .whitespaces), name2 = secondName.trimmingCharacters(in: .whitespaces)
        onSave(SharingData.Person(name: name1.isEmpty ? "Personne 1" : name1, income: income1),
               SharingData.Person(name: name2.isEmpty ? "Personne 2" : name2, income: income2))
        dismiss()
    }
}

struct SharingBlockEditor: View {
    var data: SharingData
    var isNew: Bool
    /// nil = supprimer le bloc.
    var onSave: (SharingData.Block?) -> Void
    @State private var block: SharingData.Block
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(request: SharingBlockRequest, data: SharingData, onSave: @escaping (SharingData.Block?) -> Void) {
        self.data = data
        self.isNew = request.isNew
        self.onSave = onSave
        _block = State(initialValue: request.block)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom du bloc", text: $block.name, prompt: Text("ex. Logement"))
                    Picker("Partage", selection: $block.mode) {
                        ForEach(SharingData.modes, id: \.self) { mode in
                            Text(data.modeLabel(mode)).tag(mode)
                        }
                    }
                    if block.mode == "prorata" {
                        Picker("Prorata calculé sur", selection: $block.usesGrossIncome) {
                            Text("Les revenus après montants fixes").tag(false)
                            Text("Les revenus bruts").tag(true)
                        }
                    }
                } footer: {
                    Text(block.mode == "fixed" ? "Chaque ligne porte un montant par personne ; ces montants sont retirés des revenus avant le calcul du prorata."
                         : (block.mode == "equalize" ? "Le bloc est partagé de façon que chacun garde le même reste après lui. L'ordre des blocs compte." : ""))
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                if !isNew {
                    Section {
                        Button("Supprimer le bloc et ses lignes", role: .destructive) {
                            onSave(nil)
                            dismiss()
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "Nouveau bloc" : "Modifier le bloc")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        var ready = block
                        ready.name = block.name.trimmingCharacters(in: .whitespaces)
                        if ready.name.isEmpty {
                            problem = "Donnez un nom au bloc."
                        } else {
                            onSave(ready)
                            dismiss()
                        }
                    }
                }
            }
        }
        .frame(minWidth: 440, minHeight: 340)
    }
}

struct SharingLineEditor: View {
    var data: SharingData
    var isFixed: Bool
    var isNew: Bool
    /// Catégories de dépense, pour ventiler le versement au compte commun.
    var categories: [String]
    var onSave: (SharingData.Line) -> Void
    @State private var line: SharingData.Line
    @State private var amount: String
    @State private var first: String
    @State private var second: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(request: SharingLineRequest, data: SharingData, categories: [String] = [], onSave: @escaping (SharingData.Line) -> Void) {
        self.data = data
        self.categories = categories
        self.isNew = request.isNew
        self.isFixed = data.blocks.first { $0.id == request.blockID }?.mode == "fixed"
        self.onSave = onSave
        _line = State(initialValue: request.line)
        _amount = State(initialValue: request.line.amount > 0 ? Formats.editable(request.line.amount) : "")
        _first = State(initialValue: request.line.first > 0 ? Formats.editable(request.line.first) : "")
        _second = State(initialValue: request.line.second > 0 ? Formats.editable(request.line.second) : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Libellé", text: $line.label, prompt: Text("ex. Loyer"))
                    if isFixed {
                        TextField("Part de " + data.first.name + " (€)", text: $first, prompt: Text("0,00"))
                        TextField("Part de " + data.second.name + " (€)", text: $second, prompt: Text("0,00"))
                    } else {
                        TextField("Montant du mois (€)", text: $amount, prompt: Text("0,00"))
                    }
                    Picker("Payé par", selection: $line.account) {
                        Text("Compte commun").tag("joint")
                        Text(data.first.name).tag("p1")
                        Text(data.second.name).tag("p2")
                    }
                }
                if !categories.isEmpty {
                    Section {
                        Picker("Catégorie de budget", selection: $line.category) {
                            Text("Deviner d'après le libellé").tag(String?.none)
                            ForEach(categories, id: \.self) { name in
                                Text(name).tag(String?.some(name))
                            }
                        }
                        .onChange(of: line.category) { _, _ in line.subcategory = nil }
                    } footer: {
                        Text("Sert à ventiler l'opération du versement au compte commun : la part de cette charge ira dans cette catégorie.")
                    }
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "Nouvelle ligne" : "Modifier la ligne")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
        }
        .frame(minWidth: 420, minHeight: 320)
    }

    private func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        guard let value = Formats.amount(from: trimmed), value >= 0 else { return nil }
        return value
    }

    private func save() {
        guard let total = parse(amount), let one = parse(first), let two = parse(second) else {
            problem = "Montant non reconnu."
            return
        }
        var ready = line
        ready.label = line.label.trimmingCharacters(in: .whitespaces)
        if isFixed {
            ready.first = one
            ready.second = two
        } else {
            ready.amount = total
        }
        onSave(ready)
        dismiss()
    }
}

/// Proposition de reprendre le net de la dernière fiche de paie : on l'accepte ou on garde le revenu actuel.
struct IncomeProposalBanner: View {
    var proposal: SharingIncomeProposal
    var name: String
    var month: String
    var onAccept: () -> Void
    var onDecline: () -> Void

    private var title: String {
        let slip: String = Formats.monthLabel(proposal.payslipMonth)
        return "Fiche de paie de " + slip + " : " + Formats.euros(proposal.amount) + " net à payer"
    }

    private var detail: String {
        let current: String = Formats.euros(proposal.current)
        let start: String = Formats.monthLabel(month)
        return "La répartition retient " + current + " pour " + name + ". Reprendre le montant de la fiche recalcule les parts à partir de " + start + "."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "eurosign.circle")
                .font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button("Mettre à jour le revenu", action: onAccept)
                    .buttonStyle(.borderedProminent)
                Button("Garder " + Formats.euros(proposal.current), action: onDecline)
            }
        }
        .padding(.vertical, 4)
    }
}
