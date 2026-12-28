//
//  LoansView.swift
//  PRISM
//
//  Les prêts en détail : où en est le capital, ce que le crédit coûte, le tableau
//  d'amortissement, et pour un prêt porté à deux, ce qui revient à chacun
//  (propriété, dette, paiement). Simulations de remboursement anticipé et de vente.
//

import Charts
import Foundation
import SwiftUI

struct LoanRequest: Identifiable {
    let id = UUID()
    /// nil = nouveau prêt.
    var loan: Loan?
    /// Bien proposé pour un nouveau prêt.
    var propertyID: String?
}

struct LoanEventRequest: Identifiable {
    let id = UUID()
    var loan: Loan
    var event: Loan.Event
    var isNew: Bool
}

// MARK: Détail

struct LoanDetail: View {
    var store: DataStore
    var ledger: Ledger
    /// Le prêt, son état du jour et ma part, tels que le bien les a calculés.
    var item: PropertyReport.Item
    /// Vrai si le bien est acheté à deux.
    var isShared: Bool
    @State private var eventRequest: LoanEventRequest?

    var body: some View {
        let loan: Loan = item.loan
        let rows: [Loan.Installment] = loan.schedule
        let state: Loan.State = item.state
        let cost: Loan.Cost = loan.cost(schedule: rows)

        VStack(alignment: .leading, spacing: 14) {
            LoanFigures(loan: loan, state: state, item: item, isShared: isShared, cost: cost, effectiveRate: loan.effectiveRate(schedule: rows))
            SpanGrid(spacing: 14) {
                LoanBalanceCard(rows: rows, capital: loan.capital, start: loan.start, today: ledger.today,
                                share: isShared ? item.share : nil).gridSpan(7)
                LoanCostCard(loan: loan, state: state, cost: cost).gridSpan(5)
            }
            LoanYearsCard(years: Loan.years(rows))
            LoanScheduleCard(loan: loan, years: Loan.years(rows), paidCount: state.paidCount, thisYear: String(ledger.today.prefix(4)))
            LoanEarlyCard(loan: loan, state: state, onRecord: { eventRequest = $0 })
            LoanLinksCard(store: store, ledger: ledger, loan: loan, mine: item.monthly, onEvent: { eventRequest = $0 })
        }
        .sheet(item: $eventRequest) { request in
            LoanEventEditor(store: store, request: request)
        }
    }
}

/// Texte d'un pourcentage : « 37,5 % ».
func percentText(_ ratio: Double) -> String {
    Formats.decimal((ratio * 1000).rounded() / 10) + " %"
}

struct LoanFigures: View {
    var loan: Loan
    var state: Loan.State
    var item: PropertyReport.Item
    var isShared: Bool
    var cost: Loan.Cost
    var effectiveRate: Double?

    private var remainingNote: String {
        if isShared { return "votre part (" + percentText(item.share) + ") : " + Formats.euros(item.debt) }
        let repaid: Double = loan.capital > 0 ? min(1, max(0, state.principalPaid / loan.capital)) : 0
        return percentText(repaid) + " du capital remboursé"
    }

    private var paymentNote: String {
        if isShared { return "votre part : " + Formats.euros(item.monthly) }
        return state.insurance > 0.004 ? "dont " + Formats.euros(state.insurance) + " d'assurance" : "sans assurance"
    }

    private var endNote: String {
        if state.monthsLeft == 0 { return "prêt remboursé" }
        let years: Double = Double(state.monthsLeft) / 12
        return "\(state.monthsLeft) échéances, soit " + Formats.decimal((years * 10).rounded() / 10) + " ans"
    }

    private var costNote: String {
        guard let effectiveRate else { return "intérêts, assurance et frais" }
        return "taux effectif global " + Formats.decimal((effectiveRate * 100).rounded() / 100) + " %"
    }

