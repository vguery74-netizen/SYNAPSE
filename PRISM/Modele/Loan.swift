//
//  Loan.swift
//  PRISM
//
//  Les prêts, avec leur tableau d'amortissement au centime : annuité constante
//  ou paliers, différé, assurance sur le capital initial ou restant, changements
//  de taux et remboursements anticipés. Les colonnes de Balance sont conservées ;
//  ce que PRISM ajoute est rangé dans la colonne « plus ».
//

import Foundation

nonisolated struct Loan: Identifiable, Hashable, Sendable {
    /// Un palier : `count` mensualités de `payment` euros (hors assurance).
    struct Step: Hashable, Sendable {
        var count: Int
        var payment: Double
    }

    /// Comment l'assurance est calculée.
    enum InsuranceKind: String, CaseIterable, Sendable {
        /// Montant fixe par mois.
        case fixed
        /// Pourcentage annuel du capital emprunté : cotisation constante.
        case initial
        /// Pourcentage annuel du capital restant dû : cotisation dégressive.
        case remaining
    }

    enum DeferKind: String, CaseIterable, Sendable {
        case none
        /// Différé partiel : seuls les intérêts sont payés.
        case partial
        /// Différé total : rien n'est payé, les intérêts s'ajoutent au capital.
        case total
    }

    /// Ce qui modifie le prêt en cours de route.
    struct Event: Identifiable, Hashable, Sendable {
        enum Kind: String, Sendable {
            /// Remboursement anticipé de `amount` euros, juste après l'échéance du mois.
            case early
            /// Nouveau taux de `amount` pour cent, à partir de l'échéance du mois.
            case rate
        }
        enum Mode: String, CaseIterable, Sendable {
            /// La mensualité est conservée, la durée raccourcit.
            case shorten
            /// La durée est conservée, la mensualité baisse.
            case lower
        }

        var id: String
        /// « aaaa-mm ».
        var month: String
        var kind: Kind
        var amount: Double
        var mode: Mode = .shorten
        /// Indemnité payée pour un remboursement anticipé.
        var penalty: Double = 0
    }

    /// Clé de répartition de la dette entre les deux emprunteurs.
    enum ShareMode: String, CaseIterable, Sendable {
        /// Part d'équilibre : chacun emprunte ce qui manque à son apport pour financer sa part du bien.
        case balanced
        /// Clé saisie, convenue entre les emprunteurs.
        case custom
    }

    /// Ce que PRISM ajoute aux colonnes de Balance.
    struct Details: Hashable, Sendable {
        /// Jour du prélèvement dans le mois ; sans lui, l'échéance compte dès le 1er.
        var paymentDay: Int?
        var insuranceKind: InsuranceKind = .fixed
        /// Taux annuel d'assurance, en pourcentage (modes `initial` et `remaining`).
        var insuranceRate = 0.0
        /// Frais de dossier.
        var fees = 0.0
        /// Garantie : caution ou hypothèque.
        var guarantee = 0.0
        var deferKind: DeferKind = .none
        var deferMonths = 0
        var events: [Event] = []

        /// Prêt porté à deux.
        var isShared = false
        var coOwner: String?
        /// Coût total de l'acquisition : prix, frais de notaire, travaux financés.
        var price: Double?
        /// Ma part de propriété, en pourcentage.
        var ownership = 50.0
        var myDown = 0.0
        var otherDown = 0.0
        var shareMode: ShareMode = .balanced
        /// Ma part du prêt en pourcentage, en mode `custom`.
        var customShare = 50.0
        /// Ma cotisation d'assurance par mois, si elle ne suit pas ma part du prêt.
        var myInsurance: Double?
        /// Compter dans le patrimoine ce que j'ai avancé au-delà de ma part (ou ce que je dois).
        var countsAdvance = false
        /// Charge fixe qui porte ce que je paie réellement.
        var recurrenceID: String?
        /// Bien que ce prêt finance. Le partage se règle alors au niveau du bien.
        var propertyID: String?
        /// Ma part de ce prêt en pourcentage, quand il ne suit pas la clé du bien.
        var shareOverride: Double?

        init() { }

        init(json: JSONValue?) {
            guard let json = json?.unwrapped, case .object = json else { return }
            if let day = json["day"]?.number { paymentDay = min(31, max(1, Int(day.rounded()))) }
            insuranceKind = InsuranceKind(rawValue: json["insKind"]?.text ?? "") ?? .fixed
            insuranceRate = json["insRate"]?.number ?? 0
            fees = json["fees"]?.number ?? 0
            guarantee = json["guarantee"]?.number ?? 0
            deferKind = DeferKind(rawValue: json["defer"]?.text ?? "") ?? .none
            deferMonths = max(0, Int((json["deferMonths"]?.number ?? 0).rounded()))
            events = (json["events"]?.items ?? []).enumerated().compactMap { index, item in
                guard let month = item["month"]?.text, let kind = Event.Kind(rawValue: item["kind"]?.text ?? "") else { return nil }
                return Event(id: item["id"]?.text ?? "e\(index)", month: String(month.prefix(7)), kind: kind,
                             amount: item["amount"]?.number ?? 0, mode: Event.Mode(rawValue: item["mode"]?.text ?? "") ?? .shorten,
                             penalty: item["penalty"]?.number ?? 0)
            }.sorted { $0.month < $1.month }
            isShared = json["shared"]?.flag ?? false
            coOwner = json["coOwner"]?.text
            price = json["price"]?.number
            ownership = json["ownership"]?.number ?? 50
            myDown = json["myDown"]?.number ?? 0
            otherDown = json["otherDown"]?.number ?? 0
            shareMode = ShareMode(rawValue: json["shareMode"]?.text ?? "") ?? .balanced
            customShare = json["customShare"]?.number ?? 50
            myInsurance = json["myInsurance"]?.number
            countsAdvance = json["countsAdvance"]?.flag ?? false
            recurrenceID = json["rec"]?.text
            propertyID = json["property"]?.text
            shareOverride = json["shareOverride"]?.number
        }

        var json: JSONValue {
            var fields: [String: JSONValue] = [
                "insKind": .string(insuranceKind.rawValue), "insRate": .number(insuranceRate),
                "fees": .number(fees), "guarantee": .number(guarantee),
                "defer": .string(deferKind.rawValue), "deferMonths": .number(Double(deferMonths)),
                "shared": .bool(isShared), "ownership": .number(ownership),
                "myDown": .number(myDown), "otherDown": .number(otherDown),
                "shareMode": .string(shareMode.rawValue), "customShare": .number(customShare),
                "countsAdvance": .bool(countsAdvance)
            ]
            if let paymentDay { fields["day"] = .number(Double(paymentDay)) }
            if let coOwner { fields["coOwner"] = .string(coOwner) }
            if let price { fields["price"] = .number(price) }
            if let myInsurance { fields["myInsurance"] = .number(myInsurance) }
            if let recurrenceID { fields["rec"] = .string(recurrenceID) }
            if let propertyID { fields["property"] = .string(propertyID) }
            if let shareOverride { fields["shareOverride"] = .number(shareOverride) }
            fields["events"] = .array(events.map { event in
                .object(["id": .string(event.id), "month": .string(event.month), "kind": .string(event.kind.rawValue),
                         "amount": .number(event.amount), "mode": .string(event.mode.rawValue), "penalty": .number(event.penalty)])
            })
            return .object(fields)
        }
    }

    var id: String
    var name: String
    var bankID: String?
    var capital: Double
    /// Taux annuel, en pourcentage.
    var rate: Double
    /// Durée totale en mois, différé compris.
    var months: Int
    /// Mois de la première échéance, « aaaa-mm ».
    var start: String?
    /// Assurance, en euros par mois (mode `fixed`).
    var insurance: Double
    /// Valeur actuelle du bien financé.
    var assetValue: Double?
    var steps: [Step]
    var details: Details

    static let columns = ["id", "name", "bank", "capital", "taux", "duree", "start", "assurance", "assetValue", "steps", "plus"]

    init(id: String, name: String, bankID: String? = nil, capital: Double, rate: Double, months: Int, start: String?,
         insurance: Double = 0, assetValue: Double? = nil, steps: [Step] = [], details: Details = Details()) {
        self.id = id
        self.name = name
        self.bankID = bankID
        self.capital = capital
        self.rate = rate
        self.months = max(0, months)
        self.start = start
        self.insurance = insurance
        self.assetValue = assetValue
        self.steps = steps
        self.details = details
    }

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text else { return nil }
        self.id = id
        self.name = record["name"]?.text ?? "Prêt"
        self.bankID = record["bank"]?.text
        self.capital = record["capital"]?.number ?? 0
        self.rate = record["taux"]?.number ?? 0
        self.months = max(0, Int((record["duree"]?.number ?? 0).rounded()))
        self.start = record["start"]?.text.map { String($0.prefix(7)) }
        self.insurance = record["assurance"]?.number ?? 0
        self.assetValue = record["assetValue"]?.number
        self.steps = Loan.parseSteps(record["steps"])
        self.details = Details(json: record["plus"])
    }

    /// Valeurs à écrire dans la feuille. Les paliers ne sont pas réécrits : ils restent ceux de Balance.
    var values: [String: JSONValue] {
        ["name": .string(name), "bank": bankID.map { .string($0) } ?? .null, "capital": .number(capital),
         "taux": .number(rate), "duree": .number(Double(months)), "start": start.map { .string($0) } ?? .null,
         "assurance": .number(insurance), "assetValue": assetValue.map { .number($0) } ?? .null,
         "plus": .string(details.json.jsonText)]
    }

    /// Les paliers sont enregistrés en JSON dans la cellule : [{"n":180,"m":402.47}, …].
    private static func parseSteps(_ value: JSONValue?) -> [Step] {
        var list: [JSONValue] = []
        switch value {
        case .string(let json)?:
            if case .array(let items)? = try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) {
                list = items
            }
        case .array(let items)?:
            list = items
        default:
            break
        }
        return list.compactMap { item in
            guard case .object(let fields) = item else { return nil }
            let count = Int((fields["n"]?.number ?? 0).rounded())
            return count > 0 ? Step(count: count, payment: fields["m"]?.number ?? 0) : nil
        }
    }

    // MARK: Tableau d'amortissement

    /// Une échéance du tableau.
    struct Installment: Identifiable, Sendable {
        /// Rang de l'échéance, à partir de 1.
        var number: Int
        var month: String
        /// Échéance hors assurance : intérêts plus capital.
        var payment: Double
        var interest: Double
        var principal: Double
        var insurance: Double
        /// Remboursement anticipé fait juste après cette échéance, et son indemnité.
        var early: Double
        var penalty: Double
        /// Capital restant dû après l'échéance et le remboursement anticipé.
        var balance: Double
        /// Taux annuel appliqué, en pourcentage.
        var rate: Double
        var isDeferred: Bool

        var id: Int { number }
        var total: Double { payment + insurance }
        /// Capital remboursé ce mois-là, remboursement anticipé compris.
        var repaid: Double { principal + early }
    }

    static func cents(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// Mensualité théorique à annuité constante.
    static func annuity(capital: Double, rate: Double, months: Int) -> Double {
        guard months > 0 else { return 0 }
        let monthly = rate / 100 / 12
        if monthly == 0 { return capital / Double(months) }
        return capital * monthly / (1 - pow(1 + monthly, -Double(months)))
    }

    /// Les mensualités prévues par les paliers, ou nil pour une annuité constante.
    private var steppedPayments: [Double]? {
        guard !steps.isEmpty else { return nil }
        var flat: [Double] = []
        for step in steps {
            for _ in 0..<step.count where flat.count < months {
                flat.append(step.payment)
            }
        }
        // Paliers incomplets : on prolonge le dernier.
        while flat.count < months, let last = steps.last {
            flat.append(last.payment)
        }
        return flat
    }

    private func insuranceDue(balance: Double) -> Double {
        switch details.insuranceKind {
        case .fixed: return insurance
        case .initial: return Loan.cents(capital * details.insuranceRate / 100 / 12)
        case .remaining: return Loan.cents(balance * details.insuranceRate / 100 / 12)
        }
    }

    /// Le tableau, mois par mois. Intérêts et échéances sont arrondis au centime, comme
    /// sur une offre de prêt ; la dernière échéance solde le capital. Après un changement
    /// de taux ou un remboursement anticipé qui baisse la mensualité, les paliers
    /// éventuels laissent place à une annuité constante sur la durée restante.
    var schedule: [Installment] {
        guard months > 0, capital > 0 else { return [] }
        let first = start ?? "2000-01"
        let deferred = details.deferKind == .none ? 0 : min(details.deferMonths, months - 1)
        var stepped = steppedPayments
        var annual = rate
        var balance = capital
        var constant: Double?
        var rows: [Installment] = []
        var eventsByMonth: [String: [Event]] = [:]
        for event in details.events { eventsByMonth[event.month, default: []].append(event) }

        for index in 0..<months {
            let month = Dates.addMonths(first, index)
            let events = eventsByMonth[month] ?? []
            for event in events where event.kind == .rate {
                annual = event.amount
                constant = nil
                stepped = nil
            }
            let monthly = annual / 100 / 12
            let isDeferred = index < deferred
            let interest = Loan.cents(balance * monthly)
            let cover = insuranceDue(balance: balance)
            var payment = 0.0
            var principal = 0.0
            if isDeferred {
                if details.deferKind == .total {
                    balance = Loan.cents(balance + interest)       // intérêts capitalisés
                } else {
                    payment = interest
                }
            } else {
                var due: Double
                if let stepped, index < stepped.count {
                    due = stepped[index]
                } else {
                    if constant == nil { constant = Loan.cents(Loan.annuity(capital: balance, rate: annual, months: months - index)) }
                    due = constant ?? 0
                }
                principal = max(0, Loan.cents(due - interest))      // palier inférieur aux intérêts : rien n'est amorti
                if principal >= balance || index == months - 1 { principal = balance }   // dernière échéance : solde exact
                due = Loan.cents(interest + principal)
                payment = due
                balance = Loan.cents(balance - principal)
            }
            var early = 0.0
            var penalty = 0.0
            for event in events where event.kind == .early && balance > 0 {
                let amount = min(Loan.cents(event.amount), balance)
                early += amount
                penalty += event.penalty
                balance = Loan.cents(balance - amount)
                if event.mode == .lower {
                    constant = nil
                    stepped = nil
                }
            }
            rows.append(Installment(number: index + 1, month: month, payment: payment, interest: interest, principal: principal,
                                    insurance: cover, early: early, penalty: penalty, balance: balance,
                                    rate: annual, isDeferred: isDeferred))
            if balance <= 0 { break }
        }
        return rows
    }

    // MARK: État à une date

    /// Où en est le prêt à une date donnée.
    struct State: Sendable {
        /// Échéance en cours, hors assurance.
        var payment: Double
        var insurance: Double
        /// Échéances déjà prélevées.
        var paidCount: Int
        var monthsLeft: Int
        /// Capital restant dû.
        var remaining: Double
        /// Part de la durée écoulée, de 0 à 1.
        var progress: Double
        /// Mois de la dernière échéance, « aaaa-mm ».
        var lastMonth: String?
        /// Déjà versé : capital (remboursements anticipés compris), intérêts, assurance, indemnités.
        var principalPaid = 0.0
        var interestPaid = 0.0
        var insurancePaid = 0.0
        var penaltiesPaid = 0.0
        /// Mois de la prochaine échéance.
        var nextMonth: String?

        var total: Double { payment + insurance }
    }

    /// Jour à partir duquel l'échéance d'un mois compte comme prélevée.
    func dueDate(month: String) -> String {
        guard let day = details.paymentDay, let parts = Dates.parts(month + "-01") else { return month + "-01" }
        let last = Dates.daysInMonth(year: parts.year, month: parts.month)
        return Dates.make(year: parts.year, month: parts.month, day: min(day, last))
    }

    func state(today: String, schedule given: [Installment]? = nil) -> State {
        let rows = given ?? schedule
        var paid = 0
        var principal = 0.0, interest = 0.0, insured = 0.0, penalties = 0.0
        for row in rows where start != nil && dueDate(month: row.month) <= today {
            paid += 1
            principal += row.repaid
            interest += max(0, row.payment - row.principal)      // en différé total, rien n'est encore versé
            insured += row.insurance
            penalties += row.penalty
        }
        let remaining = paid > 0 ? rows[paid - 1].balance : capital
        let current: Installment? = rows.isEmpty ? nil : rows[min(paid, rows.count - 1)]
        return State(payment: current?.payment ?? 0, insurance: current?.insurance ?? insurance, paidCount: paid,
                     monthsLeft: max(0, rows.count - paid), remaining: remaining,
                     progress: rows.isEmpty ? 0 : Double(paid) / Double(rows.count), lastMonth: rows.last?.month,
                     principalPaid: principal, interestPaid: interest, insurancePaid: insured, penaltiesPaid: penalties,
                     nextMonth: paid < rows.count ? rows[paid].month : nil)
    }

    // MARK: Coût du crédit

    struct Cost: Sendable {
        var interest: Double
        var insurance: Double
        var fees: Double
        var guarantee: Double
        var penalties: Double
        /// Tout ce que le crédit coûte au-delà du capital emprunté.
        var total: Double { interest + insurance + fees + guarantee + penalties }
    }

    func cost(schedule given: [Installment]? = nil) -> Cost {
        let rows = given ?? schedule
        return Cost(interest: Loan.cents(rows.reduce(0) { $0 + $1.interest }),
                    insurance: Loan.cents(rows.reduce(0) { $0 + $1.insurance }),
                    fees: details.fees, guarantee: details.guarantee,
                    penalties: Loan.cents(rows.reduce(0) { $0 + $1.penalty }))
    }

    /// Taux annuel effectif global, en pourcentage : le taux qui égalise le capital reçu,
    /// frais déduits, et tout ce qui est versé ensuite (échéances, assurance, indemnités).
    /// Calcul sur des périodes mensuelles égales ; nil s'il n'a pas de sens.
    func effectiveRate(schedule given: [Installment]? = nil) -> Double? {
        let rows = given ?? schedule
        let received = capital - details.fees - details.guarantee
        let paid = rows.reduce(0) { $0 + $1.total + $1.early + $1.penalty }
        guard received > 0, paid > received else { return nil }
        func present(_ monthly: Double) -> Double {
            var sum = 0.0
            var factor = 1.0
            for row in rows {
                factor *= 1 + monthly
                sum += (row.total + row.early + row.penalty) / factor
            }
            return sum
        }
        var low = 0.0, high = 1.0
        for _ in 0..<80 {
            let middle = (low + high) / 2
            if present(middle) > received { low = middle } else { high = middle }
        }
        return (pow(1 + (low + high) / 2, 12) - 1) * 100
    }

    /// Plafond légal de l'indemnité de remboursement anticipé d'un prêt immobilier : six mois
    /// d'intérêts sur le capital remboursé, sans dépasser 3 % du capital restant dû avant le remboursement.
    static func penaltyCap(repaid: Double, remaining: Double, rate: Double) -> Double {
        cents(min(repaid * rate / 100 / 2, remaining * 0.03))
    }

    // MARK: Simulation

    /// Ce que change un remboursement anticipé de `amount` euros fait au mois `month`.
    struct EarlySimulation: Sendable {
        var amount: Double
        var mode: Event.Mode
        /// Intérêts et assurance économisés sur la durée restante.
        var interestSaved: Double
        var insuranceSaved: Double
        var monthsSaved: Int
        var newLastMonth: String?
        /// Échéance hors assurance après le remboursement.
        var newPayment: Double
        var penaltyCap: Double

        var saved: Double { interestSaved + insuranceSaved }
    }

    func simulateEarly(amount: Double, month: String, mode: Event.Mode) -> EarlySimulation? {
        let before = schedule
        guard amount > 0, let row = before.first(where: { $0.month == month }), row.balance > 0 else { return nil }
        var changed = self
        changed.details.events.append(Event(id: "simulation", month: month, kind: .early, amount: amount, mode: mode))
        changed.details.events.sort { $0.month < $1.month }
        let after = changed.schedule
        let costBefore = cost(schedule: before), costAfter = changed.cost(schedule: after)
        let next = after.first { $0.month > month }
        return EarlySimulation(amount: min(amount, row.balance), mode: mode,
                               interestSaved: Loan.cents(costBefore.interest - costAfter.interest),
                               insuranceSaved: Loan.cents(costBefore.insurance - costAfter.insurance),
                               monthsSaved: before.count - after.count, newLastMonth: after.last?.month,
                               newPayment: next?.payment ?? 0,
                               penaltyCap: Loan.penaltyCap(repaid: min(amount, row.balance), remaining: row.balance, rate: row.rate))
    }

    // MARK: Prêt porté à deux

    /// Ce qui me revient et ce que je dois, quand le prêt et le bien sont partagés.
    /// Trois clés distinctes : la propriété (l'acte), la dette (la clé du prêt), le paiement.
    struct Stake: Sendable {
        /// Ma part de propriété, de 0 à 1.
        var ownership: Double
        /// Ma part du prêt, de 0 à 1 : celle qui s'applique.
        var loanShare: Double
        /// Part d'équilibre : ce qu'il me faut emprunter pour financer ma part du bien, mon apport déduit.
        var balancedShare: Double
        /// Coût de l'acquisition retenu, et ce que les apports et le prêt n'expliquent pas.
        var price: Double
        var financingGap: Double
        var myDown: Double
        var otherDown: Double

        /// Ma part de la valeur du bien, et du capital restant dû.
        var asset: Double
        var debt: Double
        /// Ma part de l'échéance hors assurance, et mon assurance.
        var payment: Double
        var insurance: Double
        /// Ce que j'ai financé à ce jour (apport et capital remboursé), et ce que ma part de propriété appelait.
        var contributed: Double
        var fairContribution: Double
        /// Ce que j'aurai financé au terme du prêt, au-delà (ou en deçà) de ma part.
        var advanceAtEnd: Double

        /// Avance à ce jour : positive si j'ai financé plus que ma part, négative si je dois.
        var advance: Double { contributed - fairContribution }
        var net: Double { asset - debt }
        var monthly: Double { payment + insurance }
    }

    /// Part d'équilibre du prêt : (ma part du coût − mon apport) ÷ capital emprunté, bornée entre 0 et 1.
    static func balancedShare(price: Double, ownership: Double, myDown: Double, capital: Double) -> Double {
        guard capital > 0 else { return ownership }
        return min(1, max(0, (ownership * price - myDown) / capital))
    }

    func stake(state: State) -> Stake {
        let value = assetValue ?? 0
        guard details.isShared else {
            return Stake(ownership: 1, loanShare: 1, balancedShare: 1, price: details.price ?? capital, financingGap: 0,
                         myDown: details.myDown, otherDown: 0, asset: value, debt: state.remaining,
                         payment: state.payment, insurance: state.insurance,
                         contributed: details.myDown + state.principalPaid, fairContribution: details.myDown + state.principalPaid,
                         advanceAtEnd: 0)
        }
        let ownership = min(1, max(0, details.ownership / 100))
        let financed = details.myDown + details.otherDown + capital
        let price = details.price ?? financed
        let balanced = Loan.balancedShare(price: price, ownership: ownership, myDown: details.myDown, capital: capital)
        let share = details.shareMode == .balanced ? balanced : min(1, max(0, details.customShare / 100))
        let contributed = details.myDown + share * state.principalPaid
        let fair = ownership * (details.myDown + details.otherDown + state.principalPaid)
        return Stake(ownership: ownership, loanShare: share, balancedShare: balanced, price: price,
                     financingGap: Loan.cents(price - financed), myDown: details.myDown, otherDown: details.otherDown,
                     asset: Loan.cents(ownership * value), debt: Loan.cents(share * state.remaining),
                     payment: Loan.cents(share * state.payment),
                     insurance: details.myInsurance ?? Loan.cents(share * state.insurance),
                     contributed: Loan.cents(contributed), fairContribution: Loan.cents(fair),
                     advanceAtEnd: Loan.cents(details.myDown + share * capital - ownership * financed))
    }

    /// Ce que la vente du bien laisserait aujourd'hui.
    struct Sale: Sendable {
        var price: Double
        var costs: Double
        var remaining: Double
        var penalty: Double
        /// Ce qui reste une fois la banque remboursée.
        var net: Double
        /// Ma part selon la propriété inscrite dans l'acte.
        var byOwnership: Double
        /// La même, corrigée de mon avance à ce jour.
        var withAdvance: Double
    }

    func sale(price: Double, costs: Double, state: State, stake: Stake) -> Sale {
        let penalty = Loan.penaltyCap(repaid: state.remaining, remaining: state.remaining, rate: rate)
        let net = Loan.cents(price - costs - state.remaining - penalty)
        let mine = Loan.cents(stake.ownership * net)
        return Sale(price: price, costs: costs, remaining: state.remaining, penalty: penalty, net: net,
                    byOwnership: mine, withAdvance: Loan.cents(mine + stake.advance))
    }

    // MARK: Par année

    /// Le tableau résumé par année civile.
    struct Year: Identifiable, Sendable {
        var year: String
        var rows: [Installment]
        var id: String { year }
        var paid: Double { rows.reduce(0) { $0 + $1.total } }
        var interest: Double { rows.reduce(0) { $0 + $1.interest } }
        var repaid: Double { rows.reduce(0) { $0 + $1.repaid } }
        var insurance: Double { rows.reduce(0) { $0 + $1.insurance } }
        var balance: Double { rows.last?.balance ?? 0 }
    }

    static func years(_ rows: [Installment]) -> [Year] {
        var result: [Year] = []
        for row in rows {
            let year = String(row.month.prefix(4))
            if let last = result.last, last.year == year {
                result[result.count - 1].rows.append(row)
            } else {
                result.append(Year(year: year, rows: [row]))
            }
        }
        return result
    }
}

/// Un objectif d'épargne, rattaché à un compte.
nonisolated struct Goal: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var target: Double
    var accountID: String?
    var saved: Double

    init?(record: [String: JSONValue]) {
        guard let id = record["id"]?.text else { return nil }
        self.id = id
        self.name = record["name"]?.text ?? "Objectif"
        self.target = record["target"]?.number ?? 0
        self.accountID = record["accountId"]?.text
        self.saved = record["saved"]?.number ?? 0
    }

    var progress: Double { target > 0 ? min(1, max(0, saved / target)) : 0 }
}
