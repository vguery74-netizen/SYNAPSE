//
//  PropertiesView.swift
//  PRISM
//
//  La rubrique Prêts, bien par bien. Un bien regroupe les prêts qui le financent ;
//  la propriété, les apports et la clé de répartition s'y règlent une fois, et la
//  part d'équilibre se calcule sur l'ensemble de ses prêts.
//

import Charts
import Foundation
import SwiftUI

struct PropertyRequest: Identifiable {
    let id = UUID()
    var property: Property
    var isNew: Bool
}

struct LoansView: View {
    var store: DataStore
    var ledger: Ledger
    @State private var selectedProperty: String?
    @State private var selectedLoan: String?
    @State private var loanRequest: LoanRequest?
    @State private var propertyRequest: PropertyRequest?
    @State private var loanToDelete: Loan?
    @State private var isDeletingProperty = false

    private func deleteLoan(_ loan: Loan) {
        selectedLoan = nil
        _ = store.update { $0.deleteRow(sheet: "Loans", id: loan.id) }
    }

    private func deleteProperty(_ property: Property) {
        selectedProperty = nil
        _ = store.update { $0.deleteProperty(id: property.id) }
    }

    private func newProperty() {
        propertyRequest = PropertyRequest(property: Property(id: Identifiers.make("pr"), name: ""), isNew: true)
    }

