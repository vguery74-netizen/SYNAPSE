//
//  Screens.swift
//  PRISM
//
//  Ce que les écrans montrent d'un coup d'œil : l'activité récente d'un compte
//  et les échéances de charges fixes d'un mois.
//

import Foundation

/// L'activité d'un compte : sa courbe récente, son pointage, ses dernières opérations.
nonisolated struct AccountActivity: Sendable {
    /// Solde en fin de journée, du plus ancien au plus récent ; le dernier est le solde du jour.
    var series: [Double]
    /// Opérations passées qui ne sont pas encore pointées.
    var uncleared: Int
    /// Date de la dernière opération pointée.
    var lastCleared: String?
    /// Dernières opérations, la plus récente d'abord.
    var recent: [Flow]
    /// Entrées moins sorties depuis le début du mois.
    var monthNet: Double

    /// `flows` : les opérations de ce seul compte. `balance` : son solde à ce jour.
    /// `since` : premier jour de la période en cours ; sans lui, le mouvement est celui du mois civil.
    init(balance: Double, flows: [Flow], today: String, days: Int = 30, recentCount: Int = 5, since: String? = nil) {
        let past = flows.filter { $0.date <= today }.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id > $1.id }
        var changes: [String: Double] = [:]
        for flow in past { changes[flow.date, default: 0] += flow.signedAmount }
        // On remonte le temps depuis le solde du jour.
        var values: [Double] = []
        var running = balance
        var day = today
        for _ in 0..<max(1, days) {
            values.append((running * 100).rounded() / 100)
            running -= changes[day] ?? 0
            day = Dates.addDays(day, -1)
        }
        series = values.reversed()
        uncleared = past.filter { !$0.cleared }.count
        lastCleared = past.first { $0.cleared }?.date
        recent = Array(past.prefix(recentCount))
        let month = Dates.month(of: today)
        monthNet = past.filter { flow in since.map { flow.date >= $0 } ?? (Dates.month(of: flow.date) == month) }.reduce(0) { $0 + $1.signedAmount }
    }
}

/// Les échéances de charges fixes d'un mois, chacune avec son état.
nonisolated struct FixedSchedule: Sendable {
    enum Status: Sendable { case paid, waiting, upcoming }

    struct Entry: Identifiable, Sendable {
        var recurrence: Recurrence
        var date: String
        var status: Status
        var id: String { recurrence.id }
        var day: Int { Dates.parts(date)?.day ?? 1 }
        /// Montant signé : un revenu entre, le reste sort.
        var signed: Double { recurrence.kind == .income ? recurrence.amount : -recurrence.amount }
    }

    var month: String
    /// Par date, puis par libellé.
    var entries: [Entry]
    /// Les jours couverts, du premier au dernier : ceux du mois, ou ceux de la période.
    var days: [String] = []

    /// Les échéances d'une période, d'après le plan : en salaire calendaire, une par charge mensuelle, même si
    /// sa date tombe un jour avant ou après les bornes de la période.
    init(period: Period, plan: DuePlan, recurrences: [Recurrence], matching: RecurrenceMatching, today: String) {
        self.month = BudgetReport.labelMonth(of: period)
        var list: [Entry] = []
        for recurrence in recurrences {
            for slot in plan.slots(of: recurrence, in: period) {
                guard let date = recurrence.dueDate(in: slot) else { continue }
                let status: Status = matching.isPaid(recurrence, month: slot) ? .paid : (date < today ? .waiting : .upcoming)
                list.append(Entry(recurrence: recurrence, date: date, status: status))
            }
        }
        entries = list.sorted { $0.date != $1.date ? $0.date < $1.date : $0.recurrence.label < $1.recurrence.label }
        var day = period.start
        var guardCount = 0
        while day <= period.end && guardCount < 62 {
            days.append(day)
            day = Dates.addDays(day, 1)
            guardCount += 1
        }
    }

    /// États des échéances à montrer sous un jour de la période. Une échéance datée hors des bornes se range
    /// sous le premier ou le dernier jour.
    func statuses(onDate date: String) -> [Status] {
        guard let first = days.first, let last = days.last else { return [] }
        return entries.filter { min(max($0.date, first), last) == date }.map { $0.status }
    }

    init(month: String, recurrences: [Recurrence], matching: RecurrenceMatching, today: String) {
        self.month = month
        if let parts = Dates.parts(month + "-01") {
            days = (1...Dates.daysInMonth(year: parts.year, month: parts.month)).map { Dates.make(year: parts.year, month: parts.month, day: $0) }
        }
        var list: [Entry] = []
        for recurrence in recurrences where recurrence.isDue(in: month) {
            guard let date = recurrence.dueDate(in: month) else { continue }
            let status: Status = matching.isPaid(recurrence, month: month) ? .paid : (date < today ? .waiting : .upcoming)
            list.append(Entry(recurrence: recurrence, date: date, status: status))
        }
        entries = list.sorted { $0.date != $1.date ? $0.date < $1.date : $0.recurrence.label < $1.recurrence.label }
    }

    func entries(_ status: Status) -> [Entry] { entries.filter { $0.status == status } }

    /// Ce qui reste à régler : en attente d'abord, puis à venir.
    var pending: [Entry] { entries(.waiting) + entries(.upcoming) }

    /// Total des sorties (dépenses et virements) dans cet état.
    func outflow(_ status: Status) -> Double {
        entries.filter { $0.status == status && $0.recurrence.kind != .income }.reduce(0) { $0 + $1.recurrence.amount }
    }

    /// États des échéances d'un jour du mois, dans l'ordre d'affichage.
    func statuses(on day: Int) -> [Status] { entries.filter { $0.day == day }.map { $0.status } }
}
