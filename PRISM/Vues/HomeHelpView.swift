//
//  HomeHelpView.swift
//  PRISM
//
//  Emploi à domicile et garde d'enfant : coût réel de chaque intervenant,
//  aides, crédit d'impôt après plafonds, et obligations à tenir.
//

import Foundation
import SwiftUI

struct HelperRequest: Identifiable {
    let id = UUID()
    var person: HomeHelper
    var isNew: Bool
}

struct HomeHelpView: View {
    var store: DataStore
    var ledger: Ledger
    @State private var year: Int?
    @State private var request: HelperRequest?
    @State private var isEditingSettings = false
    @State private var isEditingRates = false

    private var currentYear: Int { Int(ledger.today.prefix(4)) ?? 2026 }

    var body: some View {
        let shown = String(year ?? currentYear)
        let version = ledger.homeHelp(year: shown)
        let config = version.config
        let context = ledger.homeHelpContext(year: shown, config: config)
        let summary = HomeHelpSummary(year: shown, config: config, context: context)

        ScreenScroll {
            HStack(spacing: 8) {
                Button { year = (year ?? currentYear) - 1 } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Exercice précédent")
                Text("Exercice " + shown).font(.headline)
                Button { year = (year ?? currentYear) + 1 } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Exercice suivant")
                if year != nil, year != currentYear {
                    Button("Cette année") { year = nil }
                }
                Spacer()
                if !version.isOwn {
                    Text(version.source.map { "reconduit depuis " + $0 + " : une modification ne vaudra que pour " + shown }
                         ?? "aucun intervenant pour l'instant : ajoutez-en un avec le bouton +")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.borderless)
            SpanGrid(spacing: 12) {
                KeyFigure(title: "Dépensé sur l'année", value: Formats.euros(summary.totalPaid), note: "salaires, cotisations, factures").gridSpan(3)
                KeyFigure(title: "Aides", value: Formats.euros(summary.totalAids), note: "déduction forfaitaire, CMG, CESU préfinancé", color: .green).gridSpan(3)
                KeyFigure(title: "Crédit d'impôt estimé", value: Formats.euros(summary.credit), note: "50 % des dépenses retenues", color: .green).gridSpan(3)
                KeyFigure(title: "Coût réel de l'année", value: Formats.euros(summary.netCost), note: "ce qui reste à votre charge").gridSpan(3)
            }
            SpanGrid(spacing: 14) {
                ForEach(summary.lines) { line in
                    HelperSection(line: line, onEdit: { request = HelperRequest(person: line.person, isNew: false) })
                        .gridSpan(6)
                }
            }
            SpanGrid(spacing: 14) {
                if !summary.lines.isEmpty {
                    creditCard(summary, year: shown).gridSpan(6)
                }
                VStack(spacing: 14) {
                    Card(title: "Paramètres") {
                        HStack(spacing: 8) {
                            Button("Modifier…") { isEditingSettings = true }
                            Button("Barèmes…") { isEditingRates = true }
                        }
                        .buttonStyle(.borderless)
                    } content: {
                        CompactRow(title: "CESU préfinancé par l'employeur", detail: "par an", amount: Formats.euros(config.prefinanced))
                        CompactRow(title: "Ressources mensuelles retenues pour le CMG",
                                   detail: config.monthlyIncome != nil ? "saisies" : "revenus " + context.incomeYear, amount: Formats.euros(context.monthlyIncome))
                        if config.monthlyIncome == nil && !context.incomeIsReliable {
                            Label("Les revenus de " + context.incomeYear + " ne sont pas relevés : le CMG estimé est approximatif. Saisissez les ressources retenues par la CAF, ou le CMG de votre décompte.", systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .foregroundStyle(.orange)
                        }
                        Text("Foyer : \(context.children) enfant\(context.children > 1 ? "s" : ""), dont \(context.childrenUnderSix) de moins de 6 ans. Le nombre d'enfants se règle dans Paie et impôt › Foyer fiscal.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Card(title: "Obligations") {
                        ForEach(config.tasks) { task in
                            let status = task.status(year: shown, today: ledger.today)
                            let rhythm: String = task.frequency == "monthly" ? "chaque mois" : (task.frequency == "yearly" ? "chaque année" : "une fois")
                            SettingRow(title: task.label, detail: rhythm + " · " + task.note) {
                                if status == .late { Pill(text: "en retard", tone: .warn) }
                                Toggle(task.label, isOn: Binding(get: { status == .done }, set: { isDone in
                                    change(shown, config) { copy in
                                        guard let index = copy.tasks.firstIndex(where: { $0.id == task.id }) else { return }
                                        let key = task.key(year: shown, today: ledger.today)
                                        if isDone { copy.tasks[index].done.insert(key) } else { copy.tasks[index].done.remove(key) }
                                    }
                                }))
                                .labelsHidden()
                            }
                        }
                    }
                }
                .gridSpan(summary.lines.isEmpty ? 12 : 6)
            }
        }
        .navigationTitle("Emploi à domicile")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    request = HelperRequest(person: HomeHelper(id: Identifiers.make("sp")), isNew: true)
                } label: {
                    Label("Nouvel intervenant", systemImage: "plus")
                }
            }
        }
        .sheet(item: $request) { request in
            HelperEditor(request: request) { person in
                change(shown, config) { copy in
                    if let person {
                        if let index = copy.people.firstIndex(where: { $0.id == person.id }) {
                            copy.people[index] = person
                        } else {
                            copy.people.append(person)
                        }
                    } else {
                        copy.people.removeAll { $0.id == request.person.id }
                    }
                }
            }
        }
        .sheet(isPresented: $isEditingSettings) {
            HomeHelpSettingsEditor(config: config) { prefinanced, income in
                change(shown, config) { copy in
                    copy.prefinanced = prefinanced
                    copy.monthlyIncome = income
                }
            }
        }
        .sheet(isPresented: $isEditingRates) {
            HomeHelpRatesEditor(rates: config.rates) { rates in
                change(shown, config) { $0.rates = rates }
            }
        }
    }

