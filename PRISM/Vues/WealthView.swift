//
//  WealthView.swift
//  PRISM
//
//  Patrimoine : le net en grand et sa courbe, la composition des actifs, la
//  réserve de sécurité, les objectifs, les biens et leurs prêts.
//

import Charts
import Foundation
import SwiftUI

struct GoalRequest: Identifiable {
    let id = UUID()
    var goalID: String
    var name: String
    var target: Double
    var saved: Double
    var accountID: String?
    var isNew: Bool
}

struct WealthView: View {
    var store: DataStore
    var ledger: Ledger
    @State private var goalRequest: GoalRequest?

    private func newGoal() {
        goalRequest = GoalRequest(goalID: Identifiers.make("go"), name: "", target: 0, saved: 0,
                                  accountID: ledger.savingsAccounts.first?.id, isNew: true)
    }

    private func edit(_ goal: Goal) {
        goalRequest = GoalRequest(goalID: goal.id, name: goal.name, target: goal.target, saved: goal.saved,
                                  accountID: goal.accountID, isNew: false)
    }

    var body: some View {
        let worth = ledger.netWorth
        ScreenScroll {
            WealthHero(worth: worth, history: ledger.wealthHistory)
            SpanGrid(spacing: 14) {
                WealthComposition(worth: worth).gridSpan(6)
                ReserveCard(reserve: ledger.reserve).gridSpan(6)
            }
            SpanGrid(spacing: 14) {
                goals.gridSpan(6)
                properties.gridSpan(6)
            }
            if !ledger.separateAccounts.isEmpty {
                Card(title: "Comptes suivis à part") {
                    Pill(text: "hors de vos calculs")
                } content: {
                    VStack(spacing: 0) {
                        ForEach(ledger.separateAccounts) { account in
                            if account.id != ledger.separateAccounts.first?.id { Divider() }
                            LineRow(symbol: AccountLook.symbol(account), tone: .neutral, title: account.name,
                                    detail: AccountLook.detail(account, bankName: ledger.bank(of: account)?.name),
                                    amount: Formats.euros(ledger.worth(of: account)))
                        }
                    }
                    Text("Comptes d'un enfant ou d'un proche : ils ne comptent ni dans le patrimoine ni dans le bilan des périodes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Patrimoine")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: newGoal) {
                    Label("Nouvel objectif", systemImage: "plus")
                }
            }
        }
        .sheet(item: $goalRequest) { request in
            GoalEditor(store: store, request: request, accounts: ledger.householdAccounts.filter { !$0.isInvestment })
        }
    }

