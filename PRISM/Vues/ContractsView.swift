//
//  ContractsView.swift
//  PRISM
//
//  L'échéancier des contrats : pour chacun, la prochaine échéance et la date
//  limite pour résilier ou renégocier, les plus pressants en premier.
//

import Foundation
import SwiftUI

struct ContractRequest: Identifiable {
    let id = UUID()
    var contract: Contract
    var isNew: Bool
}

struct ContractEntry: Identifiable {
    var contract: Contract
    var state: Contract.State
    var id: String { contract.id }
}

struct ContractsView: View {
    var store: DataStore
    var ledger: Ledger
    @State private var request: ContractRequest?

    private func newContract() {
        request = ContractRequest(contract: Contract(
            id: Identifiers.make("ct"), name: "", provider: nil, kind: "Assurance",
            end: Contract.addMonths(ledger.today, 12), notice: 2, period: 12, renews: true,
            amount: 0, recurrenceID: nil, doneFor: nil), isNew: true)
    }

    private func recurrence(of contract: Contract) -> Recurrence? {
        ledger.recurrences.first { $0.id == contract.recurrenceID }
    }

    var body: some View {
        let rows: [ContractEntry] = ledger.contracts
            .map { ContractEntry(contract: $0, state: $0.state(today: ledger.today)) }
            .sorted { lhs, rhs in
                let l = ContractsView.rank(lhs.state), r = ContractsView.rank(rhs.state)
                return l != r ? l < r : lhs.state.days < rhs.state.days
            }

        ScreenScroll {
            figures(rows)
            if rows.isEmpty {
                Card(title: "Aucun contrat") {
                    Text("Ajoutez-en un avec le bouton + : assurance, box, énergie, garantie… PRISM calcule le dernier jour pour résilier.")
                        .foregroundStyle(.secondary)
                }
            }
            SpanGrid(spacing: 12) {
                ForEach(rows) { row in
                    Button {
                        request = ContractRequest(contract: row.contract, isNew: false)
                    } label: {
                        ContractTile(contract: row.contract, state: row.state, recurrence: recurrence(of: row.contract))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { menu(row) }
                    .gridSpan(6)
                }
            }
        }
        .navigationTitle("Contrats")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: newContract) {
                    Label("Nouveau contrat", systemImage: "plus")
                }
            }
        }
        .sheet(item: $request) { request in
            ContractEditor(store: store, request: request, recurrences: ledger.recurrences.filter { $0.kind == .expense })
        }
    }

    private func figures(_ rows: [ContractEntry]) -> some View {
        let active: [ContractEntry] = rows.filter { $0.state.status != .ended }
        let yearly: Double = active.reduce(0) { $0 + (recurrence(of: $1.contract)?.monthlyAmount ?? 0) * 12 }
        let pressing: [ContractEntry] = rows.filter { $0.state.status == .urgent || $0.state.status == .soon }
        let next: ContractEntry? = active.min { $0.state.end < $1.state.end }
        let handled: Int = rows.filter { $0.state.status == .done }.count
        let yearlyNote: String = yearly > 0.004 ? Formats.euros(yearly) + " par an, charges fixes liées" : "en cours"
        let pressingNote: String = pressing.first.flatMap { $0.state.deadline }.map { "résiliable jusqu'au " + Formats.day($0) } ?? "rien à décider"
        return SpanGrid(spacing: 12) {
            KeyFigure(title: "Contrats suivis", value: String(active.count), note: yearlyNote).gridSpan(3)
            KeyFigure(title: "À décider", value: String(pressing.count), note: pressingNote,
                      color: pressing.contains { $0.state.status == .urgent } ? Color.red : (pressing.isEmpty ? Color.primary : Color.orange)).gridSpan(3)
            KeyFigure(title: "Prochaine échéance", value: next.map { Formats.day($0.state.end) } ?? "—", note: next?.contract.name ?? "aucune").gridSpan(3)
            KeyFigure(title: "Déjà traités", value: String(handled), note: "pour leur échéance en cours").gridSpan(3)
        }
    }

    @ViewBuilder
    private func menu(_ row: ContractEntry) -> some View {
        if row.state.status == .soon || row.state.status == .urgent {
            Button("Marquer comme traité pour cette échéance") {
                var copy = row.contract
                copy.doneFor = row.state.end
                save(copy)
            }
        }
        if row.state.status == .done {
            Button("Remettre à traiter") {
                var copy = row.contract
                copy.doneFor = nil
                save(copy)
            }
        }
        Button("Modifier…") { request = ContractRequest(contract: row.contract, isNew: false) }
        Button("Supprimer", role: .destructive) {
            store.update { $0.deleteRow(sheet: "Contracts", id: row.contract.id) }
        }
    }

    private func save(_ contract: Contract) {
        let now = ISO8601DateFormatter().string(from: Date())
        store.update { $0.saveContract(contract, now: now) }
    }

    /// Les contrats à traiter d'abord, les terminés en dernier.
    static func rank(_ state: Contract.State) -> Int {
        switch state.status {
        case .urgent: return 0
        case .soon: return 1
        case .fine: return 2
        case .done: return 3
        case .missed, .ending: return 4
        case .ended: return 5
        }
    }
}

/// Un contrat en carte : qui, combien, où l'on en est avant la date limite.
struct ContractTile: View {
    var contract: Contract
    var state: Contract.State
    var recurrence: Recurrence?

    private var amountText: String {
        if let recurrence {
            let rhythm: String = recurrence.step == 1 ? "par mois" : (recurrence.step == 3 ? "par trimestre" : "par an")
            return Formats.euros(recurrence.amount) + " " + rhythm
        }
        return contract.amount > 0.004 ? Formats.euros(contract.amount) : ""
    }

