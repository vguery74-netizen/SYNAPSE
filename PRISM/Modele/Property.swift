//
//  Property.swift
//  PRISM
//
//  Un bien et les prêts qui le financent. La propriété, les apports et la clé de
//  répartition se règlent au niveau du bien : la part d'équilibre se calcule sur
//  l'ensemble de ses prêts, pas prêt par prêt.
//

import Foundation

nonisolated struct Property: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    /// Valeur actuelle du bien.
    var value: Double?
    /// Coût total de l'acquisition : prix, frais de notaire, travaux financés.
    var price: Double?
    /// Bien acheté à deux.
    var isShared = false
    var coOwner: String?
    /// Ma part de propriété, en pourcentage.
    var ownership = 50.0
    var myDown = 0.0
    var otherDown = 0.0
    var shareMode: Loan.ShareMode = .balanced
    /// Ma part des prêts en pourcentage, en mode `custom`.
    var customShare = 50.0
    /// Compter dans le patrimoine ce que j'ai avancé au-delà de ma part (ou ce que je dois).
    var countsAdvance = false
    /// Règles de partage retenues en cas de revente.
    var saleRules = SaleRules()
    /// Bien déduit d'un prêt isolé, pas encore enregistré comme tel.
    var isImplicit = false

    static let sheet = "Properties"
    static let columns = ["id", "name", "data"]
    private static let implicitPrefix = "loan:"

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    /// Un prêt sans bien forme le sien, avec ce que le prêt savait déjà du partage.
    init(loan: Loan) {
        id = Property.implicitPrefix + loan.id
        name = loan.name
        value = loan.assetValue
        price = loan.details.price
        isShared = loan.details.isShared
        coOwner = loan.details.coOwner
        ownership = loan.details.ownership
        myDown = loan.details.myDown
        otherDown = loan.details.otherDown
        shareMode = loan.details.shareMode
        customShare = loan.details.customShare
        countsAdvance = loan.details.countsAdvance
        isImplicit = true
    }

    /// Identifiant du prêt dont ce bien implicite est tiré.
    var implicitLoanID: String? {
        isImplicit && id.hasPrefix(Property.implicitPrefix) ? String(id.dropFirst(Property.implicitPrefix.count)) : nil
    }

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text else { return nil }
        self.id = id
        self.name = record["name"]?.text ?? "Bien"
        guard let json = record["data"]?.unwrapped, case .object = json else { return }
        value = json["value"]?.number
        price = json["price"]?.number
        isShared = json["shared"]?.flag ?? false
        coOwner = json["coOwner"]?.text
        ownership = json["ownership"]?.number ?? 50
        myDown = json["myDown"]?.number ?? 0
        otherDown = json["otherDown"]?.number ?? 0
        shareMode = Loan.ShareMode(rawValue: json["shareMode"]?.text ?? "") ?? .balanced
        customShare = json["customShare"]?.number ?? 50
        countsAdvance = json["countsAdvance"]?.flag ?? false
        saleRules = SaleRules(json: json["sale"])
    }

    var values: [String: JSONValue] {
        var fields: [String: JSONValue] = [
            "shared": .bool(isShared), "ownership": .number(ownership), "myDown": .number(myDown), "otherDown": .number(otherDown),
            "shareMode": .string(shareMode.rawValue), "customShare": .number(customShare), "countsAdvance": .bool(countsAdvance),
            "sale": saleRules.json
        ]
        if let value { fields["value"] = .number(value) }
        if let price { fields["price"] = .number(price) }
        if let coOwner { fields["coOwner"] = .string(coOwner) }
        return ["name": .string(name), "data": .string(JSONValue.object(fields).jsonText)]
    }
}

