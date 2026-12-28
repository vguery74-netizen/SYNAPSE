//
//  DuePlan.swift
//  PRISM
//
//  À quelle période appartient chaque échéance d'une charge fixe, et dans quelle
//  période compte chaque opération.
//
//  En salaire calendaire, les échéances d'une charge se suivent, une par période :
//  celle de fin novembre compte dans décembre si la charge tombe après la paie,
//  quel que soit le jour exact où le salaire est arrivé ce mois-là.
//  L'opération qui règle une charge compte dans la période de son échéance ; une
//  autre opération compte dans la période de sa date, sauf déplacement à la main.
//

import Foundation

nonisolated struct DuePlan: Sendable {
    var engine: PeriodEngine
    /// Décalage choisi pour une charge fixe (en mois, salaire calendaire) : identifiant → décalage.
    var shifts: [String: Int]
    var closures: ClosureSet
    /// Jour habituel du début de période, et nombre de mois entre ce début et le mois financé (salaire calendaire).
    var usual: (day: Int, lag: Int)?

    init(engine: PeriodEngine, shifts: [String: Int] = [:], closures: ClosureSet = ClosureSet(spans: [])) {
        self.engine = engine
        self.shifts = shifts
        self.closures = closures
        self.usual = engine.usualStart
    }

    var byMonth: Bool { engine.config.mode == .payMonth }

    /// Le décalage que l'app retient d'elle-même : une charge qui tombe à partir du jour habituel de la paie
    /// suit le mois que finance cette paie ; avant, le mois d'avant.
    func defaultShift(_ recurrence: Recurrence) -> Int {
        guard byMonth, let usual else { return 0 }
        return recurrence.day >= usual.day ? usual.lag : usual.lag - 1
    }

    func shift(_ recurrence: Recurrence) -> Int {
        guard byMonth else { return 0 }
        return shifts[recurrence.id] ?? defaultShift(recurrence)
    }

    /// Faut-il faire vérifier la période de cette charge ? Oui quand rien n'a été choisi et que son jour est à
    /// trois jours ou moins du jour habituel de la paie : elle peut tomber d'un côté ou de l'autre.
    func isDoubtful(_ recurrence: Recurrence) -> Bool {
        guard byMonth, let usual, shifts[recurrence.id] == nil else { return false }
        return abs(recurrence.day - usual.day) <= 3
    }

    /// La période de l'échéance d'un mois (« aaaa-mm ») de cette charge.
    func period(of recurrence: Recurrence, slot: String) -> Period {
        let byDate = engine.period(containing: recurrence.dueDate(in: slot) ?? slot + "-01")
        guard byMonth else { return byDate }
        let found = engine.period(forMonth: Dates.addMonths(slot, shift(recurrence)))
        // Une période clôturée dans l'ancien découpage n'a pas de mois : l'échéance reste rangée par sa date.
        return found.month == nil ? byDate : found
    }

    /// Les échéances (mois « aaaa-mm ») de cette charge qui appartiennent à une période.
    func slots(of recurrence: Recurrence, in period: Period) -> [String] {
        if byMonth, let month = period.month {
            let slot = Dates.addMonths(month, -shift(recurrence))
            return recurrence.isDue(in: slot) ? [slot] : []
        }
        var result: [String] = []
        var month = Dates.month(of: period.start)
        let last = Dates.month(of: period.end)
        var guardCount = 0
        while month <= last && guardCount < 14 {
            if recurrence.isDue(in: month), let date = recurrence.dueDate(in: month), period.contains(date) { result.append(month) }
            month = Dates.addMonths(month, 1)
            guardCount += 1
        }
        return result
    }

    /// La période voisine, `steps` périodes plus loin (ou plus tôt si négatif).
    func period(_ period: Period, movedBy steps: Int) -> Period {
        var result = period
        for _ in 0..<min(abs(steps), 24) { result = steps > 0 ? engine.next(of: result) : engine.previous(of: result) }
        return result
    }

    /// Nombre de périodes entre celle d'une date et une période cible (au plus 14), ou nil si elle est plus loin.
    func steps(from date: String, to target: Period) -> Int? {
        let own = engine.period(containing: date)
        if own.start == target.start { return 0 }
        var forward = own, backward = own
        for count in 1...14 {
            forward = engine.next(of: forward)
            if forward.start == target.start { return count }
            backward = engine.previous(of: backward)
            if backward.start == target.start { return -count }
        }
        return nil
    }

    /// Le déplacement choisi à la main pour une opération, en périodes ; nil si rien n'a été choisi.
    static func manualShift(_ flow: Flow) -> Int? {
        flow.extra["periodShift"]?.number.map { Int($0.rounded()) }
    }

    /// La période où compte une opération. `slot` et `recurrence` : l'échéance qu'elle règle, s'il y en a une.
    func countedPeriod(of flow: Flow, slot: String? = nil, recurrence: Recurrence? = nil) -> Period {
        let own = engine.period(containing: flow.date)
        // Un choix fait à la main (ou figé à la clôture) passe avant tout.
        if let manual = DuePlan.manualShift(flow) { return manual == 0 ? own : period(own, movedBy: manual) }
        guard let slot, let recurrence else { return own }
        let target = period(of: recurrence, slot: slot)
        if target.start == own.start { return own }
        // Une période clôturée garde ses chiffres : rien n'y entre ni n'en sort de lui-même.
        if closures.covers(own) || closures.covers(target) { return own }
        return target
    }

    /// Le jour sous lequel une opération est comptée, quand ce n'est pas sa date : le premier ou le dernier jour
    /// de sa période, au plus près de sa date réelle. Nil si elle compte à sa date.
    func countedDate(of flow: Flow, slot: String? = nil, recurrence: Recurrence? = nil) -> String? {
        let target = countedPeriod(of: flow, slot: slot, recurrence: recurrence)
        if target.contains(flow.date) { return nil }
        return flow.date < target.start ? target.start : target.end
    }

    /// Les opérations, chacune avec le jour sous lequel elle est comptée. Leur date ne change pas.
    func attributed(_ flows: [Flow], matching: RecurrenceMatching, recurrences: [Recurrence]) -> [Flow] {
        var byID: [String: Recurrence] = [:]
        for recurrence in recurrences { byID[recurrence.id] = recurrence }
        return flows.map { flow in
            let recurrence = matching.byFlow[flow.id].flatMap { byID[$0] }
            if recurrence == nil && flow.extra["periodShift"] == nil { return flow }
            guard let date = countedDate(of: flow, slot: matching.slotByFlow[flow.id], recurrence: recurrence) else { return flow }
            var copy = flow
            copy.periodDate = date
            return copy
        }
    }
}

