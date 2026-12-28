//
//  Wealth.swift
//  PRISM
//
//  Patrimoine net et réserve de sécurité. Mêmes règles que Balance :
//    · patrimoine net = comptes + biens financés − capital restant dû ;
//    · réserve = épargne disponible ÷ dépenses mensuelles moyennes, l'épargne
//      affectée à d'autres objectifs étant retirée.
//

import Foundation

nonisolated struct NetWorth: Sendable {
    var cash: Double
    var savings: Double
    var investments: Double
    /// Valeur des biens financés par un prêt.
    var assets: Double
    /// Capital restant dû.
    var debts: Double

    var financial: Double { cash + savings + investments }
    var total: Double { financial + assets - debts }
}

/// Relevé hebdomadaire du patrimoine : un point par semaine, repéré par son lundi.
/// Tant que la semaine dure, le point est remis à jour une fois par jour.
nonisolated struct WealthPoint: Identifiable, Equatable, Sendable {
    /// Lundi de la semaine, « aaaa-mm-jj ».
    var week: String
    /// Jour du dernier relevé de la semaine.
    var savedOn: String
    var cash: Double
    var savings: Double
    var investments: Double
    var assets: Double
    var debts: Double
    /// Valeur de chaque compte de placement ce jour-là.
    var accounts: [String: Double]

    var id: String { week }
    var net: Double { cash + savings + investments + assets - debts }

    /// Le même relevé, sans certains comptes : leur solde à cette date, ou leur valeur relevée pour un placement.
    func without(_ hidden: Set<String>, of database: Database) -> WealthPoint {
        var copy = self
        for account in database.accounts where hidden.contains(account.id) {
            if account.isInvestment {
                copy.investments -= accounts[account.id] ?? 0
                copy.accounts[account.id] = nil
            } else {
                let balance = database.flows.reduce(account.start) { $0 + ($1.accountID == account.id && $1.date <= savedOn ? $1.signedAmount : 0) }
                if account.isSavings { copy.savings -= balance } else { copy.cash -= balance }
            }
        }
        return copy
    }

    static let sheet = "WealthHistory"
    static let columns = ["id", "savedOn", "cash", "savings", "investments", "assets", "debts", "accounts"]

    init(week: String, savedOn: String, worth: NetWorth, accounts: [String: Double]) {
        self.week = week
        self.savedOn = savedOn
        self.cash = worth.cash
        self.savings = worth.savings
        self.investments = worth.investments
        self.assets = worth.assets
        self.debts = worth.debts
        self.accounts = accounts
    }

    init?(record: [String: JSONValue]) {
        guard let week = record["id"]?.text else { return nil }
        self.week = week
        self.savedOn = record["savedOn"]?.text ?? week
        self.cash = record["cash"]?.number ?? 0
        self.savings = record["savings"]?.number ?? 0
        self.investments = record["investments"]?.number ?? 0
        self.assets = record["assets"]?.number ?? 0
        self.debts = record["debts"]?.number ?? 0
        var values: [String: Double] = [:]
        if let text = record["accounts"]?.text, let data = text.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            values = decoded
        }
        self.accounts = values
    }

    var values: [String: JSONValue] {
        var fields: [String: JSONValue] = [:]
        for (id, value) in accounts { fields[id] = .number(value) }
        return ["savedOn": .string(savedOn), "cash": .number(cash), "savings": .number(savings),
                "investments": .number(investments), "assets": .number(assets), "debts": .number(debts),
                "accounts": .string(JSONValue.object(fields).jsonText)]
    }
}

nonisolated struct ReserveConfig: Equatable, Sendable {
    /// Nombre de mois complets servant à la moyenne des dépenses : 3, 6 ou 12.
    var months = 6
    /// Cible, en mois de dépenses.
    var target = 6
    /// Compter aussi les comptes courants.
    var includesCash = false
    /// Objectifs qui constituent la réserve ; nil = reconnus à leur nom.
    var goalIDs: [String]?

    init() { }

    init(json: JSONValue?) {
        guard case .object(let fields)? = json else { return }
        let months = Int(fields["months"]?.number ?? 6)
        self.months = [3, 6, 12].contains(months) ? months : 6
        let target = Int(fields["target"]?.number ?? 6)
        self.target = target > 0 ? target : 6
        self.includesCash = fields["cash"]?.flag ?? false
        if case .array(let ids)? = fields["goals"] {
            self.goalIDs = ids.compactMap { $0.text }
        }
    }
}

