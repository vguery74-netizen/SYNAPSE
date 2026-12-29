//
//  DataScreens.swift
//  BOURSE
//
//  Import d'un relevé, comptes, versements et contrôle des données.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ImportScreen: View {
    var store: DataStore
    var ledger: Ledger
    /// Appelé après un import : les cours des nouveaux titres restent à relever.
    var onImported: () -> Void
    @State private var accountID = ""
    @State private var isPicking = false
    @State private var fileName = ""
    @State private var text = ""
    @State private var mapping: BrokerImport.Mapping?
    @State private var links: [String: String] = [:]
    @State private var showsColumns = false
    @State private var result: String?

    private var account: String { ledger.investmentAccounts.contains { $0.id == accountID } ? accountID : (ledger.investmentAccounts.first?.id ?? "") }

    private var preview: BrokerImport.Preview? {
        guard !text.isEmpty, let database = store.database else { return nil }
        return BrokerImport.preview(text: text, database: database, accountID: account, today: Formats.todayISO(), mapping: mapping, links: links)
    }

    private func open(_ url: URL) {
        let scoped: Bool = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        result = nil
        mapping = nil
        links = [:]
        text = ""
        do {
            let size: Int = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size < 20_000_000 else { result = "Ce fichier est trop gros pour un relevé d'ordres."; return }
            text = BrokerImport.text(from: try Data(contentsOf: url)) ?? ""
            fileName = url.lastPathComponent
        } catch {
            result = "Fichier illisible : " + error.localizedDescription
        }
    }

    private func column(_ field: BrokerImport.Column, _ preview: BrokerImport.Preview) -> some View {
        let choice = Binding<Int>(get: { preview.mapping[field] ?? -1 }, set: { index in
            var next: BrokerImport.Mapping = preview.mapping
            next[field] = index < 0 ? nil : index
            mapping = next
        })
        return Picker(field.title, selection: choice) {
            Text("Absente").tag(-1)
            ForEach(preview.headers.indices, id: \.self) { index in
                Text(preview.headers[index].isEmpty ? "Colonne \(index + 1)" : preview.headers[index]).tag(index)
            }
        }
    }

    private func statusPill(_ row: BrokerImport.Row) -> some View {
        switch row.status {
        case .ready: return Pill(text: "à importer", tone: .good)
        case .duplicate: return Pill(text: "déjà présent")
        case .unknownTitle: return Pill(text: "titre à relier", tone: .warn)
        case .foreign(let currency): return Pill(text: "en " + currency, tone: .warn)
        }
    }

    private func rowView(_ row: BrokerImport.Row) -> some View {
        let isOrder: Bool = row.type == "buy" || row.type == "sell"
        let kind: String = row.type == "buy" ? "Achat" : (row.type == "sell" ? "Vente" : (row.type == "div" ? "Dividende" : "Frais"))
        let detail: String = isOrder ? Formats.quantity(row.quantity) + " à " + Formats.euros(row.price) : Formats.euros(row.amount)
        return HStack(spacing: 10) {
            Text(Formats.day(row.date)).font(.callout).monospacedDigit().frame(width: 96, alignment: .leading)
            Text(kind).frame(width: 74, alignment: .leading)
            Text(row.name).lineLimit(1)
            Spacer(minLength: 8)
            Text(detail).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            statusPill(row).frame(width: 112, alignment: .trailing)
        }
        .padding(.vertical, 3)
    }

    private func linkCard(_ unknown: [BrokerImport.Row]) -> some View {
        Card(title: "Titres à relier") {
            Notice(text: "Cherchez chaque titre auprès de la source des cours, puis choisissez la bonne place de cotation. Seul le texte cherché est envoyé.")
            ForEach(unknown) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.name + (row.isin.isEmpty ? "" : ", " + row.isin)).fontWeight(.medium)
                    SymbolField(prompt: "Nom, code ou ISIN", initial: row.isin.isEmpty ? row.name : row.isin) { match in links[row.titleKey] = match.symbol }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func save(_ preview: BrokerImport.Preview) {
        let rows: [BrokerImport.Row] = preview.rows
        let account: String = account
        var added = 0
        store.backup(force: true)
        guard store.update({ added = $0.importTrades(rows, accountID: account) }) else { return }
        result = added == 1 ? "1 ordre enregistré." : "\(added) ordres enregistrés."
        text = ""
        onImported()
    }

    @ViewBuilder
    private func content(_ preview: BrokerImport.Preview) -> some View {
        if !preview.isUsable || preview.rows.isEmpty {
            Card(title: fileName) {
                Text("Aucun ordre reconnu dans ce fichier. Vérifiez qu'il s'agit d'un export CSV de vos ordres, ou indiquez les colonnes ci-dessous.").foregroundStyle(.secondary)
            }
        }
        if showsColumns || !preview.isUsable {
            Card(title: "Colonnes") { ForEach(BrokerImport.Column.allCases) { column($0, preview) } }
        } else {
            Button("Corriger les colonnes…") { showsColumns = true }.controlSize(.small)
        }
        if !preview.unknown.isEmpty { linkCard(preview.unknown) }
        if !preview.rows.isEmpty {
            Card(title: fileName, trailing: {
                Button(preview.ready.count == 1 ? "Enregistrer 1 ordre" : "Enregistrer \(preview.ready.count) ordres") { save(preview) }.buttonStyle(.borderedProminent).disabled(preview.ready.isEmpty)
            }) {
                if preview.skipped > 0 { Notice(text: "\(preview.skipped) lignes sans rapport avec un titre laissées de côté (versements, retraits, intérêts). Saisissez vos versements dans Comptes et contrôle.") }
                if !preview.unreadable.isEmpty { Notice(text: "Lignes non comprises : " + preview.unreadable.prefix(12).map { String($0) }.joined(separator: ", ") + ".") }
                if preview.rows.contains(where: { if case .foreign = $0.status { return true } else { return false } }) { Notice(text: "Les ordres dans une autre devise ne sont pas repris : saisissez-les en euros, au montant débité par votre courtier.") }
                LazyVStack(spacing: 0) { ForEach(preview.rows) { rowView($0) } }
            }
        }
    }

    var body: some View {
        ScreenScroll {
            Card(title: "Relevé d'ordres de votre courtier") {
                Text("Sur le site de votre courtier, exportez l'historique de vos ordres au format CSV. Rien n'est enregistré avant votre accord, et un ordre déjà présent n'est pas repris.").fixedSize(horizontal: false, vertical: true)
                HStack {
                    Picker("Compte", selection: Binding(get: { account }, set: { accountID = $0 })) { ForEach(ledger.investmentAccounts) { Text($0.name).tag($0.id) } }.frame(maxWidth: 320)
                    Button("Choisir le fichier CSV…") { isPicking = true }.disabled(ledger.investmentAccounts.isEmpty)
                }
                if ledger.investmentAccounts.isEmpty { Notice(text: "Créez d'abord un compte dans Comptes et contrôle.") }
                if let result { Text(result) }
                Notice(text: "Le fichier est lu sur ce Mac et n'est ni copié ni envoyé.")
            }
            if let preview { content(preview) }
        }
        .navigationTitle("Importer un relevé")
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.commaSeparatedText, .plainText, .tabSeparatedText]) { outcome in
            switch outcome {
            case .success(let url): open(url)
            case .failure(let error): result = error.localizedDescription
            }
        }
    }
}

