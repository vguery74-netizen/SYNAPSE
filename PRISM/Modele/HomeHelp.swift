//
//  HomeHelp.swift
//  PRISM
//
//  Emploi à domicile et garde d'enfant (« services à la personne » de Balance).
//  Pour chaque intervenant : du net versé au coût réel, les aides (déduction
//  forfaitaire, CMG), puis ce que le fisc retient. Deux dispositifs distincts,
//  jamais additionnés : les services à la personne (case 7DB, plafond de
//  foyer) et la garde hors du domicile (case 7GA, plafond par enfant).
//
//  Barèmes 2026 repris de Balance, modifiables par exercice. Le CMG est une
//  estimation : le montant relevé sur le décompte, une fois saisi, fait foi.
//

import Foundation

nonisolated struct HomeHelpRates: Equatable, Sendable {
    /// Valeurs par nom, comme dans Balance.
    var values: [String: Double]
    /// Taux d'effort du CMG pour 1, 2, 3 enfants et plus.
    var effort: [Double]

    static let defaults: [String: Double] = [
        "csal": 21.97, "cpat": 40.50, "forfaitH": 2,
        "capBase": 12_000, "capMajor": 1_500, "capMax": 15_000, "capFirst": 15_000, "capFirstMax": 18_000,
        "capInvalid": 20_000, "capGarde": 3_500, "entretienCI": 2.65,
        "cmgTarifRef": 4.91, "cmgTarifRefDom": 10.38, "cmgPlafondH": 8.09, "cmgPlafondHDom": 15.00,
        "cmgPlafondMois": 825.16, "cmgCotisAssmat": 100, "cmgCotisDomicile": 50,
        "cmgCotisPlafond3": 524, "cmgCotisPlafond6": 263
    ]
    static let defaultEffort = [0.000619, 0.000567, 0.000516]

    /// Les barèmes dans l'ordre où on les présente, avec leur intitulé.
    static let labels: [(key: String, label: String)] = [
        ("csal", "Cotisations salariales (% du brut)"), ("cpat", "Cotisations patronales (% du brut)"),
        ("forfaitH", "Déduction forfaitaire par heure (€)"),
        ("capBase", "Plafond de dépenses (€)"), ("capMajor", "Majoration par enfant ou membre de plus de 65 ans (€)"),
        ("capMax", "Plafond majoré maximal (€)"), ("capFirst", "Plafond, 1re année d'emploi direct (€)"),
        ("capFirstMax", "Plafond majoré maximal, 1re année (€)"), ("capInvalid", "Plafond en cas d'invalidité (€)"),
        ("capGarde", "Garde hors domicile : plafond par enfant (€)"),
        ("entretienCI", "Indemnité d'entretien retenue par jour (€)"),
        ("cmgTarifRef", "CMG : coût horaire de référence, assistante maternelle (€)"),
        ("cmgTarifRefDom", "CMG : coût horaire de référence, garde à domicile (€)"),
        ("cmgPlafondH", "CMG : plafond horaire, assistante maternelle (€)"),
        ("cmgPlafondHDom", "CMG : plafond horaire, garde à domicile (€)"),
        ("cmgPlafondMois", "CMG : plafond mensuel (€)"),
        ("cmgCotisAssmat", "CMG : part des cotisations prise en charge, assistante maternelle (%)"),
        ("cmgCotisDomicile", "CMG : part des cotisations prise en charge, garde à domicile (%)"),
        ("cmgCotisPlafond3", "CMG cotisations : plafond mensuel, enfant de moins de 3 ans (€)"),
        ("cmgCotisPlafond6", "CMG cotisations : plafond mensuel, enfant de 3 à 6 ans (€)")
    ]

    init() {
        values = HomeHelpRates.defaults
        effort = HomeHelpRates.defaultEffort
    }

    init(json: JSONValue?) {
        self.init()
        guard case .object(let fields)? = json else { return }
        for (key, value) in fields {
            if let number = value.number, HomeHelpRates.defaults[key] != nil { values[key] = number }
        }
        for index in 0..<3 {
            if let rate = fields["cmgEffort"]?[String(index + 1)]?.number { effort[index] = rate }
        }
    }

    var json: JSONValue {
        var fields: [String: JSONValue] = [:]
        for (key, value) in values { fields[key] = .number(value) }
        fields["cmgEffort"] = .object(["1": .number(effort[0]), "2": .number(effort[1]), "3": .number(effort[2])])
        return .object(fields)
    }

    subscript(key: String) -> Double { values[key] ?? HomeHelpRates.defaults[key] ?? 0 }
}