nonisolated struct Reserve: Sendable {
    var config: ReserveConfig
    /// Épargne comptée dans la réserve.
    var available: Double
    var savings: Double
    /// Affecté à d'autres objectifs, donc retiré.
    var allocatedElsewhere: Double
    var linkedGoals: [Goal]
    /// Dépenses mensuelles moyennes, et nombre de mois complets utilisés.
    var averageExpenses: Double
    var monthsUsed: Int
    var fixedCharges: Double
    /// Part des revenus non dépensée sur les 12 derniers mois complets.
    var savingsRate: Double?

    /// Nombre de mois de dépenses couverts ; nil sans historique.
    var coverage: Double? { averageExpenses > 0 ? available / averageExpenses : nil }
    var coverageWithFixedChargesOnly: Double? { fixedCharges > 0 ? available / fixedCharges : nil }
    var needed: Double { averageExpenses * Double(config.target) }
    /// Ce qui manque pour atteindre la cible (négatif : excédent).
    var gap: Double { needed - available }

    static func isLinkedByName(_ goal: Goal) -> Bool {
        let name = goal.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return ["matelas", "securite", "precaution", "urgence", "imprevu", "secours"].contains { name.contains($0) }
    }

    init(config: ReserveConfig, accounts: [Account], flows: [Flow], goals: [Goal], recurrences: [Recurrence], today: String) {
        self.config = config
        let current = Dates.month(of: today)
        var balances: [String: Double] = [:]
        var kinds: [String: Account] = [:]
        for account in accounts where !account.isInvestment {
            balances[account.id] = account.start
            kinds[account.id] = account
        }
        var expenses: [String: Double] = [:]
        var income: [String: Double] = [:]
        var first: String?
        for flow in flows {
            guard balances[flow.accountID] != nil else { continue }
            if flow.date <= today {
                balances[flow.accountID, default: 0] += flow.signedAmount
            }
            if flow.isTransfer { continue }
            let month = Dates.month(of: flow.date)
            if first == nil || month < (first ?? month) { first = month }
            if !flow.isIncome {
                expenses[month, default: 0] += flow.amount
            } else if PeriodSummary.isRefund(flow) {
                expenses[month, default: 0] -= flow.amount
            } else {
                income[month, default: 0] += flow.amount
            }
        }

        // Objectifs liés : leur montant reste compté ; celui des autres est retiré, compte par compte.
        var linked: [Goal] = []
        var elsewhere: [String: Double] = [:]
        for goal in goals {
            guard let accountID = goal.accountID, kinds[accountID]?.isSavings == true else { continue }
            let isLinked = config.goalIDs.map { $0.contains(goal.id) } ?? Reserve.isLinkedByName(goal)
            if isLinked {
                linked.append(goal)
            } else {
                elsewhere[accountID, default: 0] += goal.saved
            }
        }
        var savings = 0.0
        var allocated = 0.0
        var cash = 0.0
        for (id, account) in kinds {
            let balance = balances[id] ?? 0
            if account.isSavings {
                savings += max(0, balance)
                allocated += max(0, min(balance, elsewhere[id] ?? 0))
            } else if account.type != "Espèces" {
                cash += max(0, balance)
            }
        }
        self.savings = savings
        self.allocatedElsewhere = allocated
        self.linkedGoals = linked
        self.available = savings - allocated + (config.includesCash ? cash : 0)

        // Mois complets, du plus récent au plus ancien, sans remonter avant la première opération.
        var used = 0
        var sum = 0.0
        if let first {
            for back in 1...max(1, config.months) {
                let month = Dates.addMonths(current, -back)
                if month < first { break }
                used += 1
                sum += max(0, expenses[month] ?? 0)
            }
        }
        self.monthsUsed = used
        self.averageExpenses = used > 0 ? sum / Double(used) : 0

        self.fixedCharges = recurrences
            .filter { $0.kind == .expense && $0.isActive(in: current) }
            .reduce(0) { $0 + $1.monthlyAmount }

        var totalIncome = 0.0
        var totalExpenses = 0.0
        if let first {
            for back in 1...12 {
                let month = Dates.addMonths(current, -back)
                if month < first { continue }
                totalIncome += income[month] ?? 0
                totalExpenses += max(0, expenses[month] ?? 0)
            }
        }
        self.savingsRate = totalIncome > 0 ? (totalIncome - totalExpenses) / totalIncome : nil
    }
}