    var body: some View {
        SpanGrid(spacing: 12) {
            KeyFigure(title: "Capital restant dû", value: Formats.euros(state.remaining), note: remainingNote).gridSpan(3)
            KeyFigure(title: "Échéance du mois", value: Formats.euros(state.total), note: paymentNote).gridSpan(3)
            KeyFigure(title: "Dernière échéance", value: state.lastMonth.map { Formats.monthLabel($0) } ?? "—", note: endNote).gridSpan(3)
            KeyFigure(title: "Coût du crédit", value: Formats.euros(cost.total), note: costNote).gridSpan(3)
        }
    }
}

// MARK: Part de chacun

/// Une ligne à trois colonnes : vous, l'autre, le total.
struct TripleRow: View {
    var label: String
    var mine: String
    var other: String
    var total: String
    var isHeader = false
    var isEmphasized = false
    var isDimmed = false

    private func cell(_ text: String) -> some View {
        Text(text)
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)
            cell(mine)
            cell(other)
            cell(total)
        }
        .font(isHeader ? .caption.weight(.semibold) : (isEmphasized ? .body.weight(.semibold) : .body))
        .foregroundStyle(isHeader || isDimmed ? Color.secondary : Color.primary)
    }
}

// MARK: Courbe et coût

struct LoanSample: Identifiable {
    var series: String
    var date: Date
    var value: Double
    var id: String { series + String(date.timeIntervalSince1970) }
}

struct LoanBalanceCard: View {
    var rows: [Loan.Installment]
    var capital: Double
    var start: String?
    var today: String
    /// Ma part du prêt, quand il est porté à deux.
    var share: Double?

    private static let total = "Capital restant dû"
    private static let mine = "Votre part"

    private var samples: [LoanSample] {
        var result: [LoanSample] = []
        func add(_ month: String, _ balance: Double) {
            guard let date = Formats.date(fromISO: month + "-01") else { return }
            result.append(LoanSample(series: LoanBalanceCard.total, date: date, value: balance))
            if let share { result.append(LoanSample(series: LoanBalanceCard.mine, date: date, value: balance * share)) }
        }
        if let start { add(Dates.addMonths(start, -1), capital) }
        for row in rows { add(row.month, row.balance) }
        return result
    }

    var body: some View {
        let now: Date? = Formats.date(fromISO: today)
        Card(title: "Capital restant dû") {
            Chart {
                ForEach(samples) { sample in
                    LineMark(x: .value("Mois", sample.date), y: .value("Capital", sample.value))
                        .foregroundStyle(by: .value("Série", sample.series))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                if let now {
                    RuleMark(x: .value("Aujourd'hui", now))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("aujourd'hui").font(.caption2).foregroundStyle(.secondary)
                        }
                }
            }
            .chartForegroundStyleScale([LoanBalanceCard.total: Color.accentColor, LoanBalanceCard.mine: Color.orange])
            .chartLegend(share == nil ? .hidden : .visible)
            .frame(height: 220)
            .accessibilityLabel("Capital restant dû mois par mois, jusqu'à la dernière échéance")
        }
    }
}

struct LoanCostCard: View {
    var loan: Loan
    var state: Loan.State
    var cost: Loan.Cost

