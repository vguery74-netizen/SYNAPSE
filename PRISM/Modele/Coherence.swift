//
//  Coherence.swift
//  PRISM
//
//  Ce qui tient les écrans d'accord entre eux : des clôtures qui gardent leurs
//  deux dates, le renommage d'une catégorie partout où elle sert, les objectifs
//  que les virements font avancer, et l'emploi à domicile prévu comparé au réel.
//

import Foundation

/// Une période clôturée. `end` manque pour une clôture reprise de Balance, connue par son seul premier jour.
nonisolated struct ClosedSpan: Identifiable, Hashable, Sendable {
    var start: String
    var end: String?
    var id: String { start }

    func contains(_ date: String) -> Bool {
        guard let end else { return false }
        return date >= start && date <= end
    }
}

/// Ce qui est verrouillé : les clôtures datées, et les anciennes, à replacer dans le découpage en vigueur.
nonisolated struct ClosureSet: Sendable {
    var spans: [ClosedSpan]

    var isEmpty: Bool { spans.isEmpty }
    private var legacy: Set<String> { Set(spans.filter { $0.end == nil }.map { $0.start }) }

    /// `period` : la période du découpage en vigueur qui contient la date.
    func locks(_ date: String, period: Period) -> Bool {
        spans.contains { $0.contains(date) } || legacy.contains(period.start)
    }

    /// Une période est clôturée si une clôture la couvre en entier.
    func covers(_ period: Period) -> Bool {
        spans.contains { span in
            guard let end = span.end else { return span.start == period.start }
            return span.start <= period.start && end >= period.end
        }
    }
}

