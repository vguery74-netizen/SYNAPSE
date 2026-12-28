//
//  Sharing.swift
//  PRISM
//
//  La répartition des charges du couple, mois par mois. Les charges sont
//  rangées en blocs ; chaque bloc se partage au prorata des revenus, à 50/50,
//  à la charge d'un seul, en montants fixes par personne, ou de façon à
//  égaliser ce qu'il reste à chacun. Calcul repris de Balance.
//

import Foundation

nonisolated struct SharingData: Equatable, Sendable {
    struct Person: Equatable, Sendable {
        var name: String
        var income: Double
    }

    struct Line: Identifiable, Equatable, Sendable {
        var id: String
        var label: String
        var amount: Double
        /// Parts de chacun, en mode « montants fixes ».
        var first: Double
        var second: Double
        /// Qui paie : p1, p2 ou joint (compte commun).
        var account: String
        /// Catégorie de budget de cette charge, pour ventiler le versement au compte commun. nil : devinée d'après le libellé.
        var category: String? = nil
        var subcategory: String? = nil
    }

    struct Block: Identifiable, Equatable, Sendable {
        var id: String
        var name: String
        /// prorata, half, p1, p2, fixed ou equalize.
        var mode: String
        /// Prorata calculé sur les revenus bruts (vrai) ou après déductions (faux).
        var usesGrossIncome: Bool
        var lines: [Line]

        func amount(of line: Line) -> Double { mode == "fixed" ? line.first + line.second : line.amount }
    }

    var first = Person(name: "Personne 1", income: 0)
    var second = Person(name: "Personne 2", income: 0)
    var blocks: [Block] = []

    static let modes = ["prorata", "half", "p1", "p2", "fixed", "equalize"]

    init() { }

    init(json: JSONValue?) {
        guard let json else { return }
        first = Person(name: json["p1"]?["name"]?.text ?? "Personne 1", income: json["p1"]?["income"]?.number ?? 0)
        second = Person(name: json["p2"]?["name"]?.text ?? "Personne 2", income: json["p2"]?["income"]?.number ?? 0)
        blocks = (json["blocks"]?.items ?? []).enumerated().map { index, block in
            let mode = block["mode"]?.text ?? "prorata"
            return Block(
                id: block["id"]?.text ?? "b\(index)",
                name: block["name"]?.text ?? "Bloc",
                mode: SharingData.modes.contains(mode) ? mode : "prorata",
                usesGrossIncome: block["base"]?.text == "gross",
                lines: (block["lines"]?.items ?? []).enumerated().map { lineIndex, line in
                    let account = line["account"]?.text ?? "joint"
                    return Line(id: line["id"]?.text ?? "l\(index)_\(lineIndex)", label: line["label"]?.text ?? "",
                                amount: line["amount"]?.number ?? 0, first: line["a1"]?.number ?? 0,
                                second: line["a2"]?.number ?? 0,
                                account: ["p1", "p2", "joint"].contains(account) ? account : "joint",
                                category: line["cat"]?.text.flatMap { $0.isEmpty ? nil : $0 },
                                subcategory: line["sub"]?.text.flatMap { $0.isEmpty ? nil : $0 })
                })
        }
    }

    var json: JSONValue {
        .object([
            "p1": .object(["name": .string(first.name), "income": .number(first.income)]),
            "p2": .object(["name": .string(second.name), "income": .number(second.income)]),
            "blocks": .array(blocks.map { block -> JSONValue in
                JSONValue.object([
                    "id": .string(block.id), "name": .string(block.name), "mode": .string(block.mode),
                    "base": .string(block.usesGrossIncome ? "gross" : "net"),
                    "lines": .array(block.lines.map { line -> JSONValue in
                        var fields: [String: JSONValue] = ["id": .string(line.id), "label": .string(line.label), "amount": .number(line.amount),
                                                           "a1": .number(line.first), "a2": .number(line.second), "account": .string(line.account)]
                        if let category = line.category { fields["cat"] = .string(category) }
                        if let subcategory = line.subcategory { fields["sub"] = .string(subcategory) }
                        return JSONValue.object(fields)
                    })
                ])
            })
        ])
    }

    func modeLabel(_ mode: String) -> String {
        switch mode {
        case "half": return "50 / 50"
        case "p1": return "100 % " + first.name
        case "p2": return "100 % " + second.name
        case "fixed": return "Montants fixes par personne"
        case "equalize": return "Reste à vivre identique après le bloc"
        default: return "Prorata des revenus"
        }
    }

    func accountLabel(_ account: String) -> String {
        account == "p1" ? first.name : (account == "p2" ? second.name : "Compte commun")
    }
}

