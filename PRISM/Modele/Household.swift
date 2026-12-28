//
//  Household.swift
//  PRISM
//
//  Le foyer fiscal : fiches de paie, revenus déclarés, estimation de l'impôt
//  sur le revenu et dépenses déclarables. Barème et règles repris de Balance
//  (barème 2026 sur les revenus 2025) : une estimation indicative, pas un
//  calcul opposable.
//

import Foundation

nonisolated struct Payslip: Identifiable, Hashable, Sendable {
    var id: String
    /// « aaaa-mm ».
    var month: String
    var label: String?
    var gross: Double
    var net: Double
    var taxable: Double
    /// Prélèvement à la source.
    var withheld: Double
    var note: String?

    init(id: String, month: String, label: String? = nil, gross: Double = 0, net: Double = 0,
         taxable: Double = 0, withheld: Double = 0, note: String? = nil) {
        self.id = id
        self.month = month
        self.label = label
        self.gross = gross
        self.net = net
        self.taxable = taxable
        self.withheld = withheld
        self.note = note
    }

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text, let month = record["month"]?.text else { return nil }
        self.id = id
        self.month = String(month.prefix(7))
        self.label = record["label"]?.text
        self.gross = record["brut"]?.number ?? 0
        self.net = record["net"]?.number ?? 0
        self.taxable = record["netImposable"]?.number ?? 0
        self.withheld = record["prelevement"]?.number ?? 0
        self.note = record["note"]?.text
    }

    static let columns = ["id", "month", "label", "brut", "net", "netImposable", "prelevement", "note"]

    var values: [String: JSONValue] {
        ["month": .string(month), "label": label.map { .string($0) } ?? .null, "brut": .number(gross),
         "net": .number(net), "netImposable": .number(taxable), "prelevement": .number(withheld),
         "note": note.map { .string($0) } ?? .null]
    }
}

/// Ce qu'une fiche de paie reporte ailleurs dans PRISM au moment de l'enregistrement.
nonisolated struct PayslipPosting: Equatable, Sendable {
    /// Crée l'opération de salaire, ou met à jour celle déjà liée à la fiche.
    var createsOperation: Bool
    /// Jour du versement, « aaaa-mm-jj ».
    var date: String
    var accountID: String
    /// Aligne le revenu récurrent « Salaire » sur le net à payer : le budget en tire son revenu attendu.
    var updatesRecurrence: Bool
}

nonisolated struct TaxHousehold: Equatable, Sendable {
    var isCouple = false
    var children = 0
    /// Nombre de parts saisi à la main ; nil = calculé.
    var manualParts: Double?
    /// Revenu et prélèvement du conjoint portés par le foyer (ancien modèle).
    var spouseIncome = 0.0
    var spouseWithheld = 0.0
    var declarantName: String?
    var spouseName: String?
    /// Pour l'emploi à domicile : enfants de moins de 6 ans, membres de plus de 65 ans, invalidité.
    var childrenUnderSix = 0
    var over65 = 0
    var isDisabled = false

    init() { }

    init(json: JSONValue?) {
        guard let json else { return }
        self.isCouple = json["statut"]?.text == "couple"
        self.children = max(0, Int(json["enfants"]?.number ?? 0))
        if let parts = json["parts"]?.number, parts > 0 { self.manualParts = parts }
        self.spouseIncome = json["conjointRevenu"]?.number ?? 0
        self.spouseWithheld = json["conjointPrelevement"]?.number ?? 0
        self.declarantName = json["nomDeclarant"]?.text
        self.spouseName = json["nomConjoint"]?.text
        self.childrenUnderSix = max(0, Int(json["enfants6"]?.number ?? 0))
        self.over65 = max(0, Int(json["plus65"]?.number ?? 0))
        self.isDisabled = json["invalidite"]?.flag ?? false
    }

    /// Parts calculées : 1 ou 2, une demi-part pour chacun des deux premiers enfants, une part ensuite.
    var automaticParts: Double {
        let base = isCouple ? 2.0 : 1.0
        let extra = children <= 2 ? Double(children) * 0.5 : 1 + Double(children - 2)
        return base + extra
    }

    var parts: Double { manualParts ?? automaticParts }
    var firstName: String { declarantName ?? "Moi" }
    var secondName: String { spouseName ?? "Conjoint" }
}

nonisolated struct TaxEstimate: Sendable {
    /// Revenu imposable après abattement de 10 %.
    var taxableIncome: Double
    var allowance: Double
    var parts: Double
    var quotient: Double
    var isCapped: Bool
    var beforeRelief: Double
    /// Décote.
    var relief: Double
    var tax: Double
    var marginalRate: Double
    var averageRate: Double
}

