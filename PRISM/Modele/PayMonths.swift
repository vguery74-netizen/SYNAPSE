//
//  PayMonths.swift
//  PRISM
//
//  Salaire calendaire : chaque salaire est rattaché à un mois, quelle que soit sa date.
//  Le salaire de fin novembre finance décembre ; le premier salaire rattaché à un mois
//  ouvre la période de ce mois.
//
//  Le mois est proposé à la suite : celui qui suit le dernier salaire de la même paie
//  (même compte, même libellé). La proposition sert tout de suite, et reste « à confirmer »
//  tant qu'on ne l'a pas validée ou corrigée.
//

import Foundation

/// Une période clôturée, avec ses bornes : elle ne bouge plus. `month` manque pour une clôture d'avant le salaire calendaire.
nonisolated struct FrozenPeriod: Equatable, Sendable {
    var start: String
    var end: String
    var month: String?
}

/// Le mois que finance un salaire.
nonisolated struct PayMonthChoice: Identifiable, Equatable, Sendable {
    var flowID: String
    var date: String
    var label: String
    var amount: Double
    var accountID: String
    /// « aaaa-mm ».
    var month: String
    /// Faux tant que le mois n'est qu'une proposition.
    var isConfirmed: Bool
    var id: String { flowID }
}

nonisolated enum PayMonths {
    /// Ce qui distingue une paie d'une autre (la vôtre, celle du conjoint) : son compte et son libellé nettoyé.
    static func series(_ flow: Flow) -> String {
        flow.accountID + "|" + Labels.key(flow.label)
    }

    /// Le mois proposé pour un premier salaire, faute de précédent : le mois suivant s'il arrive à partir du 15.
    static func firstMonth(for date: String) -> String {
        let month = Dates.month(of: date)
        return (Dates.parts(date)?.day ?? 1) >= 15 ? Dates.addMonths(month, 1) : month
    }

    /// Le mois de chaque salaire, du plus ancien au plus récent. Un mois enregistré sur l'opération est gardé ;
    /// sinon c'est le mois qui suit celui du salaire précédent de la même paie.
    static func assign(_ salaries: [Flow]) -> [PayMonthChoice] {
        let ordered = salaries.sorted { $0.date != $1.date ? $0.date < $1.date : $0.id < $1.id }
        var last: [String: String] = [:]
        var result: [PayMonthChoice] = []
        for flow in ordered {
            let key = series(flow)
            let saved = flow.extra["payMonth"]?.text.flatMap { isMonth($0) ? $0 : nil }
            let month = saved ?? last[key].map { Dates.addMonths($0, 1) } ?? firstMonth(for: flow.date)
            last[key] = month
            result.append(PayMonthChoice(flowID: flow.id, date: flow.date, label: flow.label ?? "Salaire", amount: flow.amount,
                                         accountID: flow.accountID, month: month, isConfirmed: saved != nil))
        }
        return result
    }

    /// Le budget dont hérite une période qui n'a pas le sien : la dernière version enregistrée avant elle.
    /// Les budgets sont rangés par premier jour (« aaaa-mm-jj ») ou par mois financé (« aaaa-mm ») ; pour une
    /// période désignée par son mois, un budget rangé par date compte pour le mois qu'il finançait.
    static func previousBudgetKey(before key: String, among keys: [String]) -> String? {
        guard isMonth(key) else { return keys.filter { $0 < key }.max() }
        var best: (rank: String, key: String)?
        for candidate in keys where candidate != key {
            let byMonth = isMonth(candidate)
            let rank = byMonth ? candidate : firstMonth(for: candidate)
            guard byMonth ? rank < key : rank <= key else { continue }
            // À rang égal, un budget rangé par mois passe devant, puis le plus récent.
            let order = rank + (byMonth ? "~" : "-") + candidate
            if best == nil || order > best!.rank { best = (order, candidate) }
        }
        return best?.key
    }

    static func isMonth(_ text: String) -> Bool {
        let pieces = text.split(separator: "-")
        guard text.count == 7, pieces.count == 2, let year = Int(pieces[0]), let month = Int(pieces[1]) else { return false }
        return year > 1900 && (1...12).contains(month)
    }

    /// Le premier jour de chaque mois : la date du premier salaire qui lui est rattaché. Les mois sans salaire
    /// entre deux mois connus commencent un mois après le précédent. Un mois dont le salaire serait daté avant
    /// celui du mois d'avant est ignoré : les périodes se suivent toujours dans l'ordre des mois.
    static func anchors(_ choices: [PayMonthChoice]) -> [(month: String, start: String)] {
        var earliest: [String: String] = [:]
        for choice in choices {
            if let known = earliest[choice.month], known <= choice.date { continue }
            earliest[choice.month] = choice.date
        }
        var result: [(month: String, start: String)] = []
        for month in earliest.keys.sorted() {
            guard let start = earliest[month] else { continue }
            guard let previous = result.last else {
                result.append((month, start))
                continue
            }
            guard start > previous.start else { continue }
            // Les mois sautés reçoivent un début d'office, tant qu'il reste de la place avant ce salaire.
            var missing = Dates.addMonths(previous.month, 1)
            var from = previous.start
            while missing < month {
                let next = Dates.addMonths(Dates.month(of: from), 1)
                guard let day = Dates.parts(from)?.day, let p = Dates.parts(next + "-01") else { break }
                let projected = Dates.make(year: p.year, month: p.month, day: min(day, Dates.daysInMonth(year: p.year, month: p.month)))
                guard projected > from, projected < start else { break }
                result.append((missing, projected))
                from = projected
                missing = Dates.addMonths(missing, 1)
            }
            result.append((month, start))
        }
        return result
    }
}