nonisolated struct HomeHelpActivity: Hashable, Sendable {
    var key: String
    var name: String
    /// Sous-plafond propre, imputé dans le plafond global.
    var cap: Double?
    /// Ouvre droit au complément de libre choix du mode de garde.
    var hasCMG = false
    /// Garde hors du domicile : case 7GA, et non services à la personne.
    var isOutsideChildcare = false
    /// Indemnités d'entretien et de repas (assistante maternelle).
    var hasAllowances = false

    static let all: [HomeHelpActivity] = [
        HomeHelpActivity(key: "menage", name: "Ménage, repassage", cap: nil),
        HomeHelpActivity(key: "garde_dom", name: "Garde d'enfant à domicile", cap: nil, hasCMG: true),
        HomeHelpActivity(key: "assmat", name: "Assistante maternelle agréée", cap: nil, hasCMG: true, isOutsideChildcare: true, hasAllowances: true),
        HomeHelpActivity(key: "creche", name: "Crèche, micro-crèche", cap: nil, isOutsideChildcare: true),
        HomeHelpActivity(key: "soutien", name: "Soutien scolaire", cap: nil),
        HomeHelpActivity(key: "jardin", name: "Petits travaux de jardinage", cap: 5_000),
        HomeHelpActivity(key: "bricolage", name: "Petit bricolage", cap: 500),
        HomeHelpActivity(key: "info", name: "Assistance informatique", cap: 3_000),
        HomeHelpActivity(key: "aide", name: "Aide aux personnes âgées", cap: nil)
    ]

    static func find(_ key: String?) -> HomeHelpActivity { all.first { $0.key == key } ?? all[0] }
}

nonisolated enum HomeHelpMode {
    static let all: [(key: String, name: String)] = [
        ("cesu", "Emploi direct — CESU"), ("pajemploi", "Emploi direct — Pajemploi"),
        ("mandat", "Mandataire"), ("presta", "Prestataire (facture)")
    ]

    static func name(_ key: String) -> String { all.first { $0.key == key }?.name ?? all[0].name }
}

/// Un intervenant, ou un organisme.
nonisolated struct HomeHelper: Identifiable, Equatable, Sendable {
    var id: String
    var name = ""
    var mode = "cesu"
    var activity = "menage"
    /// Salaire net horaire (ou prix horaire facturé).
    var hourlyNet = 0.0
    /// Heures par mois.
    var hours = 0.0
    /// Mois d'emploi dans l'année.
    var months = 12.0
    /// Jours d'accueil par mois, et indemnités par jour (assistante maternelle).
    var days = 0.0
    var upkeep = 0.0
    var meals = 0.0
    var isUnderThree = true
    var isFirstYear = false
    /// CMG relevés sur le décompte, par mois : rémunération et cotisations.
    var enteredCMG: Double?
    var enteredCMGContributions: Double?

    init(id: String) { self.id = id }

    init(json: JSONValue, fallbackID: String) {
        self.id = json["id"]?.text ?? fallbackID
        self.name = json["nom"]?.text ?? ""
        let mode = json["mode"]?.text ?? "cesu"
        self.mode = HomeHelpMode.all.contains { $0.key == mode } ? mode : "cesu"
        self.activity = HomeHelpActivity.find(json["act"]?.text).key
        self.hourlyNet = json["net"]?.number ?? 0
        self.hours = json["heures"]?.number ?? 0
        self.months = json["mois"]?.number ?? 12
        self.days = json["jours"]?.number ?? 0
        self.upkeep = json["entretien"]?.number ?? 0
        self.meals = json["repas"]?.number ?? 0
        if case .bool(false)? = json["moins3"] { self.isUnderThree = false }
        self.isFirstYear = json["premiere"]?.flag ?? false
        self.enteredCMG = json["cmgSaisi"]?.number
        self.enteredCMGContributions = json["cmgCotisSaisi"]?.number
    }

    var json: JSONValue {
        .object([
            "id": .string(id), "nom": .string(name), "mode": .string(mode), "act": .string(activity),
            "net": .number(hourlyNet), "heures": .number(hours), "mois": .number(months), "jours": .number(days),
            "entretien": .number(upkeep), "repas": .number(meals), "moins3": .bool(isUnderThree), "premiere": .bool(isFirstYear),
            "cmgSaisi": enteredCMG.map { .number($0) } ?? .null,
            "cmgCotisSaisi": enteredCMGContributions.map { .number($0) } ?? .null
        ])
    }
}