    private func line(_ title: String, _ paid: Double?, _ total: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 8)
            if let paid {
                Text(Formats.euros(paid) + " versés sur")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(Formats.euros(total))
                .monospacedDigit()
        }
    }

    private var summary: String {
        let borrowed: String = Formats.euros(loan.capital)
        let paid: String = Formats.euros(loan.capital + cost.total)
        let ratio: String = percentText(loan.capital > 0 ? cost.total / loan.capital : 0)
        return "Pour " + borrowed + " empruntés, vous aurez versé " + paid + " en tout, soit " + ratio + " du capital en coût."
    }

    var body: some View {
        Card(title: "Coût du crédit") {
            VStack(alignment: .leading, spacing: 8) {
                line("Intérêts", state.interestPaid, cost.interest)
                line("Assurance", state.insurancePaid, cost.insurance)
                if cost.fees > 0.004 { line("Frais de dossier", nil, cost.fees) }
                if cost.guarantee > 0.004 { line("Garantie", nil, cost.guarantee) }
                if cost.penalties > 0.004 { line("Indemnités de remboursement anticipé", state.penaltiesPaid, cost.penalties) }
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text("Total").fontWeight(.semibold)
                    Spacer(minLength: 8)
                    Text(Formats.euros(cost.total)).monospacedDigit().fontWeight(.semibold)
                }
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Tableau calculé au centime, sur des mois égaux. L'offre de la banque peut différer de quelques centimes, et de davantage si la première échéance est partielle.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct LoanYearPart: Identifiable {
    var year: String
    var kind: String
    var amount: Double
    var id: String { year + kind }
}

/// Ce que chaque année rembourse en capital et coûte en intérêts et assurance.
struct LoanYearsCard: View {
    var years: [Loan.Year]

    private var parts: [LoanYearPart] {
        var result: [LoanYearPart] = []
        for year in years {
            result.append(LoanYearPart(year: year.year, kind: "Capital", amount: year.repaid))
            result.append(LoanYearPart(year: year.year, kind: "Intérêts", amount: year.interest))
            if year.insurance > 0.004 { result.append(LoanYearPart(year: year.year, kind: "Assurance", amount: year.insurance)) }
        }
        return result
    }

    var body: some View {
        Card(title: "Par année : capital remboursé, intérêts, assurance") {
            Chart(parts) { part in
                BarMark(x: .value("Année", part.year), y: .value("Montant", part.amount))
                    .foregroundStyle(by: .value("Nature", part.kind))
            }
            .chartForegroundStyleScale(["Capital": Color.accentColor, "Intérêts": Color.orange, "Assurance": Color.gray])
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 8))
            }
            .frame(height: 180)
            .accessibilityLabel("Répartition de chaque année entre capital remboursé, intérêts et assurance")
        }
    }
}

// MARK: Tableau d'amortissement

struct ScheduleLine: View {
    var label: String
    var cells: [String]
    var isHeader = false
    var isDimmed = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .frame(width: 130, alignment: .leading)
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                Text(cell)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(isHeader ? .caption.weight(.semibold) : .callout)
        .foregroundStyle(isHeader || isDimmed ? Color.secondary : Color.primary)
    }
}

struct LoanScheduleCard: View {
    var loan: Loan
    var years: [Loan.Year]
    var paidCount: Int
    var thisYear: String
    @State private var expanded: Set<String> = []
    @State private var hasOpened = false

    private func cells(_ row: Loan.Installment) -> [String] {
        [Formats.euros(row.total), Formats.euros(row.interest), Formats.euros(row.repaid), Formats.euros(row.insurance), Formats.euros(row.balance)]
    }

    private func label(_ row: Loan.Installment) -> String {
        var text = Formats.monthLabel(row.month)
        if row.isDeferred { text += " · différé" }
        if row.early > 0.004 { text += " · anticipé" }
        return text
    }

