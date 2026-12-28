//
//  Budget.swift
//  PRISM
//
//  Le budget par enveloppes de Balance. Une enveloppe vise une catégorie (ou
//  une sous-catégorie), avec un montant par période ou par semaine. Le jeu
//  d'enveloppes se reconduit de période en période tant qu'on ne le change pas.
//
//  Règles reprises à l'identique :
//    · une dépense va à l'enveloppe la plus précise qui la vise ;
//    · une enveloppe hebdomadaire compte les semaines par leur lundi ;
//    · un remboursement lié à une dépense diminue l'enveloppe de cette dépense ;
//    · toute dépense tombe dans un seul seau : enveloppe, catégorie hors
//      enveloppe, ou « sans catégorie ».
//

import Foundation

nonisolated struct BudgetLine: Identifiable, Hashable, Sendable {
    var id: String
    var category: String
    var subcategory: String?
    /// Montant par semaine (vrai) ou par période (faux).
    var isWeekly: Bool
    var amount: Double
    /// Mois où l'enveloppe est active, de janvier à décembre.
    var months: [Bool] = Array(repeating: true, count: 12)

    init(id: String, category: String, subcategory: String?, isWeekly: Bool, amount: Double) {
        self.id = id
        self.category = category
        self.subcategory = subcategory
        self.isWeekly = isWeekly
        self.amount = amount
    }

    init?(json: JSONValue) {
        guard case .object(let fields) = json, let id = fields["id"]?.text else { return nil }
        self.id = id
        self.category = fields["cat"]?.text ?? ""
        self.subcategory = fields["sub"]?.text
        self.isWeekly = fields["cad"]?.text == "week"
        self.amount = fields["amount"]?.number ?? 0
        let flags = fields["months"]?.items ?? []
        if flags.count == 12 {
            self.months = flags.map { $0.flag }
        }
    }

    var json: JSONValue {
        .object([
            "id": .string(id), "cat": .string(category), "sub": .string(subcategory ?? ""),
            "cad": .string(isWeekly ? "week" : "month"), "amount": .number(amount),
            "months": .array(months.map { .bool($0) })
        ])
    }

    var title: String { subcategory.map { category + " › " + $0 } ?? category }

    private static func same(_ a: String?, _ b: String?) -> Bool {
        (a ?? "").trimmingCharacters(in: .whitespaces).lowercased() == (b ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    }

    func matches(category: String?, subcategory: String?) -> Bool {
        guard BudgetLine.same(category, self.category) else { return false }
        return self.subcategory == nil || BudgetLine.same(subcategory, self.subcategory)
    }

    /// L'enveloppe la plus précise qui vise cette catégorie : la sous-catégorie l'emporte.
    static func best(in lines: [BudgetLine], category: String?, subcategory: String?) -> BudgetLine? {
        var general: BudgetLine?
        for line in lines where line.matches(category: category, subcategory: subcategory) {
            if line.subcategory != nil { return line }
            if general == nil { general = line }
        }
        return general
    }
}

nonisolated struct BudgetConfig: Sendable {
    /// Revenu saisi pour la période ; nil = déduit des revenus récurrents.
    var income: Double?
    var lines: [BudgetLine]
    /// Période dont vient ce jeu d'enveloppes.
    var source: String?
    /// Faux si le jeu est hérité d'une période antérieure.
    var isOwn: Bool

    init(income: Double?, lines: [BudgetLine], source: String?, isOwn: Bool) {
        self.income = income
        self.lines = lines
        self.source = source
        self.isOwn = isOwn
    }

    /// Une version est soit la liste des lignes, soit un objet {income, lines}.
    init(json: JSONValue, source: String?, isOwn: Bool) {
        self.source = source
        self.isOwn = isOwn
        if case .array(let list) = json {
            self.income = nil
            self.lines = list.compactMap { BudgetLine(json: $0) }
        } else {
            self.income = json["income"]?.number
            self.lines = (json["lines"]?.items ?? []).compactMap { BudgetLine(json: $0) }
        }
    }
}

nonisolated struct BudgetReport: Sendable {
    struct Row: Identifiable, Sendable {
        var line: BudgetLine
        /// Montant prévu sur la période (0 si l'enveloppe est inactive ce mois-là).
        var envelope: Double
        var spent: Double
        var isActive: Bool

        var id: String { line.id }
        var remaining: Double { envelope - spent }
        var ratio: Double { envelope > 0 ? spent / envelope : 0 }
    }

    var period: Period
    var config: BudgetConfig
    /// Par ordre alphabétique : un tableau qu'on modifie doit rester stable.
    var rows: [Row]
    /// Dépenses qu'aucune enveloppe ne vise, par catégorie.
    var outside: [CategoryTotal]
    var uncategorized: Double
    /// Total des dépenses rattachées à la période.
    var total: Double
    var weeks: Int
    /// Mois d'étiquette de la période, « aaaa-mm ».
    var labelMonth: String
    var income: Double
    var incomeIsAutomatic: Bool
    /// Opérations rattachées à chaque enveloppe (remboursements liés compris).
    var flowsByLine: [String: [Flow]] = [:]

    /// Une charge fixe sur la période : ce qui était prévu, ce qui est passé.
    struct FixedRow: Identifiable, Sendable {
        var recurrence: Recurrence
        /// Paiements reconnus dans la période, du plus ancien au plus récent.
        var paid: [Flow]
        /// Échéances qui tombent dans la période.
        var due: [String]
        /// Réel, remboursements liés déduits.
        var spent: Double
        var planned: Double
        /// Enveloppe de sa catégorie, s'il y en a une.
        var lineID: String?

        var id: String { recurrence.id }
        var isSaving: Bool { recurrence.kind == .transfer }

        /// Où en est la charge : payée, prévue, en attente. `isLate` quand l'échéance est passée sans paiement.
        func status(today: String) -> (text: String, isLate: Bool) {
            if !paid.isEmpty {
                var text = "payé le " + paid.map { Formats.day($0.date) }.joined(separator: ", ")
                let gap = spent - planned
                if due.isEmpty {
                    text += " (hors échéance)"
                } else if abs(gap) >= 0.5 {
                    text += " · écart " + Formats.signedEuros(gap)
                }
                return (text, false)
            }
            guard let first = due.first else { return ("pas d'échéance cette période", false) }
            if first > today { return ("prévu le " + Formats.day(first), false) }
            return ("en attente depuis le " + Formats.day(first), true)
        }
    }

    /// Charges fixes sans enveloppe, réunies par catégorie ; les virements programmés à part.
    struct FixedGroup: Identifiable, Sendable {
        var name: String
        var rows: [FixedRow]
        var id: String { name }
        var spent: Double { rows.reduce(0) { $0 + $1.spent } }
        var planned: Double { rows.reduce(0) { $0 + $1.planned } }
    }

    static let savingGroup = "Épargne programmée"

    var fixedGroups: [FixedGroup] {
        var order: [String] = []
        var groups: [String: [FixedRow]] = [:]
        for row in fixedWithoutLine {
            let name = row.isSaving ? BudgetReport.savingGroup : (row.recurrence.category ?? PeriodSummary.uncategorized)
            if groups[name] == nil { order.append(name) }
            groups[name, default: []].append(row)
        }
        return order.map { FixedGroup(name: $0, rows: groups[$0] ?? []) }
    }

    /// Charges fixes de dépense et virements programmés de la période.
    var fixed: [FixedRow] = []
    /// Part du réel des charges fixes qui compte dans les dépenses (un virement sans catégorie n'en est pas une).
    var fixedCounted = 0.0

    func fixed(on lineID: String) -> [FixedRow] { fixed.filter { $0.lineID == lineID } }
    /// Charges fixes qu'aucune enveloppe n'accueille.
    var fixedWithoutLine: [FixedRow] { fixed.filter { $0.lineID == nil } }
    var fixedSpent: Double { fixed.reduce(0) { $0 + $1.spent } }
    var fixedPlanned: Double { fixed.reduce(0) { $0 + $1.planned } }
    /// Toutes les dépenses de la période : enveloppes, hors enveloppe et charges fixes.
    var grandTotal: Double { total + fixedCounted }

    var envelopeTotal: Double { rows.reduce(0) { $0 + $1.envelope } }
    var spentInEnvelopes: Double { rows.reduce(0) { $0 + $1.spent } }
    var spentOutside: Double { outside.reduce(0) { $0 + $1.amount } }
    /// Faux quand aucun revenu n'est connu : le « reste » n'aurait pas de sens.
    var incomeIsKnown: Bool { !incomeIsAutomatic || income > 0 }
    /// Revenu moins enveloppes.
    var unassigned: Double { income - envelopeTotal }
    var overspentCount: Int { rows.filter { $0.envelope > 0 && $0.spent > $0.envelope }.count }

    /// Total des enveloppes qu'une période doit porter, sans regarder les dépenses.
    static func envelopeTotal(period: Period, config: BudgetConfig) -> Double {
        let monthIndex = max(0, min(11, (Int(labelMonth(of: period).suffix(2)) ?? 1) - 1))
        let weeks = Dates.mondays(from: period.start, to: period.end)
        return config.lines.reduce(0) { total, line in
            let isActive = line.months.indices.contains(monthIndex) ? line.months[monthIndex] : true
            return total + (isActive ? (line.isWeekly ? line.amount * Double(weeks) : line.amount) : 0)
        }
    }

    /// Mois qui détient la majorité des jours de la période ; à égalité, celui de la fin.
    static func labelMonth(of period: Period) -> String {
        // En salaire calendaire, la période porte son mois.
        if let month = period.month { return month }
        if period.mode == .calendar { return Dates.month(of: period.start) }
        var counts: [String: Int] = [:]
        var day = period.start
        var guardCount = 0
        while day <= period.end && guardCount < 400 {
            counts[Dates.month(of: day), default: 0] += 1
            day = Dates.addDays(day, 1)
            guardCount += 1
        }
        let endMonth = Dates.month(of: period.end)
        return counts.max { lhs, rhs in
            lhs.value != rhs.value ? lhs.value < rhs.value : (lhs.key == endMonth ? 0 : 1) > (rhs.key == endMonth ? 0 : 1)
        }?.key ?? endMonth
    }

    /// `flows` : les opérations vues par le budget. Celles que `matching` reconnaît comme le
    /// paiement d'une charge fixe sortent des enveloppes et sont comptées avec leur charge.
    /// `plan` : la période de chaque échéance ; sans lui, une échéance appartient à la période où tombe sa date.
    init(period: Period, config: BudgetConfig, flows all: [Flow], engine: PeriodEngine, recurrences: [Recurrence],
         matching: RecurrenceMatching = RecurrenceMatching(), plan: DuePlan? = nil) {
        let flows = matching.byFlow.isEmpty ? all : all.filter { matching.byFlow[$0.id] == nil }
        self.period = period
        self.config = config
        let labelMonth = BudgetReport.labelMonth(of: period)
        self.labelMonth = labelMonth
        let monthIndex = max(0, min(11, (Int(labelMonth.suffix(2)) ?? 1) - 1))
        let weeks = Dates.mondays(from: period.start, to: period.end)
        self.weeks = weeks
        let lines = config.lines

        var byID: [String: Flow] = [:]
        for flow in flows { byID[flow.id] = flow }
        var onLine: [String: Double] = [:]
        var noEnvelope: [String: Double] = [:]
        var uncategorized = 0.0
        var total = 0.0
        // Une semaine appartient à la période de son lundi : une dépense peut donc
        // tomber jusqu'à six jours après la fin et relever encore de cette période.
        let lastDay = Dates.addDays(period.end, 6)

        var attached: [String: [Flow]] = [:]
        func place(_ flow: Flow, date: String, category: String?, subcategory: String?, amount: Double) {
            guard date >= period.start, date <= lastDay else { return }
            let best = BudgetLine.best(in: lines, category: category, subcategory: subcategory)
            let reference = best?.isWeekly == true ? Dates.monday(of: date) : date
            guard reference >= period.start, engine.period(containing: reference).start == period.start else { return }
            total += amount
            if let best {
                attached[best.id, default: []].append(flow)
                onLine[best.id, default: 0] += amount
            } else if let category {
                noEnvelope[subcategory.map { category + " › " + $0 } ?? category, default: 0] += amount
            } else {
                uncategorized += amount
            }
        }

        for flow in flows where !flow.isTransfer {
            if !flow.isIncome {
                if flow.category != "Remboursement" && flow.extra["refundOf"]?.text == nil {
                    place(flow, date: flow.countedDate, category: flow.category, subcategory: flow.subcategory, amount: flow.amount)
                }
            } else if let sourceID = flow.extra["refundOf"]?.text, let source = byID[sourceID] {
                // Un remboursement diminue le seau de la dépense remboursée.
                place(flow, date: source.countedDate, category: source.category, subcategory: source.subcategory, amount: -flow.amount)
            }
        }

        self.rows = lines.map { line in
            let isActive = line.months.indices.contains(monthIndex) ? line.months[monthIndex] : true
            let envelope = isActive ? (line.isWeekly ? line.amount * Double(weeks) : line.amount) : 0
            return Row(line: line, envelope: envelope, spent: onLine[line.id] ?? 0, isActive: isActive)
        }.sorted { $0.line.title.localizedStandardCompare($1.line.title) == .orderedAscending }
        self.outside = noEnvelope.map { CategoryTotal(name: $0.key, amount: $0.value) }
            .sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.name < $1.name }
        self.uncategorized = uncategorized
        self.total = total
        self.flowsByLine = attached

        var allByID: [String: Flow] = [:]
        for flow in all { allByID[flow.id] = flow }
        var paidBy: [String: [Flow]] = [:]
        var refundedBy: [String: Double] = [:]
        var counted = 0.0
        for flow in all {
            if let id = matching.byFlow[flow.id], period.contains(flow.countedDate) {
                paidBy[id, default: []].append(flow)
                if !flow.isTransfer { counted += flow.amount }
            } else if flow.isIncome, let sourceID = flow.extra["refundOf"]?.text, let source = allByID[sourceID],
                      let id = matching.byFlow[sourceID], period.contains(source.countedDate) {
                refundedBy[id, default: 0] += flow.amount
                if !source.isTransfer { counted -= flow.amount }
            }
        }
        let firstMonth = Dates.month(of: period.start), lastMonth = Dates.month(of: period.end)
        var fixedRows: [FixedRow] = []
        for recurrence in recurrences where recurrence.kind != .income {
            let paid = (paidBy[recurrence.id] ?? []).sorted { $0.date < $1.date }
            let isLive = recurrence.isActive && (recurrence.start ?? "9999") <= lastMonth
                && !((recurrence.end ?? "9999") < firstMonth)
            guard !paid.isEmpty || isLive else { continue }
            var due: [String] = []
            if let plan {
                due = plan.slots(of: recurrence, in: period).compactMap { recurrence.dueDate(in: $0) }
            }
            var month = plan == nil ? firstMonth : "9999-12"
            var guardCount = 0
            while month <= lastMonth && guardCount < 14 {
                if recurrence.isDue(in: month), let date = recurrence.dueDate(in: month), period.contains(date) { due.append(date) }
                month = Dates.addMonths(month, 1)
                guardCount += 1
            }
            let spent = paid.reduce(0) { $0 + $1.amount } - (refundedBy[recurrence.id] ?? 0)
            let line = recurrence.kind == .expense
                ? BudgetLine.best(in: lines, category: recurrence.category, subcategory: recurrence.subcategory) : nil
            fixedRows.append(FixedRow(recurrence: recurrence, paid: paid, due: due, spent: spent,
                                      planned: Double(due.count) * recurrence.amount, lineID: line?.id))
        }
        self.fixed = fixedRows.sorted { lhs, rhs in
            if lhs.isSaving != rhs.isSaving { return !lhs.isSaving }
            if lhs.recurrence.day != rhs.recurrence.day { return lhs.recurrence.day < rhs.recurrence.day }
            return lhs.recurrence.label.localizedStandardCompare(rhs.recurrence.label) == .orderedAscending
        }
        self.fixedCounted = counted

        if let fixed = config.income {
            self.income = fixed
            self.incomeIsAutomatic = false
        } else {
            self.income = recurrences.filter { $0.kind == .income && $0.isActive(in: labelMonth) }
                .reduce(0) { $0 + $1.monthlyAmount }
            self.incomeIsAutomatic = true
        }
    }
}