/// Une obligation administrative à cocher.
nonisolated struct HomeHelpTask: Identifiable, Equatable, Sendable {
    enum Status: Sendable { case done, todo, late }

    var id: String
    var label: String
    /// monthly, yearly ou once.
    var frequency: String
    var day: Int?
    var month: Int?
    var note: String
    /// Périodes cochées : « aaaa-mm », « aaaa » ou « once ».
    var done: Set<String> = []

    static let defaults: [HomeHelpTask] = [
        HomeHelpTask(id: "decl", label: "Déclarer les heures à l'Urssaf", frequency: "monthly", day: 5, month: nil,
                     note: "CESU ou Pajemploi, avant le 5 du mois suivant."),
        HomeHelpTask(id: "salaire", label: "Verser le salaire", frequency: "monthly", day: 3, month: nil,
                     note: "Sauf Pajemploi+ ou CESU+, qui prélèvent et versent directement."),
        HomeHelpTask(id: "reval", label: "Revaloriser le salaire horaire", frequency: "yearly", day: nil, month: 1,
                     note: "SMIC et minimum conventionnel révisés au 1er janvier."),
        HomeHelpTask(id: "attest", label: "Récupérer l'attestation fiscale", frequency: "yearly", day: nil, month: 2,
                     note: "Éditée par l'Urssaf, elle justifie le montant déclaré."),
        HomeHelpTask(id: "impots", label: "Reporter les montants sur la déclaration", frequency: "yearly", day: nil, month: 5,
                     note: "Case 7DB pour les services à la personne, 7GA pour les frais de garde."),
        HomeHelpTask(id: "conges", label: "Provisionner et planifier les congés payés", frequency: "yearly", day: nil, month: 6,
                     note: "10 % du salaire brut ; période de référence du 1er juin au 31 mai."),
        HomeHelpTask(id: "visite", label: "Visite d'information et de prévention", frequency: "once", day: nil, month: nil,
                     note: "Obligatoire à l'embauche, puis renouvelée périodiquement."),
        HomeHelpTask(id: "contrat", label: "Contrat de travail écrit et signé", frequency: "once", day: nil, month: nil,
                     note: "Convention collective des particuliers employeurs et de l'emploi à domicile.")
    ]

    init(id: String, label: String, frequency: String, day: Int?, month: Int?, note: String) {
        self.id = id
        self.label = label
        self.frequency = frequency
        self.day = day
        self.month = month
        self.note = note
    }

    init?(json: JSONValue) {
        guard let id = json["id"]?.text else { return nil }
        self.id = id
        self.label = json["label"]?.text ?? id
        self.frequency = json["freq"]?.text ?? "once"
        self.day = json["jour"]?.number.map { Int($0) }
        self.month = json["mois"]?.number.map { Int($0) }
        self.note = json["note"]?.text ?? ""
        if case .object(let marks)? = json["done"] {
            self.done = Set(marks.filter { $0.value.flag }.keys)
        }
    }

    var json: JSONValue {
        var fields: [String: JSONValue] = ["id": .string(id), "label": .string(label), "freq": .string(frequency), "note": .string(note)]
        if let day { fields["jour"] = .number(Double(day)) }
        if let month { fields["mois"] = .number(Double(month)) }
        var marks: [String: JSONValue] = [:]
        for key in done { marks[key] = .bool(true) }
        fields["done"] = .object(marks)
        return .object(fields)
    }

    /// Clé de suivi : le mois en cours pour une obligation mensuelle, l'exercice sinon.
    func key(year: String, today: String) -> String {
        frequency == "monthly" ? Dates.month(of: today) : (frequency == "once" ? "once" : year)
    }

    func status(year: String, today: String) -> Status {
        if done.contains(key(year: year, today: today)) { return .done }
        if frequency == "monthly" {
            return (Dates.parts(today)?.day ?? 0) > (day ?? 5) ? .late : .todo
        }
        if frequency == "yearly" {
            return (year < String(today.prefix(4)) || (Dates.parts(today)?.month ?? 0) > (month ?? 12)) ? .late : .todo
        }
        return .todo
    }
}