    private var statusText: String {
        let days: Int = state.days
        switch state.status {
        case .urgent: return days == 0 ? "dernier jour" : "plus que \(days) jour\(days > 1 ? "s" : "")"
        case .soon: return contract.isWarranty ? "fin dans \(days) jours" : "à décider dans \(days) jours"
        case .fine: return contract.isWarranty ? "sous garantie" : "rien à faire"
        case .done: return "traité"
        case .missed: return "reconduit"
        case .ending: return "prend fin"
        case .ended: return contract.isWarranty ? "garantie terminée" : "terminé"
        }
    }

    private var tone: Tone {
        switch state.status {
        case .urgent: return .bad
        case .soon: return .warn
        case .done: return .good
        default: return .neutral
        }
    }

    private var when: String {
        var text: String = "Échéance le " + Formats.day(state.end)
        if let deadline = state.deadline, contract.notice > 0 {
            text += " · résiliable jusqu'au " + Formats.day(deadline)
        }
        return text
    }

    /// Part de la période déjà écoulée avant la date limite.
    private var elapsed: Double {
        switch state.status {
        case .fine, .soon, .urgent:
            let span: Double = Double(max(1, contract.period)) * 30.4
            return max(0, min(1, 1 - Double(state.days) / span))
        default:
            return 1
        }
    }

    var body: some View {
        let who: String = contract.provider.map { $0 + " · " + contract.kind } ?? contract.kind
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconChip(symbol: contract.isWarranty ? "shield" : "doc.text", tone: tone == .neutral ? .accent : tone)
                VStack(alignment: .leading, spacing: 1) {
                    Text(contract.name).fontWeight(.semibold).lineLimit(1)
                    Text(who).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(amountText).monospacedDigit()
            }
            ThinBar(ratio: elapsed, color: tone == .neutral || tone == .good ? Color.accentColor : tone.color)
            HStack(spacing: 8) {
                Text(when).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Pill(text: statusText, tone: tone)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .contentShape(Rectangle())
        .opacity(state.status == .ended ? 0.6 : 1)
    }
}

struct ContractEditor: View {
    var store: DataStore
    var isNew: Bool
    var recurrences: [Recurrence]
    @State private var contract: Contract
    @State private var provider: String
    @State private var amount: String
    @State private var end: Date
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, request: ContractRequest, recurrences: [Recurrence]) {
        self.store = store
        self.isNew = request.isNew
        self.recurrences = recurrences
        let contract = request.contract
        _contract = State(initialValue: contract)
        _provider = State(initialValue: contract.provider ?? "")
        _amount = State(initialValue: contract.amount > 0 ? Formats.editable(contract.amount) : "")
        _end = State(initialValue: Formats.date(fromISO: contract.end) ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom", text: $contract.name, prompt: Text("ex. Assurance habitation"))
                    TextField("Fournisseur", text: $provider, prompt: Text("Facultatif"))
                    Picker("Nature", selection: $contract.kind) {
                        ForEach(Contract.kinds.contains(contract.kind) ? Contract.kinds : [contract.kind] + Contract.kinds, id: \.self) { kind in
                            Text(kind).tag(kind)
                        }
                    }
                }
                Section {
                    DatePicker(contract.isWarranty ? "Fin de la garantie" : "Prochaine échéance", selection: $end, displayedComponents: .date)
                    if !contract.isWarranty {
                        Stepper("Préavis : \(contract.notice) mois", value: $contract.notice, in: 0...24)
                        Stepper("Durée d'une période : \(contract.period) mois", value: $contract.period, in: 1...120)
                        Toggle("Reconduction tacite", isOn: $contract.renews)
                    }
                }
                if !contract.isWarranty {
                    Section {
                        Picker("Charge fixe liée", selection: $contract.recurrenceID) {
                            Text("Aucune").tag(String?.none)
                            ForEach(recurrences) { recurrence in
                                Text(recurrence.label + " (" + Formats.euros(recurrence.amount) + ")").tag(String?.some(recurrence.id))
                            }
                        }
                        if contract.recurrenceID == nil {
                            TextField("Montant (€)", text: $amount, prompt: Text("Facultatif"))
                        }
                    } footer: {
                        Text("Lié à une charge fixe, le contrat reprend son montant.")
                    }
                }
                if !isNew {
                    Section("Note") {
                        NoteLine(store: store, key: Database.noteKey("contract", contract.id))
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
            .navigationTitle(isNew ? "Nouveau contrat" : "Modifier le contrat")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 520)
    }

    private func save() {
        var ready = contract
        ready.name = contract.name.trimmingCharacters(in: .whitespaces)
        guard !ready.name.isEmpty else {
            problem = "Donnez un nom au contrat."
            return
        }
        let trimmedAmount = amount.trimmingCharacters(in: .whitespaces)
        guard let value = trimmedAmount.isEmpty ? 0 : Formats.amount(from: trimmedAmount), value >= 0 else {
            problem = "Montant non reconnu."
            return
        }
        let trimmedProvider = provider.trimmingCharacters(in: .whitespaces)
        ready.provider = trimmedProvider.isEmpty ? nil : trimmedProvider
        ready.amount = value
        ready.end = Formats.iso(from: end)
        // Une échéance modifiée n'est plus « traitée ».
        if ready.doneFor != nil, ready.end != contract.end { ready.doneFor = nil }
        let now = ISO8601DateFormatter().string(from: Date())
        if store.update({ $0.saveContract(ready, now: now) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}