nonisolated enum IncomeTax {
    /// Tranches par part : (de, à, taux).
    static let brackets: [(Double, Double, Double)] = [
        (0, 11_600, 0), (11_600, 29_579, 0.11), (29_579, 84_577, 0.30),
        (84_577, 181_917, 0.41), (181_917, .infinity, 0.45)
    ]
    static let allowanceRate = 0.10
    static let allowanceMinimum = 509.0
    static let allowanceMaximum = 14_555.0
    /// Plafond de l'avantage par demi-part supplémentaire.
    static let halfPartCap = 1_807.0
    static let reliefRate = 0.4525
    static let reliefSingle = 897.0
    static let reliefCouple = 1_483.0

    static func scale(_ quotient: Double) -> Double {
        var tax = 0.0
        for (low, high, rate) in brackets where quotient > low {
            tax += (min(quotient, high) - low) * rate
        }
        return tax
    }

    static func marginalRate(_ quotient: Double) -> Double {
        for (low, _, rate) in brackets.reversed() where quotient > low {
            return rate
        }
        return 0
    }

    /// Abattement de 10 % pour frais professionnels, par personne.
    static func allowance(_ income: Double) -> Double {
        guard income > 0 else { return 0 }
        let amount = max(min(income * allowanceRate, allowanceMaximum), allowanceMinimum)
        return min(amount, income)
    }

    /// Impôt estimé à partir des nets imposables annuels de chacun.
    static func estimate(declarant: Double, spouse: Double, household: TaxHousehold) -> TaxEstimate {
        let second = household.isCouple ? spouse : 0
        let allowance = IncomeTax.allowance(declarant) + IncomeTax.allowance(second)
        let income = max(0, declarant + second - allowance)
        let parts = household.parts
        let baseParts = household.isCouple ? 2.0 : 1.0
        let full = scale(income / parts) * parts
        let base = scale(income / baseParts) * baseParts
        let cap = halfPartCap * max(0, (parts - baseParts) / 0.5)
        let isCapped = base - full > cap + 0.001
        let beforeRelief = max(0, isCapped ? base - cap : full)
        let fixed = household.isCouple ? reliefCouple : reliefSingle
        var relief = beforeRelief > 0 ? max(0, fixed - reliefRate * beforeRelief) : 0
        relief = min(relief, beforeRelief)
        let tax = max(0, beforeRelief - relief)
        return TaxEstimate(taxableIncome: income, allowance: allowance, parts: parts,
                           quotient: parts > 0 ? income / parts : 0, isCapped: isCapped,
                           beforeRelief: beforeRelief, relief: relief, tax: tax,
                           marginalRate: marginalRate(income / parts), averageRate: income > 0 ? tax / income : 0)
    }
}

/// Une case de la déclaration, pour les dépenses étiquetées.
nonisolated struct TaxCase: Sendable {
    enum Kind: Sendable { case credit, reduction, deduction }

    var code: String
    var label: String
    var kind: Kind
    var rate: Double
    var cap: Double?
    var note: String

    static let all: [TaxCase] = [
        TaxCase(code: "7UD", label: "Dons — aide aux personnes en difficulté", kind: .reduction, rate: 0.75, cap: 1000,
                note: "75 % jusqu'au plafond, puis 66 % au-delà (reporté en 7UF)."),
        TaxCase(code: "7UF", label: "Dons — organismes d'intérêt général", kind: .reduction, rate: 0.66, cap: nil,
                note: "66 %, retenus dans la limite de 20 % du revenu imposable."),
        TaxCase(code: "7DB", label: "Emploi à domicile", kind: .credit, rate: 0.50, cap: 12_000,
                note: "50 %, plafond majoré selon la composition du foyer."),
        TaxCase(code: "7GA", label: "Garde d'enfant de moins de 6 ans", kind: .credit, rate: 0.50, cap: 3_500,
                note: "50 %, plafond par enfant."),
        TaxCase(code: "7AC", label: "Cotisations syndicales", kind: .credit, rate: 0.66, cap: nil,
                note: "66 %, dans la limite de 1 % du revenu brut."),
        TaxCase(code: "7CB", label: "Frais de scolarité", kind: .reduction, rate: 1, cap: nil,
                note: "Montant forfaitaire selon le niveau, pas un pourcentage de la dépense."),
        TaxCase(code: "6GI", label: "Pension alimentaire versée", kind: .deduction, rate: 0, cap: nil,
                note: "Déduite du revenu imposable, pas de l'impôt."),
        TaxCase(code: "6DD", label: "Autre charge déductible du revenu", kind: .deduction, rate: 0, cap: nil,
                note: "Vient en déduction du revenu global.")
    ]

    static func find(_ code: String) -> TaxCase? { all.first { $0.code == code } }
}