/// Un exercice : barèmes, intervenants, obligations.
nonisolated struct HomeHelpConfig: Equatable, Sendable {
    var rates = HomeHelpRates()
    var people: [HomeHelper] = []
    var tasks: [HomeHelpTask] = HomeHelpTask.defaults
    /// CESU préfinancé par l'employeur, sur l'année : ce n'est pas une dépense supportée.
    var prefinanced = 0.0
    /// Ressources mensuelles retenues par la CAF, si on les connaît ; sinon elles sont déduites des revenus de N−2.
    var monthlyIncome: Double?

    init() { }

    init(json: JSONValue?) {
        guard let json else { return }
        rates = HomeHelpRates(json: json["rates"])
        people = (json["people"]?.items ?? []).enumerated().map { HomeHelper(json: $0.element, fallbackID: "p\($0.offset)") }
        if case .array(let list)? = json["actions"] {
            tasks = list.compactMap { HomeHelpTask(json: $0) }
        }
        prefinanced = json["cesuPrefinance"]?.number ?? 0
        monthlyIncome = json["revenuMensuel"]?.number
    }

    var json: JSONValue {
        .object([
            "rates": rates.json, "people": .array(people.map { $0.json }), "actions": .array(tasks.map { $0.json }),
            "cesuPrefinance": .number(prefinanced), "revenuMensuel": monthlyIncome.map { .number($0) } ?? .null
        ])
    }
}

/// Ce que le calcul doit savoir du foyer.
nonisolated struct HomeHelpContext: Equatable, Sendable {
    var children = 0
    var childrenUnderSix = 0
    var over65 = 0
    var isDisabled = false
    /// Ressources mensuelles servant au CMG, l'année dont elles viennent, et si elles sont relevées ou déduites.
    var monthlyIncome = 0.0
    var incomeYear = ""
    var incomeIsReliable = false
}

