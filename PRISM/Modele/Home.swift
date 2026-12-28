//
//  Home.swift
//  PRISM
//
//  Ce que l'Accueil montre, repris de Balance : la courbe du solde des comptes
//  courants (constaté, puis prévu), la balance de la période, la semaine en
//  cours des enveloppes hebdomadaires. Et la disposition de l'Accueil et de la
//  barre latérale, que chacun compose à sa main.
//

import Foundation

/// Le salaire qui tombe en fin de période annonce la suivante : ce qui « reste »
/// se lit la veille de son arrivée, sans lui. Règle reprise de Balance.
nonisolated struct SalaryCut: Equatable, Sendable {
    /// Jour du salaire, constaté ou attendu.
    var date: String
    var amount: Double
    /// Vrai s'il est déjà arrivé.
    var hasArrived: Bool

    /// La veille du salaire : le jour où se lit ce qu'il reste.
    var eve: String { Dates.addDays(date, -1) }

    /// Premier salaire de la période tombant au moins vingt jours après son début
    /// (celui qui OUVRE une période calée sur la paie n'est donc pas concerné).
    static func find(period: Period, today: String, accountIDs: Set<String>, flows: [Flow],
                     upcoming: [Forecast.Item], recurrences: [Recurrence]) -> SalaryCut? {
        let from = Dates.addDays(period.start, PeriodEngine.minimumGap)
        var date: String?
        var amount = 0.0
        func take(_ day: String, _ value: Double) {
            guard day >= from, day <= period.end else { return }
            if let current = date, day > current { return }
            if date == day { amount += value } else { date = day; amount = value }
        }
        // Libellés reconnus comme salaire : ceux des salaires déjà reçus et des revenus récurrents « Salaire ».
        var labels: Set<String> = []
        func normalized(_ text: String?) -> String { (text ?? "").trimmingCharacters(in: .whitespaces).lowercased() }
        for flow in flows where PeriodEngine.isSalary(flow) {
            if let label = flow.label { labels.insert(normalized(label)) }
            if accountIDs.contains(flow.accountID), flow.date <= today { take(flow.date, flow.amount) }
        }
        for recurrence in recurrences where recurrence.kind == .income {
            let isSalary = (recurrence.subcategory ?? "").lowercased().contains("salaire") || recurrence.label.lowercased().contains("salaire")
            if isSalary { labels.insert(normalized(recurrence.label)) }
        }
        for item in upcoming where item.isIncome && !item.isTransfer {
            let label = normalized(item.label)
            if label.contains("salaire") || labels.contains(label) { take(item.date, item.amount) }
        }
        guard let date else { return nil }
        return SalaryCut(date: date, amount: amount, hasArrived: date <= today)
    }
}