    var body: some View {
        Card(title: "Tableau d'amortissement") {
            VStack(alignment: .leading, spacing: 6) {
                ScheduleLine(label: "Période", cells: ["Versé", "Intérêts", "Capital", "Assurance", "Capital restant"], isHeader: true)
                Divider()
                ForEach(years) { year in
                    let isOpen: Bool = expanded.contains(year.year)
                    Button {
                        if isOpen { expanded.remove(year.year) } else { expanded.insert(year.year) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(width: 10)
                            ScheduleLine(label: year.year + " · \(year.rows.count) éch.",
                                         cells: [Formats.euros(year.paid), Formats.euros(year.interest), Formats.euros(year.repaid),
                                                 Formats.euros(year.insurance), Formats.euros(year.balance)])
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fontWeight(year.year == thisYear ? .semibold : .regular)
                    if isOpen {
                        ForEach(year.rows) { row in
                            ScheduleLine(label: label(row), cells: cells(row), isDimmed: row.number <= paidCount)
                                .padding(.leading, 14)
                        }
                        Divider()
                    }
                }
                Text("« Versé » comprend l'assurance. « Capital » comprend les remboursements anticipés. Les échéances déjà prélevées sont en gris.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
        }
        .onAppear {
            if !hasOpened {
                expanded.insert(thisYear)
                hasOpened = true
            }
        }
    }
}

// MARK: Simulations

struct LoanEarlyCard: View {
    var loan: Loan
    var state: Loan.State
    var onRecord: (LoanEventRequest) -> Void
    @State private var amount = ""
    @State private var mode: Loan.Event.Mode = .shorten

    private func lines(_ result: Loan.EarlySimulation) -> [(String, String)] {
        var list: [(String, String)] = [("Intérêts économisés", Formats.euros(result.interestSaved))]
        if result.insuranceSaved > 0.004 { list.append(("Assurance économisée", Formats.euros(result.insuranceSaved))) }
        if mode == .shorten {
            let years: Double = Double(result.monthsSaved) / 12
            list.append(("Durée gagnée", "\(result.monthsSaved) mois (" + Formats.decimal((years * 10).rounded() / 10) + " ans)"))
            if let last = result.newLastMonth { list.append(("Nouvelle dernière échéance", Formats.monthLabel(last))) }
        } else {
            list.append(("Nouvelle échéance hors assurance", Formats.euros(result.newPayment)))
            list.append(("Baisse par mois", Formats.euros(state.payment - result.newPayment)))
        }
        list.append(("Indemnité, plafond légal", Formats.euros(result.penaltyCap)))
        list.append(("Gain net, indemnité au plafond", Formats.euros(result.saved - result.penaltyCap)))
        return list
    }

    var body: some View {
        let month: String? = state.nextMonth
        let value: Double = Formats.amount(from: amount) ?? 0
        let result: Loan.EarlySimulation? = month.flatMap { loan.simulateEarly(amount: value, month: $0, mode: mode) }
        Card(title: "Simuler un remboursement anticipé") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("Montant (€)", text: $amount, prompt: Text("ex. 10 000"))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 160)
                    Picker("Effet", selection: $mode) {
                        Text("Raccourcir la durée").tag(Loan.Event.Mode.shorten)
                        Text("Baisser l'échéance").tag(Loan.Event.Mode.lower)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                if let month, let result {
                    Text("Remboursement juste après l'échéance de " + Formats.monthLabel(month) + ".")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(lines(result).enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline) {
                            Text(line.0)
                            Spacer(minLength: 8)
                            Text(line.1).monospacedDigit()
                        }
                    }
                    Button("Enregistrer ce remboursement…") {
                        let event = Loan.Event(id: Identifiers.make("ev"), month: month, kind: .early, amount: result.amount, mode: mode)
                        onRecord(LoanEventRequest(loan: loan, event: event, isNew: true))
                    }
                } else if month == nil {
                    Text("Le prêt est remboursé.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Saisissez un montant pour voir ce qu'il ferait gagner.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("Le plafond légal de l'indemnité (six mois d'intérêts sur le capital remboursé, 3 % du capital restant au plus) vaut pour un prêt immobilier ; votre contrat peut prévoir moins, ou rien.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Liens et événements

struct LoanLinksCard: View {
    var store: DataStore
    var ledger: Ledger
    var loan: Loan
    /// Ma part de l'échéance, assurance comprise.
    var mine: Double
    var onEvent: (LoanEventRequest) -> Void

    private var chargeText: (text: String, isWarning: Bool) {
        guard let charge = ledger.charge(of: loan) else {
            return ("Aucune charge fixe liée. Liez celle qui porte ce que vous payez (un prélèvement, ou votre virement vers le compte commun) depuis « Modifier ».", true)
        }
        let monthly: Double = charge.monthlyAmount
        let base: String = "Charge fixe liée : « " + charge.label + " », " + Formats.euros(monthly) + " par mois."
        if monthly + 0.5 < mine {
            return (base + " Elle est inférieure à votre part de l'échéance (" + Formats.euros(mine) + ").", true)
        }
        if monthly > mine + 0.5 {
            return (base + " Elle couvre votre part de l'échéance (" + Formats.euros(mine) + ") et " + Formats.euros(monthly - mine) + " d'autres dépenses.", false)
        }
        return (base + " Elle correspond à votre part de l'échéance.", false)
    }

    private func describe(_ event: Loan.Event) -> String {
        let month: String = Formats.monthLabel(event.month)
        if event.kind == .rate { return month + " · taux porté à " + Formats.decimal(event.amount) + " %" }
        var text: String = month + " · remboursement anticipé de " + Formats.euros(event.amount)
        text += event.mode == .shorten ? ", durée raccourcie" : ", échéance abaissée"
        if event.penalty > 0.004 { text += ", indemnité " + Formats.euros(event.penalty) }
        return text
    }

    private func remove(_ event: Loan.Event) {
        var changed = loan
        changed.details.events.removeAll { $0.id == event.id }
        _ = store.update { $0.saveLoan(changed) }
    }

    var body: some View {
        let month: String = Dates.month(of: ledger.today)
        let charge = chargeText
        Card(title: "Liens et événements") {
            VStack(alignment: .leading, spacing: 10) {
                Label(charge.text, systemImage: charge.isWarning ? "exclamationmark.triangle" : "link")
                    .font(.callout)
                    .foregroundStyle(charge.isWarning ? Color.orange : Color.primary)
                Divider()
                if loan.details.events.isEmpty {
                    Text("Aucun remboursement anticipé ni changement de taux enregistré.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(loan.details.events) { event in
                    HStack(alignment: .firstTextBaseline) {
                        Text(describe(event))
                        Spacer(minLength: 8)
                        Button("Modifier") { onEvent(LoanEventRequest(loan: loan, event: event, isNew: false)) }
                        Button("Supprimer", role: .destructive) { remove(event) }
                    }
                }
                HStack {
                    Button("Ajouter un remboursement anticipé…") {
                        let event = Loan.Event(id: Identifiers.make("ev"), month: month, kind: .early, amount: 0)
                        onEvent(LoanEventRequest(loan: loan, event: event, isNew: true))
                    }
                    Button("Ajouter un changement de taux…") {
                        let event = Loan.Event(id: Identifiers.make("ev"), month: month, kind: .rate, amount: loan.rate)
                        onEvent(LoanEventRequest(loan: loan, event: event, isNew: true))
                    }
                }
                if !loan.steps.isEmpty {
                    Text("Ce prêt a des paliers de mensualité repris de Balance. Après un changement de taux, ou un remboursement qui abaisse l'échéance, PRISM passe à une échéance constante sur la durée restante.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct LoanEventEditor: View {
    var store: DataStore
    var request: LoanEventRequest
    @State private var month: Date
    @State private var amount: String
    @State private var mode: Loan.Event.Mode
    @State private var penalty: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, request: LoanEventRequest) {
        self.store = store
        self.request = request
        _month = State(initialValue: Formats.date(fromISO: request.event.month + "-01") ?? Date())
        _amount = State(initialValue: request.event.amount > 0 ? Formats.editable(request.event.amount) : "")
        _mode = State(initialValue: request.event.mode)
        _penalty = State(initialValue: request.event.penalty > 0 ? Formats.editable(request.event.penalty) : "")
    }

    private var isRate: Bool { request.event.kind == .rate }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(isRate ? "À partir de l'échéance de (mois)" : "Après l'échéance de (mois)", selection: $month, displayedComponents: .date)
                    TextField(isRate ? "Nouveau taux annuel (%)" : "Montant remboursé (€)", text: $amount, prompt: Text(isRate ? "ex. 2,9" : "0,00"))
                    if !isRate {
                        Picker("Effet", selection: $mode) {
                            Text("Raccourcir la durée").tag(Loan.Event.Mode.shorten)
                            Text("Baisser l'échéance").tag(Loan.Event.Mode.lower)
                        }
                        TextField("Indemnité payée (€)", text: $penalty, prompt: Text("Facultatif"))
                    }
                } footer: {
                    Text(isRate ? "L'échéance est recalculée sur la durée restante, au nouveau taux."
                         : "Le remboursement est retiré du capital juste après l'échéance du mois choisi.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isRate ? "Changement de taux" : "Remboursement anticipé")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 440, minHeight: 320)
    }

    private func save() {
        guard let value = Formats.amount(from: amount), value > 0 || (isRate && value >= 0) else {
            problem = isRate ? "Indiquez le nouveau taux." : "Indiquez le montant remboursé."
            return
        }
        var event = request.event
        event.month = Dates.month(of: Formats.iso(from: month))
        event.amount = value
        event.mode = mode
        event.penalty = max(0, Formats.amount(from: penalty) ?? 0)
        var changed = request.loan
        changed.details.events.removeAll { $0.id == event.id }
        changed.details.events.append(event)
        changed.details.events.sort { $0.month < $1.month }
        if store.update({ $0.saveLoan(changed) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}

// MARK: Fiche du prêt

struct LoanEditor: View {
    var store: DataStore
    var loan: Loan?
    var onSaved: (Loan) -> Void
    private var charges: [Recurrence]
    private var properties: [Property]
    @State private var name: String
    @State private var capital: String
    @State private var rate: String
    @State private var months: Int
    @State private var start: Date
    @State private var paymentDay: Int
    @State private var deferKind: Loan.DeferKind
    @State private var deferMonths: Int
    @State private var insuranceKind: Loan.InsuranceKind
    @State private var insurance: String
    @State private var insuranceRate: String
    @State private var fees: String
    @State private var guarantee: String
    @State private var assetValue: String
    @State private var propertyID: String
    @State private var hasOwnShare: Bool
    @State private var ownShare: String
    @State private var myInsurance: String
    @State private var recurrenceID: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private static func text(_ value: Double?, zeroIsEmpty: Bool = true) -> String {
        guard let value else { return "" }
        return zeroIsEmpty && abs(value) < 0.000001 ? "" : Formats.editable(value)
    }

    init(store: DataStore, ledger: Ledger, request: LoanRequest, onSaved: @escaping (Loan) -> Void) {
        let loan = request.loan
        self.store = store
        self.loan = loan
        self.onSaved = onSaved
        self.charges = ledger.recurrences.filter { $0.kind != .income }.sorted { $0.label < $1.label }
        self.properties = ledger.propertyReports.map { $0.property }.filter { !$0.isImplicit }
        let details = loan?.details ?? Loan.Details()
        _name = State(initialValue: loan?.name ?? "")
        _capital = State(initialValue: LoanEditor.text(loan?.capital))
        _rate = State(initialValue: LoanEditor.text(loan?.rate))
        _months = State(initialValue: loan?.months ?? 240)
        _start = State(initialValue: Formats.date(fromISO: (loan?.start ?? Dates.month(of: ledger.today)) + "-01") ?? Date())
        _paymentDay = State(initialValue: details.paymentDay ?? 0)
        _deferKind = State(initialValue: details.deferKind)
        _deferMonths = State(initialValue: max(1, details.deferMonths))
        _insuranceKind = State(initialValue: details.insuranceKind)
        _insurance = State(initialValue: LoanEditor.text(loan?.insurance))
        _insuranceRate = State(initialValue: LoanEditor.text(details.insuranceRate))
        _fees = State(initialValue: LoanEditor.text(details.fees))
        _guarantee = State(initialValue: LoanEditor.text(details.guarantee))
        _assetValue = State(initialValue: LoanEditor.text(loan?.assetValue))
        _propertyID = State(initialValue: details.propertyID ?? request.propertyID ?? "")
        _hasOwnShare = State(initialValue: details.shareOverride != nil)
        _ownShare = State(initialValue: LoanEditor.text(details.shareOverride, zeroIsEmpty: false))
        _myInsurance = State(initialValue: LoanEditor.text(details.myInsurance))
        _recurrenceID = State(initialValue: details.recurrenceID ?? "")
    }

    /// Montant d'un champ ; un champ vide vaut zéro, un texte illisible vaut nil.
    private func value(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        guard let number = Formats.amount(from: trimmed), number >= 0 else { return nil }
        return number
    }

    private var property: Property? { properties.first { $0.id == propertyID } }

    /// Le prêt tel que la fiche le décrit, ou le premier problème rencontré.
    private func build() -> (loan: Loan?, problem: String?) {
        let title = name.trimmingCharacters(in: .whitespaces)
        if title.isEmpty { return (nil, "Donnez un nom au prêt.") }
        guard let amount = value(capital), amount > 0 else { return (nil, "Indiquez le capital emprunté.") }
        let numbers: [Double?] = [value(rate), value(insurance), value(insuranceRate), value(fees), value(guarantee),
                                  value(assetValue), value(ownShare), value(myInsurance)]
        if numbers.contains(where: { $0 == nil }) { return (nil, "Un montant n'est pas reconnu.") }
        let read: [Double] = numbers.map { $0 ?? 0 }
        if hasOwnShare && read[6] > 100 { return (nil, "Une part ne peut pas dépasser 100 %.") }
        var details = loan?.details ?? Loan.Details()
        details.paymentDay = paymentDay > 0 ? paymentDay : nil
        details.deferKind = deferKind
        details.deferMonths = deferKind == .none ? 0 : min(deferMonths, max(0, months - 1))
        details.insuranceKind = insuranceKind
        details.insuranceRate = read[2]
        details.fees = read[3]
        details.guarantee = read[4]
        let attached: Property? = property
        details.propertyID = attached?.id
        details.shareOverride = attached != nil && hasOwnShare ? read[6] : nil
        details.myInsurance = myInsurance.trimmingCharacters(in: .whitespaces).isEmpty ? nil : read[7]
        details.recurrenceID = recurrenceID.isEmpty ? nil : recurrenceID
        if attached != nil {
            // Rattaché à un bien : le partage et la valeur se lisent sur le bien.
            details.isShared = false
            details.countsAdvance = false
        }
        let asset: Double? = attached == nil && read[5] > 0 ? read[5] : nil
        let built = Loan(id: loan?.id ?? Identifiers.make("ln"), name: title, bankID: loan?.bankID, capital: amount, rate: read[0],
                         months: months, start: Dates.month(of: Formats.iso(from: start)), insurance: read[1],
                         assetValue: asset, steps: loan?.steps ?? [], details: details)
        return (built, nil)
    }

    private var paymentPreview: String {
        guard let built = build().loan else { return "" }
        if !built.steps.isEmpty { return "Ce prêt a des paliers de mensualité repris de Balance : ils sont conservés." }
        let rows = built.schedule
        guard let regular = rows.first(where: { !$0.isDeferred }) else { return "" }
        var text: String = "Échéance hors assurance : " + Formats.euros(regular.payment)
        if regular.insurance > 0.004 { text += ", assurance " + Formats.euros(regular.insurance) }
        if let last = rows.last { text += ". Dernière échéance en " + Formats.monthLabel(last.month) + "." }
        return text
    }

    private var propertyNote: String {
        guard let property else {
            return "Sans bien, ce prêt est suivi seul. Créez un bien pour y regrouper plusieurs prêts et régler la part de chacun."
        }
        if !property.isShared { return "La valeur de « " + property.name + " » se règle sur le bien." }
        return hasOwnShare
            ? "Ce prêt garde sa propre clé. La part d'équilibre du bien se recalcule sur ses autres prêts."
            : "Ce prêt suit la clé de « " + property.name + " », calculée sur l'ensemble de ses prêts."
    }

    private var mainSection: some View {
        Section {
            TextField("Nom", text: $name, prompt: Text("ex. Prêt principal"))
            TextField("Capital emprunté (€)", text: $capital, prompt: Text("0,00"))
            TextField("Taux annuel hors assurance (%)", text: $rate, prompt: Text("ex. 3,6"))
            Stepper("Durée totale : \(months) mois (\(Formats.decimal(Double(months) / 12)) ans)", value: $months, in: 1...480)
            DatePicker("Première échéance (mois)", selection: $start, displayedComponents: .date)
            Picker("Jour du prélèvement", selection: $paymentDay) {
                Text("Non précisé").tag(0)
                ForEach(1...31, id: \.self) { day in
                    Text(String(day)).tag(day)
                }
            }
        } header: {
            Text("Le prêt")
        } footer: {
            Text(paymentPreview)
        }
    }

    private var deferSection: some View {
        Section {
            Picker("Différé", selection: $deferKind) {
                Text("Aucun").tag(Loan.DeferKind.none)
                Text("Partiel : intérêts seuls").tag(Loan.DeferKind.partial)
                Text("Total : rien n'est payé").tag(Loan.DeferKind.total)
            }
            if deferKind != .none {
                Stepper("Pendant \(deferMonths) mois", value: $deferMonths, in: 1...60)
            }
        } footer: {
            Text("Le différé est compris dans la durée totale. En différé total, les intérêts s'ajoutent au capital.")
        }
    }

    private var insuranceSection: some View {
        Section {
            Picker("Assurance", selection: $insuranceKind) {
                Text("Montant fixe par mois").tag(Loan.InsuranceKind.fixed)
                Text("% du capital emprunté").tag(Loan.InsuranceKind.initial)
                Text("% du capital restant dû").tag(Loan.InsuranceKind.remaining)
            }
            if insuranceKind == .fixed {
                TextField("Assurance (€ par mois)", text: $insurance, prompt: Text("Facultatif"))
            } else {
                TextField("Taux annuel d'assurance (%)", text: $insuranceRate, prompt: Text("ex. 0,30"))
            }
            TextField("Frais de dossier (€)", text: $fees, prompt: Text("Facultatif"))
            TextField("Garantie : caution ou hypothèque (€)", text: $guarantee, prompt: Text("Facultatif"))
        } header: {
            Text("Assurance et frais")
        }
    }

    private var propertySection: some View {
        Section {
            Picker("Bien financé", selection: $propertyID) {
                Text("Aucun").tag("")
                ForEach(properties) { property in
                    Text(property.name).tag(property.id)
                }
            }
            if let property {
                if property.isShared {
                    Toggle("Clé propre à ce prêt", isOn: $hasOwnShare)
                    if hasOwnShare {
                        TextField("Votre part de ce prêt (%)", text: $ownShare, prompt: Text("ex. 100 si vous le portez seul"))
                    }
                    TextField("Votre assurance (€ par mois)", text: $myInsurance, prompt: Text("Si elle ne suit pas votre part du prêt"))
                }
            } else {
                TextField("Valeur actuelle du bien (€)", text: $assetValue, prompt: Text("Facultatif"))
            }
        } header: {
            Text("Le bien")
        } footer: {
            Text(propertyNote)
        }
    }

    private var chargeSection: some View {
        Section {
            Picker("Charge fixe liée", selection: $recurrenceID) {
                Text("Aucune").tag("")
                ForEach(charges) { charge in
                    Text(charge.label + " · " + Formats.euros(charge.amount)).tag(charge.id)
                }
            }
        } footer: {
            Text("Celle qui porte ce que vous payez réellement : le prélèvement du prêt, ou votre virement vers le compte commun.")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                mainSection
                deferSection
                insuranceSection
                propertySection
                chargeSection
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(loan == nil ? "Nouveau prêt" : "Modifier le prêt")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 520, minHeight: 640)
    }

    private func save() {
        let result = build()
        guard let built = result.loan else {
            problem = result.problem
            return
        }
        if store.update({ $0.saveLoan(built) }) {
            onSaved(built)
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}