/// Du net versé au reste à charge, pour un intervenant et un mois.
nonisolated struct HomeHelpCost: Sendable {
    struct CMGDetail: Sendable {
        var hourlyCost: Double
        var referenceRate: Double
        var hourlyCap: Double
        var hours: Double
        var income: Double
        var effort: Double
        var childCount: Int
        /// Résultat de la formule avant bornes.
        var raw: Double
        var hitsMonthlyCap: Bool
        var contributionsAreCapped: Bool
    }

    var activity: HomeHelpActivity
    var isProvider: Bool
    var net: Double
    var gross: Double
    var employeeContributions: Double
    var employerContributions: Double
    /// Salaire et cotisations, ou facture.
    var cost: Double
    var upkeep: Double
    var meals: Double
    /// Part de l'indemnité d'entretien retenue par le fisc, et part perdue.
    var upkeepRetained: Double
    var upkeepLost: Double
    /// Ce qui sort du compte.
    var paid: Double
    var flatDeduction: Double
    var cmgContributions: Double
    var cmgPay: Double
    var cmg: Double
    /// CMG tel que la formule l'estime, même si un montant relevé le remplace.
    var cmgEstimated: Double
    var cmgIsEntered: Bool
    var cmgDetail: CMGDetail?
    /// Pourquoi le CMG n'est pas calculé, le cas échéant.
    var cmgBlocked: String?
    /// Le coût horaire dépasse le plafond retenu par la CAF.
    var isOverHourlyCap: Bool
    /// Ressources qui expliqueraient le CMG relevé : un écart avec le registre désigne le revenu, pas la formule.
    var impliedIncome: Double?
    var aids: Double
    /// Ce que vous payez, aides déduites.
    var remaining: Double
    /// Ce que le fisc retient.
    var base: Double
    var months: Double

    var notEligible: Double { remaining - base }

    init(_ person: HomeHelper, rates: HomeHelpRates, context: HomeHelpContext) {
        let activity = HomeHelpActivity.find(person.activity)
        let isProvider = person.mode == "presta"
        let net = person.hourlyNet * person.hours
        let gross = isProvider ? net : net / (1 - rates["csal"] / 100)
        let employee = isProvider ? 0 : gross - net
        let employer = isProvider ? 0 : gross * rates["cpat"] / 100
        let cost = isProvider ? net : gross + employer
        // La déduction forfaitaire ne se cumule pas avec les autres exonérations.
        let flat = (!isProvider && !activity.hasCMG) ? min(rates["forfaitH"] * person.hours, employer) : 0

        let days = (activity.hasAllowances && !isProvider) ? person.days : 0
        let upkeep = days * person.upkeep
        let meals = days * person.meals

        var contributions = 0.0, pay = 0.0, estimated = 0.0
        var detail: CMGDetail?
        var blocked: String?
        var overCap = false
        if activity.hasCMG {
            if context.childrenUnderSix <= 0 {
                blocked = "aucun enfant de moins de 6 ans déclaré dans le foyer"
            } else {
                let childCount = min(3, max(1, context.children))
                let effort = rates.effort[childCount - 1]
                let hours = person.hours
                let isChildminder = activity.isOutsideChildcare
                // Volet « cotisations » : 100 % pour une assistante maternelle, 50 % plafonnés pour une garde à domicile.
                let share = (isChildminder ? rates["cmgCotisAssmat"] : rates["cmgCotisDomicile"]) / 100
                let contributionCap = isChildminder ? Double.infinity
                    : (person.isUnderThree ? rates["cmgCotisPlafond3"] : rates["cmgCotisPlafond6"])
                contributions = min((employee + employer) * share, contributionCap)
                // Volet « rémunération » : formule sur le coût horaire de référence, bornée par le coût réel et le plafond mensuel.
                let hourlyCap = isChildminder ? rates["cmgPlafondH"] : rates["cmgPlafondHDom"]
                let reference = isChildminder ? rates["cmgTarifRef"] : rates["cmgTarifRefDom"]
                let netCost = net + upkeep + meals
                let hourlyCost = hours > 0 ? netCost / hours : 0
                overCap = hourlyCost > hourlyCap
                let raw = hours * (reference - context.monthlyIncome * effort)
                let bounded = min(raw, rates["cmgPlafondMois"], hours * min(hourlyCost, hourlyCap))
                pay = max(0, bounded)
                estimated = contributions + pay
                detail = CMGDetail(hourlyCost: hourlyCost, referenceRate: reference, hourlyCap: hourlyCap, hours: hours,
                                   income: context.monthlyIncome, effort: effort, childCount: childCount, raw: raw,
                                   hitsMonthlyCap: raw > rates["cmgPlafondMois"],
                                   contributionsAreCapped: (employee + employer) * share > contributionCap)
            }
        }
        // Le calcul éclaire, la saisie fait foi ; chaque volet peut être relevé séparément.
        if let entered = person.enteredCMGContributions { contributions = entered }
        if let entered = person.enteredCMG { pay = entered }
        let isEntered = person.enteredCMG != nil || person.enteredCMGContributions != nil
        let cmg = isEntered ? contributions + pay : estimated
        if let entered = person.enteredCMG, let detail, detail.hours > 0, detail.effort > 0 {
            impliedIncome = (detail.referenceRate - entered / detail.hours) / detail.effort
        } else {
            impliedIncome = nil
        }

        let retained = min(upkeep, days * rates["entretienCI"])
        let paid = cost + upkeep + meals
        let aids = flat + cmg

        self.activity = activity
        self.isProvider = isProvider
        self.net = net
        self.gross = gross
        self.employeeContributions = employee
        self.employerContributions = employer
        self.cost = cost
        self.upkeep = upkeep
        self.meals = meals
        self.upkeepRetained = retained
        self.upkeepLost = upkeep - retained
        self.paid = paid
        self.flatDeduction = flat
        self.cmgContributions = contributions
        self.cmgPay = pay
        self.cmg = cmg
        self.cmgEstimated = estimated
        self.cmgIsEntered = isEntered
        self.cmgDetail = detail
        self.cmgBlocked = blocked
        self.isOverHourlyCap = overCap
        self.aids = aids
        self.remaining = max(0, paid - aids)
        self.base = max(0, cost + retained - aids)
        self.months = person.months > 0 ? person.months : 12
    }
}

