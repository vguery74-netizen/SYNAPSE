//
//  RecurringView.swift
//  PRISM
//
//  Les charges fixes : ce qui revient chaque mois, trimestre ou année, avec la
//  prochaine échéance, le coût annuel des abonnements, les hausses de tarif
//  repérées et les charges qui ne passent plus.
//

import Foundation
import SwiftUI

struct RecurrenceRequest: Identifiable {
    let id = UUID()
    var recurrence: Recurrence
    var isNew: Bool
}

struct RecurringView: View {
    var store: DataStore
    var ledger: Ledger
    /// Ouvre l'écran Opérations sur les paiements d'une charge fixe.
    var openOperations: (OperationFocus) -> Void = { _ in }
    @State private var request: RecurrenceRequest?
    @State private var operation: EditorRequest?
    @State private var linking: LinkRequest?

    private func rows(_ kind: Recurrence.Kind) -> [Recurrence] {
        ledger.recurrences
            .filter { $0.kind == kind && $0.isActive }
            .sorted { $0.monthlyAmount != $1.monthlyAmount ? $0.monthlyAmount > $1.monthlyAmount : $0.label < $1.label }
    }

    private func newCharge() {
        let account = ledger.cashAccounts.first?.id ?? ledger.accounts.first?.id
        request = RecurrenceRequest(recurrence: Recurrence(
            id: Identifiers.make("rc"), kind: .expense, amount: 0, label: "", category: nil, subcategory: nil,
            accountID: account, destinationID: nil, frequency: "monthly", day: 1,
            start: Dates.month(of: ledger.today), end: nil, isActive: true), isNew: true)
    }

    private func edit(_ recurrence: Recurrence) {
        request = RecurrenceRequest(recurrence: recurrence, isNew: false)
    }

