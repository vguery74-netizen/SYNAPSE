//
//  BudgetView.swift
//  PRISM
//
//  Le budget de la période : revenu, enveloppes et ce qu'il en reste, dépenses
//  hors enveloppe, puis le solde attendu en fin de période.
//

import Foundation
import SwiftUI

/// Ce que la fiche d'enveloppe doit ouvrir.
struct BudgetLineRequest: Identifiable {
    let id = UUID()
    var line: BudgetLine
    var isNew: Bool
}

struct BudgetView: View {
    var store: DataStore
    var ledger: Ledger
    @Binding var periodReference: String?
    /// Ouvre l'écran Opérations sur les opérations d'une enveloppe.
    var openOperations: (OperationFocus) -> Void = { _ in }
    @State private var request: BudgetLineRequest?
    @State private var isEditingIncome = false
    @State private var selectedLine: String?
    @State private var showsDetail = false

    var body: some View {
        let period = ledger.periods.period(containing: periodReference ?? ledger.today)
        let report = ledger.budgetReport(of: period)
        let isCurrent = period.contains(ledger.today)
        let remaining = report.envelopeTotal - report.total
        let warnings = report.rows.filter { $0.envelope > 0 && $0.spent <= $0.envelope && $0.ratio >= 0.85 }.count
        let week = isCurrent ? ledger.weekEnvelopes : []
        let selected = report.rows.first { $0.id == selectedLine }

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PeriodHeader(period: period, isCurrent: isCurrent,
                             onPrevious: { periodReference = ledger.periods.previous(of: period).start },
                             onNext: { periodReference = ledger.periods.next(of: period).start },
                             onToday: { periodReference = nil })

                SpanGrid(spacing: 12) {
                    KeyFigure(title: "Enveloppes", value: Formats.euros(report.envelopeTotal), note: weeksNote(report)).gridSpan(3)
                    KeyFigure(title: "Dépensé", value: Formats.euros(report.grandTotal), note: spentNote(report)).gridSpan(3)
                    KeyFigure(title: "Reste", value: Formats.signedEuros(remaining), note: report.fixed.isEmpty ? "enveloppes moins dépenses" : "enveloppes moins dépenses, hors charges fixes",
                              color: remaining < 0 ? Color.red : Color.green).gridSpan(3)
                    KeyFigure(title: "Alertes", value: String(report.overspentCount + warnings), note: alertsNote(report, warnings: warnings),
                              color: report.overspentCount > 0 ? Color.red : Color.primary).gridSpan(3)
                }

                Card(title: "Revenu et répartition", trailing: {
                    Button("Modifier le revenu…") { isEditingIncome = true }.buttonStyle(.borderless).font(.callout)
                }) {
                    HStack(spacing: 28) {
                        figure("Revenu de la période", report.incomeIsKnown ? Formats.euros(report.income) : "à saisir",
                               report.incomeIsAutomatic ? "déduit des revenus récurrents" : "saisi pour cette période")
                        if report.incomeIsKnown {
                            figure(report.unassigned >= 0 ? "Reste à répartir" : "Les enveloppes dépassent le revenu de",
                                   Formats.euros(abs(report.unassigned)), "revenu moins enveloppes")
                        }
                    }
                }

                if !week.isEmpty {
                    Card(title: "Semaine en cours", trailing: { Text(weekCaption).font(.caption).foregroundStyle(.secondary) }) {
                        SpanGrid(spacing: 16) {
                            ForEach(week) { entry in
                                EnvelopeGauge(title: entry.line.title, spent: entry.spent, envelope: entry.line.amount, note: weekNote(entry))
                                    .gridSpan(6)
                            }
                        }
                    }
                }

                Card(title: "Enveloppes", trailing: { Text(sourceCaption(report)).font(.caption).foregroundStyle(.secondary) }) {
                    if report.rows.isEmpty {
                        Text("Aucune enveloppe. Ajoutez-en une avec le bouton +.")
                            .foregroundStyle(.secondary)
                    }
                    SpanGrid(spacing: 10) {
                        ForEach(report.rows) { row in
                            Button {
                                selectedLine = row.id
                                showsDetail = true
                            } label: {
                                EnvelopeTile(row: row, weeks: report.weeks, isSelected: row.id == selectedLine && showsDetail,
                                             fixed: report.fixed(on: row.id))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Modifier…") { request = BudgetLineRequest(line: row.line, isNew: false) }
                                Button("Supprimer", role: .destructive) { remove(row.line, period: period, report: report) }
                            }
                            .gridSpan(6)
                        }
                    }
                    let groups = report.fixedGroups
                    if !groups.isEmpty {
                        Divider()
                        Text("Charges fixes sans enveloppe")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        SpanGrid(spacing: 10) {
                            ForEach(groups) { group in
                                FixedGroupTile(group: group, today: ledger.today).gridSpan(6)
                            }
                        }
                    }
                    if !report.outside.isEmpty || abs(report.uncategorized) > 0.004 {
                        Divider()
                        Text("Hors enveloppe")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(report.outside) { entry in
                            AmountRow(title: entry.name, amount: entry.amount)
                        }
                        if abs(report.uncategorized) > 0.004 {
                            AmountRow(title: "Sans catégorie", amount: report.uncategorized)
                        }
                    }
                }

                YearEnvelopesCard(entries: ledger.yearEnvelopes(containing: period.start), current: period)

                if isCurrent {
                    ForecastCard(forecast: ledger.forecast(until: period), end: period.end)
                }
            }
            .padding(20)
        }
        .modifier(CanvasBackground())
        .navigationTitle("Budget")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    request = BudgetLineRequest(
                        line: BudgetLine(id: Identifiers.make("bl"), category: "", subcategory: nil, isWeekly: false, amount: 0),
                        isNew: true)
                } label: {
                    Label("Nouvelle enveloppe", systemImage: "plus")
                }
            }
        }
        .inspector(isPresented: $showsDetail) {
            EnvelopeInspector(row: selected, flows: selected.map { report.flowsByLine[$0.id] ?? [] } ?? [],
                              fixed: selected.map { report.fixed(on: $0.id) } ?? [], ledger: ledger,
                              daysLeft: isCurrent ? Dates.daysBetween(ledger.today, period.end) + 1 : nil,
                              onEdit: { if let selected { request = BudgetLineRequest(line: selected.line, isNew: false) } },
                              onOperations: {
                                  guard let selected else { return }
                                  openOperations(.envelope(title: selected.line.title, flows: report.flowsByLine[selected.id] ?? [],
                                                           fixed: report.fixed(on: selected.id).flatMap { $0.paid }))
                              })
                .inspectorColumnWidth(min: 250, ideal: 290, max: 360)
        }
        .sheet(item: $request) { request in
            BudgetLineEditor(store: store, request: request, periodKey: period.key, config: report.config)
        }
        .sheet(isPresented: $isEditingIncome) {
            BudgetIncomeEditor(store: store, periodKey: period.key, config: report.config, automatic: report.incomeIsAutomatic ? report.income : nil)
        }
    }

    private func weekNote(_ entry: WeekEnvelope) -> String {
        entry.remaining >= 0 ? "reste " + Formats.euros(entry.remaining) : "dépassée de " + Formats.euros(-entry.remaining)
    }

    private func weeksNote(_ report: BudgetReport) -> String {
        String(report.weeks) + (report.weeks > 1 ? " semaines dans la période" : " semaine dans la période")
    }

    private func spentNote(_ report: BudgetReport) -> String {
        if report.fixedCounted > 0.004 { return "dont " + Formats.euros(report.fixedCounted) + " de charges fixes" }
        return outsideNote(report)
    }

    private func outsideNote(_ report: BudgetReport) -> String {
        let outside: Double = report.spentOutside + report.uncategorized
        return outside > 0.004 ? Formats.euros(outside) + " hors enveloppe" : "entièrement sous enveloppe"
    }

    private func alertsNote(_ report: BudgetReport, warnings: Int) -> String {
        let over: String = String(report.overspentCount) + (report.overspentCount > 1 ? " dépassées" : " dépassée")
        let near: String = String(warnings) + (warnings > 1 ? " proches" : " proche")
        return over + ", " + near
    }

    private var weekCaption: String {
        let monday = Dates.monday(of: ledger.today)
        let day = Dates.daysBetween(monday, ledger.today) + 1
        return "du " + Formats.day(monday) + " au " + Formats.day(Dates.addDays(monday, 6)) + " · jour \(day) sur 7"
    }

    private func sourceCaption(_ report: BudgetReport) -> String {
        if report.config.isOwn { return "configuration de cette période" }
        return report.config.source.map { "reconduites depuis le " + Formats.day($0) } ?? ""
    }

    private func figure(_ title: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func remove(_ line: BudgetLine, period: Period, report: BudgetReport) {
        let lines = report.config.lines.filter { $0.id != line.id }
        let now = ISO8601DateFormatter().string(from: Date())
        store.update { try $0.saveBudget(key: period.key, income: report.config.income, lines: lines, now: now) }
    }
}

