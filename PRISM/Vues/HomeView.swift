//
//  HomeView.swift
//  PRISM
//
//  L'Accueil : une grille de modules que l'on compose soi-même. En mode
//  « Personnaliser », chaque module se déplace, change de taille ou se retire,
//  et un panneau propose ceux qui ne sont pas affichés.
//

import Charts
import Foundation
import SwiftUI

struct HomeView: View {
    var store: DataStore
    var ledger: Ledger
    @Binding var periodReference: String?
    /// Ouvre une autre rubrique.
    var open: (AppSection) -> Void
    @AppStorage("prism.homeLayout") private var layoutText = ""
    @State private var isCustomizing = false
    @State private var request: EditorRequest?
    @State private var paymentRequest: JointPaymentRequest?

    private var layout: HomeLayout {
        layoutText.isEmpty ? .standard : HomeLayout.decode(layoutText)
    }

    private func change(_ edit: (inout HomeLayout) -> Void) {
        var copy = layout
        edit(&copy)
        layoutText = copy.encoded
    }

    var body: some View {
        let period = ledger.periods.period(containing: periodReference ?? ledger.today)
        let isCurrent = period.contains(ledger.today)
        let layout = self.layout

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PeriodHeader(period: period, isCurrent: isCurrent,
                             onPrevious: { periodReference = ledger.periods.previous(of: period).start },
                             onNext: { periodReference = ledger.periods.next(of: period).start },
                             onToday: { periodReference = nil })
                if isCurrent {
                    reminders
                }
                if layout.modules.isEmpty {
                    Text("L'Accueil est vide. Cliquez sur « Personnaliser » pour y poser des modules.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 40)
                        .frame(maxWidth: .infinity)
                }
                SpanGrid(spacing: 14) {
                    ForEach(layout.modules) { placed in
                        ModuleFrame(placed: placed, isCustomizing: isCustomizing,
                                    isFirst: placed.id == layout.modules.first?.id, isLast: placed.id == layout.modules.last?.id,
                                    change: change) {
                            HomeModuleView(module: placed.module, ledger: ledger, period: period, open: open)
                        }
                        .gridSpan(placed.size.span)
                    }
                }
            }
            .padding(20)
        }
        .modifier(CanvasBackground())
        .navigationTitle("Accueil")
        .toolbar {
            ToolbarItem {
                Button {
                    isCustomizing.toggle()
                } label: {
                    Label(isCustomizing ? "Terminé" : "Personnaliser", systemImage: isCustomizing ? "checkmark" : "square.grid.2x2")
                }
                .help(isCustomizing ? "Terminer la personnalisation" : "Personnaliser l'Accueil")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    guard let account = ledger.cashAccounts.first?.id ?? ledger.accounts.first?.id else { return }
                    request = EditorRequest(draft: OperationDraft(date: ledger.today, accountID: account))
                } label: {
                    Label("Nouvelle opération", systemImage: "plus")
                }
            }
        }
        .inspector(isPresented: $isCustomizing) {
            ModuleGallery(layout: layout, change: change, reset: { layoutText = "" })
                .inspectorColumnWidth(min: 240, ideal: 270, max: 340)
        }
        .sheet(item: $request) { request in
            OperationEditor(store: store, draft: request.draft)
        }
        .sheet(item: $paymentRequest) { request in
            JointPaymentSheet(store: store, ledger: ledger, month: request.month)
        }
    }

    /// Ce qui attend un geste ce mois-ci : le versement au compte commun, les charges fixes en attente.
    @ViewBuilder
    private var reminders: some View {
        let month: String = ledger.currentMonth
        let sharing: SharingData = ledger.sharing(month: month).data
        let due: Double? = store.database?.jointPaymentDue(month: month, data: sharing)
        let schedule: FixedSchedule = ledger.schedule(of: ledger.periods.current)
        let waiting: [FixedSchedule.Entry] = schedule.entries(.waiting)
        if let due {
            MonthReminder(symbol: "arrow.up.right", tone: .accent,
                          title: "Versement au compte commun : " + Formats.euros(due),
                          detail: "Pas encore saisi pour " + Formats.monthLabel(month) + ".",
                          action: "Créer l'opération…", perform: { paymentRequest = JointPaymentRequest(month: month) })
        }
        if !waiting.isEmpty {
            let names: String = waiting.prefix(3).map { $0.recurrence.label }.joined(separator: ", ")
            let title: String = waiting.count == 1 ? "1 charge fixe en attente" : "\(waiting.count) charges fixes en attente"
            MonthReminder(symbol: "clock.badge.exclamationmark", tone: .warn, title: title,
                          detail: names + (waiting.count > 3 ? "…" : ""),
                          action: "Voir", perform: { open(.recurring) })
        }
    }
}