/// Synthèse annuelle d'un exercice.
nonisolated struct HomeHelpSummary: Sendable {
    struct Line: Identifiable, Sendable {
        var person: HomeHelper
        var cost: HomeHelpCost
        /// Crédit d'impôt annuel attribué à cet intervenant, plafonds répartis au prorata.
        var credit: Double
        var id: String { person.id }
        var yearlyPaid: Double { cost.paid * cost.months }
        var yearlyAids: Double { cost.aids * cost.months }
        var yearlyRemaining: Double { yearlyPaid - yearlyAids - credit }
    }

    struct SubCap: Identifiable, Sendable {
        var name: String
        var spent: Double
        var cap: Double
        var id: String { name }
        var lost: Double { max(0, spent - cap) }
    }

    var year: String
    var lines: [Line]
    var totalPaid: Double
    var totalAids: Double
    /// Services à la personne (7DB).
    var serviceSpent: Double
    var serviceRetained: Double
    var serviceCap: Double
    var serviceCapReason: String?
    var serviceLost: Double
    var subCaps: [SubCap]
    /// Garde hors du domicile (7GA).
    var childcareSpent: Double
    var childcareRetained: Double
    var childcareCap: Double

    var serviceCredit: Double { serviceRetained / 2 }
    var childcareCredit: Double { childcareRetained / 2 }
    var childcareLost: Double { max(0, childcareSpent - childcareCap) }
    var credit: Double { serviceCredit + childcareCredit }
    /// Ce que l'année coûte vraiment, aides et crédits déduits.
    var netCost: Double { totalPaid - totalAids - credit }

    /// Plafond global des services à la personne, selon le foyer et l'ancienneté d'emploi.
    static func cap(config: HomeHelpConfig, context: HomeHelpContext) -> (cap: Double, reason: String?) {
        let rates = config.rates
        if context.isDisabled { return (rates["capInvalid"], "invalidité") }
        let isFirstYear = config.people.contains { $0.isFirstYear }
        let base = isFirstYear ? rates["capFirst"] : rates["capBase"]
        let maximum = isFirstYear ? rates["capFirstMax"] : rates["capMax"]
        let extra = rates["capMajor"] * Double(context.children + context.over65)
        return (min(maximum, base + extra), isFirstYear ? "1re année d'emploi direct" : nil)
    }

    init(year: String, config: HomeHelpConfig, context: HomeHelpContext) {
        self.year = year
        var paid = 0.0, aids = 0.0, service = 0.0, childcare = 0.0
        var byActivity: [String: Double] = [:]
        let costs = config.people.map { ($0, HomeHelpCost($0, rates: config.rates, context: context)) }
        for (person, cost) in costs {
            let yearly = cost.base * cost.months
            paid += cost.paid * cost.months
            aids += cost.aids * cost.months
            if cost.activity.isOutsideChildcare {
                childcare += yearly
            } else {
                service += yearly
                byActivity[person.activity, default: 0] += yearly
            }
        }
        let grossService = service
        // Le CESU préfinancé par l'employeur n'est pas une dépense supportée.
        self.serviceSpent = max(0, service - config.prefinanced)
        aids += config.prefinanced
        // Sous-plafonds d'abord, plafond global ensuite.
        var retained = 0.0
        var subCaps: [SubCap] = []
        for key in byActivity.keys.sorted() {
            let activity = HomeHelpActivity.find(key), spent = byActivity[key] ?? 0
            retained += activity.cap.map { min(spent, $0) } ?? spent
            if let cap = activity.cap { subCaps.append(SubCap(name: activity.name, spent: spent, cap: cap)) }
        }
        let limit = HomeHelpSummary.cap(config: config, context: context)
        let serviceRetained = min(retained, limit.cap)
        let childcareCap = config.rates["capGarde"] * Double(context.childrenUnderSix)
        let childcareRetained = min(childcare, childcareCap)
        // Les plafonds sont répercutés sur chaque intervenant au prorata de sa base.
        let serviceRatio = grossService > 0 ? serviceRetained / grossService : 1
        let childcareRatio = childcare > 0 ? childcareRetained / childcare : 1
        self.lines = costs.map { person, cost in
            let ratio = cost.activity.isOutsideChildcare ? childcareRatio : serviceRatio
            return Line(person: person, cost: cost, credit: cost.base * cost.months * ratio / 2)
        }
        self.totalPaid = paid
        self.totalAids = aids
        self.serviceRetained = serviceRetained
        self.serviceCap = limit.cap
        self.serviceCapReason = limit.reason
        self.serviceLost = max(0, retained - limit.cap)
        self.subCaps = subCaps
        self.childcareSpent = childcare
        self.childcareRetained = childcareRetained
        self.childcareCap = childcareCap
    }
}