/// Un bien à une date : ses prêts, et ce qui revient à chacun. Trois clés distinctes :
/// la propriété (l'acte), la dette (la clé des prêts), le paiement.
nonisolated struct PropertyReport: Identifiable, Sendable {
    /// Un prêt du bien, avec ma part.
    struct Item: Identifiable, Sendable {
        var loan: Loan
        var state: Loan.State
        /// Ma part de ce prêt, de 0 à 1.
        var share: Double
        /// Vrai si ce prêt a sa propre clé au lieu de suivre celle du bien.
        var hasOwnShare: Bool
        var debt: Double
        var payment: Double
        var insurance: Double

        var id: String { loan.id }
        var monthly: Double { payment + insurance }
    }

    var property: Property
    var items: [Item]
    /// Ma part de propriété, de 0 à 1.
    var ownership: Double
    /// Part d'équilibre des prêts qui suivent la clé du bien : ce qu'il me faut y emprunter pour
    /// que mon apport et mes parts de prêt financent exactement ma part du bien.
    var balancedShare: Double
    /// Ma part de l'ensemble des capitaux empruntés, toutes clés confondues.
    var overallShare: Double
    /// Coût de l'acquisition retenu, et ce que les apports et les prêts n'expliquent pas.
    var price: Double
    var financingGap: Double

    /// Totaux des prêts.
    var capital: Double
    var remaining: Double
    var payment: Double
    var insurance: Double
    var principalPaid: Double

    /// Ce qui me revient.
    var asset: Double
    var debt: Double
    var myPayment: Double
    var myInsurance: Double
    /// Ce que j'ai financé à ce jour (apport et capital remboursé), et ce que ma part de propriété appelait.
    var contributed: Double
    var fairContribution: Double
    /// Ce que j'aurai financé au terme des prêts, au-delà (ou en deçà) de ma part.
    var advanceAtEnd: Double

    var id: String { property.id }
    var value: Double { property.value ?? 0 }
    /// Avance à ce jour : positive si j'ai financé plus que ma part, négative si je dois.
    var advance: Double { contributed - fairContribution }
    var net: Double { asset - debt }
    var monthly: Double { myPayment + myInsurance }
    var total: Double { payment + insurance }

    private static func unit(_ percent: Double) -> Double { min(1, max(0, percent / 100)) }

    init(property: Property, loans: [Loan], today: String) {
        self.property = property
        let states: [Loan.State] = loans.map { $0.state(today: today) }
        let capital = loans.reduce(0) { $0 + $1.capital }
        let paid = states.reduce(0) { $0 + $1.principalPaid }
        let remaining = Loan.cents(states.reduce(0) { $0 + $1.remaining })
        let payment = Loan.cents(states.reduce(0) { $0 + $1.payment })
        let insurance = Loan.cents(states.reduce(0) { $0 + $1.insurance })
        self.capital = capital
        self.remaining = remaining
        self.payment = payment
        self.insurance = insurance
        self.principalPaid = Loan.cents(paid)

        guard property.isShared else {
            ownership = 1
            balancedShare = 1
            overallShare = 1
            price = property.price ?? (property.myDown + capital)
            financingGap = 0
            items = zip(loans, states).map { loan, state in
                Item(loan: loan, state: state, share: 1, hasOwnShare: false, debt: state.remaining,
                     payment: state.payment, insurance: state.insurance)
            }
            asset = property.value ?? 0
            debt = remaining
            myPayment = payment
            myInsurance = insurance
            contributed = Loan.cents(property.myDown + paid)
            fairContribution = contributed
            advanceAtEnd = 0
            return
        }

        let ownership = PropertyReport.unit(property.ownership)
        let financed = property.myDown + property.otherDown + capital
        let price = property.price ?? financed
        // Les prêts qui ont leur propre clé sont comptés d'abord ; l'équilibre se fait sur les autres.
        var fixedBorrowed = 0.0, freeCapital = 0.0
        for loan in loans {
            if let own = loan.details.shareOverride {
                fixedBorrowed += PropertyReport.unit(own) * loan.capital
            } else {
                freeCapital += loan.capital
            }
        }
        let balanced: Double = freeCapital > 0
            ? min(1, max(0, (ownership * price - property.myDown - fixedBorrowed) / freeCapital)) : 0
        let followed: Double = property.shareMode == .balanced ? balanced : PropertyReport.unit(property.customShare)

        var items: [Item] = []
        var borrowed = 0.0, repaid = 0.0
        for (loan, state) in zip(loans, states) {
            let own = loan.details.shareOverride
            let share: Double = own.map { PropertyReport.unit($0) } ?? followed
            borrowed += share * loan.capital
            repaid += share * state.principalPaid
            items.append(Item(loan: loan, state: state, share: share, hasOwnShare: own != nil,
                              debt: Loan.cents(share * state.remaining), payment: Loan.cents(share * state.payment),
                              insurance: loan.details.myInsurance ?? Loan.cents(share * state.insurance)))
        }
        self.items = items
        self.ownership = ownership
        self.balancedShare = balanced
        self.overallShare = capital > 0 ? borrowed / capital : followed
        self.price = price
        self.financingGap = Loan.cents(price - financed)
        self.asset = Loan.cents(ownership * (property.value ?? 0))
        self.debt = Loan.cents(items.reduce(0) { $0 + $1.debt })
        self.myPayment = Loan.cents(items.reduce(0) { $0 + $1.payment })
        self.myInsurance = Loan.cents(items.reduce(0) { $0 + $1.insurance })
        self.contributed = Loan.cents(property.myDown + repaid)
        self.fairContribution = Loan.cents(ownership * (property.myDown + property.otherDown + paid))
        self.advanceAtEnd = Loan.cents(property.myDown + borrowed - ownership * financed)
    }

    /// Ce que la vente du bien laisserait aujourd'hui, tous ses prêts remboursés.
    func sale(price: Double, costs: Double) -> Loan.Sale {
        var penalty = 0.0
        for item in items {
            penalty += Loan.penaltyCap(repaid: item.state.remaining, remaining: item.state.remaining, rate: item.loan.rate)
        }
        let net = Loan.cents(price - costs - remaining - penalty)
        let mine = Loan.cents(ownership * net)
        return Loan.Sale(price: price, costs: costs, remaining: remaining, penalty: Loan.cents(penalty), net: net,
                         byOwnership: mine, withAdvance: Loan.cents(mine + advance))
    }

    /// Le partage du prix de revente selon les règles choisies. Le prix rembourse d'abord la banque ;
    /// le reste se partage selon la propriété inscrite dans l'acte, puis les comptes entre
    /// propriétaires s'y ajoutent : ce que l'un a apporté ou remboursé au-delà de sa part.
    func settlement(price: Double, costs: Double, rules: SaleRules) -> SaleSettlement {
        let sale = self.sale(price: price, costs: costs)
        let net = sale.net
        guard property.isShared else {
            return SaleSettlement(sale: sale, deedMine: net, downBasis: 0, repaymentBasis: 0, downMine: 0, repaymentMine: 0,
                                  ratio: 1, isShort: false)
        }
        let deed = Loan.cents(ownership * net)
        let downs = property.myDown + property.otherDown
        // Ce que j'ai apporté au-delà de ma part des apports : la part de l'autre que j'ai financée (ou l'inverse).
        let downBasis = Loan.cents(property.myDown - ownership * downs)
        // Ce que j'ai remboursé au-delà de ma part de propriété, prêt par prêt.
        var repaid = 0.0
        for item in items {
            var paid = item.state.principalPaid
            if rules.countsInterest { paid += item.state.interestPaid + item.state.insurancePaid }
            repaid += (item.share - ownership) * paid
        }
        let repaymentBasis = Loan.cents(repaid)
        let ratio: Double = self.price > 0 ? price / self.price : 1

        var downMine = 0.0
        var isShort = false
        switch rules.down {
        case .none:
            downMine = 0
        case .recoverFirst:
            // Clause de reprise : chacun reprend son apport sur le prix disponible, le reste suit la propriété.
            if net > 0 && downs > 0 {
                let pool = min(net, downs)
                isShort = net < downs
                let mine = pool * property.myDown / downs + ownership * (net - pool)
                downMine = Loan.cents(mine - deed)
            }
        case .nominal, .revalued, .greater, .lesser:
            downMine = SaleRules.value(downBasis, ratio: ratio, rule: rules.down.valuation)
        }
        let repaymentMine = SaleRules.value(repaymentBasis, ratio: ratio, rule: rules.repayment)
        return SaleSettlement(sale: sale, deedMine: deed, downBasis: downBasis, repaymentBasis: repaymentBasis,
                              downMine: downMine, repaymentMine: repaymentMine, ratio: ratio, isShort: isShort)
    }

    /// Les biens enregistrés avec leurs prêts, puis un bien implicite par prêt isolé.
    static func all(properties: [Property], loans: [Loan], today: String) -> [PropertyReport] {
        let known = Set(properties.map { $0.id })
        var result: [PropertyReport] = properties.map { property in
            PropertyReport(property: property, loans: loans.filter { $0.details.propertyID == property.id }, today: today)
        }
        for loan in loans where !(loan.details.propertyID.map { known.contains($0) } ?? false) {
            result.append(PropertyReport(property: Property(loan: loan), loans: [loan], today: today))
        }
        return result
    }
}