    private var goals: some View {
        let count: Int = ledger.goals.count
        return Card(title: "Objectifs d'épargne") {
            Button("Ajouter…", action: newGoal).buttonStyle(.link)
        } content: {
            if count == 0 {
                Text("Aucun objectif. Un objectif suit ce que vous mettez de côté pour un projet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(ledger.goals) { goal in
                Button {
                    edit(goal)
                } label: {
                    GoalRow(goal: goal, accountName: goal.accountID.flatMap { ledger.accountName($0) })
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Modifier…") { edit(goal) }
                    Button("Supprimer", role: .destructive) { store.update { $0.deleteRow(sheet: "Goals", id: goal.id) } }
                }
            }
            ForEach(ledger.goalExcess.keys.sorted(), id: \.self) { account in
                Label("Les objectifs de « " + (ledger.accountName(account) ?? "ce compte") + " » dépassent son solde de "
                      + Formats.euros(ledger.goalExcess[account] ?? 0) + ".", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if count > 0 {
                Text("Un virement vers le compte d'un objectif peut le faire avancer : le choix est proposé dans la fiche du virement. Modifier ou supprimer ce virement corrige l'objectif d'autant.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var properties: some View {
        Card(title: "Biens et prêts") {
            Text("détail dans Prêts").font(.caption).foregroundStyle(.secondary)
        } content: {
            if ledger.propertyReports.isEmpty {
                Text("Aucun prêt. Un bien et ses prêts se saisissent dans la rubrique Prêts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(ledger.propertyReports, id: \.property.id) { report in
                PropertyLines(report: report)
            }
        }
    }
}

/// Un bien dans le patrimoine : sa valeur, ses prêts, ce qu'il en reste, pour ma part.
struct PropertyLines: View {
    var report: PropertyReport

    var body: some View {
        let shared: Bool = report.property.isShared
        let count: Int = report.items.count
        let owned: String = shared ? "détenu à " + percentText(report.ownership) : "à vous seul"
        let loans: String = count == 1 ? "1 prêt" : "\(count) prêts"
        let share: String = shared ? "votre part : " + percentText(report.overallShare) : "capital restant dû"
        VStack(spacing: 0) {
            if report.asset > 0.004 {
                LineRow(symbol: "house", title: report.property.name, detail: owned + " · " + loans,
                        amount: Formats.euros(report.asset), note: shared ? "votre part de la valeur" : "valeur")
                Divider()
            }
            LineRow(symbol: "banknote", title: report.asset > 0.004 ? "Prêts" : report.property.name, detail: share,
                    amount: Formats.euros(-report.debt), note: Formats.euros(report.monthly) + " par mois")
            if report.asset > 0.004 {
                Divider()
                LineRow(symbol: "checkmark", tone: report.net >= 0 ? .good : .bad, title: "Valeur nette" + (shared ? " de votre part" : ""),
                        detail: "", amount: Formats.euros(report.net))
            }
        }
    }
}

/// Le patrimoine net en grand, et sa courbe semaine après semaine.
struct WealthHero: View {
    var worth: NetWorth
    var history: [WealthPoint]

    private var samples: [WealthSample] {
        var result: [WealthSample] = []
        for point in history {
            guard let date = Formats.date(fromISO: point.week) else { continue }
            result.append(WealthSample(series: "Patrimoine net", date: date, value: point.net))
            result.append(WealthSample(series: "Placements", date: date, value: point.investments))
        }
        return result
    }

    var body: some View {
        let assets: Double = worth.financial + worth.assets
        let debts: String = worth.debts > 0.004 ? Formats.euros(worth.debts) + " de dettes" : "aucune dette"
        let summary: String = Formats.euros(assets) + " d'actifs, " + debts
        let change: Double = (history.last?.net ?? 0) - (history.first?.net ?? 0)
        let since: String = history.first.map { " depuis le " + Formats.day($0.week) } ?? ""
        Card(title: "Patrimoine net") {
            Text("un relevé par semaine").font(.caption).foregroundStyle(.secondary)
        } content: {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(Formats.euros(worth.total))
                        .font(.system(size: 40, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                    if history.count >= 2 {
                        HStack(spacing: 6) {
                            Pill(text: Formats.signedEuros(change) + since, tone: change >= 0 ? .good : .bad)
                            Pill(text: "\(history.count) relevés")
                        }
                        .padding(.top, 4)
                    }
                }
                .frame(minWidth: 260, alignment: .leading)
                if history.count >= 2 {
                    Chart(samples) { sample in
                        LineMark(x: .value("Semaine", sample.date), y: .value("Montant", sample.value))
                            .foregroundStyle(by: .value("Série", sample.series))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    .chartForegroundStyleScale(["Patrimoine net": Color.accentColor, "Placements": Color.orange])
                    .frame(height: 150)
                    .accessibilityLabel("Évolution du patrimoine net et des placements, semaine par semaine")
                } else {
                    Text("Le suivi commence. PRISM relève le patrimoine une fois par semaine : la courbe apparaîtra dès le deuxième relevé.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// De quoi les actifs sont faits : une barre par nature, à la même échelle.
struct WealthComposition: View {
    var worth: NetWorth

    private var parts: [(name: String, value: Double, color: Color)] {
        [("Liquidités", worth.cash, Color.gray), ("Épargne", worth.savings, Color.teal),
         ("Placements", worth.investments, Color.blue), ("Immobilier, votre part", worth.assets, Color.pink)]
            .filter { $0.1 > 0.004 }
            .map { (name: $0.0, value: $0.1, color: $0.2) }
    }

    var body: some View {
        let list = parts
        let total: Double = list.reduce(0) { $0 + $1.value }
        Card(title: "Composition des actifs") {
            Text(Formats.euros(total)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
        } content: {
            if list.isEmpty {
                Text("Aucun actif pour l'instant.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(list, id: \.name) { part in
                let share: Int = total > 0 ? Int((part.value / total * 100).rounded()) : 0
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(part.name)
                        Spacer(minLength: 8)
                        Text(Formats.euros(part.value)).monospacedDigit()
                        Text("\(share) %").font(.caption).foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
                    }
                    ThinBar(ratio: total > 0 ? part.value / total : 0, color: part.color)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// La réserve de sécurité : le nombre de mois couverts, puis ce qui l'explique.
struct ReserveCard: View {
    var reserve: Reserve

    private var explanation: String {
        let target: Int = reserve.config.target
        guard reserve.monthsUsed > 0 else { return "Il faut au moins un mois complet d'opérations pour mesurer la réserve." }
        let needed: String = Formats.euros(reserve.averageExpenses * Double(target))
        let base: String = "Objectif : \(target) mois, soit " + needed + ". "
        let missing: String = "Il manque " + Formats.euros(reserve.gap) + "."
        let ahead: String = "Il est atteint, avec " + Formats.euros(-reserve.gap) + " d'avance."
        return base + (reserve.gap > 0.004 ? missing : ahead)
    }

    var body: some View {
        let target: Double = Double(max(1, reserve.config.target))
        let coverage: Double = reserve.coverage ?? 0
        let ratio: Double = coverage / target
        let months: String = reserve.coverage == nil ? "—" : Formats.decimal((coverage * 10).rounded() / 10) + " mois"
        Card(title: "Réserve de sécurité") {
            if let rate = reserve.savingsRate {
                Text("taux d'épargne : \(Int((rate * 100).rounded())) %").font(.caption).foregroundStyle(.secondary)
            }
        } content: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(months).font(.title.weight(.semibold)).monospacedDigit()
                Text("de dépenses couvertes").font(.callout).foregroundStyle(.secondary)
            }
            ThinBar(ratio: ratio, color: ratio >= 1 ? Color.green : (ratio >= 0.5 ? Color.orange : Color.red))
            Text(explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            CompactRow(title: "Épargne comptée", detail: reserve.allocatedElsewhere > 0.004
                       ? Formats.euros(reserve.allocatedElsewhere) + " affectés à d'autres objectifs, retirés" : "livrets disponibles",
                       amount: Formats.euros(reserve.available))
            if reserve.monthsUsed > 0 {
                CompactRow(title: "Dépenses mensuelles moyennes", detail: "sur \(reserve.monthsUsed) mois", amount: Formats.euros(reserve.averageExpenses))
            }
            if !reserve.linkedGoals.isEmpty {
                Text("Objectifs comptés dans la réserve : " + reserve.linkedGoals.map { $0.name }.joined(separator: ", ") + ".")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct GoalRow: View {
    var goal: Goal
    var accountName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(goal.name)
                if let accountName {
                    Text(accountName).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(Formats.euros(goal.saved) + " sur " + Formats.euros(goal.target))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            ThinBar(ratio: goal.progress, color: goal.progress >= 1 ? Color.green : Color.accentColor)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(Int((goal.progress * 100).rounded())) %")
    }
}

struct GoalEditor: View {
    var store: DataStore
    var request: GoalRequest
    var accounts: [Account]
    @State private var name: String
    @State private var target: String
    @State private var saved: String
    @State private var accountID: String?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(store: DataStore, request: GoalRequest, accounts: [Account]) {
        self.store = store
        self.request = request
        self.accounts = accounts
        _name = State(initialValue: request.name)
        _target = State(initialValue: request.target > 0 ? Formats.editable(request.target) : "")
        _saved = State(initialValue: request.saved > 0 ? Formats.editable(request.saved) : "")
        _accountID = State(initialValue: request.accountID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom", text: $name, prompt: Text("ex. Matelas de sécurité"))
                    TextField("Montant visé (€)", text: $target, prompt: Text("0,00"))
                    TextField("Déjà mis de côté (€)", text: $saved, prompt: Text("0,00"))
                    Picker("Compte", selection: $accountID) {
                        Text("Aucun").tag(String?.none)
                        ForEach(accounts) { account in
                            Text(account.name).tag(String?.some(account.id))
                        }
                    }
                } footer: {
                    Text("Un objectif dont le nom évoque une réserve (matelas, sécurité, précaution, urgence, imprévu, secours) compte dans la réserve de sécurité ; les autres en sont retirés.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(request.isNew ? "Nouvel objectif" : "Modifier l'objectif")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 440, minHeight: 360)
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespaces)
        let targetText = target.trimmingCharacters(in: .whitespaces), savedText = saved.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else {
            problem = "Donnez un nom à l'objectif."
            return
        }
        guard let goal = Formats.amount(from: targetText), goal > 0,
              let done = savedText.isEmpty ? 0 : Formats.amount(from: savedText), done >= 0 else {
            problem = "Indiquez le montant visé, et un montant valide pour ce qui est déjà mis de côté."
            return
        }
        let id = request.goalID, account = accountID
        if store.update({ $0.saveGoal(id: id, name: title, target: goal, accountID: account, saved: done) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}

/// Un point de la courbe : une série, une semaine, une valeur.
struct WealthSample: Identifiable {
    var series: String
    var date: Date
    var value: Double
    var id: String { series + "|" + String(date.timeIntervalSince1970) }
}