nonisolated extension Database {
    /// Dernier jour de chaque clôture, par premier jour. Absent pour une clôture reprise de Balance.
    var closedEnds: [String: String] {
        guard case .object(let fields)? = meta("closedEnds") else { return [:] }
        var result: [String: String] = [:]
        for (key, value) in fields { if let end = value.text { result[String(key.prefix(10))] = String(end.prefix(10)) } }
        return result
    }

    var closures: ClosureSet {
        let ends = closedEnds
        return ClosureSet(spans: closedPeriods.sorted().map { ClosedSpan(start: $0, end: ends[$0]) })
    }

    private mutating func writeClosures(_ spans: [ClosedSpan]) {
        setMeta("closed", .array(spans.map { $0.start }.sorted().map { .string($0) }))
        var ends: [String: JSONValue] = [:]
        for span in spans { if let end = span.end { ends[span.start] = .string(end) } }
        setMeta("closedEnds", .object(ends))
    }

    /// Clôture une période avec ses deux dates, ou rouvre tout ce qui la recouvre.
    mutating func setClosed(_ period: Period, _ isClosed: Bool, today: String = Formats.todayISO()) {
        var spans = closures.spans.filter { span in
            guard let end = span.end else { return span.start != period.start }
            // On retire ce qui chevauche la période : la nouvelle clôture le remplace, la réouverture l'efface.
            return end < period.start || span.start > period.end
        }
        if isClosed {
            pinCountedPeriods(for: period, today: today)
            spans.append(ClosedSpan(start: period.start, end: period.end))
        }
        writeClosures(spans)
        // En salaire calendaire, la clôture retient aussi le mois de la période ; les mois des clôtures retirées s'en vont.
        var months = closedMonths.filter { entry in spans.contains { $0.start == entry.key } }
        months[period.start] = isClosed ? period.month : nil
        setMeta("closedMonths", .object(months.mapValues { JSONValue.string($0) }))
    }

    /// Rouvre une clôture désignée par son premier jour.
    mutating func reopen(_ start: String) {
        writeClosures(closures.spans.filter { $0.start != start })
        var months = closedMonths
        if months.removeValue(forKey: start) != nil { setMeta("closedMonths", .object(months.mapValues { JSONValue.string($0) })) }
    }

    /// Le budget de cette période est-il verrouillé ? `key` : son premier jour, ou son mois en salaire calendaire.
    func budgetIsLocked(_ key: String) -> Bool {
        if PayMonths.isMonth(key) { return closedMonths.values.contains(key) }
        return closures.spans.contains { $0.start == key || $0.contains(key) }
    }

    // MARK: Catégories

    /// Renomme une catégorie (ou, avec `sub`, l'une de ses sous-catégories) partout où elle sert :
    /// référentiel, opérations, charges fixes, règles, enveloppes de toutes les périodes.
    /// Renommer vers un nom existant fusionne les deux. Rend le nombre d'opérations touchées.
    @discardableResult
    mutating func renameCategory(isIncome: Bool, name: String, sub: String? = nil, to newName: String) throws -> Int {
        let target = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { throw OperationError.invalid("Indiquez le nouveau nom.") }
        guard target != (sub ?? name) else { return 0 }
        // Le même nom peut exister en revenu et en dépense : on ne touche alors que le bon sens.
        let isShared = categories.contains { $0.isIncome != isIncome && $0.name == name }

        func renamed(_ category: String?, _ subcategory: String?) -> (String?, String?)? {
            guard category == name else { return nil }
            if let sub {
                return subcategory == sub ? (name, target) : nil
            }
            return (target, subcategory)
        }

        var seen: Set<String> = []
        var kept: [CategoryEntry] = []
        for var entry in categories {
            if entry.isIncome == isIncome, let change = renamed(entry.name, entry.sub) {
                entry.name = change.0 ?? entry.name
                entry.sub = change.1
            }
            let key = (entry.isIncome ? "in|" : "out|") + entry.name + "|" + (entry.sub ?? "")
            if seen.insert(key).inserted { kept.append(entry) }
        }
        categories = kept

        var touched = 0
        for index in flows.indices where !isShared || flows[index].isIncome == isIncome {
            if let change = renamed(flows[index].category, flows[index].subcategory) {
                flows[index].category = change.0
                flows[index].subcategory = change.1
                touched += 1
            }
        }
        for var recurrence in recurrences where !isShared || (recurrence.kind == .income) == isIncome {
            if let change = renamed(recurrence.category, recurrence.subcategory) {
                recurrence.category = change.0
                recurrence.subcategory = change.1
                saveRecurrence(recurrence)
            }
        }
        if !isShared {
            for var rule in rules {
                if let change = renamed(rule.category, rule.subcategory), let category = change.0 {
                    rule.category = category
                    rule.subcategory = change.1
                    saveRule(rule)
                }
            }
        }
        if !isIncome {
            for (key, json) in budgetVersions {
                let config = BudgetConfig(json: json, source: key, isOwn: true)
                var lines = config.lines
                var changed = false
                for index in lines.indices {
                    if let change = renamed(lines[index].category, lines[index].subcategory), let category = change.0 {
                        lines[index].category = category
                        lines[index].subcategory = change.1
                        changed = true
                    }
                }
                guard changed else { continue }
                let data = JSONValue.object(["income": config.income.map { .number($0) } ?? .null, "lines": .array(lines.map { $0.json })])
                upsertRow(sheet: "Budgets", columns: ["id", "data", "savedAt"], id: key, values: ["data": .string(data.jsonText)])
            }
        }
        return touched
    }

    // MARK: Objectifs

    /// Fait avancer un objectif du montant d'un virement d'épargne.
    mutating func advanceGoal(id: String, by amount: Double) {
        guard let goal = goals.first(where: { $0.id == id }) else { return }
        let saved = ((goal.saved + amount) * 100).rounded() / 100
        saveGoal(id: goal.id, name: goal.name, target: goal.target, accountID: goal.accountID, saved: max(0, saved))
    }
}

/// Les objectifs d'un compte dépassent-ils ce qu'il contient ?
nonisolated enum GoalCheck {
    /// Par compte : ce que ses objectifs disent avoir mis de côté au-delà de son solde.
    static func excess(goals: [Goal], balance: (String) -> Double?) -> [String: Double] {
        var totals: [String: Double] = [:]
        for goal in goals { if let account = goal.accountID { totals[account, default: 0] += goal.saved } }
        var result: [String: Double] = [:]
        for (account, total) in totals {
            guard let held = balance(account) else { continue }
            if total - held > 0.004 { result[account] = ((total - held) * 100).rounded() / 100 }
        }
        return result
    }
}

/// L'emploi à domicile prévu par les réglages, comparé aux opérations marquées d'une case fiscale.
nonisolated struct HomeHelpCheck: Sendable {
    /// Dépense de l'exercice d'après les réglages.
    var planned: Double
    /// Dépense d'après les opérations marquées de la case.
    var actual: Double

    var gap: Double { ((actual - planned) * 100).rounded() / 100 }
    /// D'accord à 5 % ou 50 € près.
    var isAligned: Bool { abs(gap) <= max(50, planned * 0.05) }
    /// Rien n'est marqué : la comparaison ne dit rien.
    var hasActual: Bool { actual > 0.004 }
}