/// Les règles de partage du prix en cas de revente. Elles dépendent de la situation des
/// propriétaires et de ce que disent l'acte ou leur convention ; PRISM les applique, il ne les choisit pas.
nonisolated struct SaleRules: Hashable, Sendable {
    /// La situation, qui propose des réglages usuels.
    enum Context: String, CaseIterable, Sendable {
        /// Partage strict selon l'acte, sans compte entre propriétaires.
        case deed
        /// Clause de reprise des apports dans l'acte ou une convention.
        case clause
        /// Concubins en indivision.
        case cohabiting
        /// Partenaires de PACS, séparation des patrimoines.
        case pacs
        /// Époux séparés de biens.
        case separation
        /// Époux en communauté, apport de fonds propres.
        case community
        /// Réglages choisis à la main.
        case custom
    }

    /// Comment une somme avancée est évaluée au jour de la vente.
    enum Valuation: String, CaseIterable, Sendable {
        /// Il n'en est pas tenu compte.
        case none
        /// Au montant versé (la dépense faite).
        case nominal
        /// En proportion de la valeur du bien (le profit subsistant) : montant × prix de vente ÷ coût d'acquisition.
        case revalued
        /// La plus forte des deux sommes.
        case greater
        /// La plus faible des deux sommes.
        case lesser
    }

    /// Le sort des apports.
    enum DownRule: String, CaseIterable, Sendable {
        case none
        /// Chacun reprend son apport sur le prix, au montant versé, avant tout partage.
        case recoverFirst
        case nominal
        case revalued
        case greater
        case lesser

        var valuation: Valuation {
            switch self {
            case .none, .recoverFirst: return .none
            case .nominal: return .nominal
            case .revalued: return .revalued
            case .greater: return .greater
            case .lesser: return .lesser
            }
        }
    }

    var context: Context = .deed
    var down: DownRule = .none
    /// Le sort des remboursements de prêt faits au-delà de sa part de propriété.
    var repayment: Valuation = .none
    /// Compter aussi les intérêts et l'assurance dans les remboursements.
    var countsInterest = false

    init() { }

    init(context: Context, down: DownRule, repayment: Valuation, countsInterest: Bool = false) {
        self.context = context
        self.down = down
        self.repayment = repayment
        self.countsInterest = countsInterest
    }

    /// Réglages usuels d'une situation. Une convention, l'acte ou un juge peuvent en décider autrement.
    static func preset(_ context: Context) -> SaleRules {
        switch context {
        case .deed: return SaleRules(context: context, down: .none, repayment: .none)
        case .clause: return SaleRules(context: context, down: .recoverFirst, repayment: .none)
        case .cohabiting: return SaleRules(context: context, down: .nominal, repayment: .greater)
        case .pacs: return SaleRules(context: context, down: .revalued, repayment: .greater)
        case .separation: return SaleRules(context: context, down: .greater, repayment: .none)
        case .community: return SaleRules(context: context, down: .revalued, repayment: .none)
        case .custom: return SaleRules(context: context, down: .none, repayment: .none)
        }
    }

    init(json: JSONValue?) {
        guard let json, case .object = json else { return }
        context = Context(rawValue: json["context"]?.text ?? "") ?? .deed
        down = DownRule(rawValue: json["down"]?.text ?? "") ?? .none
        repayment = Valuation(rawValue: json["repayment"]?.text ?? "") ?? .none
        countsInterest = json["interest"]?.flag ?? false
    }

    var json: JSONValue {
        .object(["context": .string(context.rawValue), "down": .string(down.rawValue),
                 "repayment": .string(repayment.rawValue), "interest": .bool(countsInterest)])
    }

    /// Valeur d'une avance au jour de la vente. Une avance négative est une dette : même règle, signe conservé.
    static func value(_ amount: Double, ratio: Double, rule: Valuation) -> Double {
        let revalued = amount * ratio
        switch rule {
        case .none: return 0
        case .nominal: return Loan.cents(amount)
        case .revalued: return Loan.cents(revalued)
        case .greater: return Loan.cents(abs(revalued) > abs(amount) ? revalued : amount)
        case .lesser: return Loan.cents(abs(revalued) < abs(amount) ? revalued : amount)
        }
    }
}

/// Ce que chacun reçoit à la revente.
nonisolated struct SaleSettlement: Sendable {
    var sale: Loan.Sale
    /// Ma part du prix net selon la propriété inscrite dans l'acte.
    var deedMine: Double
    /// Ce que j'ai apporté, puis remboursé, au-delà de ma part : les montants versés, avant évaluation.
    var downBasis: Double
    var repaymentBasis: Double
    /// Ce que les règles choisies m'ajoutent (ou me retirent) à ces deux titres.
    var downMine: Double
    var repaymentMine: Double
    /// Prix de vente ÷ coût d'acquisition : le coefficient du profit subsistant.
    var ratio: Double
    /// Vrai si le prix disponible ne couvre pas la reprise des apports.
    var isShort: Bool

    var net: Double { sale.net }
    var mine: Double { Loan.cents(deedMine + downMine + repaymentMine) }
    var other: Double { Loan.cents(net - mine) }
    var deedOther: Double { Loan.cents(net - deedMine) }
}
