//
//  AccountsView.swift
//  PRISM
//
//  Les comptes, regroupés par nature : solde, courbe sur trente jours, pointage,
//  et le détail d'un compte dans un panneau à droite.
//

import Foundation
import SwiftUI

struct AccountRequest: Identifiable {
    let id = UUID()
    var account: Account
    var isNew: Bool
}

struct AccountsView: View {
    var store: DataStore
    var ledger: Ledger
    /// Ouvre l'écran Opérations filtré sur un compte.
    var openOperations: (String) -> Void = { _ in }
    @State private var request: AccountRequest?
    @State private var selectedID: String?

    private func activity(_ account: Account, _ flows: [String: [Flow]]) -> AccountActivity {
        AccountActivity(balance: ledger.balance(of: account), flows: flows[account.id] ?? [], today: ledger.today, since: ledger.periods.current.start)
    }

    private func newAccount() {
        if let account = Account(record: ["id": .string(Identifiers.make("ac")), "name": .string(""), "type": .string("Courant"), "start": .number(0)]) {
            request = AccountRequest(account: account, isNew: true)
        }
    }

    private func countNote(_ count: Int, _ one: String, _ many: String) -> String {
        count == 0 ? "aucun compte" : (count == 1 ? "1 " + one : "\(count) " + many)
    }

    var body: some View {
        let byAccount: [String: [Flow]] = Dictionary(grouping: ledger.flows, by: { $0.accountID })
        let household: [Account] = ledger.householdAccounts
        let uncleared: Int = household.reduce(0) { $0 + activity($1, byAccount).uncleared }
        let selected: Account? = selectedID.flatMap { ledger.account(id: $0) }
        HStack(spacing: 0) {
            ScreenScroll {
                SpanGrid(spacing: 12) {
                    KeyFigure(title: "Liquidités", value: Formats.euros(ledger.total(of: ledger.cashAccounts)),
                              note: countNote(ledger.cashAccounts.count, "compte courant", "comptes courants")).gridSpan(3)
                    KeyFigure(title: "Épargne", value: Formats.euros(ledger.total(of: ledger.savingsAccounts)),
                              note: countNote(ledger.savingsAccounts.count, "livret", "livrets")).gridSpan(3)
                    KeyFigure(title: "Placements", value: Formats.euros(ledger.total(of: ledger.investmentAccounts)),
                              note: countNote(ledger.investmentAccounts.count, "compte", "comptes")).gridSpan(3)
                    KeyFigure(title: "À pointer", value: String(uncleared), note: uncleared == 0 ? "tout est pointé" : "opérations non rapprochées",
                              color: uncleared > 0 ? Color.orange : Color.primary).gridSpan(3)
                }
                group("Comptes courants et espèces", ledger.cashAccounts, byAccount, isApart: false)
                group("Épargne", ledger.savingsAccounts, byAccount, isApart: false)
                group("Placements", ledger.investmentAccounts, byAccount, isApart: false)
                group("Hors de cette vue : commun ou autre titulaire", ledger.hiddenAccounts, byAccount, isApart: true)
                group("Suivis à part", ledger.separateAccounts, byAccount, isApart: true)
                if ledger.accounts.isEmpty {
                    Card(title: "Aucun compte") {
                        Text("Créez votre premier compte avec le bouton +.").foregroundStyle(.secondary)
                    }
                }
            }
            if let selected {
                Divider()
                AccountPane(store: store, ledger: ledger, account: selected, activity: activity(selected, byAccount),
                            isApart: ledger.separateAccountIDs.contains(selected.id),
                            onEdit: { request = AccountRequest(account: selected, isNew: false) },
                            onOperations: { openOperations(selected.id) }, onClose: { selectedID = nil })
            }
        }
        .navigationTitle("Comptes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: newAccount) {
                    Label("Nouveau compte", systemImage: "plus")
                }
            }
        }
        .sheet(item: $request) { request in
            AccountEditor(store: store, request: request, banks: ledger.banks)
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ accounts: [Account], _ flows: [String: [Flow]], isApart: Bool) -> some View {
        if !accounts.isEmpty {
            Card(title: title) {
                Text(isApart ? "hors de vos calculs" : Formats.euros(ledger.total(of: accounts)))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } content: {
                VStack(spacing: 0) {
                    ForEach(accounts) { account in
                        if account.id != accounts.first?.id { Divider() }
                        Button {
                            selectedID = selectedID == account.id ? nil : account.id
                        } label: {
                            AccountLine(account: account, bankName: ledger.bank(of: account)?.name, worth: ledger.worth(of: account),
                                        activity: activity(account, flows), isApart: isApart, isSelected: selectedID == account.id)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Modifier…") { request = AccountRequest(account: account, isNew: false) }
                        }
                    }
                }
            }
        }
    }
}

