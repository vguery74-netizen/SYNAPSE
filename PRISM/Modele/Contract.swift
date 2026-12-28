//
//  Contract.swift
//  PRISM
//
//  L'échéancier des contrats repris de Balance : prochaine échéance, date
//  limite de résiliation (échéance moins préavis) et état de chacun.
//

import Foundation

nonisolated struct Contract: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var provider: String?
    var kind: String
    /// Prochaine échéance connue, « aaaa-mm-jj ».
    var end: String
    /// Préavis, en mois.
    var notice: Int
    /// Durée d'une période, en mois.
    var period: Int
    /// Reconduction tacite.
    var renews: Bool
    var amount: Double
    /// Charge fixe liée : son montant remplace celui du contrat.
    var recurrenceID: String?
    /// Échéance déjà traitée : plus de rappel pour celle-ci.
    var doneFor: String?

    init?(id: String, data: JSONValue?) {
        var fields: [String: JSONValue] = [:]
        switch data {
        case .string(let json)?:
            if case .object(let parsed)? = try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) {
                fields = parsed
            }
        case .object(let parsed)?:
            fields = parsed
        default:
            break
        }
        guard let name = fields["name"]?.text, let end = fields["end"]?.text, Dates.parts(end) != nil else { return nil }
        self.id = id
        self.name = name
        self.provider = fields["provider"]?.text
        self.kind = fields["kind"]?.text ?? "Autre"
        self.end = String(end.prefix(10))
        self.notice = max(0, Int(fields["notice"]?.number ?? 0))
        self.period = max(1, Int(fields["period"]?.number ?? 12))
        self.renews = fields["tacit"]?.flag ?? false
        self.amount = fields["amount"]?.number ?? 0
        self.recurrenceID = fields["rec"]?.text
        self.doneFor = fields["doneFor"]?.text
    }

    init(id: String, name: String, provider: String?, kind: String, end: String, notice: Int, period: Int,
         renews: Bool, amount: Double, recurrenceID: String?, doneFor: String?) {
        self.id = id
        self.name = name
        self.provider = provider
        self.kind = kind
        self.end = end
        self.notice = notice
        self.period = period
        self.renews = renews
        self.amount = amount
        self.recurrenceID = recurrenceID
        self.doneFor = doneFor
    }

    static let kinds = ["Assurance", "Abonnement", "Téléphonie et internet", "Énergie", "Garantie", "Autre"]

    /// Champs écrits dans la feuille, sous les noms de Balance.
    var fields: [String: JSONValue] {
        ["name": .string(name), "provider": .string(provider ?? ""), "kind": .string(kind), "end": .string(end),
         "notice": .number(Double(notice)), "period": .number(Double(period)), "tacit": .bool(renews),
         "amount": .number(amount), "rec": .string(recurrenceID ?? ""), "doneFor": .string(doneFor ?? "")]
    }

    var isWarranty: Bool { kind == "Garantie" }

    enum Status: Sendable {
        case fine       // rien à faire pour l'instant
        case soon       // date limite dans 45 jours (30 pour une garantie)
        case urgent     // dernière semaine
        case missed     // date limite passée : reconduit
        case ending     // date limite passée, sans reconduction : prend fin
        case ended
        case done       // traité pour cette échéance
    }

    struct State: Sendable {
        /// Prochaine échéance, reportée d'autant de périodes qu'il faut.
        var end: String
        /// Date limite de résiliation ; nil pour une garantie.
        var deadline: String?
        /// Jours restants avant la date limite (ou la fin de garantie).
        var days: Int
        var status: Status
    }

    /// Ajoute des mois à une date en gardant le jour, ramené à la longueur du mois.
    static func addMonths(_ iso: String, _ count: Int) -> String {
        guard let p = Dates.parts(iso) else { return iso }
        let total = p.year * 12 + (p.month - 1) + count
        let year = Int((Double(total) / 12).rounded(.down))
        let month = total - year * 12 + 1
        return Dates.make(year: year, month: month, day: min(p.day, Dates.daysInMonth(year: year, month: month)))
    }

    func state(today: String) -> State {
        if isWarranty {
            let days = Dates.daysBetween(today, end)
            let status: Status = days < 0 ? .ended : (days <= 30 ? (doneFor == end ? .done : .soon) : .fine)
            return State(end: end, deadline: nil, days: days, status: status)
        }
        var next = end
        var guardCount = 0
        if renews {
            while next < today && guardCount < 600 {
                next = Contract.addMonths(next, period)
                guardCount += 1
            }
        }
        let deadline = Contract.addMonths(next, -notice)
        let days = Dates.daysBetween(today, deadline)
        if !renews && next < today {
            return State(end: next, deadline: deadline, days: days, status: .ended)
        }
        let status: Status
        if days < 0 {
            status = renews ? .missed : .ending
        } else if doneFor == next {
            status = .done
        } else {
            status = days <= 7 ? .urgent : (days <= 45 ? .soon : .fine)
        }
        return State(end: next, deadline: deadline, days: days, status: status)
    }
}