/// Solde des comptes courants jour par jour sur une période.
nonisolated struct BalanceCurve: Sendable {
    struct Point: Identifiable, Sendable {
        var date: String
        var value: Double
        var id: String { date }
    }

    /// Solde constaté, du début de la période jusqu'à aujourd'hui.
    var actual: [Point]
    /// Solde prévu, d'aujourd'hui à la fin de la période.
    var projected: [Point]
    /// Échéances attendues (charges fixes pas encore passées), au niveau du solde après elles.
    var expected: [Point]
    var todayValue: Double
    /// Solde à la fin de la période : prévu si elle n'est pas finie, constaté sinon.
    var endValue: Double
    var expectedCount: Int
    /// Salaire de fin de période, s'il y en a un : il n'est pas compté dans ce qui reste.
    var cut: SalaryCut?
    /// Le montant mis en avant : le solde la veille du salaire, sinon celui de la fin de période.
    var headValue: Double
    /// Ce qui est encore prévu d'ici la date visée (négatif : des sorties).
    var pending: Double
    /// Période calée sur la paie dont le salaire suivant se fait attendre.
    var isSalaryLate: Bool

    /// `matching` : le rapprochement des charges fixes déjà calculé pour ces opérations, s'il existe (le refaire
    /// coûte un passage sur toutes les opérations).
    init(period: Period, today: String, accounts: [Account], flows: [Flow], recurrences: [Recurrence], isSalaryLate: Bool = false,
         matching: RecurrenceMatching? = nil) {
        var ids: Set<String> = []
        var running = 0.0
        for account in accounts {
            ids.insert(account.id)
            running += account.start
        }
        var byDay: [String: Double] = [:]
        var balanceToday = running
        for flow in flows where ids.contains(flow.accountID) {
            if flow.date <= today { balanceToday += flow.signedAmount }
            if flow.date < period.start {
                if flow.date <= today { running += flow.signedAmount }
            } else if flow.date <= period.end, flow.date <= today {
                byDay[flow.date, default: 0] += flow.signedAmount
            }
        }
        self.todayValue = balanceToday

        var actual: [Point] = []
        let lastActual = min(today, period.end)
        var day = period.start
        var guardCount = 0
        while day <= lastActual && guardCount < 400 {
            running += byDay[day] ?? 0
            actual.append(Point(date: day, value: running))
            day = Dates.addDays(day, 1)
            guardCount += 1
        }
        self.actual = actual

        var projected: [Point] = []
        var expected: [Point] = []
        var count = 0
        var upcoming: [Forecast.Item] = []
        if today < period.end {
            let forecast = Forecast(end: period.end, today: today, accounts: accounts, flows: flows, recurrences: recurrences,
                                    matching: matching)
            upcoming = forecast.items
            var changes: [String: Double] = [:]
            var expectedDays: Set<String> = []
            var level = forecast.balance
            for item in forecast.items {
                let signed = item.isIncome ? item.amount : -item.amount
                if item.date < period.start {
                    level += signed
                } else {
                    changes[item.date, default: 0] += signed
                    if item.isExpected {
                        expectedDays.insert(item.date)
                        count += 1
                    }
                }
            }
            var cursor = max(today, Dates.addDays(period.start, -1))
            if today >= period.start { projected.append(Point(date: today, value: level)) }
            cursor = Dates.addDays(cursor, 1)
            guardCount = 0
            while cursor <= period.end && guardCount < 400 {
                level += changes[cursor] ?? 0
                projected.append(Point(date: cursor, value: level))
                if expectedDays.contains(cursor) { expected.append(Point(date: cursor, value: level)) }
                cursor = Dates.addDays(cursor, 1)
                guardCount += 1
            }
        }
        self.projected = projected
        self.expected = expected
        let endValue = projected.last?.value ?? actual.last?.value ?? balanceToday
        self.endValue = endValue

        let cut = SalaryCut.find(period: period, today: today, accountIDs: ids, flows: flows, upcoming: upcoming, recurrences: recurrences)
        self.cut = cut
        let inPeriod = upcoming.filter { $0.date >= period.start && (cut == nil || $0.date < (cut?.date ?? "")) }
        self.pending = inPeriod.reduce(0) { $0 + ($1.isIncome ? $1.amount : -$1.amount) }
        self.expectedCount = cut == nil ? count : inPeriod.filter { $0.isExpected }.count
        self.isSalaryLate = isSalaryLate && cut == nil
        if let cut {
            let eve = cut.eve
            let source: [Point] = eve <= today ? actual : projected
            let known: Point? = source.first(where: { $0.date == eve })
            self.headValue = known?.value ?? endValue
        } else if isSalaryLate {
            self.headValue = balanceToday
        } else {
            self.headValue = endValue
        }
    }
}

/// La balance de la période : ce qui est entré, ce qui est sorti, ce qui reste engagé.
nonisolated struct PeriodScore: Sendable {
    struct MonthNet: Identifiable, Sendable {
        /// Premier jour de la période.
        var key: String
        /// Mois d'étiquette de la période, « aaaa-mm ».
        var month: String
        var label: String
        var net: Double
        var id: String { key }
    }

    var income: Double
    var spent: Double
    /// Charges fixes encore attendues d'ici la fin de la période (hors virements).
    var engaged: Double
    /// Solde des six dernières périodes, la plus récente en dernier. Chaque période
    /// va d'un salaire à la veille du suivant : le salaire de fin de période compte pour la suivante.
    var recent: [MonthNet]

    /// Ce qui reste une fois l'attendu honoré.
    var net: Double { income - spent - engaged }
    var total: Double { income + spent + engaged }

    init(summary: PeriodSummary, forecast: Forecast?, recent: [MonthNet]) {
        income = summary.income
        spent = summary.expenses
        engaged = (forecast?.items ?? []).reduce(0) { total, item in
            total + ((item.isExpected && !item.isIncome && !item.isTransfer && summary.period.contains(item.date)) ? item.amount : 0)
        }
        self.recent = recent
    }
}