/// Symbole et libellé de la nature d'un compte.
enum AccountLook {
    static func symbol(_ account: Account) -> String {
        if account.isInvestment { return "chart.line.uptrend.xyaxis" }
        switch account.type {
        case "Épargne": return "banknote"
        case "Espèces": return "eurosign"
        default: return "creditcard"
        }
    }

    static func kind(_ account: Account) -> String {
        account.isInvestment ? (account.assetType ?? "Placement") : account.type
    }

    static func detail(_ account: Account, bankName: String?) -> String {
        var parts: [String] = [kind(account)]
        if let bankName { parts.append(bankName) }
        return parts.joined(separator: " · ")
    }

    /// Ce qu'il faut savoir du compte en un coup d'œil : pointage pour un compte courant, mouvement du mois sinon.
    static func note(_ account: Account, _ activity: AccountActivity) -> String {
        if account.isInvestment { return "" }
        if !account.isSavings {
            if activity.uncleared > 0 { return "\(activity.uncleared) à pointer" }
            if let last = activity.lastCleared { return "pointé au " + Formats.day(last) }
            return ""
        }
        return abs(activity.monthNet) > 0.004 ? Formats.signedEuros(activity.monthNet) + " sur la période" : "inchangé sur la période"
    }
}

struct AccountLine: View {
    var account: Account
    var bankName: String?
    var worth: Double
    var activity: AccountActivity
    var isApart: Bool
    var isSelected: Bool

    var body: some View {
        LineRow(symbol: AccountLook.symbol(account), tone: isApart ? .neutral : .accent,
                title: account.name, detail: AccountLook.detail(account, bankName: bankName),
                amount: Formats.euros(worth), note: AccountLook.note(account, activity),
                amountColor: worth < -0.004 ? Color.red : Color.primary, isSelected: isSelected) {
            if !account.isInvestment {
                Sparkline(values: activity.series, color: isApart ? Color.secondary : Color.accentColor)
                    .frame(width: 96, height: 28)
            }
        }
    }
}

/// Le détail d'un compte : solde, courbe sur trente jours, dernières opérations, échéances à venir.
struct AccountPane: View {
    /// Pour la note du compte ; sans lui, la note n'est pas proposée.
    var store: DataStore?
    var ledger: Ledger
    var account: Account
    var activity: AccountActivity
    var isApart: Bool
    var onEdit: () -> Void
    var onOperations: () -> Void
    var onClose: () -> Void

    /// Laissé de côté par la vue choisie, et non suivi à part.
    private var isAside: Bool { ledger.hiddenAccountIDs.contains(account.id) }
    private var apartNote: String {
        isAside ? "Compte commun ou d'un autre titulaire : il ne compte pas dans la vue « Mes comptes »."
                : "Compte d'un enfant ou d'un proche : il ne compte dans aucun total du foyer."
    }

    private var upcoming: [(recurrence: Recurrence, date: String)] {
        var list: [(recurrence: Recurrence, date: String)] = []
        for recurrence in ledger.recurrences where recurrence.accountID == account.id || recurrence.destinationID == account.id {
            if let date = recurrence.nextDueDate(from: ledger.today), Dates.daysBetween(ledger.today, date) <= 31 {
                list.append((recurrence, date))
            }
        }
        return list.sorted { $0.date < $1.date }
    }

    private func signed(_ recurrence: Recurrence) -> Double {
        let enters: Bool = recurrence.kind == .income || (recurrence.kind == .transfer && recurrence.destinationID == account.id)
        return enters ? recurrence.amount : -recurrence.amount
    }

    var body: some View {
        let worth: Double = ledger.worth(of: account)
        let next = upcoming
        SidePane(title: account.name, subtitle: AccountLook.detail(account, bankName: ledger.bank(of: account)?.name), onClose: onClose) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Formats.euros(worth)).font(.title.weight(.semibold)).monospacedDigit()
                Text("aujourd'hui").font(.callout).foregroundStyle(.secondary)
            }
            if !account.isInvestment {
                Sparkline(values: activity.series)
                    .frame(height: 64)
                Text("Solde sur 30 jours").font(.caption).foregroundStyle(.secondary)
            } else if ledger.isValuedByPortfolio(account) {
                Text("Valeur calculée dans Portefeuille : titres au dernier cours, liquidités comprises.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if isApart { Pill(text: isAside ? "hors de cette vue" : "suivi à part") }
                if let last = activity.lastCleared { Pill(text: "pointé au " + Formats.day(last), tone: .good) }
                if activity.uncleared > 0 { Pill(text: "\(activity.uncleared) à pointer", tone: .warn) }
            }
            HStack(spacing: 8) {
                Button("Voir les opérations", action: onOperations)
                Button("Modifier…", action: onEdit)
            }
            if isApart {
                Text(apartNote)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let store {
                NoteLine(store: store, key: Database.noteKey("account", account.id))
            }
            PaneHeading(text: "Dernières opérations")
            if activity.recent.isEmpty {
                Text("Aucune opération.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(activity.recent) { flow in
                CompactRow(title: flow.label ?? flow.category ?? "Opération",
                           detail: Formats.day(flow.date) + (flow.category.map { " · " + $0 } ?? ""),
                           amount: Formats.signedEuros(flow.signedAmount), isPositive: flow.isIncome)
            }
            if !next.isEmpty {
                PaneHeading(text: "À venir sur ce compte")
                ForEach(next, id: \.recurrence.id) { item in
                    CompactRow(title: item.recurrence.label.isEmpty ? "Sans libellé" : item.recurrence.label,
                               detail: Formats.day(item.date), amount: Formats.signedEuros(signed(item.recurrence)),
                               isPositive: signed(item.recurrence) > 0)
                }
            }
        }
    }
}

