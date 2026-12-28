//
//  Period.swift
//  PRISM
//
//  Les périodes de suivi, avec les trois réglages de Balance :
//    · mois civil ;
//    · jour fixe (du 5 au 4, par exemple) ;
//    · calée sur le salaire : d'un versement au suivant.
//  Les règles reproduisent celles de l'appli d'origine, y compris la période
//  en cours prolongée tant que le salaire suivant n'est pas arrivé.
//

import Foundation

nonisolated struct PeriodConfig: Codable, Equatable, Sendable {
    enum Mode: String, Codable, Sendable {
        case calendar
        case fixed
        /// Ancien découpage « d'une paie à la suivante », sans mois attitré. N'est plus proposé : il reste lu pour
        /// les données qui n'ont pas encore été converties.
        case salary
        /// Salaire calendaire : chaque salaire est rattaché à un mois, et ouvre la période de ce mois.
        case payMonth
    }

    var mode: Mode
    /// Jour de début en mode « jour fixe » (1 à 31).
    var anchorDay: Int

    static let standard = PeriodConfig(mode: .calendar, anchorDay: 1)

    var summary: String {
        switch mode {
        case .calendar: return "Mois civil"
        case .fixed: return "Commence le \(anchorDay) de chaque mois"
        case .salary: return "Calée sur le versement du salaire"
        case .payMonth: return "Salaire calendaire : un mois par paie"
        }
    }
}

nonisolated struct Period: Equatable, Sendable {
    /// Premier et dernier jour, inclus, au format « aaaa-mm-jj ».
    var start: String
    var end: String
    var mode: PeriodConfig.Mode
    /// Le mois que finance la période (« aaaa-mm »), en salaire calendaire : c'est son identité, qui ne change pas
    /// quand la date d'un salaire est corrigée. Absent dans les autres découpages.
    var month: String? = nil

    var days: Int { Dates.daysBetween(start, end) + 1 }

    /// Ce qui désigne la période pour ranger son budget : son mois quand elle en a un, sinon son premier jour.
    var key: String { month ?? start }

    func contains(_ iso: String) -> Bool { iso >= start && iso <= end }

    /// « novembre 2026 » pour un mois civil, « 25 oct. – 24 nov. 2026 » sinon.
    var label: String {
        let french = Locale(identifier: "fr_FR")
        guard let first = Formats.date(fromISO: start), let last = Formats.date(fromISO: end) else {
            return start + " – " + end
        }
        if mode == .calendar {
            return first.formatted(.dateTime.month(.wide).year().locale(french))
        }
        if let month, let named = Formats.date(fromISO: month + "-01") {
            // « décembre 2026 · 27 nov. – 30 déc. » : le mois financé, puis les dates réelles.
            let span = first.formatted(.dateTime.day().month(.abbreviated).locale(french)) + " – "
                + last.formatted(.dateTime.day().month(.abbreviated).locale(french))
            return named.formatted(.dateTime.month(.wide).year().locale(french)) + " · " + span
        }
        let sameYear = start.prefix(4) == end.prefix(4)
        let left = sameYear
            ? first.formatted(.dateTime.day().month(.abbreviated).locale(french))
            : first.formatted(.dateTime.day().month(.abbreviated).year().locale(french))
        return left + " – " + last.formatted(.dateTime.day().month(.abbreviated).year().locale(french))
    }
}