nonisolated extension Database {
    /// Les salaires du foyer et le mois que chacun finance (enregistré, ou proposé).
    var payMonthChoices: [PayMonthChoice] {
        let separate = separateAccountIDs
        return PayMonths.assign(flows.filter { !separate.contains($0.accountID) && PeriodEngine.isSalary($0) })
    }

    /// Le mois de chaque période clôturée en salaire calendaire, par premier jour.
    var closedMonths: [String: String] {
        guard case .object(let fields)? = meta("closedMonths") else { return [:] }
        var result: [String: String] = [:]
        for (key, value) in fields { if let month = value.text, PayMonths.isMonth(month) { result[String(key.prefix(10))] = month } }
        return result
    }

    /// Les périodes clôturées qui ont leurs deux dates : celles que le salaire calendaire laisse en l'état.
    var frozenPeriods: [FrozenPeriod] {
        let months = closedMonths
        return closures.spans.compactMap { span in
            span.end.map { FrozenPeriod(start: span.start, end: $0, month: months[span.start]) }
        }
    }

    /// Le calcul des périodes, tel que l'app l'utilise.
    func periodEngine(today: String) -> PeriodEngine {
        let separate = separateAccountIDs
        return PeriodEngine(config: periodConfig, flows: flows.filter { !separate.contains($0.accountID) }, today: today,
                            frozen: periodConfig.mode == .payMonth ? frozenPeriods : [])
    }

    /// Le mois proposé pour une opération en cours de saisie, si c'est un salaire et que le découpage est le
    /// salaire calendaire ; nil sinon. Pour un salaire déjà enregistré, c'est son mois actuel.
    func proposedPayMonth(for draft: OperationDraft) -> String? {
        guard periodConfig.mode == .payMonth, draft.kind == .income else { return nil }
        let id = draft.editingFlowID ?? "brouillon"
        let probe = Flow(id: id, date: draft.date, accountID: draft.accountID, isIncome: true, amount: draft.amount, category: draft.category,
                         subcategory: draft.subcategory, label: draft.label, transferID: nil, cleared: false, note: nil, extra: [:])
        guard PeriodEngine.isSalary(probe), !separateAccountIDs.contains(draft.accountID) else { return nil }
        let separate = separateAccountIDs
        let others = flows.filter { $0.id != id && !separate.contains($0.accountID) && PeriodEngine.isSalary($0) }
        return PayMonths.assign(others + [probe]).first { $0.flowID == id }?.month
    }

    /// Enregistre (ou corrige) le mois que finance un salaire. Refusé si cela déplacerait une opération d'une
    /// période clôturée... ce que les clôtures empêchent d'elles-mêmes : elles gardent leurs bornes.
    mutating func setPayMonth(_ month: String, for flowID: String) throws {
        guard PayMonths.isMonth(month) else { throw OperationError.invalid("Choisissez un mois.") }
        guard let index = flows.firstIndex(where: { $0.id == flowID }) else { throw OperationError.invalid("Ce salaire est introuvable.") }
        guard PeriodEngine.isSalary(flows[index]) else {
            throw OperationError.invalid("Cette opération n'est pas un salaire : rangez-la sous « Salaire » pour lui donner un mois.")
        }
        flows[index].extra["payMonth"] = .string(month)
    }

    /// Valide d'un coup les mois proposés pour tous les salaires qui n'en ont pas encore.
    @discardableResult
    mutating func confirmPayMonths() -> Int {
        let pending = payMonthChoices.filter { !$0.isConfirmed }
        for choice in pending {
            if let index = flows.firstIndex(where: { $0.id == choice.flowID }) { flows[index].extra["payMonth"] = .string(choice.month) }
        }
        return pending.count
    }

    /// Passe de l'ancien découpage « arrivée du salaire » au salaire calendaire, sans rien changer aux périodes
    /// passées : chaque salaire reçoit le mois de la période qu'il ouvrait (celui où elle passe le plus de jours),
    /// en suivant ; chaque clôture reçoit sa date de fin, et garde ainsi ses bornes. Rend le nombre de salaires rattachés.
    @discardableResult
    mutating func adoptPayMonths(today: String) -> Int {
        let separate = separateAccountIDs
        let household = flows.filter { !separate.contains($0.accountID) }
        let old = PeriodEngine(config: PeriodConfig(mode: .salary, anchorDay: periodConfig.anchorDay), flows: household, today: today)
        // 1. Les clôtures connues par leur seul premier jour reçoivent leur fin, d'après l'ancien découpage.
        if periodConfig.mode == .salary {
            var ends = closedEnds
            for start in closedPeriods where ends[start] == nil {
                let period = old.period(containing: start)
                if period.start == start { ends[start] = period.end }
            }
            setMeta("closedEnds", .object(ends.mapValues { JSONValue.string($0) }))
        }
        // 2. Chaque salaire sans mois reçoit celui de son ancienne période ; les mois se suivent sans se répéter.
        var monthOfPeriod: [String: String] = [:]
        var lastMonth: String?
        for anchor in old.salaryAnchors {
            let period = old.period(containing: anchor)
            var month = BudgetReport.labelMonth(of: period)
            if let lastMonth, month <= lastMonth { month = Dates.addMonths(lastMonth, 1) }
            monthOfPeriod[period.start] = month
            lastMonth = month
        }
        var attached = 0
        for index in flows.indices where !separate.contains(flows[index].accountID) && PeriodEngine.isSalary(flows[index]) {
            guard flows[index].extra["payMonth"] == nil else { continue }
            let start = old.period(containing: flows[index].date).start
            guard let month = monthOfPeriod[start] else { continue }
            flows[index].extra["payMonth"] = .string(month)
            attached += 1
        }
        setPeriodConfig(PeriodConfig(mode: .payMonth, anchorDay: periodConfig.anchorDay))
        return attached
    }

    /// Met une période clôturée de l'ancien découpage au format du salaire calendaire : elle est rouverte,
    /// recalculée d'après le mois de ses salaires, puis clôturée de nouveau avec ses nouvelles bornes et son mois.
    /// Rend la période obtenue, ou nil si la clôture est introuvable ou déjà au nouveau format.
    @discardableResult
    mutating func convertClosedPeriod(start: String, today: String) -> Period? {
        guard periodConfig.mode == .payMonth, closedMonths[start] == nil,
              let span = closures.spans.first(where: { $0.start == start }), let end = span.end else { return nil }
        reopen(start)
        // La période recalculée est celle du premier salaire de l'ancienne période, à défaut celle de son milieu.
        let salary = payMonthChoices.first { $0.date >= start && $0.date <= end }?.date
        let middle = Dates.addDays(start, max(0, Dates.daysBetween(start, end) / 2))
        let period = periodEngine(today: today).period(containing: salary ?? middle)
        setClosed(period, true, today: today)
        return period
    }
}