nonisolated struct TaxCaseTotal: Identifiable, Sendable {
    var definition: TaxCase
    var total: Double
    var count: Int

    var id: String { definition.code }
    /// Montant retenu, après plafond.
    var retained: Double { definition.cap.map { min(total, $0) } ?? total }
    var isCapped: Bool { definition.cap.map { total > $0 } ?? false }
    /// Gain d'impôt estimé (nul pour une déduction du revenu).
    var gain: Double { definition.kind == .deduction ? 0 : retained * definition.rate }
}

/// Paie et impôt d'une année.
nonisolated struct TaxYearReport: Sendable {
    var year: String
    var household: TaxHousehold
    /// Fiches de l'année, par mois.
    var payslips: [Payslip]
    var monthCount: Int
    var netTotal: Double
    var taxableTotal: Double
    var withheldTotal: Double
    /// Nets imposables et prélèvements retenus pour chacun, et leur origine.
    var declarantTaxable: Double
    var declarantWithheld: Double
    var declarantSource: String
    var spouseTaxable: Double
    var spouseWithheld: Double
    var spouseSource: String
    var estimate: TaxEstimate
    var cases: [TaxCaseTotal]

    /// Net imposable des fiches, projeté sur douze mois.
    var projectedTaxable: Double { monthCount > 0 ? taxableTotal / Double(monthCount) * 12 : 0 }
    var projectedWithheld: Double { monthCount > 0 ? withheldTotal / Double(monthCount) * 12 : 0 }
    /// Prélevé sur l'année, conjoint compris.
    var withheldYear: Double { projectedWithheld + (household.isCouple ? spouseWithheld : 0) }
    /// Positif : trop prélevé (remboursement probable). Négatif : complément probable.
    var balance: Double { withheldYear - estimate.tax }
    var monthsLeft: Int { max(0, 12 - monthCount) }
    var credits: Double { cases.filter { $0.definition.kind == .credit }.reduce(0) { $0 + $1.gain } }
    var reductions: Double { cases.filter { $0.definition.kind == .reduction }.reduce(0) { $0 + $1.gain } }
    var deductions: Double { cases.filter { $0.definition.kind == .deduction }.reduce(0) { $0 + $1.retained } }

    init(year: String, household: TaxHousehold, payslips all: [Payslip], declared: JSONValue?, flows: [Flow]) {
        self.year = year
        self.household = household
        let slips = all.filter { $0.month.prefix(4) == year }.sorted { $0.month < $1.month }
        self.payslips = slips
        let months = Set(slips.map { $0.month }).count
        self.monthCount = months
        self.netTotal = slips.reduce(0) { $0 + $1.net }
        let taxable = slips.reduce(0) { $0 + $1.taxable }
        let withheld = slips.reduce(0) { $0 + $1.withheld }
        self.taxableTotal = taxable
        self.withheldTotal = withheld
        let projected = months > 0 ? taxable / Double(months) * 12 : 0
        let projectedWithheld = months > 0 ? withheld / Double(months) * 12 : 0

        // Une valeur saisie au registre fait foi ; sinon, les fiches pour le déclarant et le foyer pour le conjoint.
        let first = declared?["p1"], second = declared?["p2"]
        self.declarantTaxable = first?["netImposable"]?.number ?? projected
        self.declarantWithheld = first?["prelevement"]?.number ?? projectedWithheld
        self.declarantSource = first?["netImposable"]?.number != nil ? "saisi" : (months > 0 ? "fiches (\(months) mois)" : "aucune donnée")
        self.spouseTaxable = second?["netImposable"]?.number ?? household.spouseIncome
        self.spouseWithheld = second?["prelevement"]?.number ?? household.spouseWithheld
        self.spouseSource = second?["netImposable"]?.number != nil ? "saisi" : (household.spouseIncome > 0 ? "foyer fiscal" : "aucune donnée")

        // Comme Balance : l'estimation part des fiches projetées pour le déclarant, du registre pour le conjoint.
        self.estimate = IncomeTax.estimate(declarant: projected, spouse: spouseTaxable, household: household)

        var totals: [String: (total: Double, count: Int)] = [:]
        for flow in flows where flow.date.prefix(4) == year {
            guard let code = flow.extra["tax"]?.text else { continue }
            // Un remboursement reçu vient en diminution de la dépense déclarable.
            totals[code, default: (0, 0)].total += flow.isIncome ? -flow.amount : flow.amount
            totals[code, default: (0, 0)].count += 1
        }
        self.cases = totals.keys.sorted().compactMap { code in
            guard let definition = TaxCase.find(code), let entry = totals[code] else { return nil }
            return TaxCaseTotal(definition: definition, total: entry.total, count: entry.count)
        }
    }
}
