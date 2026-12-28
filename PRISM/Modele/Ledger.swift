//
//  Ledger.swift
//  PRISM
//
//  Vue calculée des données : opérations triées, soldes, totaux.
//  Reconstruite après chaque modification. Mêmes règles que l'appli d'origine :
//    · solde d'un compte = solde initial + entrées − sorties ;
//    · valeur d'un placement = sa valorisation si elle est connue, sinon son solde.
//

import Foundation

/// Nombre de lignes d'une feuille, pour vérifier que rien ne manque.
nonisolated struct TableSummary: Identifiable, Hashable, Sendable {
    var name: String
    var count: Int
    var id: String { name }
}

/// Les opérations d'une même journée.
nonisolated struct DayGroup: Identifiable, Sendable {
    var date: String
    var flows: [Flow]
    var id: String { date }

    /// Entrées moins sorties de la journée, hors virements.
    var net: Double {
        flows.reduce(0) { $0 + ($1.isTransfer ? 0 : $1.signedAmount) }
    }
}

/// Résultats déjà calculés pour un état des données. Un écran redemande les mêmes synthèses à chaque
/// affichage (un clic, un survol, une saisie suffisent à le redessiner) : elles ne sont calculées qu'une fois.
/// Les soldes sont reconstruits, avec un mémo neuf, à chaque modification des données.
nonisolated final class LedgerMemo: @unchecked Sendable {
    /// Une boîte par résultat : un résultat « rien » (nil) mémorisé se distingue ainsi d'un résultat absent.
    nonisolated private final class Box<T> {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private let lock = NSLock()
    private var boxes: [String: AnyObject] = [:]

    func value<T>(_ key: String, _ make: () -> T) -> T {
        lock.lock()
        let known = boxes[key] as? Box<T>
        lock.unlock()
        if let known { return known.value }
        let made = make()
        lock.lock()
        boxes[key] = Box(made)
        lock.unlock()
        return made
    }
}

nonisolated struct Ledger: Sendable {
    /// Voir `LedgerMemo`. Rien ne modifie un `Ledger` après sa construction : c'est ce qui rend le mémo sûr.
    private let memo = LedgerMemo()
    var banks: [Bank]
    var accounts: [Account]
    /// Du plus récent au plus ancien.
    var flows: [Flow]
    var tables: [TableSummary]
    var exportedAt: String?
    var importedAt: String
    /// « aaaa-mm-jj » : les soldes « à ce jour » s'arrêtent à cette date.
    var today: String

    /// Calcul des périodes, selon le réglage repris de Balance.
    var periods: PeriodEngine
    var recurrences: [Recurrence]
    /// Paiements de charges fixes reconnus parmi les opérations du foyer.
    var matching: RecurrenceMatching
    /// La période de chaque échéance, et celle où compte chaque opération.
    var plan: DuePlan
    /// Les libellés réels appris pour chaque charge fixe, par identifiant de charge.
    let learnedLabels: [String: [LearnedLabel]]
    var loans: [Loan]
    /// Les biens et leurs prêts, à aujourd'hui : biens enregistrés, puis un bien par prêt isolé.
    var propertyReports: [PropertyReport]
    var goals: [Goal]
    var contracts: [Contract]
    var reserveConfig: ReserveConfig
    var payslips: [Payslip]
    /// Dernière proposition de revenu refusée dans la répartition.
    private var dismissedSharingIncome: String?
    /// Revenu récurrent qui représente le salaire, et opérations nées d'une fiche de paie.
    var salaryRecurrence: Recurrence?
    private var salaryFlowByPayslip: [String: Flow] = [:]
    /// Périodes clôturées, par leur premier jour.
    var closedPeriods: Set<String>
    /// Les clôtures avec leurs deux dates.
    var closures: ClosureSet
    var rules: [Rule]
    var taxHousehold: TaxHousehold
    private var declaredIncomes: [String: JSONValue]
    private var sharingVersions: [String: SharingData]
    private var homeHelpVersions: [String: HomeHelpConfig]
    private var legacySharing: SharingData?
    /// Enveloppes applicables à une période, d'après sa clé.
    private var budgetVersions: [String: BudgetConfig]
    private var legacyBudget: BudgetConfig
    /// Comptes hors des totaux : suivis à part (enfant, proche), ou laissés de côté par la vue choisie.
    var separateAccountIDs: Set<String>
    /// Parmi eux, ceux que la vue laisse de côté : compte commun, compte d'un autre membre (voir `ViewScope`).
    let hiddenAccountIDs: Set<String>
    /// Toutes les charges fixes, même celles que la vue laisse de côté : pour retrouver une charge liée.
    private let allRecurrences: [Recurrence]
    private var holdings: [Holding]
    private var trades: [Trade]
    private var lastQuotes: [String: (date: String, price: Double)]
    private var quoteSeries: [String: [QuotePoint]]
    private var cashAdjustments: [String: Double]
    /// Valeur calculée des comptes de placement suivis ligne par ligne et entièrement cotés.
    private var portfolioValues: [String: Double] = [:]
    /// Relevés hebdomadaires du patrimoine.
    var wealthHistory: [WealthPoint]

    private var balancesToDate: [String: Double]
    private var accountNames: [String: String]

    /// `hiding` : les comptes que la vue laisse de côté. Vide, les calculs portent sur tout le foyer.
    init(database: Database, today: String, hiding: Set<String> = []) {
        let sortedFlows = database.flows.sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            return lhs.id > rhs.id
        }
        var balances: [String: Double] = [:]
        var names: [String: String] = [:]
        for account in database.accounts {
            balances[account.id] = account.start
            names[account.id] = account.name
        }
        for flow in sortedFlows where flow.date <= today {
            if let current = balances[flow.accountID] {
                balances[flow.accountID] = current + flow.signedAmount
            }
        }
        var summaries = [
            TableSummary(name: "Accounts", count: database.accounts.count),
            TableSummary(name: "Banks", count: database.banks.count),
            TableSummary(name: "Categories", count: database.categories.count),
            TableSummary(name: "Flows", count: database.flows.count)
        ]
        summaries += database.otherSheets.map { TableSummary(name: $0.key, count: $0.value.rows.count) }

        self.today = today
        self.exportedAt = database.exportedAt
        self.importedAt = database.importedAt
        self.banks = database.banks
        self.accounts = database.accounts
        self.flows = sortedFlows
        self.tables = summaries.sorted { $0.name < $1.name }
        self.balancesToDate = balances
        self.accountNames = names
        let separate = database.separateAccountIDs
        self.separateAccountIDs = separate.union(hiding)
        self.hiddenAccountIDs = hiding.subtracting(separate)
        self.periods = database.periodEngine(today: today)
        self.allRecurrences = database.recurrences
        // Une charge d'un compte laissé de côté n'est pas la mienne ; un virement qui touche un de mes comptes, si.
        self.recurrences = hiding.isEmpty ? database.recurrences : database.recurrences.filter { recurrence in
            let sides = [recurrence.accountID, recurrence.kind == .transfer ? recurrence.destinationID : nil].compactMap { $0 }
            return sides.isEmpty || sides.contains { !hiding.contains($0) }
        }
        let learned = database.learnedLabels
        self.learnedLabels = learned
        self.matching = RecurrenceMatching(flows: sortedFlows.filter { !separate.contains($0.accountID) },
                                           recurrences: database.recurrences, learned: learned)
        self.plan = DuePlan(engine: self.periods, shifts: database.recurrenceShifts, closures: database.closures)
        self.loans = database.loans
        self.propertyReports = PropertyReport.all(properties: database.properties, loans: database.loans, today: today)
        self.goals = hiding.isEmpty ? database.goals : database.goals.filter { goal in !(goal.accountID.map { hiding.contains($0) } ?? false) }
        self.contracts = database.contracts
        self.reserveConfig = database.reserveConfig
        self.payslips = database.payslips
        self.dismissedSharingIncome = database.meta(SharingIncomeProposal.metaKey)?.text
        self.salaryRecurrence = database.salaryRecurrence
        var linked: [String: Flow] = [:]
        for flow in sortedFlows { if let id = flow.extra["payslip"]?.text { linked[id] = flow } }
        self.salaryFlowByPayslip = linked
        self.closedPeriods = database.closedPeriods
        self.closures = database.closures
        self.rules = database.rules
        self.taxHousehold = database.taxHousehold
        self.declaredIncomes = database.declaredIncomes
        self.sharingVersions = database.sharingVersions
        self.homeHelpVersions = database.homeHelpVersions
        self.legacySharing = database.meta("sharing").map { SharingData(json: $0) }
        var versions: [String: BudgetConfig] = [:]
        for (key, data) in database.budgetVersions {
            versions[key] = BudgetConfig(json: data, source: key, isOwn: true)
        }
        self.budgetVersions = versions
        self.legacyBudget = database.budgetConfig(for: "")
        self.holdings = database.holdings
        self.trades = database.trades
        self.lastQuotes = database.lastQuotes
        self.quoteSeries = database.quoteSeries
        self.cashAdjustments = database.cashAdjustments
        self.wealthHistory = hiding.isEmpty ? database.wealthHistory
            : database.wealthHistory.map { $0.without(hiding.subtracting(separate), of: database) }
        var values: [String: Double] = [:]
        for portfolio in portfolios where portfolio.isFullyPriced && !portfolio.lines.isEmpty {
            values[portfolio.id] = portfolio.value
        }
        self.portfolioValues = values
    }

    /// Les opérations du foyer, chacune avec le jour sous lequel elle compte dans les synthèses par période :
    /// le paiement d'une charge fixe suit la période de son échéance, une opération déplacée à la main suit ce choix.
    var periodFlows: [Flow] {
        memo.value("periodFlows") { plan.attributed(householdFlows, matching: matching, recurrences: allRecurrences) }
    }

    // MARK: Calendrier unique

    /// Le mois de la période en cours : c'est « ce mois-ci » pour toute l'app. En salaire calendaire, la période
    /// ouverte par la paie de fin novembre est décembre.
    var currentMonth: String { BudgetReport.labelMonth(of: periods.current) }

    /// Les échéances de charges fixes d'une période.
    func schedule(of period: Period) -> FixedSchedule {
        memo.value("schedule|" + period.start + "|" + period.end) {
            FixedSchedule(period: period, plan: plan, recurrences: recurrences, matching: matching, today: today)
        }
    }

    /// Le calendrier d'une période, jour par jour.
    func calendar(of period: Period) -> CalendarMonth {
        CalendarMonth(period: period, flows: householdFlows, recurrences: recurrences, contracts: contracts, today: today, matching: matching)
    }

    /// Les années du bilan annuel, et le bilan d'une année, selon le découpage choisi.
    var reportYears: [String] {
        YearReport.years(flows: householdFlows, today: today, currentMonth: periods.config.mode == .calendar ? nil : currentMonth)
    }

    func yearReport(_ year: String) -> YearReport {
        YearReport(year: year, flows: periodFlows, history: wealthHistory, today: today, engine: periods)
    }

    /// La période où compte une opération.
    func countedPeriod(of flow: Flow) -> Period {
        let recurrence = matching.byFlow[flow.id].flatMap { self.recurrence(id: $0) }
        return plan.countedPeriod(of: flow, slot: matching.slotByFlow[flow.id], recurrence: recurrence)
    }

    /// Opérations des comptes du foyer (hors comptes suivis à part).
    var householdFlows: [Flow] {
        separateAccountIDs.isEmpty ? flows : memo.value("householdFlows") { flows.filter { !separateAccountIDs.contains($0.accountID) } }
    }

    /// Comptes du foyer (hors comptes suivis à part).
    var householdAccounts: [Account] {
        separateAccountIDs.isEmpty ? accounts : accounts.filter { !separateAccountIDs.contains($0.id) }
    }

    var separateAccounts: [Account] {
        accounts.filter { separateAccountIDs.contains($0.id) && !hiddenAccountIDs.contains($0.id) }
    }

    /// Comptes laissés de côté par la vue choisie : ils existent, mais ne comptent pas ici.
    var hiddenAccounts: [Account] {
        accounts.filter { hiddenAccountIDs.contains($0.id) }
    }

    /// Une charge fixe par son identifiant, que la vue la montre ou non.
    func recurrence(id: String) -> Recurrence? { allRecurrences.first { $0.id == id } }

    /// Les opérations du foyer entier, quelle que soit la vue : la déclaration d'impôt ne dépend pas de l'écran.
    private var declaredFlows: [Flow] {
        let apart = separateAccountIDs.subtracting(hiddenAccountIDs)
        return apart.isEmpty ? flows : flows.filter { !apart.contains($0.accountID) }
    }

    /// Par compte : ce que ses objectifs disent avoir mis de côté au-delà de son solde.
    var goalExcess: [String: Double] {
        GoalCheck.excess(goals: goals) { id in account(id: id).map { balance(of: $0) } }
    }

    /// Emploi à domicile : la dépense prévue par les réglages face aux opérations marquées de la case.
    func homeHelpCheck(year: String, code: String, planned: Double) -> HomeHelpCheck {
        let actual = taxReport(year: year).cases.first { $0.definition.code == code }?.total ?? 0
        return HomeHelpCheck(planned: planned, actual: actual)
    }

    func isClosed(_ period: Period) -> Bool { closures.covers(period) }

    /// La date tombe-t-elle dans une période clôturée ?
    func isLocked(_ date: String) -> Bool {
        !closures.isEmpty && closures.locks(date, period: periods.period(containing: date))
    }

    /// Abonnements : charges fixes de dépense, avec leurs prélèvements réels.
    var subscriptions: [Subscription] {
        memo.value("subscriptions") { Subscription.list(recurrences: recurrences, flows: householdFlows, today: today, learned: learnedLabels) }
    }

    /// Emploi à domicile : l'exercice demandé, sinon la reconduction du dernier exercice antérieur.
    func homeHelp(year: String) -> (config: HomeHelpConfig, source: String?, isOwn: Bool) {
        if let own = homeHelpVersions[year] { return (own, year, true) }
        if let previous = homeHelpVersions.keys.filter({ $0 < year }).max(), let config = homeHelpVersions[previous] {
            return (config, previous, false)
        }
        return (HomeHelpConfig(), nil, false)
    }

    /// Le foyer vu par le calcul de l'emploi à domicile. La CAF retient les revenus de N−2,
    /// au net catégoriel : le net imposable diminué de l'abattement de 10 %.
    func homeHelpContext(year: String, config: HomeHelpConfig) -> HomeHelpContext {
        let household = taxHousehold
        var context = HomeHelpContext(children: household.children, childrenUnderSix: household.childrenUnderSix,
                                      over65: household.over65, isDisabled: household.isDisabled)
        let incomeYear = String((Int(year) ?? 0) - 2)
        context.incomeYear = incomeYear
        if let entered = config.monthlyIncome {
            context.monthlyIncome = entered
            context.incomeIsReliable = true
            return context
        }
        let declared = declaredIncomes[incomeYear]
        let report = taxReport(year: incomeYear)
        let first = declared?["p1"]?["netImposable"]?.number
        let second = declared?["p2"]?["netImposable"]?.number
        let firstIncome = first ?? report.projectedTaxable
        let secondIncome = second ?? household.spouseIncome
        if let category = declared?["categoriel"]?.number {
            context.monthlyIncome = category / 12
            context.incomeIsReliable = true
        } else {
            context.monthlyIncome = ((firstIncome - IncomeTax.allowance(firstIncome)) + (secondIncome - IncomeTax.allowance(secondIncome))) / 12
            context.incomeIsReliable = first != nil && (!household.isCouple || second != nil)
        }
        return context
    }

    func homeHelpSummary(year: String) -> HomeHelpSummary {
        let config = homeHelp(year: year).config
        return HomeHelpSummary(year: year, config: config, context: homeHelpContext(year: year, config: config))
    }

    func taxReport(year: String) -> TaxYearReport {
        memo.value("tax|" + year) { () -> TaxYearReport in
            TaxYearReport(year: year, household: taxHousehold, payslips: payslips,
                          declared: declaredIncomes[year], flows: declaredFlows)
        }
    }

    /// Répartition applicable à un mois : la sienne, sinon celle du dernier mois enregistré avant lui.
    func sharing(month: String) -> (data: SharingData, source: String?, isOwn: Bool) {
        if let own = sharingVersions[month] { return (own, month, true) }
        if let previous = sharingVersions.keys.filter({ $0 < month }).max(), let data = sharingVersions[previous] {
            return (data, previous, false)
        }
        return (legacySharing ?? SharingData(), nil, false)
    }

    /// Revenu à reprendre de la dernière fiche de paie pour ce mois, si la répartition en utilise un autre.
    func sharingIncomeProposal(month: String) -> SharingIncomeProposal? {
        SharingIncomeProposal.make(month: month, currentMonth: currentMonth, income: sharing(month: month).data.first.income,
                                   payslips: payslips, dismissed: dismissedSharingIncome)
    }

    /// L'opération de salaire née de cette fiche de paie.
    func salaryFlow(forPayslip id: String) -> Flow? { salaryFlowByPayslip[id] }

    /// La charge fixe qui porte ce que je paie pour ce prêt.
    func charge(of loan: Loan) -> Recurrence? {
        loan.details.recurrenceID.flatMap { recurrence(id: $0) }
    }

    var hasSharing: Bool { !sharingVersions.isEmpty || legacySharing != nil }

    func budgetConfig(_ key: String) -> BudgetConfig {
        if let own = budgetVersions[key] { return own }
        if let previous = PayMonths.previousBudgetKey(before: key, among: Array(budgetVersions.keys)), var config = budgetVersions[previous] {
            config.isOwn = false
            return config
        }
        return legacyBudget
    }

    /// Les dates entre lesquelles on choisit l'opération qui règle une échéance : depuis le début de la période de
    /// l'échéance, ou de la période précédente tant qu'elle n'est pas clôturée, jusqu'à la fin de la période en cours.
    func linkRange(due: String) -> (start: String, end: String) {
        let current = periods.current
        var start = min(current.start, periods.period(containing: due).start)
        let before = periods.previous(of: periods.period(containing: start))
        if !isClosed(before) { start = min(start, before.start) }
        return (start, max(current.end, due))
    }

    /// Revenus, dépenses et postes des derniers mois, pour l'écran Analyse.
    func analysis(count: Int) -> Analysis {
        memo.value("analysis|" + String(count)) { Analysis(engine: periods, flows: periodFlows, today: today, count: count) }
    }

    func summary(of period: Period) -> PeriodSummary {
        memo.value("summary|" + period.start + "|" + period.end) { PeriodSummary(period: period, flows: periodFlows) }
    }

    /// Opérations vues par le budget. Un virement reste un virement, neutre pour les
    /// soldes et l'analyse ; mais sa sortie d'un compte courant, si elle porte une
    /// catégorie (épargne programmée…), compte dans les enveloppes comme une dépense.
    var budgetFlowsWithFixed: [Flow] {
        memo.value("budgetFlowsWithFixed") {
            let spending = Set(cashAccounts.map { $0.id })
            return periodFlows.map { flow in
                guard flow.transferID != nil, !flow.isIncome, let category = flow.category, category != "Virement",
                      spending.contains(flow.accountID) else { return flow }
                var copy = flow
                copy.transferID = nil
                return copy
            }
        }
    }

    /// Les mêmes, sans les paiements de charges fixes : ce que consomment les enveloppes.
    var budgetFlows: [Flow] {
        memo.value("budgetFlows") { budgetFlowsWithFixed.filter { matching.byFlow[$0.id] == nil } }
    }

    /// Dépenses de la période telles que le budget les compte : virements rangés
    /// dans une catégorie et charges fixes compris. C'est l'anneau de l'Accueil.
    func spending(of period: Period) -> PeriodSummary {
        memo.value("spending|" + period.start + "|" + period.end) { PeriodSummary(period: period, flows: budgetFlowsWithFixed) }
    }

    /// Clé d'enregistrement du budget d'une période : son premier jour.
    func budgetReport(of period: Period) -> BudgetReport {
        memo.value("budget|" + period.start + "|" + period.end) {
            BudgetReport(period: period, config: budgetConfig(period.key), flows: budgetFlowsWithFixed,
                         engine: periods, recurrences: recurrences, matching: matching, plan: plan)
        }
    }

    /// Solde de trésorerie attendu à la fin d'une période.
    func forecast(until period: Period) -> Forecast {
        memo.value("forecast|" + period.start + "|" + period.end) {
            Forecast(end: period.end, today: today, accounts: householdAccounts, flows: householdFlows,
                     recurrences: recurrences, matching: matching)
        }
    }

    /// Courbe du solde des comptes courants sur une période.
    func balanceCurve(of period: Period) -> BalanceCurve {
        // Salaire en retard : la période calée sur la paie se prolonge jusqu'à son arrivée.
        let isLate = (periods.config.mode == .salary || periods.config.mode == .payMonth) && period.end == today && today > periods.provisionalEnd(period.start)
        return memo.value("curve|" + period.start + "|" + period.end) {
            BalanceCurve(period: period, today: today, accounts: cashAccounts, flows: householdFlows,
                         recurrences: recurrences, isSalaryLate: isLate, matching: matching)
        }
    }

    /// Salaire de fin de période, constaté ou attendu, sur les comptes courants.
    func salaryCut(of period: Period) -> SalaryCut? {
        memo.value("cut|" + period.start + "|" + period.end) { () -> SalaryCut? in
            let accounts = cashAccounts
            let upcoming = today < period.end
                ? Forecast(end: period.end, today: today, accounts: accounts, flows: householdFlows, recurrences: recurrences,
                           matching: matching).items : []
            return SalaryCut.find(period: period, today: today, accountIDs: Set(accounts.map { $0.id }), flows: householdFlows,
                                  upcoming: upcoming, recurrences: recurrences)
        }
    }

    /// Ce qu'une période a dégagé, d'un salaire à la veille du suivant : le salaire qui
    /// tombe en fin de période ouvre la suivante et lui est attribué.
    func windowNets(endingWith period: Period, count: Int) -> [PeriodScore.MonthNet] {
        var chain: [Period] = [period]
        for _ in 0..<count {
            guard let first = chain.first else { break }
            chain.insert(periods.previous(of: first), at: 0)
        }
        let cuts = chain.map { salaryCut(of: $0) }
        var result: [PeriodScore.MonthNet] = []
        for index in 1..<chain.count {
            let current = chain[index]
            let start = cuts[index - 1]?.date ?? current.start
            let end = cuts[index].map { $0.eve } ?? current.end
            var net = 0.0
            for flow in householdFlows where !flow.isTransfer && flow.date >= start && flow.date <= end && flow.date <= today {
                net += flow.signedAmount
            }
            result.append(PeriodScore.MonthNet(key: current.start, month: BudgetReport.labelMonth(of: current),
                                               label: Formats.day(start) + " – " + Formats.day(end), net: net))
        }
        return result
    }

    func periodScore(of period: Period) -> PeriodScore {
        let isOpen = today <= period.end
        return memo.value("score|" + period.start + "|" + period.end) {
            PeriodScore(summary: summary(of: period), forecast: isOpen ? forecast(until: period) : nil,
                        recent: windowNets(endingWith: period, count: 6))
        }
    }

    /// Enveloppes hebdomadaires de la semaine en cours.
    var weekEnvelopes: [WeekEnvelope] {
        memo.value("weekEnvelopes") { () -> [WeekEnvelope] in
            WeekEnvelope.current(config: budgetConfig(periods.current.key), flows: budgetFlows, today: today)
        }
    }

    /// Total des enveloppes de chaque période de l'année d'une date.
    func yearEnvelopes(containing date: String) -> [(period: Period, total: Double)] {
        let year = String(date.prefix(4))
        var result: [(period: Period, total: Double)] = []
        var period = periods.period(containing: year + "-01-15")
        var guardCount = 0
        while guardCount < 16 {
            if BudgetReport.labelMonth(of: period).prefix(4) == year {
                result.append((period, BudgetReport.envelopeTotal(period: period, config: budgetConfig(period.key))))
            } else if !result.isEmpty {
                break
            }
            period = periods.next(of: period)
            guardCount += 1
        }
        return result
    }

    /// Patrimoine net du foyer.
    var netWorth: NetWorth {
        memo.value("netWorth") { () -> NetWorth in
            // Un bien acheté à deux ne compte que pour ma part du bien et ma part de ses prêts.
            var assets = 0.0, debts = 0.0
            for report in propertyReports {
                assets += report.asset
                debts += report.debt
                if report.property.isShared && report.property.countsAdvance {
                    if report.advance >= 0 { assets += report.advance } else { debts -= report.advance }
                }
            }
            return NetWorth(cash: total(of: cashAccounts), savings: total(of: savingsAccounts),
                            investments: total(of: investmentAccounts), assets: assets, debts: debts)
        }
    }

    var reserve: Reserve {
        memo.value("reserve") { () -> Reserve in
            Reserve(config: reserveConfig, accounts: householdAccounts, flows: householdFlows,
                    goals: goals, recurrences: recurrences, today: today)
        }
    }

    /// Ce qui est affecté à des objectifs sur un compte.
    func allocated(on accountID: String) -> Double {
        goals.reduce(0) { $0 + ($1.accountID == accountID ? $1.saved : 0) }
    }

    /// Comptes de placement suivis ligne par ligne.
    var portfolios: [PortfolioAccount] {
        memo.value("portfolios") { () -> [PortfolioAccount] in
            let positions = Portfolio.positions(trades)
            return accounts.compactMap { account in
                let own = holdings.filter { $0.accountID == account.id }
                guard account.isInvestment, !own.isEmpty else { return nil }
                let adjustment = cashAdjustments[account.id] ?? 0
                let lines = own.map { holding in
                    let quote = lastQuotes[holding.ticker]
                    return PortfolioLine(holding: holding,
                                         position: positions[account.id + "|" + holding.ticker] ?? Position(),
                                         price: quote?.price, priceDate: quote?.date,
                                         history: quoteSeries[holding.ticker] ?? [],
                                         trades: trades.filter { $0.accountID == account.id && $0.ticker == holding.ticker }
                                            .sorted { $0.date > $1.date })
                }.sorted { ($0.value ?? 0) > ($1.value ?? 0) }
                let paid = balance(of: account)
                let cash = paid - Portfolio.netSpent(trades, accountID: account.id) + (cashAdjustments[account.id] ?? 0)
                return PortfolioAccount(account: account, lines: lines, cash: cash, paid: paid, cashAdjustment: adjustment)
            }
        }
    }

    /// Solde du compte à ce jour (opérations datées dans le futur exclues).
    func balance(of account: Account) -> Double {
        balancesToDate[account.id] ?? account.start
    }

    /// Ce que vaut le compte. Un placement suivi ligne par ligne vaut ses titres au dernier
    /// cours plus ses liquidités ; sinon la valeur saisie sur le compte ; sinon son solde.
    func worth(of account: Account) -> Double {
        if account.isInvestment {
            if let computed = portfolioValues[account.id] { return computed }
            if let value = account.value { return value }
        }
        return balance(of: account)
    }

    /// Vrai si la valeur du compte vient du portefeuille (titres et cours), faux si elle est saisie.
    func isValuedByPortfolio(_ account: Account) -> Bool { portfolioValues[account.id] != nil }

    /// Le patrimoine d'aujourd'hui, prêt à être relevé pour la semaine.
    var wealthPoint: WealthPoint {
        var values: [String: Double] = [:]
        for account in investmentAccounts { values[account.id] = worth(of: account) }
        return WealthPoint(week: Dates.monday(of: today), savedOn: today, worth: netWorth, accounts: values)
    }

    func bank(of account: Account) -> Bank? {
        guard let bankID = account.bankID else { return nil }
        return banks.first { $0.id == bankID }
    }

    func account(id: String) -> Account? {
        accounts.first { $0.id == id }
    }

    func accountName(_ id: String) -> String? {
        accountNames[id]
    }

    /// Comptes courants et espèces.
    var cashAccounts: [Account] { householdAccounts.filter { !$0.isInvestment && !$0.isSavings } }
    var savingsAccounts: [Account] { householdAccounts.filter { $0.isSavings } }
    var investmentAccounts: [Account] { householdAccounts.filter { $0.isInvestment } }

    func total(of list: [Account]) -> Double {
        list.reduce(0) { $0 + worth(of: $1) }
    }

    /// Liquidités + épargne + placements (hors biens et prêts, repris dans un prochain lot).
    var financialWorth: Double { total(of: householdAccounts) }

    /// Regroupe des opérations déjà triées par date décroissante, jour par jour.
    static func groupByDay(_ flows: [Flow]) -> [DayGroup] {
        var groups: [DayGroup] = []
        for flow in flows {
            if let last = groups.indices.last, groups[last].date == flow.date {
                groups[last].flows.append(flow)
            } else {
                groups.append(DayGroup(date: flow.date, flows: [flow]))
            }
        }
        return groups
    }
}