/// Ce qui est attendu d'ici la fin de la période : opérations futures déjà
/// saisies, et charges fixes pas encore passées ce mois-là.
nonisolated struct Forecast: Sendable {
    struct Item: Identifiable, Sendable {
        var id: String
        var date: String
        var label: String
        var isIncome: Bool
        var amount: Double
        var isTransfer: Bool
        /// Vrai pour une charge fixe attendue, faux pour une opération déjà saisie.
        var isExpected: Bool
    }

    /// Solde des comptes courants et d'épargne à ce jour.
    var balance: Double
    var incoming: Double
    var outgoing: Double
    /// Mouvements attendus sur ces comptes, par date.
    var items: [Item]

    var projected: Double { balance + incoming - outgoing }

    /// Une échéance déjà réglée (voir `RecurrenceMatching`) n'est plus attendue.
    init(end: String, today: String, accounts: [Account], flows: [Flow], recurrences: [Recurrence],
         matching given: RecurrenceMatching? = nil) {
        let matching = given ?? RecurrenceMatching(flows: flows, recurrences: recurrences)
        var cash: Set<String> = []
        var balance = 0.0
        for account in accounts where !account.isInvestment {
            cash.insert(account.id)
            balance += account.start
        }
        var items: [Item] = []
        for flow in flows {
            if cash.contains(flow.accountID) {
                if flow.date <= today {
                    balance += flow.signedAmount
                } else if flow.date <= end {
                    items.append(Item(id: flow.id, date: flow.date, label: flow.title, isIncome: flow.isIncome,
                                      amount: flow.amount, isTransfer: flow.isTransfer, isExpected: false))
                }
            }
        }
        for recurrence in recurrences where recurrence.isActive {
            guard let start = recurrence.start else { continue }
            var month = max(start, Dates.month(of: today))
            // Se recaler sur une échéance de la charge.
            let offset = Dates.monthsBetween(start, month) % recurrence.step
            if offset != 0 { month = Dates.addMonths(month, recurrence.step - offset) }
            var guardCount = 0
            while guardCount < 60 {
                guardCount += 1
                if let last = recurrence.end, month > last { break }
                guard let due = recurrence.dueDate(in: month), due <= end else { break }
                if due > today, !matching.isPaid(recurrence, month: month) {
                    if recurrence.kind == .transfer {
                        if let from = recurrence.accountID, cash.contains(from) {
                            items.append(Item(id: recurrence.id + "|out|" + due, date: due, label: recurrence.label,
                                              isIncome: false, amount: recurrence.amount, isTransfer: true, isExpected: true))
                        }
                        if let to = recurrence.destinationID, cash.contains(to) {
                            items.append(Item(id: recurrence.id + "|in|" + due, date: due, label: recurrence.label,
                                              isIncome: true, amount: recurrence.amount, isTransfer: true, isExpected: true))
                        }
                    } else if let account = recurrence.accountID, cash.contains(account) {
                        items.append(Item(id: recurrence.id + "|" + due, date: due, label: recurrence.label,
                                          isIncome: recurrence.kind == .income, amount: recurrence.amount,
                                          isTransfer: false, isExpected: true))
                    }
                }
                month = Dates.addMonths(month, recurrence.step)
            }
        }
        self.balance = balance
        self.items = items.sorted { $0.date != $1.date ? $0.date < $1.date : $0.id < $1.id }
        self.incoming = items.reduce(0) { $0 + ($1.isIncome ? $1.amount : 0) }
        self.outgoing = items.reduce(0) { $0 + ($1.isIncome ? 0 : $1.amount) }
    }
}