    var body: some View {
        let period: Period = ledger.periods.current
        let schedule: FixedSchedule = ledger.schedule(of: period)
        let stripTitle: String = period.mode == .calendar ? Formats.monthLabel(schedule.month).capitalized + ", jour par jour"
            : period.label.prefix(1).uppercased() + String(period.label.dropFirst())
        let inactive: [Recurrence] = ledger.recurrences.filter { !$0.isActive }.sorted { $0.label < $1.label }
        let subscriptions: [Subscription] = ledger.subscriptions
        let moved: [Subscription] = subscriptions.filter { abs($0.change?.difference ?? 0) > 0.004 || $0.isStale }

        ScreenScroll {
            figures(schedule)
            if ledger.recurrences.isEmpty {
                Card(title: "Aucune charge fixe") {
                    Text("Loyer, abonnements, salaire, épargne programmée : ajoutez ce qui revient chaque mois avec le bouton +.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Card(title: stripTitle) {
                    Text("aujourd'hui en surbrillance").font(.caption).foregroundStyle(.secondary)
                } content: {
                    MonthStrip(schedule: schedule, today: ledger.today)
                }
                if !schedule.entries(.waiting).isEmpty {
                    BookingBar(store: store, entries: schedule.entries(.waiting), today: ledger.today)
                }
                SpanGrid(spacing: 14) {
                    dueCard("À venir et en attente", schedule.pending, empty: "Plus rien à régler sur cette période.").gridSpan(6)
                    dueCard("Passées sur cette période", schedule.entries(.paid), empty: "Aucune échéance reconnue pour l'instant.").gridSpan(6)
                }
                if !moved.isEmpty {
                    Card(title: "Abonnements : ce qui a bougé") {
                        Text("d'après vos prélèvements réels").font(.caption).foregroundStyle(.secondary)
                    } content: {
                        VStack(spacing: 0) {
                            ForEach(moved) { subscription in
                                if subscription.id != moved.first?.id { Divider() }
                                Button {
                                    edit(subscription.recurrence)
                                } label: {
                                    MovedRow(subscription: subscription)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                all("Dépenses", rows(.expense), symbol: "arrow.up.right")
                all("Épargne programmée", rows(.transfer), symbol: "banknote")
                all("Revenus", rows(.income), symbol: "arrow.down.left")
                all("Inactives", inactive, symbol: "pause")
                Text("Clic droit sur une charge fixe : voir ses opérations dans l'écran Opérations, saisir celle du mois, la modifier.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Charges fixes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: newCharge) {
                    Label("Nouvelle charge fixe", systemImage: "plus")
                }
            }
        }
        .sheet(item: $request) { request in
            RecurrenceEditor(store: store, request: request)
        }
        .sheet(item: $linking) { request in
            LinkSheet(store: store, ledger: ledger, request: request)
        }
        .sheet(item: $operation) { request in
            OperationEditor(store: store, draft: request.draft)
        }
    }

    private func figures(_ schedule: FixedSchedule) -> some View {
        let monthly: Double = rows(.expense).reduce(0) { $0 + $1.monthlyAmount }
        let saved: Double = rows(.transfer).reduce(0) { $0 + $1.monthlyAmount }
        let paid: Int = schedule.entries(.paid).count
        let upcoming: Int = schedule.entries(.upcoming).count
        let waiting: [FixedSchedule.Entry] = schedule.entries(.waiting)
        let monthlyNote: String = saved > 0.004 ? "plus " + Formats.euros(saved) + " d'épargne programmée" : "trimestriel et annuel lissés"
        let waitingNote: String = waiting.first.map { ($0.recurrence.label.isEmpty ? "échéance" : $0.recurrence.label) + ", depuis le " + Formats.day($0.date) } ?? "rien en retard"
        return SpanGrid(spacing: 12) {
            KeyFigure(title: "Dépenses fixes par mois", value: Formats.euros(monthly), note: monthlyNote).gridSpan(3)
            KeyFigure(title: "Déjà passées", value: "\(paid) sur \(schedule.entries.count)", note: "échéances de la période",
                      color: paid > 0 ? Color.green : Color.primary).gridSpan(3)
            KeyFigure(title: "À venir", value: String(upcoming), note: Formats.euros(schedule.outflow(.upcoming)) + " à sortir d'ici la fin de la période").gridSpan(3)
            KeyFigure(title: "En attente", value: String(waiting.count), note: waitingNote,
                      color: waiting.isEmpty ? Color.primary : Color.orange).gridSpan(3)
        }
    }

    private func dueCard(_ title: String, _ entries: [FixedSchedule.Entry], empty: String) -> some View {
        let count: String = entries.count == 1 ? "1 échéance" : "\(entries.count) échéances"
        return Card(title: title) {
            Text(count).font(.caption).foregroundStyle(.secondary)
        } content: {
            if entries.isEmpty {
                Text(empty).font(.callout).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    if entry.id != entries.first?.id { Divider() }
                    Button {
                        edit(entry.recurrence)
                    } label: {
                        DueRow(entry: entry)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if entry.status != .paid {
                            Button("Rattacher une opération…") { linking = LinkRequest(recurrence: entry.recurrence, due: entry.date) }
                        } else if !linkedFlows(entry).isEmpty {
                            Button("Détacher l'opération rattachée") {
                                let ids: [String] = linkedFlows(entry)
                                store.update { database in
                                    for id in ids { database.linkFlow(id, toRecurrence: nil, wholeSplit: false) }
                                }
                            }
                        }
                        menu(entry.recurrence)
                    }
                    if entry.status == .waiting {
                        HStack {
                            Spacer()
                            Button("Déjà payée ? Rattacher une opération…") { linking = LinkRequest(recurrence: entry.recurrence, due: entry.date) }
                                .buttonStyle(.link)
                                .font(.caption)
                        }
                        .padding(.bottom, 5)
                    }
                }
            }
        }
    }

    /// Opérations rattachées à la main à cette charge fixe, autour de son échéance.
    private func linkedFlows(_ entry: FixedSchedule.Entry) -> [String] {
        ledger.flows.filter { $0.extra["rec"]?.text == entry.recurrence.id && abs(Dates.daysBetween($0.date, entry.date)) <= 31 }.map { $0.id }
    }

    @ViewBuilder
    private func menu(_ recurrence: Recurrence) -> some View {
        Button("Saisir l'opération de cette période…") { book(recurrence) }
        Button("Voir ses opérations") { openOperations(.recurrence(recurrence, matching: ledger.matching)) }
        Button("Modifier…") { edit(recurrence) }
        if recurrence.isActive {
            Button("Désactiver") {
                var copy = recurrence
                copy.isActive = false
                store.update { $0.saveRecurrence(copy) }
            }
        }
    }

    /// Prépare l'opération d'une échéance : il ne reste qu'à vérifier et enregistrer.
    private func book(_ recurrence: Recurrence) {
        guard let account = recurrence.accountID ?? ledger.accounts.first?.id else { return }
        let kind: OperationKind = recurrence.kind == .transfer ? .transfer : (recurrence.kind == .income ? .income : .expense)
        // L'échéance de la période en cours, à défaut celle du mois civil.
        let entry: FixedSchedule.Entry? = ledger.schedule(of: ledger.periods.current).entries.first { $0.recurrence.id == recurrence.id && $0.status != .paid }
        let due = entry?.date ?? recurrence.dueDate(in: Dates.month(of: ledger.today)) ?? ledger.today
        var draft = OperationDraft(kind: kind, date: min(due, ledger.today), accountID: account)
        draft.amount = recurrence.amount
        draft.label = recurrence.label
        draft.destinationID = recurrence.destinationID
        draft.recurrenceID = recurrence.id
        if kind != .transfer {
            draft.category = recurrence.category
            draft.subcategory = recurrence.subcategory
        }
        operation = EditorRequest(draft: draft)
    }

    @ViewBuilder
    private func all(_ title: String, _ list: [Recurrence], symbol: String) -> some View {
        if !list.isEmpty {
            Card(title: title) {
                Text(Formats.euros(list.reduce(0) { $0 + $1.monthlyAmount }) + " par mois")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } content: {
                VStack(spacing: 0) {
                    ForEach(list) { recurrence in
                        if recurrence.id != list.first?.id { Divider() }
                        Button {
                            edit(recurrence)
                        } label: {
                            RecurrenceRow(recurrence: recurrence, symbol: symbol,
                                          next: recurrence.nextDueDate(from: ledger.today),
                                          accountName: recurrence.accountID.flatMap { ledger.accountName($0) },
                                          needsPeriod: recurrence.isActive && ledger.plan.isDoubtful(recurrence))
                        }
                        .buttonStyle(.plain)
                        .contextMenu { menu(recurrence) }
                    }
                }
            }
        }
    }
}

/// Le mois en une bande : un point par échéance, coloré selon son état.
/// Une échéance à laquelle rattacher une opération déjà passée.
struct LinkRequest: Identifiable {
    let id = UUID()
    var recurrence: Recurrence
    var due: String
}

/// Choisir l'opération qui a réglé une échéance, parmi toutes celles de la période (virements et opérations déjà
/// rattachées à une autre charge compris). Le libellé réel de l'opération choisie est retenu.
struct LinkSheet: View {
    var store: DataStore
    var ledger: Ledger
    var request: LinkRequest
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    /// Le texte cherché figure-t-il dans le libellé, la catégorie, le compte ou le montant ?
    private func matches(_ candidate: RecurrenceMatching.Candidate, _ words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let flow: Flow = candidate.flow
        let account: String = ledger.accountName(flow.accountID) ?? ""
        let text: String = Labels.normalized([flow.label ?? "", flow.category ?? "", flow.subcategory ?? "", account,
                                              Formats.euros(candidate.amount), Formats.editable(candidate.amount)].joined(separator: " "))
        return words.allSatisfy { text.contains($0) }
    }

    /// Le nom de la charge fixe qui tient déjà l'opération, s'il y en a une.
    private func holder(_ candidate: RecurrenceMatching.Candidate) -> String? {
        guard let id = candidate.takenBy else { return nil }
        if id == request.recurrence.id { return "déjà rattachée à cette charge" }
        let label: String = ledger.recurrences.first { $0.id == id }?.label ?? ""
        return label.isEmpty ? "déjà rattachée à une autre charge" : "déjà rattachée à « " + label + " »"
    }

    private func choose(_ candidate: RecurrenceMatching.Candidate) {
        let isWhole: Bool = candidate.shape != .part
        let flowID: String = candidate.flow.id
        let recurrenceID: String = request.recurrence.id
        let month: String = Dates.month(of: request.due)
        if store.update({ $0.linkFlow(flowID, toRecurrence: recurrenceID, wholeSplit: isWhole, month: month) }) { dismiss() }
    }

    var body: some View {
        let recurrence = request.recurrence
        let range: (start: String, end: String) = ledger.linkRange(due: request.due)
        let all: [RecurrenceMatching.Candidate] = ledger.matching.choices(for: recurrence, due: request.due, flows: ledger.flows,
                                                                          from: range.start, to: range.end)
        let words: [String] = Labels.normalized(query).split(separator: " ").map { String($0) }
        let found: [RecurrenceMatching.Candidate] = all.filter { matches($0, words) }
        let side: String = recurrence.kind == .income ? "entrées" : "sorties"
        let span: String = "du " + Formats.day(range.start) + " au " + Formats.day(range.end)
        let scope: String = "Toutes les " + side + " d'argent " + span + ", virements compris, les montants les plus proches d'abord."
        let name: String = recurrence.label.isEmpty ? "cette charge fixe" : "« " + recurrence.label + " »"
        let advice: String = "L'opération choisie réglera " + name + " même si son montant, son libellé ou son compte diffèrent, et sortira des dépenses libres du budget. Une opération déjà rattachée à une autre charge fixe lui est retirée. Son libellé réel est retenu : la prochaine opération au même libellé, sur le même compte, sera rattachée toute seule. Une opération ventilée peut être rattachée en entier ou par une seule de ses parts."
        let count: String = String(found.count) + " opération" + (found.count > 1 ? "s" : "") + (words.isEmpty ? "" : " sur " + String(all.count))
        NavigationStack {
            Form {
                Section {
                    TextField("Rechercher", text: $query, prompt: Text("Libellé, catégorie, compte ou montant"))
                } header: {
                    Text("Échéance du " + Formats.day(request.due) + " · " + Formats.euros(recurrence.amount))
                } footer: {
                    Text(scope)
                }
                Section {
                    if all.isEmpty {
                        Text("Aucune opération sur la période. Saisissez-la, ou importez votre relevé.")
                            .foregroundStyle(.secondary)
                    } else if found.isEmpty {
                        Text("Aucune opération ne correspond à « " + query + " ».")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(found) { candidate in
                        Button {
                            choose(candidate)
                        } label: {
                            LinkCandidateRow(candidate: candidate, accountName: ledger.accountName(candidate.flow.accountID) ?? "compte inconnu",
                                             takenBy: holder(candidate))
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text(count)
                } footer: {
                    Text(advice)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Rattacher une opération")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 520)
    }
}

/// Une opération proposée au rattachement : simple, ventilée en entier, ou une part.
struct LinkCandidateRow: View {
    var candidate: RecurrenceMatching.Candidate
    var accountName: String
    /// « déjà rattachée à … », quand une charge fixe tient l'opération.
    var takenBy: String? = nil

    var body: some View {
        let flow = candidate.flow
        let isPart: Bool = candidate.shape == .part
        let title: String = flow.label ?? flow.category ?? "Opération"
        let category: String = flow.subcategory.map { (flow.category ?? "") + " › " + $0 } ?? (flow.category ?? "sans catégorie")
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).lineLimit(1)
                    if case .whole(let parts) = candidate.shape {
                        Pill(text: "ventilée, les \(parts) parts", tone: .accent)
                    }
                    if isPart {
                        Pill(text: "une part : " + category)
                    }
                    if flow.isTransfer {
                        Pill(text: "virement")
                    }
                    if let takenBy {
                        Pill(text: takenBy, tone: .warn)
                    }
                }
                Text(Formats.day(flow.date) + " · " + accountName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(Formats.euros(candidate.amount)).monospacedDigit()
        }
        .padding(.leading, isPart ? 16 : 0)
        .contentShape(Rectangle())
    }
}

struct MonthStrip: View {
    var schedule: FixedSchedule
    var today: String

    private func color(_ status: FixedSchedule.Status) -> Color {
        switch status {
        case .paid: return .green
        case .waiting: return .orange
        case .upcoming: return Color.secondary.opacity(0.6)
        }
    }

    private func legend(_ status: FixedSchedule.Status, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color(status)).frame(width: 7, height: 7)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        let days: [String] = schedule.days
        let paid: Int = schedule.entries(.paid).count, waiting: Int = schedule.entries(.waiting).count, upcoming: Int = schedule.entries(.upcoming).count
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                ForEach(days, id: \.self) { date in
                    let statuses: [FixedSchedule.Status] = schedule.statuses(onDate: date)
                    let isCurrent: Bool = date == today
                    VStack(spacing: 4) {
                        Text(String(Dates.parts(date)?.day ?? 0))
                            .font(.caption2)
                            .fontWeight(isCurrent ? .bold : .regular)
                            .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                        HStack(spacing: 2) {
                            ForEach(Array(statuses.prefix(3).enumerated()), id: \.offset) { _, status in
                                Circle().fill(color(status)).frame(width: 6, height: 6)
                            }
                        }
                        .frame(height: 6)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(isCurrent ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Échéances de la période : \(paid) passées, \(waiting) en attente, \(upcoming) à venir")
            HStack(spacing: 14) {
                legend(.paid, "Passée")
                legend(.waiting, "En attente")
                legend(.upcoming, "À venir")
            }
        }
    }
}

/// Une échéance du mois, avec sa pastille d'état.
struct DueRow: View {
    var entry: FixedSchedule.Entry

    var body: some View {
        let recurrence = entry.recurrence
        let tone: Tone = entry.status == .paid ? .good : (entry.status == .waiting ? .warn : .neutral)
        let state: String = entry.status == .paid ? "payée" : (entry.status == .waiting ? "en attente" : "à venir")
        let symbol: String = recurrence.kind == .transfer ? "banknote" : (recurrence.kind == .income ? "arrow.down.left" : "arrow.triangle.2.circlepath")
        let category: String = recurrence.kind == .transfer ? "épargne programmée" : (recurrence.category ?? "sans catégorie")
        let when: String = (entry.status == .waiting ? "prévue le " : "") + Formats.day(entry.date)
        LineRow(symbol: symbol, tone: tone, title: recurrence.label.isEmpty ? "Sans libellé" : recurrence.label, detail: category,
                amount: Formats.signedEuros(entry.signed), note: when, amountColor: entry.signed > 0 ? Color.green : Color.primary) {
            Pill(text: state, tone: tone)
        }
    }
}

/// Un abonnement dont le tarif a changé, ou qui n'est plus prélevé.
struct MovedRow: View {
    var subscription: Subscription

    var body: some View {
        let label: String = subscription.recurrence.label.isEmpty ? "Sans libellé" : subscription.recurrence.label
        if let change = subscription.change, abs(change.difference) > 0.004 {
            let rose: Bool = change.difference > 0
            let detail: String = "passé de " + Formats.euros(change.from) + " à " + Formats.euros(change.to) + " le " + Formats.day(change.since)
            LineRow(symbol: rose ? "arrow.up.right" : "arrow.down.right", tone: rose ? .warn : .good, title: label, detail: detail,
                    amount: Formats.signedEuros(change.yearly), note: "par an")
        } else {
            let detail: String = subscription.last.map { "aucun prélèvement depuis le " + Formats.day($0.date) + " : encore utile ?" } ?? "jamais prélevé : encore utile ?"
            LineRow(symbol: "questionmark", tone: .neutral, title: label, detail: detail,
                    amount: Formats.euros(subscription.recurrence.monthlyAmount), note: "par mois")
        }
    }
}

struct RecurrenceRow: View {
    var recurrence: Recurrence
    var symbol: String
    var next: String?
    var accountName: String?
    /// La période de ses échéances reste à choisir (jour proche de celui de la paie).
    var needsPeriod: Bool = false

    private var detail: String {
        var parts: [String] = []
        if let category = recurrence.category, recurrence.kind != .transfer {
            parts.append(recurrence.subcategory.map { category + " › " + $0 } ?? category)
        }
        parts.append(recurrence.frequencyLabel.lowercased() + ", le " + (recurrence.day == 1 ? "1er" : String(recurrence.day)))
        if let accountName {
            parts.append(accountName)
        }
        if needsPeriod { parts.append("période à vérifier") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let note: String = recurrence.step > 1 ? "soit " + Formats.euros(recurrence.monthlyAmount) + " par mois"
            : (next.map { "prochaine le " + Formats.day($0) } ?? "")
        LineRow(symbol: symbol, tone: recurrence.isActive ? .accent : .neutral,
                title: recurrence.label.isEmpty ? "Sans libellé" : recurrence.label, detail: detail,
                amount: Formats.euros(recurrence.amount), note: note)
    }
}

struct RecurrenceEditor: View {
    var store: DataStore
    var isNew: Bool
    @State private var recurrence: Recurrence
    @State private var amount: String
    @State private var hasEnd: Bool
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var problem: String?
    @State private var isConfirmingDelete = false
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, request: RecurrenceRequest) {
        self.store = store
        self.isNew = request.isNew
        let recurrence = request.recurrence
        _recurrence = State(initialValue: recurrence)
        _amount = State(initialValue: recurrence.amount > 0 ? Formats.editable(recurrence.amount) : "")
        _hasEnd = State(initialValue: recurrence.end != nil)
        _startDate = State(initialValue: Formats.date(fromISO: (recurrence.start ?? "2026-01") + "-01") ?? Date())
        _endDate = State(initialValue: Formats.date(fromISO: (recurrence.end ?? recurrence.start ?? "2026-01") + "-01") ?? Date())
    }

    private var accounts: [Account] { store.database?.accounts ?? [] }
    private var isIncome: Bool { recurrence.kind == .income }

    /// La période des échéances de cette charge : enregistrée tout de suite, comme les libellés reconnus.
    private var shiftBinding: Binding<Int?> {
        let id: String = recurrence.id
        return Binding(get: { store.database?.recurrenceShifts[id] }, set: { shift in store.update { $0.setRecurrenceShift(shift, for: id) } })
    }

    private func shiftChoice(_ shift: Int) -> String {
        let title: String = shiftTitle(shift)
        return title.prefix(1).uppercased() + String(title.dropFirst())
    }

    private func shiftTitle(_ shift: Int) -> String {
        switch shift {
        case 0: return "le mois de l'échéance"
        case 1: return "le mois suivant"
        case -1: return "le mois précédent"
        default: return shift > 0 ? "\(shift) mois plus tard" : "\(-shift) mois plus tôt"
        }
    }

    /// « L'échéance du 30 novembre compte dans décembre 2026. »
    private func shiftExample(_ plan: DuePlan) -> String {
        let slot: String = Dates.month(of: Formats.todayISO())
        let due: String = recurrence.dueDate(in: slot) ?? slot + "-01"
        let target: String = Dates.addMonths(slot, plan.shift(recurrence))
        return "L'échéance du " + Formats.day(due) + " compte dans " + Formats.monthLabel(target)
            + ". Les suivantes se suivent, une par période, quel que soit le jour où le salaire arrive ; l'opération qui règle une échéance compte dans la même période qu'elle."
    }

    private var categoryNames: [String] {
        var names = store.database?.categoryNames(isIncome: isIncome) ?? []
        if let current = recurrence.category, !names.contains(current) { names.insert(current, at: 0) }
        return names
    }

    private var subcategoryNames: [String] {
        guard let category = recurrence.category else { return [] }
        var names = store.database?.subcategories(of: category, isIncome: isIncome) ?? []
        if let current = recurrence.subcategory, !names.contains(current) { names.insert(current, at: 0) }
        return names
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Nature", selection: $recurrence.kind) {
                        Text("Dépense").tag(Recurrence.Kind.expense)
                        Text("Revenu").tag(Recurrence.Kind.income)
                        Text("Virement").tag(Recurrence.Kind.transfer)
                    }
                    .pickerStyle(.segmented)
                    TextField("Libellé", text: $recurrence.label, prompt: Text("ex. Loyer"))
                    TextField("Montant (€)", text: $amount, prompt: Text("0,00"))
                }
                Section {
                    Picker(recurrence.kind == .transfer ? "Depuis le compte" : "Compte", selection: $recurrence.accountID) {
                        ForEach(accounts) { account in
                            Text(account.name).tag(String?.some(account.id))
                        }
                    }
                    if recurrence.kind == .transfer {
                        Picker("Vers le compte", selection: $recurrence.destinationID) {
                            Text("Choisir…").tag(String?.none)
                            ForEach(accounts.filter { $0.id != recurrence.accountID }) { account in
                                Text(account.name).tag(String?.some(account.id))
                            }
                        }
                    } else {
                        Picker("Catégorie", selection: $recurrence.category) {
                            Text("Sans catégorie").tag(String?.none)
                            ForEach(categoryNames, id: \.self) { name in
                                Text(name).tag(String?.some(name))
                            }
                        }
                        if !subcategoryNames.isEmpty {
                            Picker("Sous-catégorie", selection: $recurrence.subcategory) {
                                Text("Aucune").tag(String?.none)
                                ForEach(subcategoryNames, id: \.self) { name in
                                    Text(name).tag(String?.some(name))
                                }
                            }
                        }
                    }
                }
                Section {
                    Picker("Rythme", selection: $recurrence.frequency) {
                        Text("Chaque mois").tag("monthly")
                        Text("Chaque trimestre").tag("quarterly")
                        Text("Chaque année").tag("yearly")
                    }
                    Stepper("Jour du mois : \(recurrence.day)", value: $recurrence.day, in: 1...31)
                    DatePicker("Première échéance (mois)", selection: $startDate, displayedComponents: .date)
                    Toggle("A une fin", isOn: $hasEnd)
                    if hasEnd {
                        DatePicker("Dernière échéance (mois)", selection: $endDate, displayedComponents: .date)
                    }
                    Toggle("Active", isOn: $recurrence.isActive)
                } footer: {
                    Text("Seuls le mois et l'année des dates comptent ; le jour est celui indiqué au-dessus.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                if !isNew, let plan = store.database?.duePlan(today: Formats.todayISO()), plan.byMonth {
                    Section {
                        Picker("Chaque échéance compte dans", selection: shiftBinding) {
                            Text("Automatique : " + shiftTitle(plan.defaultShift(recurrence))).tag(Int?.none)
                            ForEach([-1, 0, 1], id: \.self) { shift in
                                Text(shiftChoice(shift)).tag(Int?.some(shift))
                            }
                        }
                        if plan.isDoubtful(recurrence) {
                            Label("Le jour de cette charge est proche du jour habituel de la paie : choisissez sa période pour qu'elle ne change pas d'un mois à l'autre.", systemImage: "questionmark.circle")
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } header: {
                        Text("Période")
                    } footer: {
                        Text(shiftExample(plan))
                    }
                }
                if !isNew {
                    let learned: [LearnedLabel] = store.database?.learnedLabels[recurrence.id] ?? []
                    Section {
                        if learned.isEmpty {
                            Text("Aucun pour l'instant. Rattachez une opération à une échéance : son libellé sera retenu ici.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(learned) { known in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(known.label).lineLimit(1)
                                    Text("reconnu par « " + known.key + " » · " + (store.ledger?.accountName(known.accountID) ?? "compte inconnu"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Button("Oublier") {
                                    let key: String = known.key
                                    let accountID: String = known.accountID
                                    let id: String = recurrence.id
                                    store.update { $0.forgetLabel(key: key, accountID: accountID, for: id) }
                                }
                                .controlSize(.small)
                            }
                        }
                    } header: {
                        Text("Libellés reconnus")
                    } footer: {
                        Text("Une opération qui porte l'un de ces libellés, sur le même compte, règle cette charge fixe sans intervention, si son montant ne s'écarte pas de plus de moitié. « Oublier » ne détache pas les opérations déjà rattachées à la main.")
                    }
                    Section {
                        Button("Supprimer la charge fixe…", role: .destructive) { isConfirmingDelete = true }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "Nouvelle charge fixe" : "Modifier la charge fixe")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
            .onChange(of: recurrence.kind) {
                if recurrence.kind == .transfer || !categoryNames.contains(recurrence.category ?? "") {
                    recurrence.category = nil
                    recurrence.subcategory = nil
                }
                if recurrence.kind != .transfer { recurrence.destinationID = nil }
            }
            .onChange(of: recurrence.category) {
                if let sub = recurrence.subcategory, !subcategoryNames.contains(sub) {
                    recurrence.subcategory = nil
                }
            }
            .confirmationDialog("Supprimer cette charge fixe ?", isPresented: $isConfirmingDelete) {
                Button("Supprimer", role: .destructive) {
                    store.update { $0.deleteRow(sheet: "Recurrences", id: recurrence.id) }
                    dismiss()
                }
                Button("Annuler", role: .cancel) { }
            } message: {
                Text("Les opérations déjà saisies ne sont pas touchées.")
            }
        }
        .frame(minWidth: 460, minHeight: 600)
    }

    private func save() {
        guard let value = Formats.amount(from: amount), value > 0 else {
            problem = "Indiquez un montant supérieur à zéro."
            return
        }
        var ready = recurrence
        ready.label = recurrence.label.trimmingCharacters(in: .whitespaces)
        guard !ready.label.isEmpty else {
            problem = "Donnez un libellé à la charge."
            return
        }
        guard ready.accountID != nil else {
            problem = "Choisissez un compte."
            return
        }
        if ready.kind == .transfer && ready.destinationID == nil {
            problem = "Choisissez le compte d'arrivée."
            return
        }
        ready.amount = (value * 100).rounded() / 100
        ready.start = Dates.month(of: Formats.iso(from: startDate))
        ready.end = hasEnd ? Dates.month(of: Formats.iso(from: endDate)) : nil
        if let end = ready.end, let start = ready.start, end < start {
            problem = "La dernière échéance est avant la première."
            return
        }
        if store.update({ $0.saveRecurrence(ready) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}