    var body: some View {
        let reports: [PropertyReport] = ledger.propertyReports
        let report: PropertyReport? = reports.first { $0.id == selectedProperty } ?? reports.first
        let item: PropertyReport.Item? = report.flatMap { found in found.items.first { $0.id == selectedLoan } ?? found.items.first }
        let loanTitle: String = "Supprimer « " + (loanToDelete?.name ?? "") + " » ?"
        let propertyTitle: String = "Supprimer « " + (report?.property.name ?? "") + " » ?"

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if reports.isEmpty {
                    emptyState
                }
                if reports.count > 1 {
                    Picker("Bien", selection: Binding(get: { report?.id ?? "" }, set: { selectedProperty = $0; selectedLoan = nil })) {
                        ForEach(reports) { report in
                            Text(report.property.name).tag(report.id)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if let report {
                    PropertyDetail(store: store, ledger: ledger, report: report, item: item,
                                   onSelect: { selectedLoan = $0 },
                                   onEditProperty: { propertyRequest = PropertyRequest(property: report.property, isNew: false) },
                                   onAddLoan: { loanRequest = LoanRequest(loan: nil, propertyID: report.property.isImplicit ? nil : report.id) },
                                   onEditLoan: { loanRequest = LoanRequest(loan: $0) },
                                   onDeleteLoan: { loanToDelete = $0 })
                        .id(report.id)
                }
            }
            .padding(20)
        }
        .modifier(CanvasBackground())
        .navigationTitle("Prêts")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let report, !report.property.isImplicit {
                    Button("Modifier le bien") { propertyRequest = PropertyRequest(property: report.property, isNew: false) }
                    Button("Supprimer le bien", role: .destructive) { isDeletingProperty = true }
                }
                Menu {
                    Button("Nouveau bien…") { newProperty() }
                    Button("Nouveau prêt…") {
                        let target: String? = report.flatMap { $0.property.isImplicit ? nil : $0.id }
                        loanRequest = LoanRequest(loan: nil, propertyID: target)
                    }
                } label: {
                    Label("Ajouter", systemImage: "plus")
                }
            }
        }
        .sheet(item: $loanRequest) { request in
            LoanEditor(store: store, ledger: ledger, request: request) { saved in
                selectedLoan = saved.id
                if let property = saved.details.propertyID { selectedProperty = property }
            }
        }
        .sheet(item: $propertyRequest) { request in
            PropertyEditor(store: store, ledger: ledger, request: request) { selectedProperty = $0 }
        }
        .confirmationDialog(loanTitle, isPresented: Binding(get: { loanToDelete != nil }, set: { if !$0 { loanToDelete = nil } })) {
            Button("Supprimer le prêt", role: .destructive) {
                if let loan = loanToDelete { deleteLoan(loan) }
                loanToDelete = nil
            }
            Button("Annuler", role: .cancel) { loanToDelete = nil }
        } message: {
            Text("Le prêt et ses remboursements anticipés seront effacés. Le bien, les opérations et les charges fixes ne sont pas touchés.")
        }
        .confirmationDialog(propertyTitle, isPresented: $isDeletingProperty) {
            Button("Supprimer le bien", role: .destructive) {
                if let report { deleteProperty(report.property) }
            }
            Button("Annuler", role: .cancel) { }
        } message: {
            Text("Le bien et ses réglages de partage seront effacés. Ses prêts restent, chacun suivi seul.")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "building.columns")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Aucun bien, aucun prêt")
                .font(.headline)
            Text("Créez un bien, puis ajoutez-y le ou les prêts qui le financent. La part de chacun se règle sur le bien.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                Button("Créer un bien…") { newProperty() }
                Button("Ajouter un prêt seul…") { loanRequest = LoanRequest(loan: nil) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

// MARK: Le bien

struct PropertyDetail: View {
    var store: DataStore
    var ledger: Ledger
    var report: PropertyReport
    var item: PropertyReport.Item?
    var onSelect: (String) -> Void
    var onEditProperty: () -> Void
    var onAddLoan: () -> Void
    var onEditLoan: (Loan) -> Void
    var onDeleteLoan: (Loan) -> Void

    private var implicitNote: some View {
        HStack(alignment: .firstTextBaseline) {
            Label("Ce prêt n'est rattaché à aucun bien. Créez le bien pour y regrouper plusieurs prêts et régler une fois la propriété, les apports et la clé.",
                  systemImage: "info.circle")
                .font(.callout)
            Spacer(minLength: 8)
            Button("Créer le bien…", action: onEditProperty)
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func loanHeader(_ loan: Loan) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(loan.name)
                .font(.title3.weight(.semibold))
            Text(Formats.decimal(loan.rate) + " % · " + Formats.euros(loan.capital) + " empruntés")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Modifier le prêt") { onEditLoan(loan) }
            Button("Supprimer", role: .destructive) { onDeleteLoan(loan) }
        }
        .padding(.top, 8)
    }

    /// Retient sur le bien les règles de revente choisies.
    private func saveRules(_ rules: SaleRules) {
        var changed = report.property
        changed.saleRules = rules
        _ = store.update { $0.saveProperty(changed) }
    }

    private var saver: ((SaleRules) -> Void)? {
        if report.property.isImplicit { return nil }
        return { rules in saveRules(rules) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PropertyFigures(report: report)
            if report.property.isImplicit {
                implicitNote
            } else {
                NoteLine(store: store, key: Database.noteKey("property", report.property.id))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.background, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            }
            if report.property.isShared {
                PropertyStakeCard(report: report)
            }
            PropertyLoansCard(store: store, ledger: ledger, report: report, selectedID: item?.id, onSelect: onSelect, onAddLoan: onAddLoan)
            if report.items.count > 1 {
                PropertyBalanceCard(items: report.items, today: ledger.today)
            }
            if report.property.value != nil {
                PropertySaleCard(report: report, onSave: saver)
            }
            if let item {
                loanHeader(item.loan)
                LoanDetail(store: store, ledger: ledger, item: item, isShared: report.property.isShared)
                    .id(item.id)
            }
        }
    }
}

struct PropertyFigures: View {
    var report: PropertyReport

    private var isShared: Bool { report.property.isShared }

    private var valueNote: String {
        if report.property.value == nil { return "valeur à saisir sur le bien" }
        return isShared ? "votre part (" + percentText(report.ownership) + ") : " + Formats.euros(report.asset) : "valeur actuelle saisie"
    }

    private var debtNote: String {
        if isShared { return "votre part (" + percentText(report.overallShare) + ") : " + Formats.euros(report.debt) }
        let count: Int = report.items.count
        return count > 1 ? "\(count) prêts" : (count == 1 ? "un prêt" : "aucun prêt")
    }

    private var paymentNote: String {
        if isShared { return "votre part : " + Formats.euros(report.monthly) }
        return report.insurance > 0.004 ? "dont " + Formats.euros(report.insurance) + " d'assurance" : "sans assurance"
    }

    var body: some View {
        let net: Double = isShared ? report.net : report.value - report.remaining
        SpanGrid(spacing: 12) {
            KeyFigure(title: "Valeur du bien", value: Formats.euros(report.value), note: valueNote).gridSpan(3)
            KeyFigure(title: "Capital restant dû", value: Formats.euros(report.remaining), note: debtNote).gridSpan(3)
            KeyFigure(title: "Échéances du mois", value: Formats.euros(report.total), note: paymentNote).gridSpan(3)
            KeyFigure(title: isShared ? "Votre valeur nette" : "Valeur nette", value: Formats.euros(net),
                      note: isShared ? "votre part du bien moins votre part des prêts" : "valeur du bien moins capital restant").gridSpan(3)
        }
    }
}

struct PropertyStakeCard: View {
    var report: PropertyReport

    private var otherName: String { report.property.coOwner ?? "L'autre" }
    private var hasOwnShares: Bool { report.items.contains { $0.hasOwnShare } }

    private var keyText: String {
        let balanced: String = percentText(report.balancedShare)
        let scope: String = hasOwnShares ? "des prêts qui suivent la clé du bien" : (report.items.count > 1 ? "de l'ensemble des prêts" : "du prêt")
        if report.property.shareMode == .balanced {
            return "Part d'équilibre : " + balanced + " " + scope + ". C'est ce que vous devez emprunter pour que votre apport et vos parts de prêt financent exactement votre part du bien."
        }
        return "Vous appliquez " + percentText(Double(report.property.customShare) / 100) + " " + scope + ". La part d'équilibre serait de " + balanced + "."
    }

    private var advanceText: String {
        let today: String = Formats.signedEuros(report.advance)
        let detail: String = "vous avez financé " + Formats.euros(report.contributed) + " quand votre part de propriété appelait " + Formats.euros(report.fairContribution)
        let end: String = abs(report.advanceAtEnd) < 0.5 ? "Au terme des prêts, elle sera résorbée." : "Au terme des prêts : " + Formats.signedEuros(report.advanceAtEnd) + "."
        return "Avance à ce jour : " + today + " (" + detail + "). " + end
    }

    private var gapText: String {
        "Le coût d'acquisition saisi (" + Formats.euros(report.price) + ") diffère des apports plus les prêts de "
            + Formats.signedEuros(report.financingGap) + ". Vérifiez les apports, le coût, ou qu'aucun prêt ne manque."
    }

    private var caveat: String {
        let counted: String = report.property.countsAdvance ? " Elle est comptée dans votre patrimoine." : " Elle n'est pas comptée dans votre patrimoine."
        return "L'avance porte sur le capital : apports et capital remboursé. Intérêts et assurance n'y entrent pas. Elle est indicative : ce qu'elle vaut entre vous dépend de votre régime et de l'acte, et se règle chez le notaire." + counted
    }

    private var ownershipRows: some View {
        let property = report.property
        return Group {
            TripleRow(label: "Propriété (l'acte)", mine: percentText(report.ownership), other: percentText(1 - report.ownership), total: "100 %")
            TripleRow(label: "Part de la valeur du bien", mine: Formats.euros(report.asset), other: Formats.euros(report.value - report.asset), total: Formats.euros(report.value))
            TripleRow(label: "Apport", mine: Formats.euros(property.myDown), other: Formats.euros(property.otherDown), total: Formats.euros(property.myDown + property.otherDown))
        }
    }

    private func loanLabel(_ item: PropertyReport.Item) -> String {
        "  " + item.loan.name + " · " + percentText(item.share) + (item.hasOwnShare ? ", clé propre" : "")
    }

    private var debtRows: some View {
        Group {
            TripleRow(label: "Part des prêts (la dette)", mine: percentText(report.overallShare), other: percentText(1 - report.overallShare), total: "100 %")
            if report.items.count > 1 {
                ForEach(report.items) { item in
                    TripleRow(label: loanLabel(item), mine: Formats.euros(item.debt), other: Formats.euros(item.state.remaining - item.debt),
                              total: Formats.euros(item.state.remaining), isDimmed: true)
                }
            }
            TripleRow(label: "Capital restant dû", mine: Formats.euros(report.debt), other: Formats.euros(report.remaining - report.debt), total: Formats.euros(report.remaining))
            TripleRow(label: "Échéances hors assurance", mine: Formats.euros(report.myPayment), other: Formats.euros(report.payment - report.myPayment), total: Formats.euros(report.payment))
            TripleRow(label: "Assurance", mine: Formats.euros(report.myInsurance), other: Formats.euros(max(0, report.insurance - report.myInsurance)),
                      total: Formats.euros(max(report.insurance, report.myInsurance)))
        }
    }

    private var notes: some View {
        Group {
            Text(keyText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            Text(advanceText)
                .font(.callout)
            if abs(report.financingGap) >= 1 {
                Label(gapText, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            Text(caveat)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    var body: some View {
        let otherNet: Double = report.value - report.asset - (report.remaining - report.debt)
        Card(title: "Ce qui revient à chacun") {
            VStack(alignment: .leading, spacing: 8) {
                TripleRow(label: "", mine: "Vous", other: otherName, total: "Ensemble", isHeader: true)
                Divider()
                ownershipRows
                Divider()
                debtRows
                Divider()
                TripleRow(label: "Valeur moins dette", mine: Formats.euros(report.net), other: Formats.euros(otherNet),
                          total: Formats.euros(report.value - report.remaining), isEmphasized: true)
                notes
            }
        }
    }
}

/// Les prêts du bien : on en choisit un pour voir son détail plus bas.
struct PropertyLoansCard: View {
    var store: DataStore
    var ledger: Ledger
    var report: PropertyReport
    var selectedID: String?
    var onSelect: (String) -> Void
    var onAddLoan: () -> Void

    private var lineID: String { "property_" + report.id }

    private func detail(_ item: PropertyReport.Item) -> String {
        var parts: [String] = [Formats.decimal(item.loan.rate) + " %"]
        if let last = item.state.lastMonth { parts.append(item.state.monthsLeft == 0 ? "remboursé" : "fin en " + Formats.monthLabel(last)) }
        if report.property.isShared { parts.append("votre part " + percentText(item.share) + (item.hasOwnShare ? " (clé propre)" : "")) }
        return parts.joined(separator: " · ")
    }

    private func row(_ item: PropertyReport.Item) -> some View {
        let isSelected: Bool = item.id == selectedID
        return Button {
            onSelect(item.id)
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.loan.name).fontWeight(isSelected ? .semibold : .regular)
                    Text(detail(item)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Formats.euros(item.state.remaining)).monospacedDigit()
                    Text(Formats.euros(item.state.total) + " / mois").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sharingText(month: String) -> String {
        let data: SharingData = ledger.sharing(month: month).data
        let lines: [SharingData.Line] = data.blocks.flatMap { $0.lines }
        guard let line = lines.first(where: { $0.id == lineID }) else {
            return "Les échéances ne sont pas dans la répartition du couple."
        }
        let isCurrent: Bool = abs(line.first - report.monthly) < 0.01
        return "Dans la répartition : " + Formats.euros(line.first) + " pour vous, " + Formats.euros(line.second) + " pour l'autre."
            + (isCurrent ? "" : " Votre part a changé depuis.")
    }

    private func post(month: String) {
        let mine: Double = report.monthly
        let other: Double = max(0, report.total - mine)
        let base: SharingData = ledger.sharing(month: month).data
        let now: String = ISO8601DateFormatter().string(from: Date())
        let label: String = report.property.name
        let id: String = lineID
        _ = store.update { $0.postInstalmentToSharing(lineID: id, label: label, month: month, mine: mine, other: other, base: base, now: now) }
    }

    var body: some View {
        let month: String = Dates.month(of: ledger.today)
        Card(title: report.items.count > 1 ? "Les \(report.items.count) prêts du bien" : "Le prêt du bien") {
            VStack(alignment: .leading, spacing: 6) {
                if report.items.isEmpty {
                    Text("Aucun prêt rattaché à ce bien.")
                        .foregroundStyle(.secondary)
                }
                ForEach(report.items) { item in
                    row(item)
                }
                if report.items.count > 1 {
                    Divider()
                    HStack(alignment: .firstTextBaseline) {
                        Text("Ensemble").fontWeight(.semibold)
                        Spacer(minLength: 8)
                        Text(Formats.euros(report.remaining) + " · " + Formats.euros(report.total) + " / mois")
                            .monospacedDigit()
                            .fontWeight(.semibold)
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    if !report.property.isImplicit {
                        Button("Ajouter un prêt à ce bien…", action: onAddLoan)
                    }
                    Spacer(minLength: 8)
                    if report.property.isShared && !report.items.isEmpty {
                        Text(sharingText(month: month))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Reporter dans la répartition de " + Formats.monthLabel(month)) { post(month: month) }
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

/// Capital restant dû du bien dans le temps, prêt par prêt, empilés.
struct PropertyBalanceCard: View {
    var items: [PropertyReport.Item]
    var today: String

    private var samples: [LoanSample] {
        var result: [LoanSample] = []
        var first: String?
        var last: String?
        var tables: [(name: String, start: String, capital: Double, balances: [String: Double], end: String)] = []
        for (index, item) in items.enumerated() {
            let rows = item.loan.schedule
            guard let start = item.loan.start, let end = rows.last?.month else { continue }
            var balances: [String: Double] = [:]
            for row in rows { balances[row.month] = row.balance }
            let before: String = Dates.addMonths(start, -1)
            if first == nil || before < (first ?? before) { first = before }
            if last == nil || end > (last ?? end) { last = end }
            let duplicate: Bool = items.filter { $0.loan.name == item.loan.name }.count > 1
            tables.append((duplicate ? item.loan.name + " (\(index + 1))" : item.loan.name, start, item.loan.capital, balances, end))
        }
        guard let first, let last else { return [] }
        var month = first
        var guardCount = 0
        while month <= last && guardCount < 720 {
            if let date = Formats.date(fromISO: month + "-01") {
                for table in tables {
                    var value = 0.0
                    if month == Dates.addMonths(table.start, -1) {
                        value = table.capital
                    } else if month >= table.start && month <= table.end {
                        value = table.balances[month] ?? 0
                    }
                    result.append(LoanSample(series: table.name, date: date, value: value))
                }
            }
            month = Dates.addMonths(month, 1)
            guardCount += 1
        }
        return result
    }

    var body: some View {
        let now: Date? = Formats.date(fromISO: today)
        Card(title: "Capital restant dû du bien, prêt par prêt") {
            Chart {
                ForEach(samples) { sample in
                    AreaMark(x: .value("Mois", sample.date), y: .value("Capital", sample.value))
                        .foregroundStyle(by: .value("Prêt", sample.series))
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
            .frame(height: 220)
            .accessibilityLabel("Capital restant dû du bien dans le temps, les prêts empilés")
        }
    }
}

extension SaleRules.Context {
    var title: String {
        switch self {
        case .deed: return "Partage selon l'acte, sans compte"
        case .clause: return "Clause de reprise des apports"
        case .cohabiting: return "Concubins en indivision"
        case .pacs: return "PACS, séparation des patrimoines"
        case .separation: return "Mariage, séparation de biens"
        case .community: return "Mariage, communauté"
        case .custom: return "Réglages à la main"
        }
    }

    /// Ce que la situation implique d'ordinaire, et ce qui peut en faire décider autrement.
    var note: String {
        switch self {
        case .deed:
            return "Le prix, une fois la banque remboursée, se partage selon les parts de l'acte. C'est la règle quand ces parts reflètent le financement réel, ou quand chacun renonce à faire des comptes."
        case .clause:
            return "L'acte ou une convention prévoit que chacun reprend son apport avant le partage, au montant versé. Une baisse de valeur du bien ne réduit pas la reprise, tant que le prix la couvre."
        case .cohabiting:
            return "L'apport qui a financé la part de l'autre ouvre une créance au montant versé. Les échéances remboursées au-delà de sa part sont une dépense de conservation, dont il est tenu compte selon l'équité. Un juge peut aussi y voir une participation aux dépenses de la vie commune, sans créance."
        case .pacs:
            return "Sauf convention contraire, les créances entre partenaires s'évaluent comme les récompenses entre époux : pour une acquisition, en proportion de la valeur du bien. Le remboursement du prêt peut être regardé comme une aide matérielle entre partenaires, sans créance."
        case .separation:
            return "L'apport en capital n'est pas une contribution aux charges du mariage : il ouvre une créance, à la plus forte des deux sommes. Le remboursement des échéances du logement de la famille vaut en principe contribution aux charges du mariage et n'ouvre rien, sauf convention contraire."
        case .community:
            return "Le bien est commun, partagé par moitié. L'apport de fonds propres ouvre une récompense en proportion de la valeur du bien ; il faut pouvoir prouver l'origine des fonds. Le prêt est remboursé par la communauté."
        case .custom:
            return "Vous choisissez vous-même le sort des apports et des remboursements, par exemple d'après une convention d'indivision ou les statuts d'une société civile."
        }
    }
}

extension SaleRules.DownRule {
    var title: String {
        switch self {
        case .none: return "Aucun compte sur les apports"
        case .recoverFirst: return "Chacun reprend son apport avant le partage"
        case .nominal: return "Créance au montant versé"
        case .revalued: return "Créance en proportion de la valeur du bien"
        case .greater: return "Créance : la plus forte des deux sommes"
        case .lesser: return "Créance : la plus faible des deux sommes"
        }
    }
}

extension SaleRules.Valuation {
    var title: String {
        switch self {
        case .none: return "Aucun compte sur les remboursements"
        case .nominal: return "Au montant remboursé"
        case .revalued: return "En proportion de la valeur du bien"
        case .greater: return "La plus forte des deux sommes"
        case .lesser: return "La plus faible des deux sommes"
        }
    }
}

/// Une ligne à deux colonnes : vous, l'autre.
struct PairLine: View {
    var label: String
    var mine: String
    var other: String
    var isHeader = false
    var isStrong = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(mine)
                .monospacedDigit()
                .frame(width: 130, alignment: .trailing)
            Text(other)
                .monospacedDigit()
                .frame(width: 130, alignment: .trailing)
        }
        .font(isHeader ? .caption.weight(.semibold) : (isStrong ? .body.weight(.semibold) : .body))
        .foregroundStyle(isHeader ? Color.secondary : Color.primary)
    }
}

struct PropertySaleCard: View {
    var report: PropertyReport
    /// Retient les règles choisies sur le bien ; nil pour un bien qui n'est pas encore enregistré.
    var onSave: ((SaleRules) -> Void)?
    @State private var price = ""
    @State private var costs = ""
    @State private var rules: SaleRules

    init(report: PropertyReport, onSave: ((SaleRules) -> Void)?) {
        self.report = report
        self.onSave = onSave
        _rules = State(initialValue: report.property.saleRules)
    }

    private var otherName: String { report.property.coOwner ?? "L'autre" }

    private var deedLabel: String {
        let mine: String = percentText(report.ownership)
        let other: String = percentText(1 - report.ownership)
        return "Part selon l'acte (" + mine + " / " + other + ")"
    }

    private var caveat: String {
        let base: String = "PRISM applique la règle que vous choisissez ; il ne dit pas laquelle s'impose à vous. Cela dépend de l'acte, de votre régime, de vos conventions et des preuves de financement, et un juge tranche selon l'équité en cas de désaccord. À faire confirmer par votre notaire."
        return onSave == nil ? base + " Créez le bien pour que ces choix soient retenus." : base
    }

    private func line(_ title: String, _ value: String, isStrong: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).fontWeight(isStrong ? .semibold : .regular)
            Spacer(minLength: 8)
            Text(value).monospacedDigit().fontWeight(isStrong ? .semibold : .regular)
        }
    }

    private func change(_ update: (inout SaleRules) -> Void) {
        var changed = rules
        update(&changed)
        rules = changed
        onSave?(changed)
    }

    private var contextBinding: Binding<SaleRules.Context> {
        Binding(get: { rules.context }, set: { context in
            change { current in
                if context == .custom {
                    current.context = .custom
                } else {
                    current = SaleRules.preset(context)
                }
            }
        })
    }

    private var downBinding: Binding<SaleRules.DownRule> {
        Binding(get: { rules.down }, set: { value in change { $0.down = value; $0.context = .custom } })
    }

    private var repaymentBinding: Binding<SaleRules.Valuation> {
        Binding(get: { rules.repayment }, set: { value in change { $0.repayment = value; $0.context = .custom } })
    }

    private var interestBinding: Binding<Bool> {
        Binding(get: { rules.countsInterest }, set: { value in change { $0.countsInterest = value; $0.context = .custom } })
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Situation", selection: contextBinding) {
                ForEach(SaleRules.Context.allCases, id: \.self) { context in
                    Text(context.title).tag(context)
                }
            }
            Text(rules.context.note)
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("Apports", selection: downBinding) {
                ForEach(SaleRules.DownRule.allCases, id: \.self) { rule in
                    Text(rule.title).tag(rule)
                }
            }
            Picker("Remboursements du prêt", selection: repaymentBinding) {
                ForEach(SaleRules.Valuation.allCases, id: \.self) { rule in
                    Text(rule.title).tag(rule)
                }
            }
            if rules.repayment != .none {
                Toggle("Compter aussi les intérêts et l'assurance remboursés", isOn: interestBinding)
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
    }

    private func basisText(_ result: SaleSettlement) -> String {
        func phrase(_ amount: Double, _ more: String, _ less: String) -> String {
            if abs(amount) < 0.5 { return "" }
            return amount > 0 ? Formats.euros(amount) + " " + more : Formats.euros(-amount) + " " + less
        }
        var parts: [String] = []
        let down: String = phrase(result.downBasis, "apportés au-delà de votre part des apports", "apportés en deçà de votre part des apports")
        if !down.isEmpty { parts.append(down) }
        let repaid: String = phrase(result.repaymentBasis, "remboursés au-delà de votre part de propriété", "remboursés en deçà de votre part de propriété")
        if !repaid.isEmpty { parts.append(repaid) }
        if parts.isEmpty { return "Apports et remboursements suivent exactement les parts de propriété : aucun compte à faire." }
        let ratio: String = Formats.decimal((result.ratio * 1000).rounded() / 1000)
        return "Montants versés : " + parts.joined(separator: " ; ") + ". Prix de vente ÷ coût d'acquisition : × " + ratio + "."
    }

    private func warning(_ result: SaleSettlement) -> String? {
        if result.net < 0 { return "Le prix ne couvre pas le capital restant dû : il manquerait " + Formats.euros(-result.net) + ", à supporter selon les parts de propriété." }
        if result.isShort { return "Le prix disponible ne couvre pas les deux apports : ils sont repris au prorata, et il ne reste rien à partager." }
        if result.other < -0.5 { return "Le prix ne suffit pas à régler les comptes : " + otherName + " vous devrait encore " + Formats.euros(-result.other) + "." }
        if result.mine < -0.5 { return "Le prix ne suffit pas à régler les comptes : vous devriez encore " + Formats.euros(-result.mine) + "." }
        return nil
    }

    private func shares(_ result: SaleSettlement) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PairLine(label: "", mine: "Vous", other: otherName, isHeader: true)
            PairLine(label: deedLabel, mine: Formats.euros(result.deedMine), other: Formats.euros(result.deedOther))
            if rules.down != .none {
                PairLine(label: rules.down == .recoverFirst ? "Effet de la reprise des apports" : "Compte des apports",
                         mine: Formats.signedEuros(result.downMine), other: Formats.signedEuros(-result.downMine))
            }
            if rules.repayment != .none {
                PairLine(label: "Compte des remboursements du prêt",
                         mine: Formats.signedEuros(result.repaymentMine), other: Formats.signedEuros(-result.repaymentMine))
            }
            Divider()
            PairLine(label: "Ce que chacun reçoit", mine: Formats.euros(result.mine), other: Formats.euros(result.other), isStrong: true)
        }
    }

    var body: some View {
        let asked: Double = Formats.amount(from: price) ?? report.value
        let fees: Double = Formats.amount(from: costs) ?? 0
        let result: SaleSettlement = report.settlement(price: asked, costs: fees, rules: rules)
        let sale: Loan.Sale = result.sale
        let alert: String? = report.property.isShared ? warning(result) : nil
        Card(title: "Si le bien était vendu aujourd'hui") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("Prix de vente (€)", text: $price, prompt: Text(Formats.editable(report.value)))
                        .textFieldStyle(.roundedBorder)
                    TextField("Frais de vente (€)", text: $costs, prompt: Text("0"))
                        .textFieldStyle(.roundedBorder)
                }
                .frame(maxWidth: 420)
                line("Prix de vente", Formats.euros(sale.price))
                if sale.costs > 0.004 { line("Frais de vente", Formats.signedEuros(-sale.costs)) }
                line(report.items.count > 1 ? "Capital restant dû, tous prêts" : "Capital restant dû", Formats.signedEuros(-sale.remaining))
                line("Indemnités de remboursement, plafond légal", Formats.signedEuros(-sale.penalty))
                Divider()
                line("Reste après remboursement de la banque", Formats.euros(sale.net), isStrong: true)
                if report.property.isShared {
                    Divider()
                    options
                    shares(result)
                    Text(basisText(result))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let alert {
                        Label(alert, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                    Text(caveat)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: Fiche du bien

struct PropertyEditor: View {
    var store: DataStore
    var request: PropertyRequest
    var onSaved: (String) -> Void
    /// Prêts déjà rattachés, pour montrer la part d'équilibre pendant la saisie.
    private var loans: [Loan]
    @State private var name: String
    @State private var value: String
    @State private var price: String
    @State private var isShared: Bool
    @State private var coOwner: String
    @State private var ownership: String
    @State private var myDown: String
    @State private var otherDown: String
    @State private var shareMode: Loan.ShareMode
    @State private var customShare: String
    @State private var countsAdvance: Bool
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private static func text(_ value: Double?, zeroIsEmpty: Bool = true) -> String {
        guard let value else { return "" }
        return zeroIsEmpty && abs(value) < 0.000001 ? "" : Formats.editable(value)
    }

    init(store: DataStore, ledger: Ledger, request: PropertyRequest, onSaved: @escaping (String) -> Void) {
        let property = request.property
        self.store = store
        self.request = request
        self.onSaved = onSaved
        self.loans = ledger.propertyReports.first { $0.id == property.id }?.items.map { $0.loan } ?? []
        _name = State(initialValue: property.name)
        _value = State(initialValue: PropertyEditor.text(property.value))
        _price = State(initialValue: PropertyEditor.text(property.price))
        _isShared = State(initialValue: property.isShared)
        _coOwner = State(initialValue: property.coOwner ?? "")
        _ownership = State(initialValue: PropertyEditor.text(property.ownership, zeroIsEmpty: false))
        _myDown = State(initialValue: PropertyEditor.text(property.myDown))
        _otherDown = State(initialValue: PropertyEditor.text(property.otherDown))
        _shareMode = State(initialValue: property.shareMode)
        _customShare = State(initialValue: PropertyEditor.text(property.customShare, zeroIsEmpty: false))
        _countsAdvance = State(initialValue: property.countsAdvance)
    }

    private func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        guard let number = Formats.amount(from: trimmed), number >= 0 else { return nil }
        return number
    }

    private func build() -> (property: Property?, problem: String?) {
        let title = name.trimmingCharacters(in: .whitespaces)
        if title.isEmpty { return (nil, "Donnez un nom au bien.") }
        let numbers: [Double?] = [number(value), number(price), number(ownership), number(myDown), number(otherDown), number(customShare)]
        if numbers.contains(where: { $0 == nil }) { return (nil, "Un montant n'est pas reconnu.") }
        let read: [Double] = numbers.map { $0 ?? 0 }
        if isShared && (read[2] > 100 || read[5] > 100) { return (nil, "Une part ne peut pas dépasser 100 %.") }
        var built = request.property
        built.name = title
        built.value = read[0] > 0 ? read[0] : nil
        built.price = read[1] > 0 ? read[1] : nil
        built.isShared = isShared
        let partner = coOwner.trimmingCharacters(in: .whitespaces)
        built.coOwner = partner.isEmpty ? nil : partner
        built.ownership = ownership.trimmingCharacters(in: .whitespaces).isEmpty ? 50 : read[2]
        built.myDown = read[3]
        built.otherDown = read[4]
        built.shareMode = shareMode
        built.customShare = customShare.trimmingCharacters(in: .whitespaces).isEmpty ? 50 : read[5]
        built.countsAdvance = countsAdvance
        return (built, nil)
    }

    private var sharePreview: String {
        guard let built = build().property, built.isShared else {
            return "Un bien à vous seul compte en entier dans le patrimoine, avec tout le capital restant dû de ses prêts."
        }
        if loans.isEmpty {
            return "La part d'équilibre s'affichera dès qu'un prêt sera rattaché à ce bien."
        }
        let report = PropertyReport(property: built, loans: loans, today: "1900-01-01")
        let scope: String = loans.count > 1 ? "des \(loans.count) prêts (" + Formats.euros(report.capital) + " empruntés)" : "du prêt"
        var text: String = "Part d'équilibre : " + percentText(report.balancedShare) + " " + scope + " pour vous."
        if built.shareMode == .custom {
            text += " Avec votre clé, vous aurez financé " + Formats.signedEuros(report.advanceAtEnd) + " par rapport à votre part de propriété au terme des prêts."
        }
        if abs(report.financingGap) >= 1 {
            text += " Attention : le coût d'acquisition diffère des apports plus les prêts de " + Formats.signedEuros(report.financingGap) + "."
        }
        return text
    }

    private var sharedFields: some View {
        Group {
            TextField("Nom de l'autre propriétaire", text: $coOwner, prompt: Text("Facultatif"))
            TextField("Votre part de propriété (%)", text: $ownership, prompt: Text("50"))
            TextField("Votre apport (€)", text: $myDown, prompt: Text("0"))
            TextField("Apport de l'autre (€)", text: $otherDown, prompt: Text("0"))
            Picker("Clé des prêts", selection: $shareMode) {
                Text("Part d'équilibre, calculée").tag(Loan.ShareMode.balanced)
                Text("Clé convenue, saisie").tag(Loan.ShareMode.custom)
            }
            if shareMode == .custom {
                TextField("Votre part des prêts (%)", text: $customShare, prompt: Text("50"))
            }
            Toggle("Compter mon avance dans le patrimoine", isOn: $countsAdvance)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom", text: $name, prompt: Text("ex. Maison"))
                    TextField("Valeur actuelle (€)", text: $value, prompt: Text("Ce que le bien vaut aujourd'hui"))
                    TextField("Coût total de l'acquisition (€)", text: $price, prompt: Text("Prix, frais de notaire, travaux financés"))
                } header: {
                    Text("Le bien")
                } footer: {
                    Text("Le coût d'acquisition sert à calculer la part de chacun. S'il est vide, PRISM retient les apports plus les capitaux empruntés.")
                }
                Section {
                    Toggle("Bien acheté à deux", isOn: $isShared)
                    if isShared {
                        sharedFields
                    }
                } header: {
                    Text("La part de chacun")
                } footer: {
                    Text(sharePreview)
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(request.isNew ? "Nouveau bien" : (request.property.isImplicit ? "Créer le bien" : "Modifier le bien"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
        }
        .frame(minWidth: 520, minHeight: 560)
    }

    private func save() {
        let result = build()
        guard let built = result.property else {
            problem = result.problem
            return
        }
        var savedID = built.id
        if store.update({ savedID = $0.saveProperty(built) }) {
            onSaved(savedID)
            dismiss()
        } else {
            problem = store.errorMessage ?? "Enregistrement impossible."
        }
    }
}