/// Une enveloppe dans la grille : jauge à crans, reste ou dépassement. Ses charges fixes
/// s'ajoutent au total affiché ; le reste ne porte que sur la part non récurrente.
struct EnvelopeTile: View {
    var row: BudgetReport.Row
    var weeks: Int
    var isSelected: Bool
    var fixed: [BudgetReport.FixedRow] = []

    private var note: String {
        if !row.isActive { return fixed.isEmpty ? "inactive ce mois-ci" : "pas de plafond non récurrent ce mois-ci" }
        var parts: [String] = []
        if row.line.isWeekly { parts.append(Formats.euros(row.line.amount) + " par semaine × \(weeks)") }
        if row.envelope > 0 {
            let suffix = fixed.isEmpty ? "" : " hors charges fixes"
            parts.append(row.remaining >= 0 ? "reste " + Formats.euros(row.remaining) + suffix
                         : "dépassée de " + Formats.euros(-row.remaining) + suffix)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let fixedSpent: Double = fixed.reduce(0) { $0 + $1.spent }
        let fixedPlanned: Double = fixed.reduce(0) { $0 + $1.planned }
        VStack(alignment: .leading, spacing: 6) {
            EnvelopeGauge(title: row.line.title, spent: row.spent + fixedSpent, envelope: row.envelope + fixedPlanned,
                          note: note.isEmpty ? nil : note, isOver: row.envelope > 0 && row.spent > row.envelope + 0.004)
            if !fixed.isEmpty {
                FixedSummaryLine(count: fixed.count, spent: fixedSpent, planned: fixedPlanned)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isSelected ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// « Récurrentes · 2 charges fixes … réel sur prévu ».
struct FixedSummaryLine: View {
    var count: Int
    var spent: Double
    var planned: Double

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .accessibilityHidden(true)
            Text("Récurrentes · \(count) charge\(count > 1 ? "s" : "") fixe\(count > 1 ? "s" : "")")
            Spacer(minLength: 8)
            Text(Formats.euros(spent) + " sur " + Formats.euros(planned))
                .monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Une charge fixe dans un détail : libellé, état, réel sur prévu.
struct FixedRowView: View {
    var row: BudgetReport.FixedRow
    var today: String

    var body: some View {
        let status = row.status(today: today)
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.recurrence.label)
                    .lineLimit(1)
                Text(status.text)
                    .font(.caption)
                    .foregroundStyle(status.isLate ? Color.red : Color.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Text(Formats.euros(row.spent) + " / " + Formats.euros(row.planned))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// Catégorie qui n'existe dans le budget que par ses charges fixes.
struct FixedGroupTile: View {
    var group: BudgetReport.FixedGroup
    var today: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            EnvelopeGauge(title: group.name, spent: group.spent, envelope: group.planned,
                          note: group.name == BudgetReport.savingGroup ? "virements programmés" : "enveloppe automatique : uniquement des charges fixes",
                          isOver: false)
            ForEach(group.rows) { row in
                FixedRowView(row: row, today: today)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

/// Panneau de détail d'une enveloppe : ce qui reste, et les opérations qui la consomment.
struct EnvelopeInspector: View {
    var row: BudgetReport.Row?
    var flows: [Flow]
    var fixed: [BudgetReport.FixedRow] = []
    var ledger: Ledger
    var daysLeft: Int?
    var onEdit: () -> Void
    var onOperations: () -> Void = {}

    private func remainingNote(_ row: BudgetReport.Row) -> String {
        var text: String = row.remaining < 0 ? "de dépassement" : "restants"
        if let daysLeft {
            text += " · " + String(daysLeft) + (daysLeft > 1 ? " jours dans la période" : " jour dans la période")
        }
        return text
    }

    var body: some View {
        if let row {
            List {
                Section {
                    Text(row.line.title)
                        .font(.title3.weight(.semibold))
                    Text(Formats.euros(row.line.amount) + (row.line.isWeekly ? " par semaine" : " par période"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Formats.euros(abs(row.remaining)))
                            .font(.title.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(row.remaining < 0 ? Color.red : Color.primary)
                        Text(remainingNote(row))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    NotchGauge(ratio: row.ratio, isOver: row.envelope > 0 && row.spent > row.envelope)
                    Button("Modifier l'enveloppe…", action: onEdit)
                    Button("Voir dans Opérations", action: onOperations)
                        .disabled(flows.isEmpty && fixed.allSatisfy { $0.paid.isEmpty })
                }
                if !fixed.isEmpty {
                    Section("Charges fixes") {
                        ForEach(fixed) { row in
                            FixedRowView(row: row, today: ledger.today)
                        }
                    }
                }
                Section(fixed.isEmpty ? "Opérations de la période" : "Opérations non récurrentes") {
                    if flows.isEmpty {
                        Text("Aucune opération sur cette enveloppe.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(flows.sorted { $0.date > $1.date }) { flow in
                        FlowRow(flow: flow, accountName: nil)
                    }
                }
            }
        } else {
            Text("Cliquez sur une enveloppe pour voir son détail.")
                .foregroundStyle(.secondary)
                .padding()
        }
    }
}

struct YearBar: Identifiable {
    var period: Period
    var total: Double
    var id: String { period.start }
}

/// Ce que chaque période de l'année doit porter : le total des enveloppes, période par période.
struct YearEnvelopesCard: View {
    var entries: [(period: Period, total: Double)]
    var current: Period

    var body: some View {
        let bars = entries.map { YearBar(period: $0.period, total: $0.total) }
        let highest = max(1, bars.map { $0.total }.max() ?? 1)
        if bars.contains(where: { $0.total > 0.004 }) {
            Card(title: "Ce que chaque période doit porter") {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(bars) { entry in
                        let isCurrent = entry.period.start == current.start
                        VStack(spacing: 4) {
                            Text(String(Int(entry.total.rounded())))
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                                .fill(isCurrent ? Color.accentColor : Color.primary.opacity(0.18))
                                .frame(height: max(2, 70 * entry.total / highest))
                            Text(String(Formats.monthLabel(BudgetReport.labelMonth(of: entry.period)).prefix(1)).uppercased())
                                .font(.caption.weight(isCurrent ? .bold : .regular))
                                .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(entry.period.label + " : " + Formats.euros(entry.total))
                    }
                }
                .frame(height: 112, alignment: .bottom)
                Text("Total des enveloppes de chaque période, en euros. La période affichée est en couleur.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct ForecastCard: View {
    var forecast: Forecast
    var end: String

    var body: some View {
        Card(title: "Prévision de fin de période") {
            AmountRow(title: "Solde des comptes aujourd'hui", amount: forecast.balance)
            if forecast.incoming > 0.004 {
                AmountRow(title: "Entrées attendues", amount: forecast.incoming)
            }
            if forecast.outgoing > 0.004 {
                AmountRow(title: "Sorties attendues", amount: -forecast.outgoing)
            }
            AmountRow(title: "Solde prévu le " + Formats.day(end), amount: forecast.projected, isEmphasized: true)
            if !forecast.items.isEmpty { Divider() }
            ForEach(forecast.items) { item in
                CompactRow(title: item.label,
                           detail: Formats.day(item.date) + " · " + (item.isExpected ? "charge fixe attendue" : "déjà saisie") + (item.isTransfer ? " · virement" : ""),
                           amount: Formats.signedEuros(item.isIncome ? item.amount : -item.amount))
            }
            Text("Comptes courants et d'épargne, hors placements. Une charge fixe est attendue tant qu'aucune opération d'un montant proche n'est passée ce mois-ci sur son compte.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Fiche d'une enveloppe.
struct BudgetLineEditor: View {
    var store: DataStore
    var periodKey: String
    var config: BudgetConfig
    var isNew: Bool
    @State private var line: BudgetLine
    @State private var category: String?
    @State private var subcategory: String?
    @State private var amountText: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, request: BudgetLineRequest, periodKey: String, config: BudgetConfig) {
        self.store = store
        self.periodKey = periodKey
        self.config = config
        self.isNew = request.isNew
        _line = State(initialValue: request.line)
        _category = State(initialValue: request.line.category.isEmpty ? nil : request.line.category)
        _subcategory = State(initialValue: request.line.subcategory)
        _amountText = State(initialValue: request.line.amount > 0 ? Formats.editable(request.line.amount) : "")
    }

    private var categoryNames: [String] {
        var names = store.database?.categoryNames(isIncome: false) ?? []
        if let category, !names.contains(category) { names.insert(category, at: 0) }
        return names
    }

    private var subcategoryNames: [String] {
        guard let category else { return [] }
        var names = store.database?.subcategories(of: category, isIncome: false) ?? []
        if let subcategory, !names.contains(subcategory) { names.insert(subcategory, at: 0) }
        return names
    }

    private static let monthNames = ["Janv.", "Févr.", "Mars", "Avr.", "Mai", "Juin", "Juil.", "Août", "Sept.", "Oct.", "Nov.", "Déc."]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Catégorie", selection: $category) {
                        Text("Choisir…").tag(String?.none)
                        ForEach(categoryNames, id: \.self) { name in
                            Text(name).tag(String?.some(name))
                        }
                    }
                    if !subcategoryNames.isEmpty {
                        Picker("Sous-catégorie", selection: $subcategory) {
                            Text("Toute la catégorie").tag(String?.none)
                            ForEach(subcategoryNames, id: \.self) { name in
                                Text(name).tag(String?.some(name))
                            }
                        }
                    }
                }
                Section {
                    Picker("Rythme", selection: $line.isWeekly) {
                        Text("Par période").tag(false)
                        Text("Par semaine").tag(true)
                    }
                    .pickerStyle(.segmented)
                    TextField(line.isWeekly ? "Montant par semaine (€)" : "Montant par période (€)", text: $amountText, prompt: Text("0,00"))
                }
                Section("Mois actifs") {
                    ForEach(0..<12, id: \.self) { index in
                        Toggle(BudgetLineEditor.monthNames[index], isOn: $line.months[index])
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
            .navigationTitle(isNew ? "Nouvelle enveloppe" : "Modifier l'enveloppe")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
            .onChange(of: category) {
                if let subcategory, !subcategoryNames.contains(subcategory) {
                    self.subcategory = nil
                }
            }
        }
        .frame(minWidth: 440, minHeight: 560)
    }

    private func save() {
        guard let category else {
            problem = "Choisissez une catégorie."
            return
        }
        guard let amount = Formats.amount(from: amountText), amount >= 0 else {
            problem = "Indiquez un montant."
            return
        }
        var ready = line
        ready.category = category
        ready.subcategory = subcategory
        ready.amount = amount
        var lines = config.lines
        if lines.contains(where: { $0.id != ready.id && $0.matches(category: category, subcategory: subcategory) && ($0.subcategory == nil) == (subcategory == nil) }) {
            problem = "Une enveloppe existe déjà pour cette catégorie."
            return
        }
        if let index = lines.firstIndex(where: { $0.id == ready.id }) {
            lines[index] = ready
        } else {
            lines.append(ready)
        }
        let now = ISO8601DateFormatter().string(from: Date())
        if store.update({ try $0.saveBudget(key: periodKey, income: config.income, lines: lines, now: now) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}

/// Revenu retenu pour la période : saisi, ou déduit des revenus récurrents.
struct BudgetIncomeEditor: View {
    var store: DataStore
    var periodKey: String
    var config: BudgetConfig
    /// Montant calculé automatiquement, s'il est en vigueur.
    var automatic: Double?
    @State private var text: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, periodKey: String, config: BudgetConfig, automatic: Double?) {
        self.store = store
        self.periodKey = periodKey
        self.config = config
        self.automatic = automatic
        _text = State(initialValue: config.income.map { Formats.editable($0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Revenu de la période (€)", text: $text, prompt: Text("automatique"))
                } footer: {
                    Text("Laissez vide pour reprendre la somme de vos revenus récurrents.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Revenu de la période")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
        }
        .frame(minWidth: 400, minHeight: 220)
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        var income: Double?
        if !trimmed.isEmpty {
            guard let value = Formats.amount(from: trimmed), value >= 0 else {
                problem = "Montant non reconnu."
                return
            }
            income = value
        }
        let now = ISO8601DateFormatter().string(from: Date())
        if store.update({ try $0.saveBudget(key: periodKey, income: income, lines: config.lines, now: now) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}