nonisolated struct SharingResult: Sendable {
    struct LineShare: Identifiable, Sendable {
        var line: SharingData.Line
        var amount: Double
        var first: Double
        var second: Double
        var id: String { line.id }
    }

    struct BlockShare: Identifiable, Sendable {
        var block: SharingData.Block
        var lines: [LineShare]
        var first: Double
        var second: Double
        /// Égalisation impossible : l'écart de revenus dépasse le montant du bloc.
        var isCapped: Bool
        var id: String { block.id }
        var total: Double { first + second }
    }

    var data: SharingData
    var blocks: [BlockShare]
    /// Total à la charge de chacun.
    var first: Double
    var second: Double
    /// Ce que chacun doit verser au compte commun.
    var firstToJoint: Double
    var secondToJoint: Double
    /// Positif : la personne 1 doit à la personne 2 ; négatif : l'inverse.
    var betweenPartners: Double
    /// Part de la personne 1 dans le prorata (sur les revenus après déductions).
    var firstKey: Double
    /// Faux revenu : prorata remplacé par 50/50.
    var isDegraded: Bool

    var total: Double { first + second }
    var firstLeft: Double { data.first.income - first }
    var secondLeft: Double { data.second.income - second }

    init(_ data: SharingData) {
        self.data = data
        let income1 = data.first.income, income2 = data.second.income
        var deducted1 = 0.0, deducted2 = 0.0
        for block in data.blocks where block.mode == "fixed" {
            for line in block.lines {
                deducted1 += line.first
                deducted2 += line.second
            }
        }
        func key(_ a: Double, _ b: Double) -> (first: Double, degraded: Bool) {
            a + b <= 0 ? (0.5, true) : (a / (a + b), false)
        }
        let netKey = key(income1 - deducted1, income2 - deducted2)
        let grossKey = key(income1, income2)
        self.firstKey = netKey.first

        var total1 = 0.0, total2 = 0.0
        var toJoint1 = 0.0, toJoint2 = 0.0, firstOwesSecond = 0.0, secondOwesFirst = 0.0
        var degraded = false
        // Ce qui reste à chacun décroît bloc après bloc : « égaliser » dépend donc de l'ordre.
        var left1 = income1, left2 = income2
        var shares: [BlockShare] = []
        for block in data.blocks {
            let amount = block.lines.reduce(0) { $0 + block.amount(of: $1) }
            var weight1 = 0.5
            var capped = false
            switch block.mode {
            case "p1": weight1 = 1
            case "p2": weight1 = 0
            case "half": weight1 = 0.5
            case "equalize":
                if amount > 0 {
                    var share = (left1 - left2 + amount) / 2
                    if share < 0 { share = 0; capped = true } else if share > amount { share = amount; capped = true }
                    weight1 = share / amount
                }
            default:
                let chosen = block.usesGrossIncome ? grossKey : netKey
                weight1 = chosen.first
                if chosen.degraded { degraded = true }
            }
            var block1 = 0.0, block2 = 0.0
            let lines = block.lines.map { line -> LineShare in
                let lineAmount = block.amount(of: line)
                let part1 = block.mode == "fixed" ? line.first : lineAmount * weight1
                let part2 = block.mode == "fixed" ? line.second : lineAmount * (1 - weight1)
                block1 += part1
                block2 += part2
                switch line.account {
                case "joint":
                    toJoint1 += part1
                    toJoint2 += part2
                case "p1":
                    secondOwesFirst += part2
                default:
                    firstOwesSecond += part1
                }
                return LineShare(line: line, amount: lineAmount, first: part1, second: part2)
            }
            total1 += block1
            total2 += block2
            left1 -= block1
            left2 -= block2
            shares.append(BlockShare(block: block, lines: lines, first: block1, second: block2, isCapped: capped))
        }
        self.blocks = shares
        self.first = total1
        self.second = total2
        self.firstToJoint = toJoint1
        self.secondToJoint = toJoint2
        self.betweenPartners = firstOwesSecond - secondOwesFirst
        self.isDegraded = degraded
    }
}

/// Proposition de reprendre, dans la répartition, le net de la dernière fiche de paie.
/// Elle n'est jamais appliquée d'office : on l'accepte ou on la refuse dans l'écran.
nonisolated struct SharingIncomeProposal: Equatable, Sendable {
    var payslipID: String
    /// Mois de la fiche, « aaaa-mm ».
    var payslipMonth: String
    var amount: Double
    /// Revenu actuellement retenu pour la première personne.
    var current: Double

    /// Ce qu'on retient d'un refus : la même fiche au même montant ne sera plus proposée.
    var key: String { payslipID + "|" + Formats.editable(amount) }

    static let metaKey = "sharingPayslipSeen"

    /// `dismissed` : clé de la dernière proposition refusée. Rien n'est proposé pour un mois passé.
    static func make(month: String, currentMonth: String, income: Double, payslips: [Payslip], dismissed: String?) -> SharingIncomeProposal? {
        guard month >= currentMonth else { return nil }
        guard let latest = payslips.filter({ $0.month <= month && $0.net > 0 }).max(by: { $0.month < $1.month }) else { return nil }
        let proposal = SharingIncomeProposal(payslipID: latest.id, payslipMonth: latest.month, amount: latest.net, current: income)
        if abs(latest.net - income) < 0.5 || proposal.key == dismissed { return nil }
        return proposal
    }
}
