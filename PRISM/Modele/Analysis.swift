//
//  Analysis.swift
//  PRISM
//
//  Analyse sur plusieurs mois (revenus, dépenses, épargne, catégories) et
//  contenu du calendrier (opérations du jour, échéances à venir).
//  Mêmes conventions que le bilan d'une période : virements neutres,
//  remboursements déduits des dépenses.
//

import Foundation

nonisolated struct MonthTotals: Identifiable, Sendable {
    /// « aaaa-mm ».
    var month: String
    var income: Double
    var expenses: Double
    var id: String { month }
    var net: Double { income - expenses }
}

nonisolated struct CategoryTrend: Identifiable, Sendable {
    var name: String
    /// Total sur les mois analysés, et sur les mois précédents de même durée.
    var total: Double
    var previous: Double
    var monthly: Double
    var id: String { name }
    /// Variation par rapport à la durée précédente ; nil sans point de comparaison.
    var change: Double? { previous > 0.004 ? total / previous - 1 : nil }
}

nonisolated struct Analysis: Sendable {
    /// Mois complets analysés, du plus ancien au plus récent (le mois en cours est exclu).
    var months: [MonthTotals]
    var categories: [CategoryTrend]

    var income: Double { months.reduce(0) { $0 + $1.income } }
    var expenses: Double { months.reduce(0) { $0 + $1.expenses } }
    var averageIncome: Double { months.isEmpty ? 0 : income / Double(months.count) }
    var averageExpenses: Double { months.isEmpty ? 0 : expenses / Double(months.count) }
    /// Part des revenus non dépensée.
    var savingsRate: Double? { income > 0 ? (income - expenses) / income : nil }
    var best: MonthTotals? { months.max { $0.net < $1.net } }
    var worst: MonthTotals? { months.min { $0.net < $1.net } }

    private static func period(_ month: String) -> Period {
        let pieces = month.split(separator: "-").compactMap { Int($0) }
        let year = pieces.first ?? 2000, number = pieces.count > 1 ? pieces[1] : 1
        return Period(start: Dates.make(year: year, month: number, day: 1), end: Dates.make(year: year, month: number + 1, day: 0), mode: .calendar)
    }

    /// L'analyse suit le découpage choisi : chaque « mois » est une période, désignée par son mois. En mois
    /// civil, c'est le calcul d'origine. `flows` : les opérations avec le jour sous lequel elles comptent.
    init(engine: PeriodEngine, flows: [Flow], today: String, count: Int) {
        guard engine.config.mode != .calendar else {
            self.init(flows: flows, today: today, count: count)
            return
        }
        self.init(byPeriod: engine, flows: flows, today: today, count: count)
    }

    private init(byPeriod engine: PeriodEngine, flows: [Flow], today: String, count: Int) {
        let first = flows.map { $0.countedDate }.min() ?? today
        // Les périodes passées, de la plus ancienne à la plus récente ; celle en cours est exclue.
        var chain: [Period] = []
        var period = engine.current
        for _ in 0..<(count * 2) {
            period = engine.previous(of: period)
            chain.insert(period, at: 0)
        }
        var totals: [MonthTotals] = []
        var byCategory: [String: Double] = [:]
        var previous: [String: Double] = [:]
        for (index, period) in chain.enumerated() where period.end >= first {
            let summary = PeriodSummary(period: period, flows: flows)
            if index >= count {
                totals.append(MonthTotals(month: BudgetReport.labelMonth(of: period), income: summary.income, expenses: summary.expenses))
                for entry in summary.byCategory { byCategory[entry.name, default: 0] += entry.amount }
            } else {
                for entry in summary.byCategory { previous[entry.name, default: 0] += entry.amount }
            }
        }
        self.months = totals
        let comparable = (chain.first?.start ?? today) >= first
        let divisor = Double(max(1, totals.count))
        self.categories = byCategory.map {
            CategoryTrend(name: $0.key, total: $0.value, previous: comparable ? (previous[$0.key] ?? 0) : 0, monthly: $0.value / divisor)
        }.sorted { $0.total != $1.total ? $0.total > $1.total : $0.name < $1.name }
    }

    init(flows: [Flow], today: String, count: Int) {
        let current = Dates.month(of: today)
        let first = flows.map { Dates.month(of: $0.date) }.min() ?? current
        var totals: [MonthTotals] = []
        var byCategory: [String: Double] = [:]
        var previous: [String: Double] = [:]
        // Mois analysés, puis autant de mois juste avant pour la comparaison.
        for back in stride(from: count * 2, through: 1, by: -1) {
            let month = Dates.addMonths(current, -back)
            if month < first { continue }
            let summary = PeriodSummary(period: Analysis.period(month), flows: flows)
            if back <= count {
                totals.append(MonthTotals(month: month, income: summary.income, expenses: summary.expenses))
                for entry in summary.byCategory { byCategory[entry.name, default: 0] += entry.amount }
            } else {
                for entry in summary.byCategory { previous[entry.name, default: 0] += entry.amount }
            }
        }
        self.months = totals
        // La comparaison n'a de sens que si la durée précédente est complète.
        let comparable = Dates.addMonths(current, -count * 2) >= first
        let divisor = Double(max(1, totals.count))
        self.categories = byCategory.map {
            CategoryTrend(name: $0.key, total: $0.value, previous: comparable ? (previous[$0.key] ?? 0) : 0, monthly: $0.value / divisor)
        }.sorted { $0.total != $1.total ? $0.total > $1.total : $0.name < $1.name }
    }
}