/// Une enveloppe hebdomadaire, sur la semaine en cours.
nonisolated struct WeekEnvelope: Identifiable, Sendable {
    var line: BudgetLine
    var spent: Double
    var id: String { line.id }
    var remaining: Double { line.amount - spent }
    var ratio: Double { line.amount > 0 ? spent / line.amount : 0 }

    /// Enveloppes hebdomadaires actives, avec ce qui a été dépensé du lundi au dimanche de cette semaine.
    static func current(config: BudgetConfig, flows: [Flow], today: String) -> [WeekEnvelope] {
        let monthIndex = max(0, min(11, (Dates.parts(today)?.month ?? 1) - 1))
        let weekly = config.lines.filter { $0.isWeekly && ($0.months.indices.contains(monthIndex) ? $0.months[monthIndex] : true) }
        guard !weekly.isEmpty else { return [] }
        let monday = Dates.monday(of: today), sunday = Dates.addDays(monday, 6)
        var byID: [String: Flow] = [:]
        for flow in flows { byID[flow.id] = flow }
        var spent: [String: Double] = [:]
        for flow in flows where !flow.isTransfer {
            var source = flow
            var amount = flow.amount
            if flow.isIncome {
                guard let id = flow.extra["refundOf"]?.text, let original = byID[id] else { continue }
                source = original
                amount = -flow.amount
            } else if flow.category == "Remboursement" || flow.extra["refundOf"]?.text != nil {
                continue
            }
            guard source.date >= monday, source.date <= sunday,
                  let best = BudgetLine.best(in: config.lines, category: source.category, subcategory: source.subcategory),
                  best.isWeekly else { continue }
            spent[best.id, default: 0] += amount
        }
        return weekly.map { WeekEnvelope(line: $0, spent: spent[$0.id] ?? 0) }
            .sorted { $0.line.title.localizedStandardCompare($1.line.title) == .orderedAscending }
    }
}

// MARK: Disposition

/// Les modules que l'on peut poser sur l'Accueil.
nonisolated enum HomeModule: String, CaseIterable, Codable, Identifiable, Sendable {
    case balanceCurve, periodScore, categories, budget, upcoming, recent, wealth, sharing
    case savings, reserve, portfolio, tax, goals

    var id: String { rawValue }

    var title: String {
        switch self {
        case .balanceCurve: return "Solde et prévision"
        case .periodScore: return "Balance de la période"
        case .categories: return "Dépenses par catégorie"
        case .budget: return "Budget"
        case .upcoming: return "À venir"
        case .recent: return "Dernières opérations"
        case .wealth: return "Patrimoine"
        case .sharing: return "Répartition du couple"
        case .savings: return "Taux d'épargne"
        case .reserve: return "Réserve de sécurité"
        case .portfolio: return "Portefeuille"
        case .tax: return "Impôt estimé"
        case .goals: return "Objectifs d'épargne"
        }
    }

    var summary: String {
        switch self {
        case .balanceCurve: return "Ce qu'il restera en fin de période, et la courbe du solde"
        case .periodScore: return "Entrées, sorties, engagé, et les six dernières périodes"
        case .categories: return "L'anneau des dépenses de la période"
        case .budget: return "Les enveloppes et la semaine en cours"
        case .upcoming: return "Charges fixes et échéances attendues"
        case .recent: return "Les dernières opérations saisies"
        case .wealth: return "Liquidités, épargne, placements, dettes"
        case .sharing: return "Qui doit quoi ce mois-ci"
        case .savings: return "Part des revenus non dépensée"
        case .reserve: return "Mois de dépenses couverts"
        case .portfolio: return "Valeur des comptes de placement"
        case .tax: return "Impôt de l'année et solde probable"
        case .goals: return "Avancement de chaque objectif"
        }
    }

    var defaultSize: HomeLayout.Size {
        self == .balanceCurve ? .large : .medium
    }
}