    /// Modifie l'exercice affiché. Un exercice reconduit devient une copie : les années passées ne changent pas.
    private func change(_ year: String, _ config: HomeHelpConfig, _ edit: (inout HomeHelpConfig) -> Void) {
        var copy = config
        edit(&copy)
        let now = ISO8601DateFormatter().string(from: Date())
        store.update { $0.saveHomeHelp(year: year, config: copy, now: now) }
    }

    /// Le prévu des réglages face aux opérations marquées de la case, celles dont Paie et impôt tire son crédit.
    @ViewBuilder
    private func checkRow(_ check: HomeHelpCheck, code: String) -> some View {
        if check.hasActual {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Opérations marquées " + code)
                    Text("ce que Paie et impôt retient à ce jour").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Pill(text: check.isAligned ? "d'accord avec le prévu" : "écart " + Formats.signedEuros(check.gap), tone: check.isAligned ? .good : .warn)
                Text(Formats.euros(check.actual)).monospacedDigit()
            }
        } else {
            Text("Aucune opération n'est marquée " + code + " : Paie et impôt ne compte pas encore ce crédit. La case se choisit dans la fiche d'une opération.")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private func creditCard(_ summary: HomeHelpSummary, year: String) -> some View {
        Card(title: "Crédit d'impôt") {
            Text("à rapprocher de l'attestation de l'Urssaf").font(.caption).foregroundStyle(.secondary)
        } content: {
            CompactRow(title: "Services à la personne : dépense", detail: "case 7DB", amount: Formats.euros(summary.serviceSpent))
            CompactRow(title: "Plafond du foyer", detail: summary.serviceCapReason ?? "", amount: Formats.euros(summary.serviceCap))
            ThinBar(ratio: summary.serviceCap > 0 ? summary.serviceSpent / summary.serviceCap : 0,
                    color: summary.serviceLost > 0.004 ? Color.orange : Color.accentColor)
            ForEach(summary.subCaps) { cap in
                CompactRow(title: cap.name, detail: cap.lost > 0.004 ? Formats.euros(cap.lost) + " non retenus" : "sous-plafond",
                           amount: Formats.euros(cap.spent) + " sur " + Formats.euros(cap.cap))
            }
            if summary.serviceLost > 0.004 {
                Label(Formats.euros(summary.serviceLost) + " dépassent le plafond et n'ouvrent pas droit au crédit.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            CompactRow(title: "Crédit d'impôt (50 %)", detail: "", amount: Formats.euros(summary.serviceCredit), isPositive: true)
            checkRow(ledger.homeHelpCheck(year: year, code: "7DB", planned: summary.serviceSpent), code: "7DB")
            if summary.childcareSpent > 0.004 || summary.childcareCap > 0 {
                Divider()
                CompactRow(title: "Garde hors du domicile : dépense", detail: "case 7GA", amount: Formats.euros(summary.childcareSpent))
                CompactRow(title: "Plafond", detail: "par enfant de moins de 6 ans", amount: Formats.euros(summary.childcareCap))
                if summary.childcareLost > 0.004 {
                    Label(Formats.euros(summary.childcareLost) + " dépassent le plafond.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                CompactRow(title: "Crédit d'impôt (50 %)", detail: "", amount: Formats.euros(summary.childcareCredit), isPositive: true)
                checkRow(ledger.homeHelpCheck(year: year, code: "7GA", planned: summary.childcareSpent), code: "7GA")
            }
            Text("Les deux dispositifs ne s'additionnent pas dans une même case.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Le détail d'un intervenant : du net versé au coût réel.
struct HelperSection: View {
    var line: HomeHelpSummary.Line
    var onEdit: () -> Void

    private func row(_ title: String, _ amount: Double, strong: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).fontWeight(strong ? .semibold : .regular)
            Spacer(minLength: 8)
            Text(Formats.euros(amount)).monospacedDigit().fontWeight(strong ? .semibold : .regular)
        }
    }

    var body: some View {
        let cost = line.cost
        let person = line.person
        let rhythm: String = Formats.decimal(person.hours) + " h par mois à " + Formats.euros(person.hourlyNet) + " net de l'heure"
        Card(title: person.name.isEmpty ? "Intervenant" : person.name) {
            Button("Modifier…", action: onEdit).buttonStyle(.link)
        } content: {
            HStack(spacing: 6) {
                Pill(text: cost.activity.name, tone: .accent)
                Pill(text: HomeHelpMode.name(person.mode))
            }
            Text(rhythm).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Formats.euros(cost.remaining)).font(.title2.weight(.semibold)).monospacedDigit()
                Text("à votre charge par mois").font(.callout).foregroundStyle(.secondary)
            }
            if cost.isProvider {
                row("Facture mensuelle", cost.cost)
            } else {
                row("Salaire net versé par mois", cost.net)
                row("Cotisations salariales", cost.employeeContributions)
                row("Cotisations patronales", cost.employerContributions)
                row("Coût de l'emploi par mois", cost.cost, strong: true)
            }
            if cost.upkeep + cost.meals > 0.004 {
                row("Indemnités d'entretien", cost.upkeep)
                row("Indemnités de repas", cost.meals)
            }
            if cost.flatDeduction > 0.004 {
                row("Déduction forfaitaire de cotisations", -cost.flatDeduction)
            }
            if let blocked = cost.cmgBlocked, !cost.cmgIsEntered {
                Label("CMG non calculé : " + blocked + ".", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if cost.activity.hasCMG {
                row("CMG, volet cotisations" + (person.enteredCMGContributions != nil ? " (relevé)" : " (estimé)"), -cost.cmgContributions)
                row("CMG, volet rémunération" + (person.enteredCMG != nil ? " (relevé)" : " (estimé)"), -cost.cmgPay)
                if let detail = cost.cmgDetail {
                    Text(cmgExplanation(detail, cost: cost))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if cost.cmgIsEntered, abs(cost.cmg - cost.cmgEstimated) > 1 {
                    Text("La formule donnerait " + Formats.euros(cost.cmgEstimated) + " par mois."
                         + (cost.impliedIncome.map { " Le montant relevé correspond à des ressources de " + Formats.euros($0) + " par mois." } ?? ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if cost.notEligible > 0.004 {
                row("Dont non retenu par le fisc (repas, entretien au-delà du forfait)", cost.notEligible)
            }
            Divider()
            row("Crédit d'impôt sur l'année (\(Formats.decimal(cost.months)) mois)", -line.credit)
            row("Coût réel de l'année", line.yearlyRemaining, strong: true)
        }
    }

    private func cmgExplanation(_ detail: HomeHelpCost.CMGDetail, cost: HomeHelpCost) -> String {
        var text = Formats.decimal(detail.hours) + " h × (" + Formats.euros(detail.referenceRate) + " − " + Formats.euros(detail.income)
            + " × " + String(detail.effort * 100).prefix(6).replacingOccurrences(of: ".", with: ",") + " %) = " + Formats.euros(detail.raw)
            + " · \(detail.childCount) enfant\(detail.childCount > 1 ? "s" : "") à charge"
        if detail.hitsMonthlyCap { text += " · plafond mensuel atteint" }
        if cost.isOverHourlyCap { text += " · coût horaire (" + Formats.euros(detail.hourlyCost) + ") au-dessus du plafond de " + Formats.euros(detail.hourlyCap) }
        if detail.contributionsAreCapped { text += " · cotisations plafonnées" }
        return text
    }
}

struct HelperEditor: View {
    var isNew: Bool
    /// nil = supprimer l'intervenant.
    var onSave: (HomeHelper?) -> Void
    @State private var person: HomeHelper
    @State private var fields: [String: String]
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(request: HelperRequest, onSave: @escaping (HomeHelper?) -> Void) {
        self.isNew = request.isNew
        self.onSave = onSave
        let person = request.person
        _person = State(initialValue: person)
        func text(_ value: Double?) -> String { value.map { $0 == 0 ? "" : Formats.editable($0) } ?? "" }
        _fields = State(initialValue: [
            "net": text(person.hourlyNet), "hours": text(person.hours), "months": Formats.editable(person.months),
            "days": text(person.days), "upkeep": text(person.upkeep), "meals": text(person.meals),
            "cmg": person.enteredCMG.map { Formats.editable($0) } ?? "",
            "cmgContributions": person.enteredCMGContributions.map { Formats.editable($0) } ?? ""
        ])
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { fields[key] ?? "" }, set: { fields[key] = $0 })
    }

    var body: some View {
        let activity = HomeHelpActivity.find(person.activity)
        let isProvider = person.mode == "presta"
        NavigationStack {
            Form {
                Section {
                    TextField("Nom", text: $person.name, prompt: Text("Intervenant ou organisme"))
                    Picker("Activité", selection: $person.activity) {
                        ForEach(HomeHelpActivity.all, id: \.key) { Text($0.name).tag($0.key) }
                    }
                    Picker("Cadre", selection: $person.mode) {
                        ForEach(HomeHelpMode.all, id: \.key) { Text($0.name).tag($0.key) }
                    }
                }
                Section {
                    TextField(isProvider ? "Prix facturé de l'heure (€)" : "Salaire net de l'heure (€)", text: field("net"), prompt: Text("0,00"))
                    TextField("Heures par mois", text: field("hours"), prompt: Text("0"))
                    TextField("Mois d'emploi dans l'année", text: field("months"), prompt: Text("12"))
                    if !isProvider {
                        Toggle("Première année d'emploi direct", isOn: $person.isFirstYear)
                    }
                }
                if activity.hasAllowances && !isProvider {
                    Section("Indemnités (assistante maternelle)") {
                        TextField("Jours d'accueil par mois", text: field("days"), prompt: Text("0"))
                        TextField("Indemnité d'entretien par jour (€)", text: field("upkeep"), prompt: Text("0,00"))
                        TextField("Indemnité de repas par jour (€)", text: field("meals"), prompt: Text("0,00"))
                    }
                }
                if activity.hasCMG {
                    Section {
                        Toggle("Enfant de moins de 3 ans", isOn: $person.isUnderThree)
                        TextField("CMG rémunération relevé, par mois (€)", text: field("cmg"), prompt: Text("estimé"))
                        TextField("CMG cotisations relevé, par mois (€)", text: field("cmgContributions"), prompt: Text("estimé"))
                    } header: {
                        Text("Complément de libre choix du mode de garde")
                    } footer: {
                        Text("Laissez vide pour une estimation. Les montants du décompte Pajemploi, une fois saisis, remplacent le calcul.")
                    }
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
                if !isNew {
                    Section {
                        Button("Supprimer l'intervenant", role: .destructive) {
                            onSave(nil)
                            dismiss()
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "Nouvel intervenant" : "Modifier l'intervenant")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 480, minHeight: 600)
    }

    /// Valeur d'un champ : nil s'il est vide, échec si le texte n'est pas un nombre.
    private func value(_ key: String) throws -> Double? {
        let text = (fields[key] ?? "").trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        guard let number = Formats.amount(from: text), number >= 0 else { throw OperationError.invalid("Valeur non reconnue : « " + text + " ».") }
        return number
    }

    private func save() {
        do {
            var ready = person
            ready.name = person.name.trimmingCharacters(in: .whitespaces)
            ready.hourlyNet = try value("net") ?? 0
            ready.hours = try value("hours") ?? 0
            ready.months = min(12, try value("months") ?? 12)
            ready.days = try value("days") ?? 0
            ready.upkeep = try value("upkeep") ?? 0
            ready.meals = try value("meals") ?? 0
            ready.enteredCMG = try value("cmg")
            ready.enteredCMGContributions = try value("cmgContributions")
            guard ready.hourlyNet > 0, ready.hours > 0 else {
                problem = "Indiquez le tarif horaire et le nombre d'heures par mois."
                return
            }
            if !HomeHelpActivity.find(ready.activity).hasCMG {
                ready.enteredCMG = nil
                ready.enteredCMGContributions = nil
            }
            onSave(ready)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct HomeHelpSettingsEditor: View {
    var onSave: (Double, Double?) -> Void
    @State private var prefinanced: String
    @State private var income: String
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(config: HomeHelpConfig, onSave: @escaping (Double, Double?) -> Void) {
        self.onSave = onSave
        _prefinanced = State(initialValue: config.prefinanced > 0 ? Formats.editable(config.prefinanced) : "")
        _income = State(initialValue: config.monthlyIncome.map { Formats.editable($0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("CESU préfinancé par l'employeur, par an (€)", text: $prefinanced, prompt: Text("0,00"))
                } footer: {
                    Text("Il réduit d'autant la dépense ouvrant droit au crédit d'impôt.")
                }
                Section {
                    TextField("Ressources mensuelles retenues par la CAF (€)", text: $income, prompt: Text("déduites des revenus de N−2"))
                } footer: {
                    Text("Laissez vide pour les déduire des revenus d'il y a deux ans : registre des revenus, sinon fiches de paie, diminués de l'abattement de 10 %.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Paramètres de l'exercice")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        let first = prefinanced.trimmingCharacters(in: .whitespaces), second = income.trimmingCharacters(in: .whitespaces)
                        guard let amount = first.isEmpty ? 0 : Formats.amount(from: first), amount >= 0 else {
                            problem = "Montant du CESU non reconnu."
                            return
                        }
                        var resources: Double?
                        if !second.isEmpty {
                            guard let parsed = Formats.amount(from: second), parsed >= 0 else {
                                problem = "Ressources non reconnues."
                                return
                            }
                            resources = parsed
                        }
                        onSave(amount, resources)
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 320)
    }
}

struct HomeHelpRatesEditor: View {
    var onSave: (HomeHelpRates) -> Void
    @State private var texts: [String: String]
    @State private var effort: [String]
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(rates: HomeHelpRates, onSave: @escaping (HomeHelpRates) -> Void) {
        self.onSave = onSave
        var texts: [String: String] = [:]
        for entry in HomeHelpRates.labels { texts[entry.key] = Formats.editable(rates[entry.key]) }
        _texts = State(initialValue: texts)
        _effort = State(initialValue: rates.effort.map { String($0 * 100).replacingOccurrences(of: ".", with: ",") })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(HomeHelpRates.labels, id: \.key) { entry in
                        TextField(entry.label, text: Binding(get: { texts[entry.key] ?? "" }, set: { texts[entry.key] = $0 }))
                    }
                } footer: {
                    Text("Barèmes 2026 par défaut. Ils changent à chaque loi de finances : vérifiez-les pour chaque exercice.")
                }
                Section("CMG : taux d'effort (%)") {
                    ForEach(0..<3, id: \.self) { index in
                        TextField(index == 2 ? "3 enfants et plus" : (index == 0 ? "1 enfant" : "2 enfants"), text: $effort[index])
                    }
                }
                Section {
                    Button("Revenir aux barèmes par défaut") {
                        onSave(HomeHelpRates())
                        dismiss()
                    }
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Barèmes de l'exercice")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 620, minHeight: 640)
    }

    private func save() {
        var rates = HomeHelpRates()
        for entry in HomeHelpRates.labels {
            guard let value = Formats.amount(from: (texts[entry.key] ?? "").trimmingCharacters(in: .whitespaces)), value >= 0 else {
                problem = "Valeur non reconnue : " + entry.label
                return
            }
            rates.values[entry.key] = value
        }
        for index in 0..<3 {
            guard let value = Double(effort[index].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), value >= 0 else {
                problem = "Taux d'effort non reconnu."
                return
            }
            rates.effort[index] = value / 100
        }
        onSave(rates)
        dismiss()
    }
}