struct AccountsScreen: View {
    var store: DataStore
    var ledger: Ledger
    var analysis: StockAnalysis
    @State private var editing: AccountRequest?
    @State private var paying: AccountRequest?
    @State private var removing: Account?

    struct AccountRequest: Identifiable {
        var id: String
        var account: Account?
    }

    private func deposits(_ account: Account) -> [Flow] {
        (store.database?.flows ?? []).filter { $0.accountID == account.id }.sorted { $0.date > $1.date }
    }

    private func accountCard(_ account: Account) -> some View {
        let isOwn: Bool = Database.isBookOwned(account.id)
        let isDetailed: Bool = ledger.isValuedByPortfolio(account)
        let flows: [Flow] = deposits(account)
        return Card(title: account.name, trailing: {
            Menu("Actions") {
                Button("Ajouter un versement ou un retrait…") { paying = AccountRequest(id: account.id, account: account) }
                if isOwn {
                    Button("Modifier…") { editing = AccountRequest(id: account.id, account: account) }
                    Button("Supprimer…", role: .destructive) { removing = account }
                }
            }
            .fixedSize()
        }) {
            FactRow(title: Envelope(account).title, value: Formats.euros(ledger.worth(of: account)), help: isDetailed ? "Suivi titre par titre" : "Suivi par sa valeur globale")
            if !isOwn { Notice(text: "Ce compte vient de PRISM : son nom et sa valeur globale s'y modifient.") }
            if !flows.isEmpty {
                DisclosureGroup("Versements et retraits (\(flows.count))") {
                    ForEach(flows.prefix(200)) { flow in
                        HStack {
                            Text(Formats.day(flow.date))
                            Spacer(minLength: 8)
                            Text(Formats.signedEuros(flow.isIncome ? flow.amount : -flow.amount)).monospacedDigit()
                            if Database.isBookOwned(flow.id) {
                                Button { let id: String = flow.id; store.update { $0.deleteDeposit(id) } } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Supprimer ce versement")
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func issueRow(_ issue: DataIssue) -> some View {
        HStack(alignment: .top, spacing: 10) {
            IconChip(symbol: "exclamationmark.triangle", tone: .warn)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title)
                Notice(text: issue.detail)
            }
            Spacer(minLength: 8)
            if case .split(let date, let ratio) = issue.kind {
                let ticker: String = issue.ticker
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Convertir mes ordres") { store.backup(force: true); store.update { $0.applySplit(ticker: ticker, date: date, ratio: ratio) } }.controlSize(.small)
                    Button("Déjà fait") { store.update { $0.settleSplit(ticker: ticker, date: date) } }.controlSize(.small)
                }
            }
        }
        .padding(.vertical, 5)
    }

    var body: some View {
        ScreenScroll {
            Card(title: "Contrôle des données") {
                if analysis.issues.isEmpty { Label("Rien à corriger.", systemImage: "checkmark.circle").foregroundStyle(.secondary) }
                ForEach(analysis.issues) { issueRow($0) }
            }
            HStack {
                Text("Comptes").font(.title3.weight(.semibold))
                Spacer()
                Button("Nouveau compte…") { editing = AccountRequest(id: "", account: nil) }
            }
            ForEach(ledger.investmentAccounts) { accountCard($0) }
        }
        .navigationTitle("Comptes et contrôle")
        .sheet(item: $editing) { StockAccountEditor(store: store, account: $0.account) }
        .sheet(item: $paying) { request in if let account = request.account { DepositEditor(store: store, account: account) } }
        .confirmationDialog("Supprimer ce compte, ses titres et ses ordres ?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Supprimer", role: .destructive) {
                if let id = removing?.id { store.backup(force: true); store.update { $0.deleteStockAccount(id) } }
                removing = nil
            }
            Button("Annuler", role: .cancel) { removing = nil }
        } message: {
            Text("Une sauvegarde est faite avant.")
        }
    }
}

struct StockAccountEditor: View {
    var store: DataStore
    var account: Account?
    @State private var name = ""
    @State private var kind = "PEA"
    @State private var start = ""
    @State private var value = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    static let kinds: [String] = ["PEA", "Compte-titres", "Assurance-vie", "PER", "Crypto", "Autre"]

    private func save() {
        let id: String? = account?.id, title: String = name, nature: String = kind
        let opening: Double = Formats.amount(from: start) ?? 0
        let worth: Double? = Formats.amount(from: value)
        let work: (inout Database) throws -> Void = { try $0.saveStockAccount(id: id, name: title, kind: nature, start: opening, value: worth) }
        var done: Bool = false
        if store.database == nil {
            var fresh: Database = Database.empty(today: Formats.todayISO())
            do {
                try work(&fresh)
                done = store.adopt(fresh)
            } catch {
                problem = error.localizedDescription
                return
            }
        } else {
            done = store.update(work)
        }
        if done { dismiss() } else { problem = store.errorMessage }
    }

    var body: some View {
        Form {
            Section(account == nil ? "Nouveau compte" : "Modifier le compte") {
                TextField("Nom", text: $name, prompt: Text("ex. PEA"))
                Picker("Enveloppe", selection: $kind) { ForEach(StockAccountEditor.kinds, id: \.self) { Text($0).tag($0) } }
                TextField("Argent présent au départ (€)", text: $start, prompt: Text("0"))
                TextField("Valeur globale (€)", text: $value, prompt: Text("facultatif"))
                Notice(text: "La valeur globale sert à un compte que vous ne suivez pas titre par titre, comme une assurance-vie. Laissez-la vide sinon. Aucun numéro de compte ni identifiant n'est demandé.")
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            HStack {
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Enregistrer", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 360)
        .onAppear {
            guard let account else { return }
            name = account.name
            kind = StockAccountEditor.kinds.contains(account.assetType ?? "") ? (account.assetType ?? "PEA") : "Autre"
            start = Formats.editable(account.start)
            value = account.value.map { Formats.editable($0) } ?? ""
        }
    }
}

struct DepositEditor: View {
    var store: DataStore
    var account: Account
    @State private var day = Date()
    @State private var amount = ""
    @State private var isWithdrawal = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private func save() {
        guard let value = Formats.amount(from: amount), value > 0 else { problem = "Montant non reconnu."; return }
        let id: String = account.id, date: String = Formats.iso(from: day), signed: Double = isWithdrawal ? -value : value
        if store.update({ try $0.saveDeposit(accountID: id, date: date, amount: signed) }) { dismiss() } else { problem = store.errorMessage }
    }

    var body: some View {
        Form {
            Section(account.name) {
                Picker("Sens", selection: $isWithdrawal) {
                    Text("Versement").tag(false)
                    Text("Retrait").tag(true)
                }
                .pickerStyle(.segmented)
                DatePicker("Date", selection: $day, in: ...Date(), displayedComponents: .date)
                TextField("Montant (€)", text: $amount)
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            HStack {
                Button("Annuler", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Enregistrer", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 270)
    }
}