struct AccountEditor: View {
    var store: DataStore
    var isNew: Bool
    var banks: [Bank]
    @State private var account: Account
    @State private var kind: String
    @State private var start: String
    @State private var value: String
    @State private var problem: String?
    /// Compte commun ? nil tant que l'on n'y a pas touché : PRISM garde alors ce qu'il a déduit.
    @State private var commonChoice: Bool?
    @Environment(\.dismiss) private var dismiss

    /// À qui est ce compte. Le titulaire désigné dans les profils ou un suivi à part ne se change pas ici.
    private var holding: AccountHolding? { store.database?.holdings(viewer: store.session)[account.id] }
    private var isCommon: Bool {
        if let commonChoice { return commonChoice }
        if let holding { return holding == .common }
        return Database.soundsCommon(account.name)
    }
    private var canBeCommon: Bool {
        guard store.isAdmin, store.database?.accountOwners[account.id] == nil else { return false }
        return holding != .apart
    }

    init(store: DataStore, request: AccountRequest, banks: [Bank]) {
        self.store = store
        self.isNew = request.isNew
        self.banks = banks
        let account = request.account
        _account = State(initialValue: account)
        _kind = State(initialValue: account.isInvestment ? "Placement" : account.type)
        _start = State(initialValue: account.start != 0 ? Formats.editable(account.start) : "")
        _value = State(initialValue: account.value.map { Formats.editable($0) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom du compte", text: $account.name, prompt: Text("ex. Compte courant"))
                    Picker("Nature", selection: $kind) {
                        ForEach(["Courant", "Épargne", "Espèces", "Placement"], id: \.self) { Text($0).tag($0) }
                    }
                    // Changer la nature d'un compte existant fausserait son historique.
                    .disabled(!isNew)
                    Picker("Banque", selection: $account.bankID) {
                        Text("Aucune").tag(String?.none)
                        ForEach(banks) { bank in
                            Text(bank.name).tag(String?.some(bank.id))
                        }
                    }
                }
                if canBeCommon {
                    Section {
                        Toggle("Compte commun", isOn: Binding(get: { isCommon }, set: { commonChoice = $0 }))
                    } footer: {
                        Text("Un compte commun ne compte pas dans la vue « Mes comptes », celle qui s'ouvre par défaut.")
                    }
                }
                Section {
                    TextField(kind == "Placement" ? "Montant versé à l'ouverture (€)" : "Solde de départ (€)", text: $start, prompt: Text("0,00"))
                    if kind == "Placement" {
                        TextField("Valeur actuelle (€)", text: $value, prompt: Text("Facultatif"))
                    }
                } footer: {
                    Text(kind == "Placement" ? "La valeur actuelle est celle affichée dans le patrimoine."
                         : "Le solde affiché est ce solde de départ plus toutes les opérations du compte.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "Nouveau compte" : "Modifier le compte")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 440, minHeight: 400)
    }

    private func save() {
        var ready = account
        ready.name = account.name.trimmingCharacters(in: .whitespaces)
        guard !ready.name.isEmpty else {
            problem = "Donnez un nom au compte."
            return
        }
        let startText = start.trimmingCharacters(in: .whitespaces), valueText = value.trimmingCharacters(in: .whitespaces)
        guard let startValue = startText.isEmpty ? 0 : Formats.amount(from: startText) else {
            problem = "Solde de départ non reconnu."
            return
        }
        ready.start = startValue
        if isNew {
            ready.isInvestment = kind == "Placement"
            if !ready.isInvestment { ready.type = kind }
        }
        if ready.isInvestment {
            if valueText.isEmpty {
                ready.value = nil
            } else if let current = Formats.amount(from: valueText) {
                ready.value = current
            } else {
                problem = "Valeur actuelle non reconnue."
                return
            }
        }
        let choice = canBeCommon ? commonChoice : nil
        if store.update({ data in
            data.saveAccount(ready)
            if let choice { data.setCommon(choice, accountID: ready.id) }
        }) { dismiss() } else { problem = store.errorMessage ?? "Enregistrement impossible." }
    }
}
