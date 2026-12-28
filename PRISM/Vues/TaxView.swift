//
//  TaxView.swift
//  PRISM
//
//  Paie et impôt : fiches de paie de l'année, estimation de l'impôt sur le
//  revenu, foyer fiscal et dépenses déclarables.
//

import Foundation
import SwiftUI

struct PayslipRequest: Identifiable {
    let id = UUID()
    var payslip: Payslip
    var isNew: Bool
}

struct TaxView: View {
    var store: DataStore
    var ledger: Ledger
    @State private var year: Int?
    @State private var request: PayslipRequest?
    @State private var isEditingHousehold = false

    private var currentYear: Int { Int(ledger.today.prefix(4)) ?? 2026 }

    private func newPayslip(_ shown: Int) {
        let month: String = shown == currentYear ? Dates.month(of: ledger.today) : String(shown) + "-01"
        request = PayslipRequest(payslip: Payslip(id: Identifiers.make("ps"), month: month), isNew: true)
    }

    private func yearPicker(_ shown: Int) -> some View {
        HStack(spacing: 8) {
            Button { year = shown - 1 } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Année précédente")
            Text(String(shown)).fontWeight(.semibold).monospacedDigit()
            Button { year = shown + 1 } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Année suivante")
            if shown != currentYear {
                Button("Cette année") { year = nil }
            }
        }
        .buttonStyle(.borderless)
    }

    private func figures(_ report: TaxYearReport) -> some View {
        let estimate = report.estimate
        let refund: Bool = report.balance >= 0
        let rate: String = Formats.decimal((estimate.averageRate * 1000).rounded() / 10) + " %"
        let bracket: String = "tranche à \(Int((estimate.marginalRate * 100).rounded())) %"
        return SpanGrid(spacing: 12) {
            KeyFigure(title: "Impôt net estimé", value: Formats.euros(estimate.tax), note: "barème 2026, indicatif").gridSpan(3)
            KeyFigure(title: refund ? "Remboursement probable" : "Complément probable", value: Formats.euros(abs(report.balance)),
                      note: "prélevé sur l'année moins impôt estimé", color: refund ? Color.green : Color.orange).gridSpan(3)
            KeyFigure(title: "Taux moyen", value: rate, note: bracket).gridSpan(3)
            KeyFigure(title: "Net versé", value: Formats.euros(report.netTotal),
                      note: report.monthCount == 1 ? "sur 1 fiche de paie" : "sur \(report.monthCount) mois de fiches de paie").gridSpan(3)
        }
    }