/// Le cadre d'un module : en personnalisation, il porte les commandes de déplacement, de taille et de retrait.
struct ModuleFrame<Content: View>: View {
    var placed: HomeLayout.Placed
    var isCustomizing: Bool
    var isFirst: Bool
    var isLast: Bool
    var change: ((inout HomeLayout) -> Void) -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        if isCustomizing {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Button { change { $0.shift(placed.module, by: -1) } } label: { Image(systemName: "chevron.left") }
                        .disabled(isFirst)
                        .accessibilityLabel("Déplacer " + placed.module.title + " plus tôt")
                    Button { change { $0.shift(placed.module, by: 1) } } label: { Image(systemName: "chevron.right") }
                        .disabled(isLast)
                        .accessibilityLabel("Déplacer " + placed.module.title + " plus tard")
                    Picker("Taille", selection: Binding(get: { placed.size }, set: { size in change { $0.resize(placed.module, to: size) } })) {
                        ForEach(HomeLayout.Size.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 110)
                    Spacer()
                    Button(role: .destructive) { change { $0.remove(placed.module) } } label: { Image(systemName: "minus.circle") }
                        .accessibilityLabel("Retirer " + placed.module.title)
                }
                .buttonStyle(.borderless)
                content()
                    .allowsHitTesting(false)
            }
            .padding(6)
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .draggable(placed.module.rawValue)
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first, let moved = HomeModule(rawValue: id) else { return false }
                change { $0.move(moved, before: placed.module) }
                return true
            }
        } else {
            content()
        }
    }
}

/// Panneau des modules disponibles.
struct ModuleGallery: View {
    var layout: HomeLayout
    var change: ((inout HomeLayout) -> Void) -> Void
    var reset: () -> Void

    var body: some View {
        List {
            Section {
                if layout.available.isEmpty {
                    Text("Tous les modules sont sur l'Accueil.")
                        .foregroundStyle(.secondary)
                }
                ForEach(layout.available) { module in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(module.title)
                            Text(module.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { change { $0.add(module) } } label: { Image(systemName: "plus.circle") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Ajouter " + module.title)
                    }
                }
            } header: {
                Text("Ajouter un module")
            } footer: {
                Text("Sur l'Accueil, faites glisser un module sur un autre pour le déplacer, ou utilisez les flèches. S, M et L règlent sa largeur.")
            }
            Section {
                Button("Rétablir la disposition d'origine", action: reset)
            }
        }
    }
}

/// Le contenu d'un module.
struct HomeModuleView: View {
    var module: HomeModule
    var ledger: Ledger
    var period: Period
    var open: (AppSection) -> Void

    var body: some View {
        switch module {
        case .balanceCurve: BalanceCurveModule(ledger: ledger, period: period)
        case .periodScore: PeriodScoreModule(ledger: ledger, period: period)
        case .categories: CategoriesModule(ledger: ledger, period: period)
        case .budget: BudgetModule(ledger: ledger, period: period, open: open)
        case .upcoming: UpcomingModule(ledger: ledger, period: period)
        case .recent: RecentModule(ledger: ledger, open: open)
        case .wealth: WealthModule(ledger: ledger, open: open)
        case .sharing: SharingModule(ledger: ledger, open: open)
        case .savings: SavingsModule(ledger: ledger)
        case .reserve: ReserveModule(ledger: ledger)
        case .portfolio: PortfolioModule(ledger: ledger, open: open)
        case .tax: TaxModule(ledger: ledger, open: open)
        case .goals: GoalsModule(ledger: ledger)
        }
    }
}

/// Bouton discret en tête de carte, pour ouvrir la rubrique correspondante.
struct CardLink: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.borderless)
            .font(.callout)
    }
}