/// Ce que le calendrier montre pour un jour.
nonisolated struct CalendarDay: Identifiable, Sendable {
    struct Event: Identifiable, Sendable {
        var id: String
        var label: String
        /// Montant signé ; nil pour une échéance sans montant (contrat).
        var amount: Double?
        /// Échéance attendue (charge fixe, contrat), et non opération saisie.
        var isExpected: Bool
    }

    var date: String
    var flows: [Flow]
    var events: [Event]
    var id: String { date }
    /// Solde des opérations du jour, hors virements.
    var net: Double { flows.reduce(0) { $0 + ($1.isTransfer ? 0 : $1.signedAmount) } }
}

nonisolated struct CalendarMonth: Sendable {
    var month: String
    /// Cases vides avant le 1er, pour une semaine qui commence le lundi.
    var leadingBlanks: Int
    var days: [CalendarDay]

    /// Le calendrier d'une période : ses jours, du premier au dernier, chacun à sa vraie date.
    init(period: Period, flows: [Flow], recurrences: [Recurrence], contracts: [Contract], today: String, matching: RecurrenceMatching) {
        self.month = BudgetReport.labelMonth(of: period)
        self.leadingBlanks = Dates.daysBetween(Dates.monday(of: period.start), period.start)
        var byDay: [String: [Flow]] = [:]
        for flow in flows where period.contains(flow.date) { byDay[flow.date, default: []].append(flow) }
        var events: [String: [CalendarDay.Event]] = [:]
        // Charges fixes à venir sur ces jours, tant qu'aucune opération ne les a réglées.
        var slot = Dates.month(of: period.start)
        let lastSlot = Dates.month(of: period.end)
        var guardCount = 0
        while slot <= lastSlot && guardCount < 14 {
            for recurrence in recurrences where recurrence.isDue(in: slot) {
                guard let due = recurrence.dueDate(in: slot), period.contains(due), due > today, !matching.isPaid(recurrence, month: slot) else { continue }
                let signed = recurrence.kind == .income ? recurrence.amount : -recurrence.amount
                events[due, default: []].append(CalendarDay.Event(id: "r|" + recurrence.id + "|" + slot, label: recurrence.label,
                                                                  amount: recurrence.kind == .transfer ? nil : signed, isExpected: true))
            }
            slot = Dates.addMonths(slot, 1)
            guardCount += 1
        }
        for contract in contracts {
            let state = contract.state(today: today)
            if let deadline = state.deadline, period.contains(deadline), deadline >= today, state.status != .done, state.status != .ended {
                events[deadline, default: []].append(CalendarDay.Event(id: "c|" + contract.id, label: "Dernier jour pour résilier : " + contract.name,
                                                                       amount: nil, isExpected: true))
            }
            if period.contains(state.end), state.end >= today, state.status != .ended {
                events[state.end, default: []].append(CalendarDay.Event(id: "e|" + contract.id,
                    label: (contract.isWarranty ? "Fin de garantie : " : "Échéance : ") + contract.name, amount: nil, isExpected: true))
            }
        }
        var list: [CalendarDay] = []
        var day = period.start
        guardCount = 0
        while day <= period.end && guardCount < 62 {
            list.append(CalendarDay(date: day, flows: byDay[day] ?? [], events: events[day] ?? []))
            day = Dates.addDays(day, 1)
            guardCount += 1
        }
        self.days = list
    }

    init(month: String, flows: [Flow], recurrences: [Recurrence], contracts: [Contract], today: String,
         matching given: RecurrenceMatching? = nil) {
        let matching = given ?? RecurrenceMatching(flows: flows, recurrences: recurrences)
        self.month = month
        let pieces = month.split(separator: "-").compactMap { Int($0) }
        let year = pieces.first ?? 2000, number = pieces.count > 1 ? pieces[1] : 1
        let first = Dates.make(year: year, month: number, day: 1)
        self.leadingBlanks = Dates.daysBetween(Dates.monday(of: first), first)
        var byDay: [String: [Flow]] = [:]
        for flow in flows where Dates.month(of: flow.date) == month { byDay[flow.date, default: []].append(flow) }
        var events: [String: [CalendarDay.Event]] = [:]
        // Charges fixes à venir ce mois-ci, tant qu'aucune opération proche n'est passée.
        for recurrence in recurrences where recurrence.isDue(in: month) {
            guard let due = recurrence.dueDate(in: month), due > today, !matching.isPaid(recurrence, month: Dates.month(of: due)) else { continue }
            let signed = recurrence.kind == .income ? recurrence.amount : -recurrence.amount
            events[due, default: []].append(CalendarDay.Event(id: "r|" + recurrence.id, label: recurrence.label,
                                                              amount: recurrence.kind == .transfer ? nil : signed, isExpected: true))
        }
        for contract in contracts {
            let state = contract.state(today: today)
            if let deadline = state.deadline, Dates.month(of: deadline) == month, deadline >= today, state.status != .done, state.status != .ended {
                events[deadline, default: []].append(CalendarDay.Event(id: "c|" + contract.id, label: "Dernier jour pour résilier : " + contract.name,
                                                                       amount: nil, isExpected: true))
            }
            if Dates.month(of: state.end) == month, state.end >= today, state.status != .ended {
                events[state.end, default: []].append(CalendarDay.Event(id: "e|" + contract.id,
                    label: (contract.isWarranty ? "Fin de garantie : " : "Échéance : ") + contract.name, amount: nil, isExpected: true))
            }
        }
        self.days = (1...Dates.daysInMonth(year: year, month: number)).map { day in
            let date = Dates.make(year: year, month: number, day: day)
            return CalendarDay(date: date, flows: byDay[date] ?? [], events: events[date] ?? [])
        }
    }
}