nonisolated struct HomeLayout: Codable, Equatable, Sendable {
    enum Size: String, Codable, CaseIterable, Sendable {
        case small, medium, large

        /// Largeur sur une grille de 12 colonnes.
        var span: Int {
            switch self {
            case .small: return 4
            case .medium: return 6
            case .large: return 12
            }
        }

        var label: String {
            switch self {
            case .small: return "S"
            case .medium: return "M"
            case .large: return "L"
            }
        }
    }

    struct Placed: Codable, Equatable, Identifiable, Sendable {
        var module: HomeModule
        var size: Size
        var id: String { module.rawValue }
    }

    var modules: [Placed]

    static let standard = HomeLayout(modules: [.balanceCurve, .periodScore, .categories, .budget, .upcoming, .recent, .wealth, .sharing]
        .map { Placed(module: $0, size: $0.defaultSize) })

    /// Modules qui ne sont pas sur l'Accueil.
    var available: [HomeModule] {
        HomeModule.allCases.filter { candidate in !modules.contains { $0.module == candidate } }
    }

    mutating func add(_ module: HomeModule) {
        guard !modules.contains(where: { $0.module == module }) else { return }
        modules.append(Placed(module: module, size: module.defaultSize))
    }

    mutating func remove(_ module: HomeModule) {
        modules.removeAll { $0.module == module }
    }

    mutating func resize(_ module: HomeModule, to size: Size) {
        if let index = modules.firstIndex(where: { $0.module == module }) { modules[index].size = size }
    }

    /// Déplace un module d'un cran (−1 : plus tôt, +1 : plus tard).
    mutating func shift(_ module: HomeModule, by offset: Int) {
        guard let index = modules.firstIndex(where: { $0.module == module }) else { return }
        let target = index + offset
        guard modules.indices.contains(target) else { return }
        modules.swapAt(index, target)
    }

    /// Pose un module à la place d'un autre (glisser-déposer).
    mutating func move(_ module: HomeModule, before other: HomeModule) {
        guard module != other, let from = modules.firstIndex(where: { $0.module == module }) else { return }
        let item = modules.remove(at: from)
        let to = modules.firstIndex { $0.module == other } ?? modules.count
        modules.insert(item, at: to)
    }

    /// Lit une disposition enregistrée ; les modules inconnus (version plus récente) sont ignorés.
    static func decode(_ text: String) -> HomeLayout {
        guard let wrapper = try? JSONDecoder().decode(RawHomeLayout.self, from: Data(text.utf8)) else { return .standard }
        var seen: Set<String> = []
        let placed: [Placed] = wrapper.modules.compactMap { raw in
            guard let module = HomeModule(rawValue: raw.module), seen.insert(raw.module).inserted else { return nil }
            return Placed(module: module, size: Size(rawValue: raw.size) ?? module.defaultSize)
        }
        return HomeLayout(modules: placed)
    }

    var encoded: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

/// Forme tolérante d'une disposition enregistrée.
nonisolated private struct RawHomeLayout: Decodable {
    struct Raw: Decodable {
        var module: String
        var size: String
    }

    var modules: [Raw]
}

/// Barre latérale : les favoris, dans l'ordre choisi, et les rubriques masquées.
nonisolated struct SidebarLayout: Codable, Equatable, Sendable {
    var favorites: [String]
    var hidden: [String]

    static let standard = SidebarLayout(favorites: ["overview", "operations", "budget"], hidden: [])

    static func decode(_ text: String) -> SidebarLayout {
        (try? JSONDecoder().decode(SidebarLayout.self, from: Data(text.utf8))) ?? .standard
    }

    var encoded: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }
    func isHidden(_ id: String) -> Bool { hidden.contains(id) }

    mutating func toggleFavorite(_ id: String) {
        if let index = favorites.firstIndex(of: id) { favorites.remove(at: index) } else { favorites.append(id) }
    }

    mutating func toggleHidden(_ id: String) {
        if let index = hidden.firstIndex(of: id) {
            hidden.remove(at: index)
        } else {
            hidden.append(id)
            favorites.removeAll { $0 == id }
        }
    }
}