struct CurveDot: Identifiable {
    var id: String
    var date: Date
    var value: Double
}

struct BalanceCurveModule: View {
    var ledger: Ledger
    var period: Period

    private func dots(_ points: [BalanceCurve.Point], _ prefix: String) -> [CurveDot] {
        points.compactMap { point in
            Formats.date(fromISO: point.date).map { CurveDot(id: prefix + point.date, date: $0, value: point.value) }
        }
    }

    var body: some View {
        let curve = ledger.balanceCurve(of: period)
        let isOpen = ledger.today < period.end
        let isCurrent = period.contains(ledger.today)
        let daysLeft = max(0, Dates.daysBetween(ledger.today, period.end))

        Card(title: "Solde et prévision") {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 28) {
                    figures(curve, isOpen: isOpen, isCurrent: isCurrent, daysLeft: daysLeft)
                        .frame(width: 250, alignment: .leading)
                    chart(curve, isCurrent: isCurrent)
                }
                VStack(alignment: .leading, spacing: 16) {
                    figures(curve, isOpen: isOpen, isCurrent: isCurrent, daysLeft: daysLeft)
                    chart(curve, isCurrent: isCurrent)
                }
            }
        }
    }

    /// Même formulation que Balance : veille du salaire, salaire en retard, fin de période.
    private func lead(_ curve: BalanceCurve) -> String {
        let isPast = period.end < ledger.today, isFuture = period.start > ledger.today
        if let cut = curve.cut {
            if cut.hasArrived { return "Avant le salaire du " + Formats.day(cut.date) + ", il restait" }
            return (isFuture ? "Prévu la veille du salaire, le " : "Il restera la veille du salaire, le ") + Formats.day(cut.eve)
        }
        if curve.isSalaryLate { return "Salaire pas encore arrivé · il reste aujourd'hui" }
        if isPast { return "Solde au " + Formats.day(period.end) }
        return (isFuture ? "Prévu le " : "Il restera le ") + Formats.day(period.end)
    }

    /// Jours à tenir : d'aujourd'hui à la veille du salaire, ou à la fin de la période.
    private func daysToHold(_ curve: BalanceCurve, isCurrent: Bool) -> Int {
        guard isCurrent, !curve.isSalaryLate, curve.cut?.hasArrived != true else { return 0 }
        return max(0, Dates.daysBetween(ledger.today, curve.cut?.date ?? period.end))
    }

    private func figures(_ curve: BalanceCurve, isOpen: Bool, isCurrent: Bool, daysLeft: Int) -> some View {
        let days: Int = daysToHold(curve, isCurrent: isCurrent)
        return VStack(alignment: .leading, spacing: 6) {
            Text(lead(curve))
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(Formats.euros(curve.headValue))
                .font(.system(size: 42, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(curve.headValue < 0 ? Color.red : Color.green)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if days > 0, curve.headValue > 0 {
                Text(perDay(curve, days: days))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if isCurrent {
                Text(facts(curve, daysLeft: daysLeft))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
            Text(scopeNote(hasCut: curve.cut != nil))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Les comptes que couvre la courbe, et ceux qu'elle laisse de côté.
    private func scopeNote(hasCut: Bool) -> String {
        let apart: [String] = ledger.hiddenAccounts.filter { !$0.isInvestment && !$0.isSavings }.map { $0.name }
        var text = "Comptes courants, hors épargne."
        if !apart.isEmpty { text += (apart.count > 1 ? " Non comptés : " : " Non compté : ") + apart.joined(separator: ", ") + "." }
        if hasCut { text += " Le salaire de fin de période ouvre la suivante : il n'est pas compté." }
        return text
    }

    private func perDay(_ curve: BalanceCurve, days: Int) -> String {
        var text: String = Formats.euros(curve.headValue / Double(days)) + " par jour pendant " + String(days) + (days > 1 ? " jours" : " jour")
        if curve.cut != nil { text += " d'ici le salaire" }
        return text
    }

    private func facts(_ curve: BalanceCurve, daysLeft: Int) -> String {
        var text: String = "Solde aujourd'hui " + Formats.euros(curve.todayValue)
        if curve.cut?.hasArrived != true, abs(curve.pending) >= 0.5 {
            text += " · encore prévu" + (curve.cut != nil ? " d'ici là " : " ") + Formats.signedEuros(curve.pending)
        }
        if let cut = curve.cut {
            text += " · " + (cut.hasArrived ? "salaire reçu le " : "puis salaire le ") + Formats.day(cut.date) + " " + Formats.signedEuros(cut.amount)
        }
        return text
    }

    private func chart(_ curve: BalanceCurve, isCurrent: Bool) -> some View {
        let actual = dots(curve.actual, "a"), projected = dots(curve.projected, "p"), expected = dots(curve.expected, "e")
        let today = Formats.date(fromISO: ledger.today)
        let salaryDay: Date? = curve.cut.flatMap { Formats.date(fromISO: $0.date) }
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(actual) { dot in
                    AreaMark(x: .value("Jour", dot.date), y: .value("Solde", dot.value))
                        .foregroundStyle(Color.green.opacity(0.10))
                }
                ForEach(actual) { dot in
                    LineMark(x: .value("Jour", dot.date), y: .value("Solde", dot.value), series: .value("Courbe", "Constaté"))
                        .foregroundStyle(Color.green)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
                ForEach(projected) { dot in
                    LineMark(x: .value("Jour", dot.date), y: .value("Solde", dot.value), series: .value("Courbe", "Prévu"))
                        .foregroundStyle(Color.green)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 5]))
                }
                ForEach(expected) { dot in
                    PointMark(x: .value("Jour", dot.date), y: .value("Solde", dot.value))
                        .foregroundStyle(Color.orange)
                        .symbolSize(60)
                }
                if let salaryDay {
                    RuleMark(x: .value("Jour", salaryDay))
                        .foregroundStyle(Color.green.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("salaire").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        }
                }
                if isCurrent, let today {
                    RuleMark(x: .value("Jour", today))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .annotation(position: .top, alignment: .center) {
                            Text("aujourd'hui").font(.caption2.weight(.semibold))
                        }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3))
            }
            .frame(minWidth: 260, minHeight: 170, maxHeight: 190)
            .accessibilityLabel("Solde des comptes courants sur la période")
            HStack(spacing: 14) {
                LegendKey(color: .green, title: "Solde constaté")
                LegendKey(color: .green, title: "Prévu", isDashed: true)
                LegendKey(color: .orange, title: "Échéance attendue", isDot: true)
                if curve.cut != nil {
                    Text("Après le trait « salaire » : période suivante")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct LegendKey: View {
    var color: Color
    var title: String
    var isDashed = false
    var isDot = false

    var body: some View {
        HStack(spacing: 5) {
            if isDot {
                Circle().fill(color).frame(width: 8, height: 8)
            } else if isDashed {
                HStack(spacing: 2) {
                    Rectangle().fill(color).frame(width: 5, height: 2)
                    Rectangle().fill(color).frame(width: 5, height: 2)
                    Rectangle().fill(color).frame(width: 5, height: 2)
                }
            } else {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 14, height: 4)
            }
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct PeriodScoreModule: View {
    var ledger: Ledger
    var period: Period

    var body: some View {
        let score = ledger.periodScore(of: period)

        Card(title: "Balance de la période") {
            HStack(alignment: .bottom) {
                side("Entrées", Formats.euros(score.income), .green, .leading)
                Spacer()
                side("Solde", Formats.signedEuros(score.net), score.net < 0 ? .red : .green, .center)
                Spacer()
                side(score.engaged > 0.004 ? "Sorties, engagé compris" : "Sorties", Formats.euros(score.spent + score.engaged), .primary, .trailing)
            }
            if score.total > 0.004 {
                GeometryReader { proxy in
                    let width = max(0, proxy.size.width - 4)
                    HStack(spacing: 2) {
                        Rectangle().fill(Color.green).frame(width: width * score.income / score.total)
                        Rectangle().fill(Color.orange).frame(width: width * score.engaged / score.total)
                        Rectangle().fill(Color.secondary).frame(width: width * max(0, score.spent) / score.total)
                    }
                }
                .frame(height: 12)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            }
            HStack(spacing: 14) {
                LegendKey(color: .green, title: "Encaissé " + Formats.euros(score.income))
                LegendKey(color: .secondary, title: "Décaissé " + Formats.euros(score.spent))
                if score.engaged > 0.004 {
                    LegendKey(color: .orange, title: "Engagé à venir " + Formats.euros(score.engaged))
                }
            }
            Divider()
            HStack(spacing: 6) {
                Text("6 dernières périodes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(score.recent) { entry in
                    MonthCell(entry: entry, isCurrent: entry.key == period.start)
                }
            }
        }
    }

    private func side(_ title: String, _ value: String, _ color: Color, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }
}

/// La pastille d'un mois : verte s'il finit en positif, rouge avec un signe moins sinon.
struct MonthCell: View {
    var entry: PeriodScore.MonthNet
    var isCurrent: Bool

    var body: some View {
        let isPositive: Bool = entry.net >= 0
        let label: String = entry.label
        let initial: String = String(Formats.monthLabel(entry.month).prefix(1)).uppercased()
        let text: String = isPositive ? initial : initial + "−"
        let tint: Color = isPositive ? Color.green : Color.red
        let border: Color = isCurrent ? Color.primary : Color.clear
        let hint: String = label + " · " + Formats.signedEuros(entry.net)
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 28, height: 26)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(border, lineWidth: 1.5))
            .help(hint)
            .accessibilityLabel(hint)
    }
}

struct CategorySlice: Identifiable {
    var name: String
    var amount: Double
    var color: Color
    var id: String { name }
}

struct CategoriesModule: View {
    var ledger: Ledger
    var period: Period

    private func slices(_ summary: PeriodSummary) -> [CategorySlice] {
        let positive = summary.byCategory.filter { $0.amount > 0.004 }
        var result: [CategorySlice] = []
        for entry in positive.prefix(5) {
            result.append(CategorySlice(name: entry.name, amount: entry.amount, color: CategoryTint.color(for: entry.name)))
        }
        let rest = positive.dropFirst(5).reduce(0) { $0 + $1.amount }
        if rest > 0.004 { result.append(CategorySlice(name: "Autres", amount: rest, color: .gray)) }
        return result
    }

    private func share(_ slice: CategorySlice, total: Double) -> String {
        let percent: Int = Int((slice.amount / max(total, 0.01) * 100).rounded())
        return Formats.euros(slice.amount) + " · " + String(percent) + " %"
    }

    var body: some View {
        let summary = ledger.spending(of: period)
        let slices = self.slices(summary)
        let total = slices.reduce(0) { $0 + $1.amount }

        Card(title: "Dépenses par catégorie") {
            if slices.isEmpty {
                Text("Aucune dépense sur la période.")
                    .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .center, spacing: 18) {
                    Chart(slices) { slice in
                        SectorMark(angle: .value("Montant", slice.amount), innerRadius: .ratio(0.64), angularInset: 1.5)
                            .foregroundStyle(slice.color)
                            .cornerRadius(3)
                    }
                    .chartLegend(.hidden)
                    .frame(width: 130, height: 130)
                    .overlay {
                        VStack(spacing: 0) {
                            Text("total").font(.caption2).foregroundStyle(.secondary)
                            Text(Formats.euros(total)).font(.callout.weight(.semibold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .frame(width: 80)
                    }
                    .accessibilityLabel("Répartition des dépenses par catégorie")
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(slices) { slice in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 3).fill(slice.color).frame(width: 10, height: 10)
                                Text(slice.name).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(share(slice, total: total))
                                    .font(.callout)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Text("Même règle que le Budget : charges fixes et virements rangés dans une catégorie compris, remboursements déduits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct BudgetModule: View {
    var ledger: Ledger
    var period: Period
    var open: (AppSection) -> Void

    var body: some View {
        let report = ledger.budgetReport(of: period)
        let rows = report.rows.filter { $0.envelope > 0 || $0.spent > 0.004 }.sorted { $0.ratio > $1.ratio }.prefix(5)
        let week = period.contains(ledger.today) ? ledger.weekEnvelopes : []

        Card(title: "Budget", trailing: { CardLink(title: "Tout voir") { open(.budget) } }) {
            if rows.isEmpty {
                Text("Aucune enveloppe pour cette période.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(rows)) { row in
                EnvelopeGauge(title: row.line.title, spent: row.spent, envelope: row.envelope, note: nil)
            }
            if !week.isEmpty {
                Divider()
                Text("Semaine en cours")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(week) { entry in
                    EnvelopeGauge(title: entry.line.title, spent: entry.spent, envelope: entry.line.amount, note: nil)
                }
            }
        }
    }
}

struct UpcomingModule: View {
    var ledger: Ledger
    var period: Period

    private func detail(_ item: Forecast.Item) -> String {
        let kind: String = item.isTransfer ? "virement" : (item.isExpected ? "charge fixe attendue" : "déjà saisie")
        return Formats.day(item.date) + " · " + kind
    }

    var body: some View {
        let items = ledger.today < period.end ? Array(ledger.forecast(until: period).items.prefix(6)) : []
        Card(title: "À venir") {
            if items.isEmpty {
                Text("Rien d'attendu d'ici la fin de la période.")
                    .foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                CompactRow(title: item.label, detail: detail(item),
                           amount: Formats.signedEuros(item.isIncome ? item.amount : -item.amount), isPositive: item.isIncome && !item.isTransfer)
            }
        }
    }
}

struct RecentModule: View {
    var ledger: Ledger
    var open: (AppSection) -> Void

    var body: some View {
        let flows = Array(ledger.householdFlows.filter { $0.date <= ledger.today }.prefix(6))
        Card(title: "Dernières opérations", trailing: { CardLink(title: "Toutes") { open(.operations) } }) {
            if flows.isEmpty {
                Text("Aucune opération.")
                    .foregroundStyle(.secondary)
            }
            ForEach(flows) { flow in
                FlowRow(flow: flow, accountName: ledger.accountName(flow.accountID))
            }
        }
    }
}

struct WealthModule: View {
    var ledger: Ledger
    var open: (AppSection) -> Void

    var body: some View {
        let worth = ledger.netWorth
        Card(title: "Patrimoine net", trailing: { CardLink(title: "Détail") { open(.wealth) } }) {
            Text(Formats.euros(worth.total))
                .font(.title.weight(.semibold))
                .monospacedDigit()
            CompactRow(title: "Liquidités", detail: "comptes courants", amount: Formats.euros(worth.cash))
            CompactRow(title: "Épargne", detail: "livrets", amount: Formats.euros(worth.savings))
            CompactRow(title: "Placements", detail: "valeur actuelle", amount: Formats.euros(worth.investments))
            if worth.assets > 0.004 || worth.debts > 0.004 {
                CompactRow(title: "Biens financés moins dettes", detail: "prêts en cours", amount: Formats.signedEuros(worth.assets - worth.debts))
            }
        }
    }
}

struct SharingModule: View {
    var ledger: Ledger
    var open: (AppSection) -> Void

    var body: some View {
        let month: String = ledger.currentMonth
        let version = ledger.sharing(month: month)
        let result = SharingResult(version.data)
        let first: String = version.data.first.name
        let second: String = version.data.second.name
        let origin: String = version.source.map { Formats.monthLabel($0) } ?? "la configuration initiale"
        let caption: String = Formats.euros(result.total) + " répartis" + (version.isOwn ? "" : " · reconduite de " + origin)
        let joint: Double = result.firstToJoint + result.secondToJoint
        let jointDetail: String = first + " " + Formats.euros(result.firstToJoint) + " · " + second + " " + Formats.euros(result.secondToJoint)
        let direction: String = result.betweenPartners > 0 ? first + " → " + second : second + " → " + first

        Card(title: "Répartition du couple · " + Formats.monthLabel(month), trailing: { CardLink(title: "Détail") { open(.sharing) } }) {
            if version.data.blocks.isEmpty {
                Text("Aucune répartition enregistrée. Ouvrez « Répartition du couple » pour la créer.")
                    .foregroundStyle(.secondary)
            } else {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if joint > 0.004 {
                    CompactRow(title: "Vers le compte commun", detail: jointDetail, amount: Formats.euros(joint))
                }
                if abs(result.betweenPartners) < 0.005 {
                    CompactRow(title: "Entre vous deux", detail: "rien à régler", amount: "")
                } else {
                    CompactRow(title: direction, detail: "pour ce que l'un a avancé", amount: Formats.euros(abs(result.betweenPartners)))
                }
                Divider()
                CompactRow(title: "Part de " + first, detail: "reste à vivre " + Formats.signedEuros(result.firstLeft), amount: Formats.euros(result.first))
                CompactRow(title: "Part de " + second, detail: "reste à vivre " + Formats.signedEuros(result.secondLeft), amount: Formats.euros(result.second))
            }
        }
    }
}

struct SavingsModule: View {
    var ledger: Ledger

    var body: some View {
        let analysis: Analysis = ledger.analysis(count: 6)
        Card(title: "Taux d'épargne") {
            Text(analysis.savingsRate.map { "\(Int(($0 * 100).rounded())) %" } ?? "—")
                .font(.title.weight(.semibold))
                .monospacedDigit()
            Text("des revenus non dépensés sur \(analysis.months.count) mois complet\(analysis.months.count > 1 ? "s" : "")")
                .font(.caption)
                .foregroundStyle(.secondary)
            CompactRow(title: "Mis de côté par mois", detail: "en moyenne", amount: Formats.signedEuros(analysis.averageIncome - analysis.averageExpenses))
        }
    }
}

struct ReserveModule: View {
    var ledger: Ledger

    var body: some View {
        let reserve = ledger.reserve
        Card(title: "Réserve de sécurité") {
            Text(reserve.coverage.map { Formats.decimal(($0 * 10).rounded() / 10) + " mois" } ?? "—")
                .font(.title.weight(.semibold))
                .monospacedDigit()
            Text("de dépenses couverts · cible \(reserve.config.target) mois")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let coverage = reserve.coverage {
                NotchGauge(ratio: min(1, coverage / Double(max(1, reserve.config.target))))
            }
            CompactRow(title: "Épargne comptée", detail: "hors autres objectifs", amount: Formats.euros(reserve.available))
        }
    }
}

struct PortfolioModule: View {
    var ledger: Ledger
    var open: (AppSection) -> Void

    var body: some View {
        let portfolios = ledger.portfolios
        Card(title: "Portefeuille", trailing: { CardLink(title: "Détail") { open(.portfolio) } }) {
            if portfolios.isEmpty {
                Text("Aucun compte de placement suivi ligne par ligne.")
                    .foregroundStyle(.secondary)
            }
            ForEach(portfolios) { portfolio in
                CompactRow(title: portfolio.account.name,
                           detail: "gain ou perte " + Formats.signedEuros(portfolio.value - portfolio.paid),
                           amount: Formats.euros(portfolio.value))
            }
        }
    }
}

struct TaxModule: View {
    var ledger: Ledger
    var open: (AppSection) -> Void

    var body: some View {
        let report = ledger.taxReport(year: String(ledger.today.prefix(4)))
        Card(title: "Impôt estimé " + report.year, trailing: { CardLink(title: "Détail") { open(.tax) } }) {
            Text(Formats.euros(report.estimate.tax))
                .font(.title.weight(.semibold))
                .monospacedDigit()
            Text("estimation indicative, sur \(report.monthCount) mois de fiches de paie")
                .font(.caption)
                .foregroundStyle(.secondary)
            CompactRow(title: report.balance >= 0 ? "Remboursement probable" : "Complément probable", detail: "prélevé moins impôt estimé",
                       amount: Formats.euros(abs(report.balance)), isPositive: report.balance >= 0)
        }
    }
}

struct GoalsModule: View {
    var ledger: Ledger

    var body: some View {
        Card(title: "Objectifs d'épargne") {
            if ledger.goals.isEmpty {
                Text("Aucun objectif.")
                    .foregroundStyle(.secondary)
            }
            ForEach(ledger.goals) { goal in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(goal.name).lineLimit(1)
                        Spacer()
                        Text(Formats.euros(goal.saved) + " sur " + Formats.euros(goal.target))
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: goal.progress)
                        .accessibilityLabel("\(Int((goal.progress * 100).rounded())) %")
                }
            }
        }
    }
}