/// Calcule la période qui contient une date, selon le réglage et les salaires encaissés.
nonisolated struct PeriodEngine: Sendable {
    var config: PeriodConfig
    var today: String
    /// Dates de versement du salaire qui ouvrent une période, triées.
    var salaryAnchors: [String]
    /// En salaire calendaire : le mois financé par chaque date de `salaryAnchors`, dans le même ordre.
    var anchorMonths: [String] = []
    /// Périodes clôturées : elles gardent leurs bornes, quel que soit le découpage en vigueur (salaire calendaire).
    var frozen: [FrozenPeriod] = []

    /// Écart minimal, en jours, entre deux salaires qui ouvrent chacun une période :
    /// évite que la paie du conjoint, quelques jours plus tard, n'en ouvre une de trop.
    static let minimumGap = 20

    /// `frozen` : les périodes clôturées, respectées telles quelles en salaire calendaire.
    init(config: PeriodConfig, flows: [Flow], today: String, frozen: [FrozenPeriod] = []) {
        self.config = config
        self.today = today
        if config.mode == .payMonth {
            // Le premier salaire rattaché à un mois ouvre la période de ce mois.
            let entries = PayMonths.anchors(PayMonths.assign(flows.filter { PeriodEngine.isSalary($0) }))
            self.salaryAnchors = entries.map { $0.start }
            self.anchorMonths = entries.map { $0.month }
            self.frozen = frozen.sorted { $0.start < $1.start }
            return
        }
        let dates = Set(flows.filter { PeriodEngine.isSalary($0) }.map { $0.date }).sorted()
        var anchors: [String] = []
        for date in dates {
            if let last = anchors.last, Dates.daysBetween(last, date) < PeriodEngine.minimumGap { continue }
            anchors.append(date)
        }
        self.salaryAnchors = anchors
    }

    /// Un revenu, hors virement, rangé sous « Salaire » ou dont le libellé contient « salaire ».
    static func isSalary(_ flow: Flow) -> Bool {
        guard flow.isIncome, !flow.isTransfer else { return false }
        if let sub = flow.subcategory, sub.lowercased() == "salaire" { return true }
        return (flow.label ?? "").lowercased().contains("salaire")
    }

    func period(containing reference: String) -> Period {
        switch config.mode {
        case .calendar: return calendarPeriod(reference)
        case .fixed: return fixedPeriod(reference, day: max(1, min(31, config.anchorDay)))
        case .salary: return salaryPeriod(reference)
        case .payMonth: return payMonthPeriod(reference)
        }
    }

    /// La période d'un mois : celle qui le finance en salaire calendaire, sinon celle qui y passe le plus de jours.
    func period(forMonth month: String) -> Period {
        var period = period(containing: month + "-10")
        for _ in 0..<4 {
            let own = BudgetReport.labelMonth(of: period)
            if own == month { break }
            period = own < month ? next(of: period) : previous(of: period)
        }
        return period
    }

    /// En salaire calendaire : le jour où commence d'habitude une période, et le nombre de mois entre ce début
    /// et le mois financé (1 quand la paie de fin novembre finance décembre). D'après les six dernières paies.
    var usualStart: (day: Int, lag: Int)? {
        guard config.mode == .payMonth, !salaryAnchors.isEmpty, salaryAnchors.count == anchorMonths.count else { return nil }
        let recent = Array(zip(salaryAnchors, anchorMonths).suffix(6))
        let days = recent.compactMap { Dates.parts($0.0)?.day }.sorted()
        let lags = recent.map { Dates.monthsBetween(Dates.month(of: $0.0), $0.1) }.sorted()
        guard !days.isEmpty else { return nil }
        return (days[days.count / 2], lags[lags.count / 2])
    }

    /// Salaire calendaire. Une période clôturée garde ses bornes ; les autres vont du premier salaire rattaché à
    /// leur mois jusqu'à la veille du premier salaire du mois suivant, sans empiéter sur une période clôturée.
    private func payMonthPeriod(_ reference: String) -> Period {
        if let kept = frozen.first(where: { reference >= $0.start && reference <= $0.end }) {
            return Period(start: kept.start, end: kept.end, mode: kept.month == nil ? .salary : .payMonth, month: kept.month)
        }
        var period = openPayMonthPeriod(reference)
        for kept in frozen {
            if kept.end < reference && kept.end >= period.start { period.start = Dates.addDays(kept.end, 1) }
            if kept.start > reference && kept.start <= period.end { period.end = Dates.addDays(kept.start, -1) }
        }
        return period
    }

    private func openPayMonthPeriod(_ reference: String) -> Period {
        guard let firstStart = salaryAnchors.first, let firstMonth = anchorMonths.first, salaryAnchors.count == anchorMonths.count else {
            // Aucun salaire encore : le mois civil, qui porte son propre nom.
            var period = calendarPeriod(reference)
            period.mode = .payMonth
            period.month = Dates.month(of: reference)
            return period
        }
        if reference < firstStart {
            // Avant le premier salaire : périodes d'un mois, à rebours, calées sur son jour.
            let anchorDay = Dates.parts(firstStart)?.day ?? 1
            var start = firstStart
            var end = firstStart
            var month = firstMonth
            var guardCount = 0
            repeat {
                end = Dates.addDays(start, -1)
                guard let p = Dates.parts(start) else { break }
                var year = p.year
                var number = p.month - 1
                if number < 1 { number = 12; year -= 1 }
                start = Dates.make(year: year, month: number, day: min(anchorDay, Dates.daysInMonth(year: year, month: number)))
                month = Dates.addMonths(month, -1)
                guardCount += 1
            } while reference < start && guardCount < 1200
            return Period(start: start, end: end, mode: .payMonth, month: month)
        }
        var index = 0
        for (i, date) in salaryAnchors.enumerated() {
            if date <= reference { index = i } else { break }
        }
        let start = salaryAnchors[index]
        if index + 1 < salaryAnchors.count {
            return Period(start: start, end: Dates.addDays(salaryAnchors[index + 1], -1), mode: .payMonth, month: anchorMonths[index])
        }
        // Dernier mois ouvert : prolongé tant que le salaire du mois suivant n'est pas arrivé.
        var end = provisionalEnd(start)
        if today > end { end = today }
        var month = anchorMonths[index]
        if reference <= end { return Period(start: start, end: end, mode: .payMonth, month: month) }
        // Au-delà : les mois à venir, d'un mois chacun.
        var nextStart = Dates.addDays(end, 1)
        var nextEnd = provisionalEnd(nextStart)
        month = Dates.addMonths(month, 1)
        var guardCount = 0
        while reference > nextEnd && guardCount < 1200 {
            nextStart = Dates.addDays(nextEnd, 1)
            nextEnd = provisionalEnd(nextStart)
            month = Dates.addMonths(month, 1)
            guardCount += 1
        }
        return Period(start: nextStart, end: nextEnd, mode: .payMonth, month: month)
    }

    var current: Period { period(containing: today) }

    func previous(of period: Period) -> Period {
        self.period(containing: Dates.addDays(period.start, -1))
    }

    func next(of period: Period) -> Period {
        self.period(containing: Dates.addDays(period.end, 1))
    }

    // MARK: Les trois réglages

    private func calendarPeriod(_ reference: String) -> Period {
        guard let p = Dates.parts(reference) else { return Period(start: reference, end: reference, mode: .calendar) }
        return Period(
            start: Dates.make(year: p.year, month: p.month, day: 1),
            end: Dates.make(year: p.year, month: p.month + 1, day: 0),
            mode: config.mode == .salary ? .salary : .calendar)
    }

    /// Jour fixe. Le jour est ramené à la longueur du mois : avec le 31, la
    /// période de février commence le 28 (ou le 29).
    private func fixedPeriod(_ reference: String, day: Int) -> Period {
        guard let p = Dates.parts(reference) else { return Period(start: reference, end: reference, mode: .fixed) }
        var startYear = p.year
        var startMonth = p.month
        if p.day < min(day, Dates.daysInMonth(year: p.year, month: p.month)) {
            startMonth -= 1
            if startMonth < 1 { startMonth = 12; startYear -= 1 }
        }
        let start = Dates.make(year: startYear, month: startMonth,
                               day: min(day, Dates.daysInMonth(year: startYear, month: startMonth)))
        var nextYear = startYear
        var nextMonth = startMonth + 1
        if nextMonth > 12 { nextMonth = 1; nextYear += 1 }
        let nextStart = Dates.make(year: nextYear, month: nextMonth,
                                   day: min(day, Dates.daysInMonth(year: nextYear, month: nextMonth)))
        return Period(start: start, end: Dates.addDays(nextStart, -1), mode: .fixed)
    }

    /// Fin « normale » d'une période ouverte par un salaire : un mois plus tard, moins un jour.
    func provisionalEnd(_ start: String) -> String {
        guard let p = Dates.parts(start) else { return start }
        return Dates.addDays(Dates.make(year: p.year, month: p.month + 1, day: p.day), -1)
    }

    private func salaryPeriod(_ reference: String) -> Period {
        guard let firstAnchor = salaryAnchors.first else { return calendarPeriod(reference) }
        var index = -1
        for (i, date) in salaryAnchors.enumerated() {
            if date <= reference { index = i } else { break }
        }
        if index < 0 {
            // Avant le premier salaire : périodes d'un mois, à rebours, calées sur son jour.
            let anchorDay = Dates.parts(firstAnchor)?.day ?? 1
            var start = firstAnchor
            var end = firstAnchor
            var guardCount = 0
            repeat {
                end = Dates.addDays(start, -1)
                guard let p = Dates.parts(start) else { break }
                var year = p.year
                var month = p.month - 1
                if month < 1 { month = 12; year -= 1 }
                start = Dates.make(year: year, month: month, day: min(anchorDay, Dates.daysInMonth(year: year, month: month)))
                guardCount += 1
            } while reference < start && guardCount < 1200
            return Period(start: start, end: end, mode: .salary)
        }
        let start = salaryAnchors[index]
        if index + 1 < salaryAnchors.count {
            return Period(start: start, end: Dates.addDays(salaryAnchors[index + 1], -1), mode: .salary)
        }
        // Dernière période connue : prolongée tant que le salaire suivant n'est pas arrivé.
        var end = provisionalEnd(start)
        if today > end { end = today }
        if reference <= end {
            return Period(start: start, end: end, mode: .salary)
        }
        // Au-delà : périodes projetées, d'un mois chacune.
        var nextStart = Dates.addDays(end, 1)
        var nextEnd = provisionalEnd(nextStart)
        var guardCount = 0
        while reference > nextEnd && guardCount < 1200 {
            nextStart = Dates.addDays(nextEnd, 1)
            nextEnd = provisionalEnd(nextStart)
            guardCount += 1
        }
        return Period(start: nextStart, end: nextEnd, mode: .salary)
    }
}