nonisolated extension Database {
    /// Décalage choisi pour chaque charge fixe (salaire calendaire).
    var recurrenceShifts: [String: Int] {
        guard case .object(let fields)? = meta("recShift") else { return [:] }
        var result: [String: Int] = [:]
        for (id, value) in fields { if let number = value.number { result[id] = Int(number.rounded()) } }
        return result
    }

    /// Choisit la période des échéances d'une charge fixe ; nil rend la main à l'app.
    mutating func setRecurrenceShift(_ shift: Int?, for recurrenceID: String) {
        var shifts = recurrenceShifts
        shifts[recurrenceID] = shift.map { max(-2, min(2, $0)) }
        setMeta("recShift", .object(shifts.mapValues { JSONValue.number(Double($0)) }))
    }

    func duePlan(today: String) -> DuePlan {
        DuePlan(engine: periodEngine(today: today), shifts: recurrenceShifts, closures: closures)
    }

    /// Refuse de toucher à une opération comptée, par un déplacement, dans une période clôturée.
    func requireCountedUnlocked(_ flow: Flow, today: String = Formats.todayISO()) throws {
        guard let manual = DuePlan.manualShift(flow), manual != 0 else { return }
        let plan = duePlan(today: today)
        if closures.covers(plan.countedPeriod(of: flow)) {
            throw OperationError.invalid("Cette opération compte dans une période clôturée. Rouvrez-la dans Réglages pour la modifier.")
        }
    }

    /// Avant de clôturer une période : chaque opération qui y compte sans y être datée, ou qui y est datée et
    /// compte ailleurs, garde ce rangement par écrit. Les chiffres de la période ne dépendent plus alors des
    /// rapprochements à venir.
    mutating func pinCountedPeriods(for period: Period, today: String) {
        let plan = duePlan(today: today)
        let separate = separateAccountIDs
        let household = flows.filter { !separate.contains($0.accountID) }
        let matching = RecurrenceMatching(flows: household, recurrences: recurrences, learned: learnedLabels)
        var byID: [String: Recurrence] = [:]
        for recurrence in recurrences { byID[recurrence.id] = recurrence }
        for index in flows.indices where flows[index].extra["periodShift"] == nil {
            let flow = flows[index]
            guard let recurrence = matching.byFlow[flow.id].flatMap({ byID[$0] }) else { continue }
            let counted = plan.countedPeriod(of: flow, slot: matching.slotByFlow[flow.id], recurrence: recurrence)
            let isInside = period.contains(flow.date)
            guard (counted.start == period.start) != isInside, let steps = plan.steps(from: flow.date, to: counted), steps != 0 else { continue }
            flows[index].extra["periodShift"] = .number(Double(steps))
        }
    }
}