    private func calculation(_ report: TaxYearReport, _ shown: Int) -> some View {
        let estimate = report.estimate
        let household = report.household
        let smoothing: Double = report.monthsLeft > 0 ? -report.balance / Double(report.monthsLeft) : 0
        return Card(title: "Du revenu à l'impôt") {
            yearPicker(shown)
        } content: {
            CompactRow(title: "Revenu projeté", detail: "net imposable, sur l'année", amount: Formats.euros(report.projectedTaxable))
            CompactRow(title: "Abattement de 10 %", detail: "frais professionnels", amount: Formats.euros(-estimate.allowance))
            CompactRow(title: "Revenu imposable", detail: "", amount: Formats.euros(estimate.taxableIncome))
            CompactRow(title: "Quotient familial", detail: Formats.decimal(estimate.parts) + " parts", amount: Formats.euros(estimate.quotient))
            CompactRow(title: "Impôt avant décote", detail: estimate.isCapped ? "avantage du quotient plafonné" : "", amount: Formats.euros(estimate.beforeRelief))
            if estimate.relief > 0.004 {
                CompactRow(title: "Décote", detail: "", amount: Formats.euros(-estimate.relief))
            }
            Divider()
            CompactRow(title: "Impôt net estimé", detail: "", amount: Formats.euros(estimate.tax))
            CompactRow(title: "Prélevé sur l'année", detail: "projection du prélèvement à la source", amount: Formats.euros(report.withheldYear))
            if household.isCouple && report.spouseWithheld <= 0 {
                Label("Le prélèvement à la source du conjoint n'est pas renseigné : le solde est sous-estimé d'autant.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if report.monthsLeft > 0, abs(smoothing) > 1 {
                Text("Pour lisser d'ici décembre : " + Formats.signedEuros(smoothing) + " de prélèvement mensuel sur les \(report.monthsLeft) mois restants.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text("Estimation à partir de \(report.monthCount) mois de fiches de paie projetés sur l'année. Ce n'est pas un conseil fiscal ; le montant officiel dépend de votre déclaration.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func householdCard(_ report: TaxYearReport) -> some View {
        let household = report.household
        return Card(title: "Foyer fiscal") {
            Button("Modifier…") { isEditingHousehold = true }.buttonStyle(.link)
        } content: {
            HStack(spacing: 6) {
                Pill(text: household.isCouple ? "marié ou pacsé" : "célibataire", tone: .accent)
                Pill(text: Formats.decimal(household.parts) + " parts" + (household.manualParts != nil ? " (saisi)" : ""))
                Pill(text: household.children == 0 ? "sans enfant à charge" : (household.children == 1 ? "1 enfant" : "\(household.children) enfants"))
            }
            LineRow(symbol: "person", title: household.firstName, detail: report.declarantSource,
                    amount: Formats.euros(report.declarantTaxable), note: "net imposable")
            if household.isCouple {
                Divider()
                LineRow(symbol: "person", tone: .neutral, title: household.secondName, detail: report.spouseSource,
                        amount: Formats.euros(report.spouseTaxable), note: "net imposable")
            }
        }
    }

    private func payslipsCard(_ report: TaxYearReport, _ shown: Int) -> some View {
        Card(title: "Fiches de paie " + String(shown)) {
            Button("Ajouter…") { newPayslip(shown) }.buttonStyle(.link)
        } content: {
            if report.payslips.isEmpty {
                Text("Aucune fiche de paie pour " + String(shown) + ". Saisir une fiche alimente l'estimation, et peut créer l'opération de salaire.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(report.payslips) { payslip in
                    if payslip.id != report.payslips.first?.id { Divider() }
                    Button {
                        request = PayslipRequest(payslip: payslip, isNew: false)
                    } label: {
                        LineRow(symbol: "doc.text", title: Formats.monthLabel(payslip.month).capitalized + (payslip.label.map { " · " + $0 } ?? ""),
                                detail: "imposable " + Formats.euros(payslip.taxable) + " · prélevé " + Formats.euros(payslip.withheld),
                                amount: Formats.euros(payslip.net), note: "net à payer")
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Supprimer", role: .destructive) {
                            store.update { $0.deleteRow(sheet: "Payslips", id: payslip.id) }
                        }
                    }
                }
            }
        }
    }

    private func casesCard(_ report: TaxYearReport, _ shown: Int) -> some View {
        Card(title: "Dépenses déclarables " + String(shown)) {
            Text("d'après vos opérations étiquetées").font(.caption).foregroundStyle(.secondary)
        } content: {
            if report.cases.isEmpty {
                Text("Aucune opération étiquetée pour " + String(shown) + ". Une case fiscale se choisit dans la fiche d'une opération.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(report.cases) { entry in
                    if entry.id != report.cases.first?.id { Divider() }
                    LineRow(symbol: "tag", title: entry.definition.code + " · " + entry.definition.label,
                            detail: "\(entry.count) opération\(entry.count > 1 ? "s" : "") · " + entry.definition.note,
                            amount: Formats.euros(entry.retained),
                            note: entry.definition.kind != .deduction ? "gain " + Formats.euros(entry.gain) : "déduit du revenu") {
                        if entry.isCapped { Pill(text: "plafonné", tone: .warn) }
                    }
                }
            }
            if report.credits > 0.004 {
                CompactRow(title: "Crédits d'impôt", detail: "remboursés même sans impôt dû", amount: Formats.euros(report.credits))
            }
            if report.reductions > 0.004 {
                CompactRow(title: "Réductions", detail: "dans la limite de l'impôt dû", amount: Formats.euros(report.reductions))
            }
            if report.deductions > 0.004 {
                CompactRow(title: "Charges déduites", detail: "du revenu imposable", amount: Formats.euros(report.deductions))
            }
            Text("Taux et plafonds indicatifs, révisés à chaque loi de finances : ce tableau prépare la déclaration, il ne la remplace pas.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    var body: some View {
        let shown: Int = year ?? currentYear
        let report = ledger.taxReport(year: String(shown))
        let household = report.household

        ScreenScroll {
            figures(report)
            SpanGrid(spacing: 14) {
                calculation(report, shown).gridSpan(7)
                householdCard(report).gridSpan(5)
            }
            SpanGrid(spacing: 14) {
                payslipsCard(report, shown).gridSpan(6)
                casesCard(report, shown).gridSpan(6)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    newPayslip(shown)
                } label: {
                    Label("Nouvelle fiche de paie", systemImage: "plus")
                }
            }
        }
        .navigationTitle("Paie et impôt")
        .sheet(item: $request) { request in
            PayslipEditor(store: store, ledger: ledger, request: request)
        }
        .sheet(isPresented: $isEditingHousehold) {
            HouseholdEditor(store: store, household: household)
        }
    }
}

struct PayslipEditor: View {
    var store: DataStore
    var isNew: Bool
    @State private var payslip: Payslip
    @State private var month: Date
    @State private var label: String
    @State private var gross: String
    @State private var net: String
    @State private var taxable: String
    @State private var withheld: String
    @State private var problem: String?
    @State private var postsOperation: Bool
    @State private var paidOn: Date
    @State private var accountID: String
    @State private var updatesRecurrence: Bool
    private var accounts: [Account]
    private var linkedFlow: Flow?
    private var recurrence: Recurrence?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, ledger: Ledger, request: PayslipRequest) {
        self.store = store
        self.isNew = request.isNew
        let payslip = request.payslip
        let linked = ledger.salaryFlow(forPayslip: payslip.id)
        let recurrence = ledger.salaryRecurrence
        self.accounts = ledger.cashAccounts
        self.linkedFlow = linked
        self.recurrence = recurrence
        // Par défaut : une fiche nouvelle crée son opération ; une fiche déjà liée la met à jour.
        _postsOperation = State(initialValue: request.isNew || linked != nil)
        _paidOn = State(initialValue: Formats.date(fromISO: linked?.date ?? ledger.today) ?? Date())
        _accountID = State(initialValue: linked?.accountID ?? recurrence?.accountID ?? ledger.cashAccounts.first?.id ?? "")
        _updatesRecurrence = State(initialValue: request.isNew && recurrence != nil)
        _payslip = State(initialValue: payslip)
        _month = State(initialValue: Formats.date(fromISO: payslip.month + "-01") ?? Date())
        _label = State(initialValue: payslip.label ?? "")
        _gross = State(initialValue: payslip.gross > 0 ? Formats.editable(payslip.gross) : "")
        _net = State(initialValue: payslip.net > 0 ? Formats.editable(payslip.net) : "")
        _taxable = State(initialValue: payslip.taxable > 0 ? Formats.editable(payslip.taxable) : "")
        _withheld = State(initialValue: payslip.withheld > 0 ? Formats.editable(payslip.withheld) : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Mois", selection: $month, displayedComponents: .date)
                    TextField("Libellé", text: $label, prompt: Text("Facultatif"))
                }
                Section {
                    TextField("Brut (€)", text: $gross, prompt: Text("0,00"))
                    TextField("Net à payer (€)", text: $net, prompt: Text("0,00"))
                    TextField("Net imposable (€)", text: $taxable, prompt: Text("0,00"))
                    TextField("Prélèvement à la source (€)", text: $withheld, prompt: Text("0,00"))
                }
                Section {
                    Toggle(linkedFlow == nil ? "Créer l'opération de salaire" : "Mettre à jour l'opération de salaire", isOn: $postsOperation)
                    if postsOperation {
                        DatePicker("Versé le", selection: $paidOn, displayedComponents: .date)
                        Picker("Compte", selection: $accountID) {
                            ForEach(accounts) { account in
                                Text(account.name).tag(account.id)
                            }
                        }
                    }
                    if let recurrence {
                        Toggle("Aligner le revenu récurrent « " + recurrence.label + " »", isOn: $updatesRecurrence)
                    }
                } header: {
                    Text("Reporter le net à payer")
                } footer: {
                    Text(postingNote)
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "Nouvelle fiche de paie" : "Modifier la fiche de paie")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 560)
    }

    private var postingNote: String {
        var parts: [String] = []
        if postsOperation {
            parts.append(linkedFlow == nil ? "Le net à payer devient un revenu dans Opérations." : "L'opération liée reprend le net à payer, la date et le compte.")
        }
        if let recurrence {
            parts.append(updatesRecurrence
                ? "Le revenu récurrent passe de " + Formats.euros(recurrence.amount) + " au net à payer : le budget et la prévision suivent."
                : "Le revenu récurrent reste à " + Formats.euros(recurrence.amount) + ".")
        } else {
            parts.append("Aucun revenu récurrent « Salaire » : le budget garde son revenu actuel. Créez-en un dans Charges fixes pour qu'il suive.")
        }
        parts.append("La répartition du couple vous proposera ce montant, sans l'appliquer d'office.")
        return parts.joined(separator: " ")
    }

    private func save() {
        var ready = payslip
        var values: [Double] = []
        for text in [gross, net, taxable, withheld] {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard let value = trimmed.isEmpty ? 0 : Formats.amount(from: trimmed), value >= 0 else {
                problem = "Montant non reconnu : « " + text + " »."
                return
            }
            values.append(value)
        }
        guard values[2] > 0 else {
            problem = "Indiquez au moins le net imposable."
            return
        }
        ready.month = Dates.month(of: Formats.iso(from: month))
        ready.label = label.trimmingCharacters(in: .whitespaces).isEmpty ? nil : label.trimmingCharacters(in: .whitespaces)
        ready.gross = values[0]
        ready.net = values[1]
        ready.taxable = values[2]
        ready.withheld = values[3]
        let posting = PayslipPosting(createsOperation: postsOperation, date: Formats.iso(from: paidOn), accountID: accountID,
                                     updatesRecurrence: updatesRecurrence)
        let now = ISO8601DateFormatter().string(from: Date())
        if store.update({ try $0.savePayslip(ready, posting: posting, now: now) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}

struct HouseholdEditor: View {
    var store: DataStore
    @State private var household: TaxHousehold
    @State private var firstName: String
    @State private var secondName: String
    @State private var parts: String
    @State private var spouseIncome: String
    @State private var spouseWithheld: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, household: TaxHousehold) {
        self.store = store
        _household = State(initialValue: household)
        _firstName = State(initialValue: household.declarantName ?? "")
        _secondName = State(initialValue: household.spouseName ?? "")
        _parts = State(initialValue: household.manualParts.map { Formats.editable($0) } ?? "")
        _spouseIncome = State(initialValue: household.spouseIncome > 0 ? Formats.editable(household.spouseIncome) : "")
        _spouseWithheld = State(initialValue: household.spouseWithheld > 0 ? Formats.editable(household.spouseWithheld) : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Situation", selection: $household.isCouple) {
                        Text("Célibataire").tag(false)
                        Text("Marié ou pacsé").tag(true)
                    }
                    Stepper("Enfants à charge : \(household.children)", value: $household.children, in: 0...12)
                    Stepper("Dont enfants de moins de 6 ans : \(household.childrenUnderSix)", value: $household.childrenUnderSix, in: 0...12)
                    Stepper("Membres de plus de 65 ans : \(household.over65)", value: $household.over65, in: 0...6)
                    Toggle("Invalidité ou enfant handicapé", isOn: $household.isDisabled)
                    TextField("Nombre de parts", text: $parts, prompt: Text("calculé : " + Formats.decimal(household.automaticParts)))
                }
                Section {
                    TextField("Prénom du déclarant", text: $firstName, prompt: Text("Moi"))
                    if household.isCouple {
                        TextField("Prénom du conjoint", text: $secondName, prompt: Text("Conjoint"))
                        TextField("Net imposable annuel du conjoint (€)", text: $spouseIncome, prompt: Text("0"))
                        TextField("Prélèvement à la source annuel du conjoint (€)", text: $spouseWithheld, prompt: Text("0"))
                    }
                } footer: {
                    Text("Les fiches de paie saisies sont celles du déclarant. Les prénoms servent aussi à reconnaître les comptes du foyer.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Foyer fiscal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                }
            }
        }
        .frame(minWidth: 440, minHeight: 420)
    }

    private func number(_ text: String) -> Double?? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .some(nil) }
        guard let value = Formats.amount(from: trimmed), value >= 0 else { return nil }
        return .some(value)
    }

    private func save() {
        guard let partsValue = number(parts), let income = number(spouseIncome), let withheld = number(spouseWithheld) else {
            problem = "Un montant n'est pas reconnu."
            return
        }
        var ready = household
        ready.manualParts = partsValue.flatMap { $0 > 0 ? $0 : nil }
        ready.spouseIncome = income ?? 0
        ready.spouseWithheld = withheld ?? 0
        let first = firstName.trimmingCharacters(in: .whitespaces), second = secondName.trimmingCharacters(in: .whitespaces)
        ready.declarantName = first.isEmpty ? nil : first
        ready.spouseName = second.isEmpty ? nil : second
        if store.update({ $0.saveTaxHousehold(ready) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}
